import CoreData
import TideKit

/// Recurring items (salary, rent, subscriptions): posting what's due and
/// forecasting what's still to come this month.
@MainActor
enum RecurringStore {
    static func all(in household: Household, context: NSManagedObjectContext) -> [RecurringRule] {
        let request = NSFetchRequest<RecurringRule>(entityName: "RecurringRule")
        request.predicate = NSPredicate(format: "household == %@", household)
        return context.readAll(request).sorted {
            ($0.nextDate ?? .distantFuture, $0.displayName) < ($1.nextDate ?? .distantFuture, $1.displayName)
        }
    }

    /// Creates the transactions for every occurrence that's due up to `now`.
    /// Items set to post automatically become normal transactions; the rest
    /// are added as pending, waiting for you to confirm. Safe to call often.
    @discardableResult
    static func postDue(in household: Household, context: NSManagedObjectContext, now: Date = .now) -> Int {
        var created = 0
        for rule in all(in: household, context: context) where !rule.isPaused {
            guard let recurrence = rule.recurrence else { continue }
            let from = rule.nextDate ?? firstOpenDate(of: rule, recurrence: recurrence)
            let dates = recurrence.occurrences(from: from, through: now)
            // With iCloud, one added by another device may be here already
            // while the item's next date isn't yet.
            let present = ICloudSync.activeThisLaunch && !dates.isEmpty
                ? ((rule.entries as? Set<LedgerEntry>) ?? []).compactMap(\.date) : []
            for date in dates where !present.contains(where: { Calendar.current.isDate($0, inSameDayAs: date) }) {
                makeEntry(for: rule, on: date, context: context)
                created += 1
            }
            if let last = dates.last {
                rule.nextDate = recurrence.following(last)
            } else if rule.nextDate == nil {
                rule.nextDate = from
            }
        }
        if context.hasChanges { context.saveReporting() }
        return created
    }

    /// The same item added twice for one day, which happens when two devices
    /// are opened before they've heard from each other.
    struct Doubled: Identifiable {
        var id: String
        var entries: [LedgerEntry]
    }

