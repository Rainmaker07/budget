import CoreData
import Foundation
import TideKit

/// Pockets (0.5.10): sub-accounts inside an account that keep money apart
/// for something. A pocket's balance is its opening balance plus what's
/// tagged to it; the rest of the account is "Unassigned". Pockets only split
/// what's already in the account, so net worth never changes.
///
/// A move between pockets of one account is a transfer whose "from" and "to"
/// account are the same: it changes no account balance, and (with no
/// category) isn't spending, income or "Saving & paying off".
@MainActor
enum PocketStore {
    /// Accounts that can have pockets: not cards, loans or investments.
    static func canHavePockets(_ account: Account) -> Bool {
        [.current, .savings, .cash].contains(account.kind) && account.transactionsChangeBalance
    }

    // MARK: Balances

    /// Signed change to `pocket`'s balance from one transaction, in the
    /// account's currency.
    static func flow(of entry: LedgerEntry, for pocket: Pocket) -> Decimal {
        guard !entry.isPending, let account = pocket.account else { return 0 }
        var change: Decimal = 0
        if !entry.paidByOther, entry.pocket == pocket {
            let amount = AccountStore.value(of: entry, in: account)
            switch entry.kind {
            case .income: change += amount
            case .expense, .transfer: change -= amount
            }
        }
        if entry.kind == .transfer, entry.toPocket == pocket {
            change += AccountStore.value(of: entry, in: account)
        }
        return change
    }

