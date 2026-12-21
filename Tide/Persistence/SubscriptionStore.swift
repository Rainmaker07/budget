import CoreData
import TideKit
import UserNotifications

/// Subscriptions: found in your charges (or added by hand), places with
/// several split apart, new charges assigned as they're imported, renewal and
/// expiry dates, and reminders. Charges stay ordinary transactions, so
/// nothing counts twice.
@MainActor
enum SubscriptionStore {
    static func all(_ household: Household, context: NSManagedObjectContext) -> [Subscription] {
        let request = NSFetchRequest<Subscription>(entityName: "Subscription")
        request.predicate = NSPredicate(format: "household == %@", household)
        return ((try? context.fetch(request)) ?? []).sorted {
            ($0.renewsOn ?? $0.endsOn ?? .distantFuture, $0.displayName) < ($1.renewsOn ?? $1.endsOn ?? .distantFuture, $1.displayName)
        }
    }

    nonisolated static func key(_ object: NSManagedObject) -> String { object.objectID.uriRepresentation().absoluteString }

    /// Expenses at a place as charges (newest last).
    static func charges(_ entries: [LedgerEntry]) -> [Charge] {
        entries.compactMap { entry in
            guard entry.kind == .expense, let date = entry.date, entry.base > 0 else { return nil }
            return Charge(id: key(entry), date: date, amount: entry.base, key: mandate(in: entry.note))
        }
    }

    /// "… · Mandate FV10016805" (added by bank imports) → "FV10016805".
    nonisolated static func mandate(in note: String?) -> String? {
        guard let note, let range = note.range(of: "Mandate ", options: .backwards) else { return nil }
        let value = note[range.upperBound...].split(separator: " ").first.map(String.init)
        return value?.isEmpty == false ? value : nil
    }

    // MARK: Totals

    struct Totals {
        var monthly: Decimal
        var yearly: Decimal { monthly * 12 }
        var active: Int
    }

    static func totals(_ subscriptions: [Subscription], now: Date = .now) -> Totals {
        let active = subscriptions.filter { $0.status(now: now) == .active }
        return Totals(monthly: active.reduce(Decimal(0)) { $0 + $1.monthly }, active: active.count)
    }

    // MARK: Suggestions

    struct Suggestion: Identifiable {
        var place: Place
        var group: ChargeGroup
        var id: String { "\(SubscriptionStore.key(place))|\(group.id)" }
        var dismissKey: String { "\(SubscriptionStore.key(place))|\(group.amount.rounded(scale: 0))" }
    }