    /// Doubled items of the last two months you haven't answered about yet.
    /// Only found here, never removed: which one stays is your choice.
    static func doubled(in household: Household, context: NSManagedObjectContext, now: Date = .now) -> [Doubled] {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND recurringRule != nil AND date >= %@",
                                        household, now.addingTimeInterval(-62 * 86_400) as NSDate)
        let groups = Dictionary(grouping: context.readAll(request).filter { $0.date != nil }) { entry in
            "\(entry.recurringRule?.id?.uuidString ?? "")|\(Calendar.current.startOfDay(for: entry.date ?? now).timeIntervalSince1970)"
        }
        let answered = DataCheck.ignored
        return groups.filter { $0.value.count > 1 }.map { key, entries in
            // The one you may have touched first, then the same order everywhere.
            let ordered = entries.sorted {
                ($0.isPending ? 1 : 0, $0.id?.uuidString ?? "") < ($1.isPending ? 1 : 0, $1.id?.uuidString ?? "")
            }
            return Doubled(id: "recurring.\(key).\(entries.count)", entries: ordered)
        }
        .filter { !answered.contains($0.id) }
        .sorted { ($0.entries[0].date ?? now) > ($1.entries[0].date ?? now) }
    }

    /// Where a rule without a next date (older data) goes on: after the last
    /// one it added, or at its start.
    private static func firstOpenDate(of rule: RecurringRule, recurrence: Recurrence) -> Date {
        let last = ((rule.entries as? Set<LedgerEntry>) ?? []).compactMap(\.date).max()
        return last.flatMap { recurrence.following($0) } ?? recurrence.start
    }

    @discardableResult
    static func makeEntry(for rule: RecurringRule, on date: Date, context: NSManagedObjectContext) -> LedgerEntry {
        let entry = LedgerEntry(context: context)
        entry.kind = rule.kind
        entry.date = date
        entry.baseAmount = rule.amount
        entry.originalAmount = rule.amount
        entry.originalCurrency = rule.household?.currency.rawValue ?? "EUR"
        entry.category = rule.category
        entry.account = rule.account
        entry.payer = rule.payer
        entry.place = rule.place
        entry.payee = rule.place?.name
        entry.note = rule.note
        entry.household = rule.household
        entry.recurringRule = rule
        entry.isPending = !rule.autoPost
        entry.sourceRaw = EntrySource.manual.rawValue
        if rule.kind == .transfer, let category = rule.category {
            entry.toAccount = (category.accounts as? Set<Account>)?.first ?? (category.parent?.accounts as? Set<Account>)?.first
        }
        // Where it went last time wins over the category's account.
        if rule.kind == .transfer,
           let previous = ((rule.entries as? Set<LedgerEntry>) ?? [])
            .filter({ $0 != entry && $0.toAccount != nil })
            .max(by: { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }) {
            entry.toAccount = previous.toAccount
        }
        AccountStore.splitDebtPayment(entry)
        return entry
    }

    /// Occurrences a paused item would have added before today.
    static func missed(_ rule: RecurringRule, recurrence: Recurrence, now: Date = .now) -> [Date] {
        let yesterday = Calendar.current.startOfDay(for: now).addingTimeInterval(-1)
        return recurrence.occurrences(from: rule.nextDate ?? recurrence.start, through: yesterday)
    }

    /// Transactions created by recurring items that wait for confirmation.
    static func pending(in household: Household, context: NSManagedObjectContext) -> [LedgerEntry] {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND isPending == YES", household)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
        return context.readAll(request)
    }

    static func confirm(_ entry: LedgerEntry, context: NSManagedObjectContext) {
        entry.isPending = false
        AccountStore.splitDebtPayment(entry)
        context.saveReporting()
    }

    /// Skips a pending occurrence (deletes it; the schedule moves on).
    static func skip(_ entry: LedgerEntry, context: NSManagedObjectContext) {
        context.delete(entry)
        context.saveReporting()
    }

    /// Expense amounts still expected in the rest of `month`: pending
    /// confirmations plus scheduled occurrences after `now`.
    static func upcomingExpenses(in month: MonthKey, household: Household, context: NSManagedObjectContext,
                                 now: Date = .now) -> Decimal {
        upcoming(.expense, in: month, household: household, context: context, now: now)
    }

    /// Income still expected in the rest of `month` (same rules as expenses).
    static func upcomingIncome(in month: MonthKey, household: Household, context: NSManagedObjectContext,
                               now: Date = .now) -> Decimal {
        upcoming(.income, in: month, household: household, context: context, now: now)
    }

    private static func upcoming(_ kind: EntryKind, in month: MonthKey, household: Household,
                                 context: NSManagedObjectContext, now: Date) -> Decimal {
        let range = month.interval()
        guard now < range.end else { return 0 }
        var total: Decimal = 0
        for entry in pending(in: household, context: context) where entry.kind == kind {
            if let date = entry.date, range.contains(date) { total += entry.base }
        }
        for rule in all(in: household, context: context) where !rule.isPaused && rule.kind == kind {
            guard let recurrence = rule.recurrence else { continue }
            let from = max(range.start, now, rule.nextDate ?? recurrence.start)
            let dates = recurrence.occurrences(from: from, through: range.end.addingTimeInterval(-1))
            total += rule.value * Decimal(dates.filter { $0 > now }.count)
        }
        return total
    }

    /// What recurring items in `category` (or its subcategories) bring in or
    /// cost over the whole of `month`, paused items left out. Suggests a
    /// month's planned income from recurring salary.
    static func monthlyAmount(for category: BudgetCategory, in month: MonthKey, context: NSManagedObjectContext) -> Decimal {
        guard let household = category.household else { return 0 }
        let range = month.interval()
        let ids = Set(category.subtree.map(\.objectID))
        var total: Decimal = 0
        for rule in all(in: household, context: context) where !rule.isPaused {
            guard let id = rule.category?.objectID, ids.contains(id), let recurrence = rule.recurrence else { continue }
            let dates = recurrence.occurrences(from: max(range.start, recurrence.start), through: range.end.addingTimeInterval(-1))
            total += rule.value * Decimal(dates.count)
        }
        return total
    }

    /// Creates a recurring item from an existing transaction (its date is the
    /// first occurrence; the next one is scheduled after it).
    @discardableResult
    static func makeRule(from entry: LedgerEntry, cadence: Cadence = .monthly, autoPost: Bool = true,
                         context: NSManagedObjectContext) -> RecurringRule {
        let rule = RecurringRule(context: context)
        rule.name = entry.placeName ?? entry.category?.displayName
        rule.kind = entry.kind
        rule.amount = entry.baseAmount
        rule.currencyCode = entry.household?.currency.rawValue
        rule.cadence = cadence
        rule.interval = 1
        rule.startDate = entry.date ?? .now
        rule.category = entry.category
        rule.account = entry.account
        rule.payer = entry.payer
        rule.place = entry.place
        rule.autoPost = autoPost
        rule.household = entry.household
        entry.recurringRule = rule
        rule.nextDate = rule.recurrence?.following(entry.date ?? .now)
        context.saveReporting()
        return rule
    }
}