    /// Everything tagged to the pocket, newest first.
    static func entries(for pocket: Pocket) -> [LedgerEntry] {
        var all = Set((pocket.entries as? Set<LedgerEntry>) ?? [])
        all.formUnion((pocket.incomingTransfers as? Set<LedgerEntry>) ?? [])
        return all.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    static func balance(of pocket: Pocket, at date: Date? = nil) -> Decimal {
        func sum(upTo date: Date) -> Decimal {
            entries(for: pocket).reduce(pocket.opening) { total, entry in
                guard let when = entry.date, when <= date else { return total }
                return total + flow(of: entry, for: pocket)
            }
        }
        if let date { return sum(upTo: date) }
        // Today's is remembered until something changes (sidebar, tiles).
        return ModelCache.value("pocketBalance", for: pocket) { sum(upTo: .now) }
    }

    /// What's in the account but in no pocket.
    static func unassigned(_ account: Account) -> Decimal {
        let pockets = account.pocketList.reduce(Decimal(0)) { $0 + balance(of: $1) }
        return AccountStore.balance(of: account) - pockets
    }

    /// Taking `amount` out of `pocket` (nil: the unassigned part of
    /// `account`) would leave it below zero. Allowed, but worth a warning.
    static func wouldOverdraw(_ pocket: Pocket?, in account: Account, taking amount: Decimal) -> Bool {
        let available = pocket.map { balance(of: $0) } ?? unassigned(account)
        return available - amount < 0
    }

    // MARK: Managing pockets

    @discardableResult
    static func create(name: String, icon: String = "tray.fill", color: String = "teal", opening: Decimal = 0,
                       in account: Account, context: NSManagedObjectContext) -> Pocket {
        let pocket = Pocket(context: context)
        pocket.name = name.trimmingCharacters(in: .whitespaces)
        pocket.icon = icon
        pocket.colorName = color
        pocket.openingBalance = opening.number
        pocket.sortOrder = Int16(account.pocketList.count)
        pocket.account = account
        context.saveReporting()
        return pocket
    }

    /// Deleting a pocket puts its money back into the unassigned part:
    /// transactions stay, only the tag goes. A move between two pockets of
    /// one account that now has nothing on either side is removed.
    static func delete(_ pocket: Pocket, context: NSManagedObjectContext) {
        let account = pocket.account
        let tagged = entries(for: pocket)
        let doomed = tagged.filter { entry in
            guard entry.kind == .transfer && entry.account == entry.toAccount else { return false }
            let other = entry.pocket == pocket ? entry.toPocket : entry.pocket
            return other == nil || other == pocket
        }
        UndoCenter.shared.delete(doomed + [pocket], named: "Delete Pocket", context: context)
        if let account {
            for (index, remaining) in account.pocketList.enumerated() { remaining.sortOrder = Int16(index) }
            context.saveReporting()
        }
    }

    /// Moves money between two pockets of an account (nil is the unassigned
    /// part) as a transfer dated `date`.
    @discardableResult
    static func move(_ amount: Decimal, from source: Pocket?, to target: Pocket?, in account: Account, on date: Date = .now,
                     note: String? = nil, context: NSManagedObjectContext) -> LedgerEntry? {
        guard amount > 0, source != target, let household = account.household else { return nil }
        let entry = LedgerEntry(context: context)
        entry.kind = .transfer
        entry.date = date
        entry.originalAmount = amount.number
        entry.originalCurrency = account.currency.rawValue
        entry.baseAmount = base(amount, currency: account.currency, on: date, household: household).number
        entry.account = account
        entry.toAccount = account
        entry.pocket = source
        entry.toPocket = target
        entry.payer = account.owner
        entry.household = household
        entry.sourceRaw = EntrySource.manual.rawValue
        entry.payee = "\(source?.displayName ?? "Unassigned") → \(target?.displayName ?? "Unassigned")"
        entry.note = note
        context.saveReporting()
        return entry
    }

    private static func base(_ amount: Decimal, currency: CurrencyCode, on date: Date, household: Household) -> Decimal {
        guard currency != household.currency,
              let rate = ExchangeRateService.shared.rates?.rate(from: currency, to: household.currency, on: date)
        else { return amount }
        return rate.convert(Money(amount, currency)).amount
    }

    /// A transfer between two pockets of one account.
    static func isPocketMove(_ entry: LedgerEntry) -> Bool {
        entry.kind == .transfer && entry.account != nil && entry.account == entry.toAccount
    }

    /// Names a transaction's pockets for lists: "Main → Holiday".
    static func label(for entry: LedgerEntry) -> String? {
        if isPocketMove(entry) {
            return "\(entry.pocket?.displayName ?? "Unassigned") → \(entry.toPocket?.displayName ?? "Unassigned")"
        }
        if let pocket = entry.pocket, entry.kind != .transfer || entry.toPocket == nil { return pocket.displayName }
        if entry.kind == .transfer, entry.pocket != nil || entry.toPocket != nil {
            return [entry.pocket?.displayName, entry.toPocket?.displayName].compactMap { $0 }.joined(separator: " → ")
        }
        return nil
    }

    // MARK: Account → pocket

    struct ConvertPreview: Equatable {
        var transactions = 0
        /// Transfers between the two accounts, which become moves between pockets.
        var movesBetween = 0
        var problem: String?
    }

    /// Why `source` can't become a pocket of `target`, if it can't.
    static func problem(_ source: Account, into target: Account) -> String? {
        if source == target { return "That's the same account." }
        if !canHavePockets(source) { return "Only current, savings and cash accounts can become pockets." }
        if !canHavePockets(target) { return "Pockets can only be inside current, savings and cash accounts." }
        if source.currency != target.currency { return "Both accounts need the same currency." }
        if !source.cardList.isEmpty { return "Cards belong to this account. Move or remove them first." }
        if !((source.goals as? Set<SavingsGoal>) ?? []).isEmpty { return "A goal uses this account. Move or remove the goal first." }
        if !source.holdingList.isEmpty { return "This account has holdings." }
        return nil
    }

    static func targets(for source: Account, in household: Household) -> [Account] {
        household.accountList.filter { problem(source, into: $0) == nil }
    }

    static func preview(_ source: Account, into target: Account) -> ConvertPreview {
        var preview = ConvertPreview(problem: problem(source, into: target))
        let all = AccountStore.entries(for: source)
        preview.transactions = all.count
        preview.movesBetween = all.filter { entry in
            entry.kind == .transfer && Set([entry.account, entry.toAccount].compactMap { $0 }) == Set([source, target])
        }.count
        return preview
    }

    /// Makes `source` a pocket of `target` and removes the account: its
    /// transactions move over tagged with the pocket, transfers between the
    /// two become moves between pockets, and the pocket starts with the same
    /// balance the account had. `target`'s balance grows by that amount, so
    /// net worth stays the same. Make a backup first (the sheet does).
    @discardableResult
    static func convert(_ source: Account, into target: Account, context: NSManagedObjectContext) -> Pocket? {
        guard problem(source, into: target) == nil else { return nil }
        let calendar = Calendar.current

        let sourceBefore = AccountStore.balance(of: source)
        let targetBefore = AccountStore.balance(of: target)
        // What the source was worth at each month-end, to keep the target's
        // month-end check-ins right once the money is inside it.
        var sourceAtMonthEnd: [String: Decimal] = [:]
        for snapshot in AccountStore.snapshots(for: target) {
            guard let id = snapshot.monthID, let month = MonthKey(id: id) else { continue }
            let end = calendar.date(byAdding: .second, value: -1, to: month.next.firstDay()) ?? month.next.firstDay()
            sourceAtMonthEnd[id] = AccountStore.balance(of: source, at: end)
        }

        let pocket = create(name: source.displayName, icon: source.symbol, color: source.colorName ?? "teal",
                            opening: source.opening, in: target, context: context)
        pocket.importNameList = source.importNameList + [source.displayName]

        // Transactions: the account side becomes `target`, tagged with the pocket.
        let outgoing = Array((source.entries as? Set<LedgerEntry>) ?? [])
        let incoming = Array((source.incomingTransfers as? Set<LedgerEntry>) ?? [])
        for entry in outgoing {
            entry.account = target
            entry.pocket = pocket
        }
        for entry in incoming {
            entry.toAccount = target
            entry.toPocket = pocket
        }
        // What's left in the account sides: recurring items, subscriptions…
        for (name, relationship) in source.entity.relationshipsByName where relationship.isToMany {
            guard let inverse = relationship.inverseRelationship, !inverse.isToMany,
                  !["entries", "incomingTransfers", "pointsRates", "snapshots", "holdings", "pockets", "goals", "cards"].contains(name),
                  let objects = source.value(forKey: name) as? Set<NSManagedObject> else { continue }
            for object in objects { object.setValue(target, forKey: inverse.name) }
        }
        // Moves between the two accounts are now inside one account: no
        // longer saving or paying off.
        for entry in outgoing + incoming where entry.kind == .transfer && entry.account == entry.toAccount {
            entry.category = nil
            entry.payee = "\(entry.pocket?.displayName ?? "Unassigned") → \(entry.toPocket?.displayName ?? "Unassigned")"
        }

        // Balances: the pocket keeps what the account had; the target
        // (and its check-ins) gain it.
        pocket.openingBalance = NSDecimalNumber(decimal: pocket.opening + (sourceBefore - balance(of: pocket)))
        target.openingBalance = NSDecimalNumber(decimal: target.opening + source.opening)
        for snapshot in AccountStore.snapshots(for: target) {
            guard let id = snapshot.monthID, let extra = sourceAtMonthEnd[id] else { continue }
            snapshot.balance = NSDecimalNumber(decimal: (snapshot.balance?.decimalValue ?? 0) + extra)
        }
        // Without check-ins the sum can be corrected exactly.
        if AccountStore.snapshots(for: target).isEmpty {
            let wanted = targetBefore + sourceBefore
            let actual = AccountStore.balance(of: target)
            if actual != wanted { target.openingBalance = NSDecimalNumber(decimal: target.opening + (wanted - actual)) }
        }

        // The next Revolut import should still know where this product goes.
        RevolutImport.moveMemory(fromAccount: RevolutImport.key(source), toPocket: pocket)
        context.delete(source)
        context.saveReporting()
        return pocket
    }
}
