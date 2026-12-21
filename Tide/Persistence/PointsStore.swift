import CoreData
import TideKit

/// RevPoints earned on transactions and redeemed for rewards, the rates
/// accounts collect them at, and the 0.4.9 upgrade to decimal points.
@MainActor
enum PointsStore {
    static func earningEntries(_ household: Household, context: NSManagedObjectContext, in interval: DateInterval? = nil) -> [LedgerEntry] {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        var predicate = NSPredicate(format: "household == %@ AND pointsEarned != 0", household)
        if let interval {
            predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                predicate, NSPredicate(format: "date >= %@ AND date < %@", interval.start as NSDate, interval.end as NSDate),
            ])
        }
        request.predicate = predicate
        return (try? context.fetch(request)) ?? []
    }

    static func redemptions(_ household: Household, context: NSManagedObjectContext) -> [PointsRedemption] {
        let request = NSFetchRequest<PointsRedemption>(entityName: "PointsRedemption")
        request.predicate = NSPredicate(format: "household == %@", household)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        return (try? context.fetch(request)) ?? []
    }

    struct Month: Identifiable {
        var month: MonthKey
        var earned: Decimal
        var redeemed: Decimal
        /// Spending on transactions that earned points or on accounts that collect them.
        var spent: Decimal
        var id: String { month.id }
        var perHundred: Double? { spent > 0 ? earned.doubleValue / spent.doubleValue * 100 : nil }
    }

    // MARK: - Whose points

    /// Whose points to count: both of you, one person, or joint-account
    /// purchases with nobody set as the payer.
    enum Scope: Hashable {
        case both
        case person(Member)
        case unassigned
    }

    /// Who earned a purchase's points: whoever paid, else the card's or
    /// account's owner. nil = a joint account with no payer.
    static func owner(of entry: LedgerEntry) -> Member? {
        entry.payer ?? entry.account?.owner ?? entry.account?.balanceAccount.owner
    }

    static func matches(_ entry: LedgerEntry, _ scope: Scope) -> Bool {
        switch scope {
        case .both: true
        case .person(let member): owner(of: entry) == member
        case .unassigned: owner(of: entry) == nil
        }
    }

    /// Redemptions without a person only count for both of you.
    static func matches(_ redemption: PointsRedemption, _ scope: Scope) -> Bool {
        switch scope {
        case .both: true
        case .person(let member): redemption.member == member
        case .unassigned: false
        }
    }

    /// Earned, redeemed and spending per month, oldest first.
    static func months(_ household: Household, context: NSManagedObjectContext, last: MonthKey, count: Int,
                       scope: Scope = .both) -> [Month] {
        let first = last.adding(months: -(count - 1))
        let interval = DateInterval(start: first.firstDay(), end: last.next.firstDay())
        var earned: [MonthKey: Decimal] = [:]
        for entry in earningEntries(household, context: context, in: interval) where matches(entry, scope) {
            guard let date = entry.date else { continue }
            earned[MonthKey(date: date), default: 0] += entry.points
        }
        var redeemed: [MonthKey: Decimal] = [:]
        for redemption in redemptions(household, context: context) where matches(redemption, scope) {
            guard let date = redemption.date, interval.contains(date) else { continue }
            redeemed[MonthKey(date: date), default: 0] += redemption.spent
        }
        var spent: [MonthKey: Decimal] = [:]
        for entry in ReportsStore.entries(household, context: context, in: interval, kinds: [.expense])
        where (entry.points != 0 || entry.account?.balanceAccount.collectsPoints == true) && matches(entry, scope) {
            guard let date = entry.date else { continue }
            spent[MonthKey(date: date), default: 0] += entry.base
        }
        return (0..<count).map { offset in
            let month = first.adding(months: offset)
            return Month(month: month, earned: earned[month] ?? 0, redeemed: redeemed[month] ?? 0, spent: spent[month] ?? 0)
        }
    }

    /// The latest month that earned points, for "points per 100 €" (the
    /// current month often has spending but no points yet).
    static func latestRate(_ months: [Month]) -> Month? {
        months.last { $0.earned > 0 && $0.perHundred != nil }
    }

    static func totals(_ household: Household, context: NSManagedObjectContext, scope: Scope = .both) -> (earned: Decimal, redeemed: Decimal) {
        let earned = earningEntries(household, context: context).filter { matches($0, scope) }.reduce(Decimal(0)) { $0 + $1.points }
        let redeemed = redemptions(household, context: context).filter { matches($0, scope) }.reduce(Decimal(0)) { $0 + $1.spent }
        return (earned, redeemed)
    }

    static func balance(_ household: Household, context: NSManagedObjectContext, scope: Scope = .both) -> Decimal {
        let totals = totals(household, context: context, scope: scope)
        return totals.earned - totals.redeemed
    }

    /// Points per account, most first ("Joint 412,35 · Personal 1.020,10").
    static func byAccount(_ entries: [LedgerEntry]) -> [(name: String, points: Decimal)] {
        Dictionary(grouping: entries) { $0.account?.balanceAccount.displayName ?? "No account" }
            .map { (name: $0.key, points: $0.value.reduce(Decimal(0)) { $0 + $1.points }) }
            .sorted { $0.points > $1.points }
    }

    /// Joint-account purchases that earned points with nobody as the payer.
    static func unassigned(_ household: Household, context: NSManagedObjectContext) -> [LedgerEntry] {
        earningEntries(household, context: context)
            .filter { owner(of: $0) == nil }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// Gives purchases' points to a person by making them the payer.
    static func assign(_ entries: [LedgerEntry], to member: Member, context: NSManagedObjectContext) {
        for entry in entries { entry.payer = member }
        context.saveReporting()
    }

    /// Redemptions from before 0.5.6 that don't say whose points they used.
    static func redemptionsWithoutPerson(_ household: Household, context: NSManagedObjectContext) -> [PointsRedemption] {
        redemptions(household, context: context).filter { $0.member == nil }
    }

    @discardableResult
    static func redeem(_ points: Decimal, note: String?, on date: Date, member: Member? = nil, shop: RewardShop? = nil,
                       voucher: Decimal? = nil, household: Household, context: NSManagedObjectContext) -> PointsRedemption {
        let redemption = PointsRedemption(context: context)
        redemption.spent = points
        redemption.note = note
        redemption.member = member
        redemption.shop = shop
        redemption.voucher = voucher.map { NSDecimalNumber(decimal: $0) }
        redemption.date = date
        redemption.household = household
        context.saveReporting()
        return redemption
    }

    // MARK: - Rates

    static func key(_ object: NSManagedObject?) -> String? {
        object.map { $0.objectID.uriRepresentation().absoluteString }
    }

    /// The account's own rate; accounts from before 0.4.9 use the Settings rate.
    static func accountRate(_ account: Account) -> Decimal {
        let own = account.pointsPerEuro?.decimalValue ?? 0
        if own > 0 { return own }
        return defaultRate
    }

    /// The Settings rate (one point per X €) as points per euro.
    static var defaultRate: Decimal {
        let euros = AppSettings.eurosPerPoint
        return euros > 0 ? 1 / euros : 0
    }

    /// The rate that applies to a transaction (nil when its account doesn't collect points).
    static func rate(account: Account?, member: Member?, place: Place?) -> Decimal? {
        guard let account = account?.balanceAccount, account.collectsPoints else { return nil }
        let rules = account.pointsRateList.map {
            PointsRule(member: key($0.member), place: key($0.place), pointsPerEuro: $0.rate)
        }
        return RevPoints.rate(account: accountRate(account), rules: rules, member: key(member), place: key(place))
    }

    /// Suggested points for an expense (0 when suggestions are off or the account doesn't collect).
    static func suggested(amount: Decimal, account: Account?, member: Member?, place: Place?) -> Decimal {
        guard AppSettings.suggestsPoints, let rate = rate(account: account, member: member, place: place) else { return 0 }
        return RevPoints.points(for: amount, rate: rate)
    }

    static func suggested(for entry: LedgerEntry) -> Decimal {
        guard entry.kind == .expense else { return 0 }
        return suggested(amount: entry.base, account: entry.account, member: entry.payer, place: entry.place)
    }

    /// Adds or replaces a special rate on an account.
    @discardableResult
    static func setRate(_ rate: Decimal, on account: Account, member: Member?, place: Place?, context: NSManagedObjectContext) -> PointsRate {
        let existing = account.pointsRateList.first { $0.member == member && $0.place == place }
        let item = existing ?? PointsRate(context: context)
        item.account = account
        item.member = member
        item.place = place
        item.pointsPerEuro = NSDecimalNumber(decimal: rate)
        return item
    }

    // MARK: - Recalculate

    struct Recalculation {
        var changes: [(entry: LedgerEntry, points: Decimal)]
        var before: Decimal
        var after: Decimal
    }

    /// Suggested points on earlier expenses at today's rates. Points typed in by hand are left alone.
    static func recalculation(_ household: Household, context: NSManagedObjectContext) -> Recalculation {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND kindRaw == %@ AND pointsManual == NO", household, EntryKind.expense.rawValue)
        let entries = (try? context.fetch(request)) ?? []
        var changes: [(entry: LedgerEntry, points: Decimal)] = []
        var before: Decimal = 0, after: Decimal = 0
        for entry in entries {
            guard let rate = rate(account: entry.account, member: entry.payer, place: entry.place) else { continue }
            // Only transactions that already had (suggested) points.
            guard entry.points != 0 else { continue }
            let new = RevPoints.points(for: entry.base, rate: rate)
            before += entry.points
            after += new
            if new != entry.points { changes.append((entry, new)) }
        }
        return Recalculation(changes: changes, before: before, after: after)
    }

    static func apply(_ recalculation: Recalculation, context: NSManagedObjectContext) {
        for change in recalculation.changes {
            change.entry.points = change.points
            change.entry.pointsManual = false
        }
        context.saveReporting()
    }

    // MARK: - Fill in missing points (0.5.4)

    /// Points a purchase earns at its rate, or nil when it can't earn any:
    /// not an expense, its account doesn't collect points, or it's a fee.
    static func pointsFromRate(for entry: LedgerEntry) -> Decimal? {
        guard entry.kind == .expense, !entry.isExchange,
              let rate = rate(account: entry.account, member: entry.payer, place: entry.place) else { return nil }
        var top = entry.category
        while let up = top?.parent { top = up }
        let names = [entry.category?.displayName, top?.displayName].compactMap { $0 }
        if names.contains(where: { ["Fees & charges", "Bank fees"].contains($0) }) { return nil }
        let points = RevPoints.points(for: entry.base, rate: rate)
        return points > 0 ? points : nil
    }

    /// Purchases from `start` on that have no points yet and weren't set by
    /// hand (a 0 you typed stays 0), with the points their rate gives.
    static func missingPoints(_ household: Household, context: NSManagedObjectContext, from start: Date) -> Recalculation {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND kindRaw == %@ AND pointsManual == NO AND isPending == NO AND date >= %@",
                                        household, EntryKind.expense.rawValue, start as NSDate)
        request.relationshipKeyPathsForPrefetching = ["account", "category", "place", "payer"]
        var changes: [(entry: LedgerEntry, points: Decimal)] = []
        var after: Decimal = 0
        for entry in (try? context.fetch(request)) ?? [] where entry.points == 0 {
            guard let points = pointsFromRate(for: entry) else { continue }
            changes.append((entry, points))
            after += points
        }
        return Recalculation(changes: changes, before: 0, after: after)
    }

    /// The first purchase that could get points filled in (to start the date picker).
    static func earliestMissing(_ household: Household, context: NSManagedObjectContext) -> Date? {
        missingPoints(household, context: context, from: .distantPast).changes.compactMap(\.entry.date).min()
    }

    // MARK: - Rounding fix (0.5.5)

    /// Suggested points were rounded before 0.5.5 (7,725 → 7,73); Revolut cuts
    /// them (7,72). Lowers suggested points that are exactly 0,01 too high;
    /// typed points stay. Runs once; returns how many changed.
    @discardableResult
    static func fixRounding055(_ household: Household, context: NSManagedObjectContext) -> Int {
        let key = "fix.points055"
        guard !UserDefaults.standard.bool(forKey: key) else { return 0 }
        UserDefaults.standard.set(true, forKey: key)
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND pointsManual == NO AND pointsEarned != 0", household)
        var changed = 0
        for entry in (try? context.fetch(request)) ?? [] {
            guard let rate = rate(account: entry.account, member: entry.payer, place: entry.place) else { continue }
            let cut = RevPoints.points(for: entry.base, rate: rate)
            if entry.points - cut == Decimal(string: "0.01")! {
                entry.points = cut
                changed += 1
            }
        }
        if context.hasChanges { context.saveReporting() }
        return changed
    }

    // MARK: - Upgrade (0.4.9)

    /// Moves whole points into the decimal fields, marks points that weren't
    /// the old suggestion as typed by hand, and gives accounts that collect
    /// points the Settings rate. Safe to run more than once.
    static func upgrade(_ household: Household, context: NSManagedObjectContext) {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND rewardPoints != 0", household)
        for entry in (try? context.fetch(request)) ?? [] {
            let old = Decimal(Int(entry.rewardPoints))
            if entry.points == 0 { entry.points = old }
            let euros = AppSettings.eurosPerPoint
            let oldSuggestion = euros > 0 ? (entry.base / euros).rounded(scale: 0, mode: .down) : -1
            entry.pointsManual = old != oldSuggestion
            entry.rewardPoints = 0
        }
        for redemption in redemptions(household, context: context) where redemption.points != 0 {
            if redemption.spent == 0 { redemption.spent = Decimal(Int(redemption.points)) }
            redemption.points = 0
        }
        for account in (household.accounts as? Set<Account> ?? []) where account.collectsPoints && (account.pointsPerEuro?.decimalValue ?? 0) == 0 {
            account.pointsPerEuro = NSDecimalNumber(decimal: defaultRate)
        }
        if context.hasChanges { context.saveReporting() }
    }
}