    private static var dismissed: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "subscriptions.dismissed") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "subscriptions.dismissed") }
    }

    static func dismiss(_ suggestion: Suggestion) {
        dismissed.insert(suggestion.dismissKey)
    }

    private static let suggestionCache = StampedCache<String, [Suggestion]>()

    /// Repeating charges that aren't a subscription yet, most charges first
    /// (kept until the data changes or the day does).
    static func suggestions(_ household: Household, context: NSManagedObjectContext, now: Date = .now) -> [Suggestion] {
        let day = Calendar.current.startOfDay(for: now).timeIntervalSince1970
        return suggestionCache.value(for: "\(key(household))|\(day)|\(dismissed.count)", context: context) {
            makeSuggestions(household, context: context, now: now)
        }
    }

    private static func makeSuggestions(_ household: Household, context: NSManagedObjectContext, now: Date) -> [Suggestion] {
        let skipped = dismissed
        // Rent, salary, bills… already set up as recurring items.
        let recurringPlaces = Set(RecurringStore.all(in: household, context: context).compactMap { $0.place?.objectID })
        // One read for every free charge, grouped by place (instead of one per place).
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = LedgerEntry.visible(NSPredicate(format: "household == %@ AND kindRaw == %@ AND isPending == NO AND place != nil AND subscription == nil",
                                                            household, EntryKind.expense.rawValue))
        request.relationshipKeyPathsForPrefetching = ["place"]
        var byPlace: [NSManagedObjectID: (place: Place, entries: [LedgerEntry])] = [:]
        for entry in (try? context.fetch(request)) ?? [] {
            guard let place = entry.place, !recurringPlaces.contains(place.objectID) else { continue }
            byPlace[place.objectID, default: (place, [])].entries.append(entry)
        }
        var result: [Suggestion] = []
        for (place, free) in byPlace.values where free.count >= 2 {
            // Cheap ids (positions) while looking; real ones only for what's suggested.
            let quick = free.enumerated().compactMap { index, entry -> Charge? in
                guard let date = entry.date, entry.base > 0 else { return nil }
                return Charge(id: String(index), date: date, amount: entry.base, key: mandate(in: entry.note))
            }
            for var group in SubscriptionDetector.suggestions(quick, now: now) {
                group.charges = group.charges.map { charge in
                    var charge = charge
                    if let index = Int(charge.id) { charge.id = key(free[index]) }
                    return charge
                }
                let suggestion = Suggestion(place: place, group: group)
                if !skipped.contains(suggestion.dismissKey) { result.append(suggestion) }
            }
        }
        return result.sorted { ($0.group.charges.count, $0.group.amount) > ($1.group.charges.count, $1.group.amount) }
    }

    /// A place's charges grouped by amount and schedule (for "Separate"),
    /// leaving out charges that already belong to a subscription.
    static func groups(at place: Place) -> [ChargeGroup] {
        let free = PlaceStore.entries(of: place).filter { $0.subscription == nil && $0.kind == .expense }
        return SubscriptionDetector.group(charges(free))
    }

    // MARK: Creating

    /// A subscription from a group of charges, which become its charges.
    @discardableResult
    static func create(from group: ChargeGroup, at place: Place, name: String?, cadence: Cadence? = nil, interval: Int? = nil,
                       household: Household, context: NSManagedObjectContext) -> Subscription {
        let entries = entriesByKey(place)
        let linked = group.charges.compactMap { entries[$0.id] }
        let subscription = Subscription(context: context)
        subscription.household = household
        subscription.place = place
        subscription.name = clean(name)
        subscription.amount = NSDecimalNumber(decimal: group.amount)
        subscription.cadence = cadence ?? group.cadence ?? .monthly
        subscription.interval = Int16(interval ?? (group.cadence == nil ? 1 : group.interval))
        let latest = linked.max { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        subscription.account = latest?.account
        subscription.payer = latest?.payer
        subscription.category = mostCommonCategory(linked) ?? PlaceStore.mostUsedCategory(for: place)
        for entry in linked {
            entry.subscription = subscription
            entry.subscriptionChecked = true
        }
        if let last = group.lastDate {
            subscription.renewsOn = SubscriptionSchedule.nextRenewal(after: last, renewsOn: nil, keepsDay: false,
                                                                     cadence: subscription.cadence, interval: subscription.every)
        }
        context.saveReporting()
        return subscription
    }

    /// A subscription from one transaction (and the charges like it at that place).
    @discardableResult
    static func create(from entry: LedgerEntry, household: Household, context: NSManagedObjectContext) -> Subscription? {
        guard let place = entry.place else { return nil }
        let id = key(entry)
        let group = groups(at: place).first { group in group.charges.contains { $0.id == id } }
            ?? ChargeGroup(charges: charges([entry]), cadence: nil, interval: 1)
        return create(from: group, at: place, name: nil, household: household, context: context)
    }

    /// A subscription added by hand.
    @discardableResult
    static func add(name: String?, place: Place?, amount: Decimal, cadence: Cadence, interval: Int, renewsOn: Date?,
                    category: BudgetCategory?, account: Account?, payer: Member?,
                    household: Household, context: NSManagedObjectContext) -> Subscription {
        let subscription = Subscription(context: context)
        subscription.household = household
        apply(to: subscription, name: name, place: place, amount: amount, cadence: cadence, interval: interval,
              renewsOn: renewsOn, category: category, account: account, payer: payer)
        context.saveReporting()
        return subscription
    }

    static func apply(to subscription: Subscription, name: String?, place: Place?, amount: Decimal, cadence: Cadence,
                      interval: Int, renewsOn: Date?, category: BudgetCategory?, account: Account?, payer: Member?) {
        subscription.name = clean(name)
        subscription.place = place
        subscription.amount = NSDecimalNumber(decimal: amount)
        subscription.cadence = cadence
        subscription.interval = Int16(max(1, interval))
        if renewsOn != subscription.renewsOn {
            subscription.renewsOn = renewsOn
            subscription.keepsDay = renewsOn != nil
        }
        if category != subscription.category {
            subscription.category = category
            if let category {
                for entry in subscription.charges where !entry.isSplit && entry.kind.categoryKinds.contains(category.kind) {
                    entry.category = category
                }
            }
        }
        subscription.account = account
        subscription.payer = payer
    }

    // MARK: Charges

    /// Links new charges at places with subscriptions: same place, the
    /// closest expected amount (within 20 %), dated after the subscription's
    /// last charge. Each transaction is only checked once, so taking a charge
    /// off a subscription sticks. Returns how many were linked.
    @discardableResult
    static func assignNew(_ household: Household, context: NSManagedObjectContext) -> Int {
        let subscriptions = all(household, context: context)
        let places = Set(subscriptions.compactMap(\.place))
        guard !places.isEmpty else { return 0 }
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND subscription == nil AND subscriptionChecked == NO AND kindRaw == %@ AND isPending == NO AND place IN %@",
                                        household, EntryKind.expense.rawValue, Array(places))
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
        let entries = (try? context.fetch(request)) ?? []
        guard !entries.isEmpty else { return 0 }
        var linked = 0
        for entry in entries {
            entry.subscriptionChecked = true
            guard let place = entry.place, let date = entry.date else { continue }
            let candidates = subscriptions.filter { subscription in
                guard subscription.place == place else { return false }
                let last = subscription.charges.first?.date ?? subscription.createdAt?.addingTimeInterval(-45 * 86_400) ?? .distantPast
                return date > last
            }
            guard let id = SubscriptionDetector.bestMatch(
                amount: entry.base, date: date,
                candidates: candidates.map { (id: key($0), amount: $0.price, renewsOn: $0.renewsOn) }),
                  let subscription = candidates.first(where: { key($0) == id }) else { continue }
            link(entry, to: subscription)
            linked += 1
        }
        if context.hasChanges { context.saveReporting() }
        return linked
    }

    /// Makes a charge part of a subscription and moves the renewal on.
    static func link(_ entry: LedgerEntry, to subscription: Subscription) {
        entry.subscription = subscription
        entry.subscriptionChecked = true
        guard let date = entry.date, date >= (subscription.charges.dropFirst().first?.date ?? .distantPast) else { return }
        if subscription.charges.first == entry {
            subscription.amount = NSDecimalNumber(decimal: entry.base)
            if !subscription.isCancelled {
                subscription.renewsOn = SubscriptionSchedule.nextRenewal(after: date, renewsOn: subscription.renewsOn,
                                                                         keepsDay: subscription.keepsDay,
                                                                         cadence: subscription.cadence, interval: subscription.every)
            }
        }
    }

    /// Takes a charge off its subscription (it stays a transaction).
    static func remove(_ entry: LedgerEntry, context: NSManagedObjectContext) {
        entry.subscription = nil
        entry.subscriptionChecked = true
        context.saveReporting()
    }

    static func move(_ entry: LedgerEntry, to subscription: Subscription, context: NSManagedObjectContext) {
        entry.subscription = subscription
        entry.subscriptionChecked = true
        context.saveReporting()
    }

    /// The charge came after the subscription was cancelled (check with the provider).
    static func chargedAfterCancelling(_ entry: LedgerEntry) -> Bool {
        guard let subscription = entry.subscription, subscription.isCancelled, let cancelled = subscription.cancelledOn,
              let date = entry.date else { return false }
        return date > Calendar.current.startOfDay(for: cancelled).addingTimeInterval(86_400)
    }

    // MARK: Status

    static func cancel(_ subscription: Subscription, endsOn: Date?, context: NSManagedObjectContext) {
        subscription.isCancelled = true
        subscription.cancelledOn = .now
        subscription.endsOn = endsOn ?? subscription.renewsOn ?? .now
        context.saveReporting()
    }

    static func resume(_ subscription: Subscription, context: NSManagedObjectContext) {
        subscription.isCancelled = false
        subscription.cancelledOn = nil
        subscription.endsOn = nil
        if let renewsOn = subscription.renewsOn, renewsOn < .now, let last = subscription.charges.first?.date {
            subscription.renewsOn = SubscriptionSchedule.nextRenewal(after: max(last, .now), renewsOn: renewsOn, keepsDay: subscription.keepsDay,
                                                                     cadence: subscription.cadence, interval: subscription.every)
        }
        context.saveReporting()
    }

    /// Sets the renewal date by hand; later renewals keep its day.
    static func setRenewal(_ date: Date, for subscription: Subscription, context: NSManagedObjectContext) {
        subscription.renewsOn = date
        subscription.keepsDay = true
        context.saveReporting()
    }

    /// Things worth a badge.
    enum Flag: Hashable {
        case priceChanged(from: Decimal)
        case missing
        case chargedAfterCancelling
    }

    static func flags(_ subscription: Subscription, now: Date = .now) -> [Flag] {
        var flags: [Flag] = []
        let charges = subscription.charges
        if charges.count >= 2, charges[0].base != charges[1].base { flags.append(.priceChanged(from: charges[1].base)) }
        if subscription.status(now: now) == .active, SubscriptionSchedule.isMissing(renewsOn: subscription.renewsOn, now: now) {
            flags.append(.missing)
        }
        if charges.contains(where: chargedAfterCancelling) { flags.append(.chargedAfterCancelling) }
        return flags
    }

    // MARK: Reminders

    static var remindsEnabled: Bool {
        UserDefaults.standard.object(forKey: "settings.subscriptions.remind") as? Bool ?? true
    }

    /// The reminders to schedule: 3 days before each renewal, and 3 days
    /// before a cancelled subscription ends.
    static func reminders(_ subscriptions: [Subscription], now: Date = .now) -> [(id: String, date: Date, title: String, body: String)] {
        var result: [(id: String, date: Date, title: String, body: String)] = []
        for subscription in subscriptions {
            let id = subscription.id?.uuidString ?? key(subscription)
            let price = Money(subscription.price, subscription.household?.currency ?? .eur).formatted()
            switch subscription.status(now: now) {
            case .active:
                guard let renews = subscription.renewsOn, let date = SubscriptionSchedule.reminderDate(for: renews), date > now else { continue }
                result.append(("tide.sub.\(id)", date, "\(subscription.displayName) renews in 3 days",
                               "\(price) on \(renews.formatted(date: .abbreviated, time: .omitted)). Cancel before then if you don't need it."))
            case .ending(let ends):
                guard let date = SubscriptionSchedule.reminderDate(for: ends), date > now else { continue }
                result.append(("tide.sub.\(id)", date, "\(subscription.displayName) ends in 3 days",
                               "Access ends on \(ends.formatted(date: .abbreviated, time: .omitted))."))
            case .ended:
                continue
            }
        }
        return result.sorted { $0.date < $1.date }
    }

    static func scheduleReminders(_ household: Household, context: NSManagedObjectContext) async {
        guard !LaunchOptions.isDemo else { return }
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("tide.sub.") }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        let items = remindsEnabled ? reminders(all(household, context: context)) : []
        guard !items.isEmpty, (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        for item in items.prefix(50) {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = .default
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.date)
            let request = UNNotificationRequest(identifier: item.id, content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
            try? await center.add(request)
        }
    }

    // MARK: Helpers

    private static func entriesByKey(_ place: Place) -> [String: LedgerEntry] {
        Dictionary(place.visibleEntryList.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
    }

    private static func mostCommonCategory(_ entries: [LedgerEntry]) -> BudgetCategory? {
        let counts = Dictionary(grouping: entries.compactMap(\.category), by: \.objectID)
        return counts.max { $0.value.count < $1.value.count }?.value.first
    }

    private static func clean(_ name: String?) -> String? {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