/// Shops RevPoints can be redeemed at, and what they cost there.
@MainActor
enum RewardStore {
    static func shops(_ household: Household, context: NSManagedObjectContext) -> [RewardShop] {
        let request = NSFetchRequest<RewardShop>(entityName: "RewardShop")
        request.predicate = NSPredicate(format: "household == %@", household)
        request.sortDescriptors = [NSSortDescriptor(key: "sortOrder", ascending: true)]
        return (try? context.fetch(request)) ?? []
    }

    private static func seededKey(_ household: Household) -> String {
        "rewards.seeded.\(household.id?.uuidString ?? "default")"
    }

    /// Amazon and Apple Store Online the first time (not again once you've
    /// removed them).
    @discardableResult
    static func seedIfNeeded(_ household: Household, context: NSManagedObjectContext) -> [RewardShop] {
        let existing = shops(household, context: context)
        guard existing.isEmpty, !UserDefaults.standard.bool(forKey: seededKey(household)) else { return existing }
        UserDefaults.standard.set(true, forKey: seededKey(household))
        for (index, name) in ["Amazon", "Apple Store Online"].enumerated() {
            save(nil, name: name, pointsPerEuro: RevRewards.defaultPointsPerEuro, amounts: RevRewards.defaultAmounts,
                 sortOrder: index, household: household, context: context)
        }
        context.saveReporting()
        return shops(household, context: context)
    }

    @discardableResult
    static func save(_ shop: RewardShop?, name: String, pointsPerEuro: Decimal, amounts: [Decimal], sortOrder: Int? = nil,
                     household: Household, context: NSManagedObjectContext) -> RewardShop {
        let item = shop ?? RewardShop(context: context)
        if shop == nil {
            item.household = household
            item.sortOrder = Int16(sortOrder ?? shops(household, context: context).count)
        }
        item.name = name.trimmingCharacters(in: .whitespaces)
        item.pointsPerEuro = NSDecimalNumber(decimal: pointsPerEuro)
        item.amountList = amounts
        return item
    }

    /// Records a voucher as redeemed points.
    @discardableResult
    static func redeem(_ voucher: RevRewards.Voucher, at shop: RewardShop, member: Member?, household: Household,
                       context: NSManagedObjectContext) -> PointsRedemption {
        let amount = Money(voucher.amount, household.currency).formatted(cents: voucher.amount != voucher.amount.rounded(scale: 0))
        return PointsStore.redeem(voucher.points, note: "\(shop.displayName) \(amount)", on: .now, member: member, shop: shop,
                                  voucher: voucher.amount, household: household, context: context)
    }
}
