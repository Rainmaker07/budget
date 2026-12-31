import CoreData
import SwiftUI
import TideKit

/// Time ranges for reports, each with the range before it for comparing.
enum ReportPeriod: String, CaseIterable, Identifiable {
    case thisMonth, lastMonth, threeMonths, thisYear, lastYear, allTime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .thisMonth: "This month"
        case .lastMonth: "Last month"
        case .threeMonths: "3 months"
        case .thisYear: "This year"
        case .lastYear: "Last year"
        case .allTime: "All time"
        }
    }

    func interval(now: Date = .now, calendar: Calendar = .current) -> DateInterval {
        let month = MonthKey(date: now, calendar: calendar)
        // With a custom month start a year runs from its January to the next.
        let year = month.year
        func yearStart(_ y: Int) -> Date { MonthKey(year: y, month: 1).firstDay(calendar: calendar) }
        switch self {
        case .thisMonth: return month.interval(calendar: calendar)
        case .lastMonth: return month.previous.interval(calendar: calendar)
        case .threeMonths: return DateInterval(start: month.adding(months: -2).firstDay(calendar: calendar), end: month.next.firstDay(calendar: calendar))
        case .thisYear: return DateInterval(start: yearStart(year), end: yearStart(year + 1))
        case .lastYear: return DateInterval(start: yearStart(year - 1), end: yearStart(year))
        case .allTime: return DateInterval(start: .distantPast, end: month.next.firstDay(calendar: calendar))
        }
    }

    /// What the period is compared with (nil for all time). A period that
    /// isn't over is compared with the same part of the one before.
    func previous(now: Date = .now, calendar: Calendar = .current) -> DateInterval? {
        guard self != .allTime else { return nil }
        let current = interval(now: now, calendar: calendar)
        let months = switch self {
        case .thisMonth, .lastMonth: 1
        case .threeMonths: 3
        default: 12
        }
        func earlier(_ date: Date) -> Date { calendar.date(byAdding: .month, value: -months, to: date) ?? date }
        let start = earlier(current.start)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let end = tomorrow < current.end ? min(earlier(tomorrow), current.start) : current.start
        return DateInterval(start: start, end: max(end, start))
    }

    var previousTitle: String {
        switch self {
        case .thisMonth: "the same days last month"
        case .lastMonth: "the month before"
        case .threeMonths: "the 3 months before"
        case .thisYear: "the same time last year"
        case .lastYear: "the year before"
        case .allTime: ""
        }
    }
}

/// How spending is grouped in breakdowns.
enum ReportGrouping: String, CaseIterable, Identifiable {
    case category, place, person, account, country

    var id: String { rawValue }
    var title: String {
        switch self {
        case .category: "Category"
        case .place: "Place"
        case .person: "Person"
        case .account: "Account"
        case .country: "Country"
        }
    }
}

/// One slice of a breakdown.
struct ReportSlice: Identifiable, Hashable {
    var key: String
    var label: String
    var amount: Decimal
    var color: Color
    var symbol: String?
    /// For category slices: the category, so it can be drilled into.
    var categoryID: NSManagedObjectID?
    var id: String { key }
}

/// A recurring item due on a date.
struct UpcomingItem: Identifiable, Hashable {
    var date: Date
    var name: String
    var amount: Decimal
    var kind: EntryKind
    var symbol: String
    var color: Color
    /// The transaction or recurring item behind it: two can share a name and a day.
    var source: NSManagedObjectID?
    var id: String { "\(source?.uriRepresentation().absoluteString ?? name)|\(date.timeIntervalSince1970)" }
}

/// Gathers the data behind every report. All of it leaves out money moving
/// inside investment accounts (dividends, interest), like the rest of Tide.
@MainActor
enum ReportsStore {
    static func entries(_ household: Household, context: NSManagedObjectContext, in interval: DateInterval,
                        kinds: [EntryKind]? = nil) -> [LedgerEntry] {
        ModelCache.value("r.entries|\(interval.start.timeIntervalSince1970)|\(interval.end.timeIntervalSince1970)|\(kinds?.map(\.rawValue).joined() ?? "all")", for: household) {
            let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
            var format = "household == %@ AND isPending == NO AND date >= %@ AND date < %@"
            var args: [Any] = [household, interval.start as NSDate, interval.end as NSDate]
            if let kinds {
                format += " AND kindRaw IN %@"
                args.append(kinds.map(\.rawValue))
            }
            request.predicate = LedgerEntry.visible(NSPredicate(format: format, argumentArray: args))
            request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
            // Loaded together instead of one lookup per transaction later.
            request.relationshipKeyPathsForPrefetching = ["category", "splits", "place"]
            return context.readAll(request)
        }
    }

    /// When the records begin.
    static func firstEntryDate(_ household: Household, context: NSManagedObjectContext) -> Date? {
        ModelCache.value("r.first", for: household) {
            let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
            request.predicate = LedgerEntry.visible(NSPredicate(format: "household == %@ AND isPending == NO AND date != nil", household))
            request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
            request.fetchLimit = 1
            return context.readAll(request).first?.date
        }
    }

    /// The months of `months` that the records cover: an average mustn't
    /// count the time before the first entry as spending nothing.
    static func recorded(_ months: [MonthKey], _ household: Household, context: NSManagedObjectContext) -> [MonthKey] {
        guard let first = firstEntryDate(household, context: context) else { return [] }
        let start = MonthKey(date: first)
        return months.filter { $0 >= start }
    }

    // MARK: - Calendar

    static func dailySpending(_ household: Household, context: NSManagedObjectContext, month: MonthKey) -> [Decimal] {
        let items = entries(household, context: context, in: month.interval(), kinds: [.expense])
            .compactMap { entry in entry.date.map { (date: $0, amount: entry.counted) } }
        return ReportMath.daily(items, month: month)
    }

    /// Recurring bills and income due from `start` for `months` months.
    static func upcoming(_ household: Household, context: NSManagedObjectContext, from start: Date = .now,
                         months: Int = 12) -> [UpcomingItem] {
        let end = Calendar.current.date(byAdding: .month, value: months, to: start) ?? start
        var items: [UpcomingItem] = []
        for entry in RecurringStore.pending(in: household, context: context) {
            guard let date = entry.date else { continue }
            items.append(UpcomingItem(date: date, name: entry.title, amount: entry.base, kind: entry.kind,
                                      symbol: entry.category?.symbol ?? "repeat", color: entry.category?.color ?? .gray, source: entry.objectID))
        }
        for rule in RecurringStore.all(in: household, context: context) where !rule.isPaused {
            guard let recurrence = rule.recurrence else { continue }
            let from = max(start, rule.nextDate ?? recurrence.start)
            for date in recurrence.occurrences(from: from, through: end) {
                items.append(UpcomingItem(date: date, name: rule.displayName, amount: rule.value, kind: rule.kind,
                                          symbol: rule.category?.symbol ?? "repeat", color: rule.category?.color ?? .gray, source: rule.objectID))
            }
        }
        return items.sorted { $0.date < $1.date }
    }

    // MARK: - Breakdown

    static func breakdown(_ household: Household, context: NSManagedObjectContext, in interval: DateInterval,
                          by grouping: ReportGrouping, within parent: BudgetCategory? = nil) -> [ReportSlice] {
        ModelCache.value("r.breakdown|\(interval.start.timeIntervalSince1970)|\(interval.end.timeIntervalSince1970)|\(grouping.rawValue)|\(parent?.objectID.uriRepresentation().absoluteString ?? "")", for: household) {
            let list = entries(household, context: context, in: interval, kinds: [.expense])
            var totals: [String: ReportSlice] = [:]
            let parentIDs = parent.map { Set($0.subtree.map(\.objectID)) }

            func add(_ key: String, _ label: String, _ amount: Decimal, color: Color, symbol: String?, category: NSManagedObjectID? = nil) {
                totals[key, default: ReportSlice(key: key, label: label, amount: 0, color: color, symbol: symbol, categoryID: category)].amount += amount
            }

            for entry in list {
                for part in entry.allocations {
                    if let parentIDs, !(part.category.map { parentIDs.contains($0.objectID) } ?? false) { continue }
                    switch grouping {
                    case .category:
                        // Top level, or one level below `parent` when drilling in.
                        let shown: BudgetCategory? = {
                            guard var category = part.category else { return nil }
                            if let parent {
                                if category == parent { return category }
                                while let up = category.parent, up != parent { category = up }
                                return category
                            }
                            while let up = category.parent { category = up }
                            return category
                        }()
                        if let shown {
                            add(shown.objectID.uriRepresentation().absoluteString, shown.displayName, part.amount,
                                color: shown.color, symbol: shown.symbol, category: shown.objectID)
                        } else {
                            add("none", "Uncategorized", part.amount, color: .gray, symbol: "questionmark")
                        }
                    case .place:
                        let name = entry.placeName ?? "No place"
                        add(PlaceName.key(name), name, part.amount, color: entry.place?.color ?? .gray, symbol: nil)
                    case .person:
                        add(entry.payer?.objectID.uriRepresentation().absoluteString ?? "none", entry.payer?.displayName ?? "Someone",
                            part.amount, color: entry.payer?.color ?? .gray, symbol: "person.fill")
                    case .account:
                        let account = entry.account?.balanceAccount
                        add(account?.objectID.uriRepresentation().absoluteString ?? "none", account?.displayName ?? "No account",
                            part.amount, color: account?.color ?? .gray, symbol: account?.symbol)
                    case .country:
                        add(entry.country, "\(Country.flag(entry.country)) \(Country.name(entry.country))", part.amount,
                            color: TidePalette.color(named: TidePalette.names[PlaceName.colorIndex(entry.country, paletteSize: TidePalette.names.count)]),
                            symbol: nil)
                    }
                }
            }
            return totals.values.filter { $0.amount > 0 }.sorted { ($0.amount, $0.label) > ($1.amount, $1.label) }
        }
    }

    // MARK: - Transactions behind a number

    /// The key `breakdown` files one part of a transaction under.
    static func sliceKey(_ entry: LedgerEntry, category: BudgetCategory?, by grouping: ReportGrouping,
                         within parent: BudgetCategory? = nil) -> String {
        switch grouping {
        case .category:
            guard var shown = category else { return "none" }
            if let parent {
                if shown != parent {
                    while let up = shown.parent, up != parent { shown = up }
                }
            } else {
                while let up = shown.parent { shown = up }
            }
            return shown.objectID.uriRepresentation().absoluteString
        case .place:
            return PlaceName.key(entry.placeName ?? "No place")
        case .person:
            return entry.payer?.objectID.uriRepresentation().absoluteString ?? "none"
        case .account:
            return entry.account?.balanceAccount.objectID.uriRepresentation().absoluteString ?? "none"
        case .country:
            return entry.country
        }
    }

    /// Spending behind one slice of a breakdown.
    static func entries(forSlice key: String, _ household: Household, context: NSManagedObjectContext, in interval: DateInterval,
                        by grouping: ReportGrouping, within parent: BudgetCategory? = nil) -> [LedgerEntry] {
        let parentIDs = parent.map { Set($0.subtree.map(\.objectID)) }
        return entries(household, context: context, in: interval, kinds: [.expense]).filter { entry in
            entry.allocations.contains { part in
                if let parentIDs, !(part.category.map { parentIDs.contains($0.objectID) } ?? false) { return false }
                return sliceKey(entry, category: part.category, by: grouping, within: parent) == key
            }
        }
    }

    /// Spending in a category (and its subcategories) in an interval.
    static func entries(in category: BudgetCategory, _ household: Household, context: NSManagedObjectContext,
                        in interval: DateInterval) -> [LedgerEntry] {
        let ids = Set(category.subtree.map(\.objectID))
        return entries(household, context: context, in: interval, kinds: [.expense]).filter { entry in
            entry.allocations.contains { part in part.category.map { ids.contains($0.objectID) } ?? false }
        }
    }

    // MARK: - Cash flow

    /// Income and spending per month, oldest first, for `count` months ending with `last`.
    static func monthlyFlow(_ household: Household, context: NSManagedObjectContext, last: MonthKey,
                            count: Int) -> [ReportMath.FlowMonth] {
        ModelCache.value("r.flowMonths|\(last.id)|\(count)|\(MonthKey.startDay)", for: household) {
            let first = last.adding(months: -(count - 1))
            return (0..<count).map { offset in
                let month = first.adding(months: offset)
                let totals = MonthTotalsCache.shared.totals(for: month, household: household, context: context)
                return ReportMath.FlowMonth(month: month, income: totals.income, spending: totals.spending)
            }
        }
    }

    /// The part of each month's income and spending that came from recurring items.
    static func recurringActuals(_ household: Household, context: NSManagedObjectContext,
                                 months: [MonthKey]) -> [MonthKey: (income: Decimal, spending: Decimal)] {
        guard let first = months.min(), let last = months.max() else { return [:] }
        let interval = DateInterval(start: first.firstDay(), end: last.next.firstDay())
        var result: [MonthKey: (income: Decimal, spending: Decimal)] = [:]
        for entry in entries(household, context: context, in: interval, kinds: [.income, .expense]) where entry.recurringRule != nil {
            guard let date = entry.date else { continue }
            let month = MonthKey(date: date)
            var value = result[month] ?? (0, 0)
            if entry.kind == .income { value.income += entry.counted } else { value.spending += entry.counted }
            result[month] = value
        }
        return result
    }

    /// Recurring income and bills due per future month.
    static func scheduled(_ household: Household, context: NSManagedObjectContext,
                          months: Int) -> [MonthKey: (income: Decimal, spending: Decimal)] {
        let start = MonthKey(date: .now).next.firstDay()
        var result: [MonthKey: (income: Decimal, spending: Decimal)] = [:]
        // Only future months: items still waiting for confirmation belong to this month.
        for item in upcoming(household, context: context, from: start, months: months) where item.kind != .transfer && item.date >= start {
            let month = MonthKey(date: item.date)
            var value = result[month] ?? (0, 0)
            if item.kind == .income { value.income += item.amount } else { value.spending += item.amount }
            result[month] = value
        }
        return result
    }

    // MARK: - Where money goes

    /// Sources (income by category) and targets (spending by category,
    /// savings, investments, debt payments) for a flow chart.
    static func flow(_ household: Household, context: NSManagedObjectContext, in interval: DateInterval,
                     maxTargets: Int = 6) -> (sources: [ReportSlice], targets: [ReportSlice]) {
        var sources: [String: ReportSlice] = [:]
        var spending: [String: ReportSlice] = [:]
        var moved: [CategoryKind: Decimal] = [:]
        for entry in entries(household, context: context, in: interval) {
            for part in entry.allocations {
                var top = part.category
                while let up = top?.parent { top = up }
                switch entry.kind {
                case .income:
                    let key = top?.displayName ?? "Income"
                    sources[key, default: ReportSlice(key: key, label: key, amount: 0, color: top?.color ?? TidePalette.income, symbol: top?.symbol)].amount += part.amount
                case .expense:
                    let key = top?.displayName ?? "Other"
                    spending[key, default: ReportSlice(key: key, label: key, amount: 0, color: top?.color ?? .gray, symbol: top?.symbol)].amount += part.amount
                case .transfer:
                    if let kind = top?.kind, [.savings, .investment, .debt].contains(kind) {
                        moved[kind, default: 0] += part.amount
                    }
                }
            }
        }
        let sortedSpending = spending.values.filter { $0.amount > 0 }.sorted { $0.amount > $1.amount }
        var targets = Array(sortedSpending.prefix(maxTargets))
        let rest = sortedSpending.dropFirst(maxTargets).reduce(Decimal(0)) { $0 + $1.amount }
        if rest > 0 { targets.append(ReportSlice(key: "Other spending", label: "Other spending", amount: rest, color: .gray, symbol: "ellipsis")) }
        let labels: [CategoryKind: (String, String, Color)] = [
            .savings: ("Savings", "banknote.fill", .mint),
            .investment: ("Investments", "chart.line.uptrend.xyaxis", .indigo),
            .debt: ("Debt payments", "creditcard.fill", .orange),
        ]
        for kind in [CategoryKind.savings, .investment, .debt] {
            if let amount = moved[kind], amount > 0, let label = labels[kind] {
                targets.append(ReportSlice(key: label.0, label: label.0, amount: amount, color: label.2, symbol: label.1))
            }
        }
        return (sources.values.filter { $0.amount > 0 }.sorted { $0.amount > $1.amount }, targets)
    }

    // MARK: - Trends

    /// Spending per top-level expense category in an interval.
    static func categoryTotals(_ household: Household, context: NSManagedObjectContext, in interval: DateInterval) -> [String: Decimal] {
        var totals: [String: Decimal] = [:]
        for slice in breakdown(household, context: context, in: interval, by: .category) {
            totals[slice.label, default: 0] += slice.amount
        }
        return totals
    }

    // MARK: - Budget history

    struct BudgetHistoryRow: Identifiable {
        var category: BudgetCategory
        var months: [(month: MonthKey, record: ReportMath.BudgetRecord)]
        var id: NSManagedObjectID { category.objectID }
    }

    /// Budget and actual per top-level category for `count` months ending with `last`.
    static func budgetHistory(_ household: Household, context: NSManagedObjectContext, last: MonthKey,
                              count: Int) -> [BudgetHistoryRow] {
        ModelCache.value("r.budget|\(last.id)|\(count)|\(MonthKey.startDay)", for: household) {
            let months = (0..<count).map { last.adding(months: -(count - 1) + $0) }
            let actuals = BudgetStore.monthlyActuals(before: last.next, months: count, household: household, context: context)
            var budgets: [MonthKey: [NSManagedObjectID: Decimal]] = [:]
            for month in months {
                for budget in BudgetStore.budgets(for: month, in: household, context: context) {
                    guard let id = budget.category?.objectID else { continue }
                    budgets[month, default: [:]][id, default: 0] += budget.value
                }
            }
            return household.topCategories(.expense, includeHidden: true).compactMap { top in
                let ids = top.subtree.map(\.objectID)
                let rows = months.map { month -> (month: MonthKey, record: ReportMath.BudgetRecord) in
                    let budgeted = ids.reduce(Decimal(0)) { $0 + (budgets[month]?[$1] ?? 0) }
                    let actual = ids.reduce(Decimal(0)) { $0 + (actuals[month]?[$1] ?? 0) }
                    return (month, ReportMath.BudgetRecord(budgeted: budgeted, actual: actual))
                }
                return rows.contains { $0.record.budgeted > 0 || $0.record.actual > 0 } ? BudgetHistoryRow(category: top, months: rows) : nil
            }
        }
    }

    // MARK: - Trips

    /// Every country with spending, home included.
    private static let countryCache = StampedCache<NSManagedObjectID, Set<String>>()

    static func visitedCountries(_ household: Household, context: NSManagedObjectContext) -> Set<String> {
        countryCache.value(for: household.objectID, context: context) {
            // Only the country codes, not whole transactions.
            let request = NSFetchRequest<NSDictionary>(entityName: "LedgerEntry")
            request.resultType = .dictionaryResultType
            request.propertiesToFetch = ["countryCode"]
            request.returnsDistinctResults = true
            request.predicate = LedgerEntry.visible(NSPredicate(format: "household == %@ AND kindRaw == %@ AND isPending == NO AND countryCode != nil",
                                                                household, EntryKind.expense.rawValue))
            let codes = context.readAll(request).compactMap { $0["countryCode"] as? String }
            return Set(codes).union([household.home])
        }
    }

    // MARK: - Ways to improve

    static func insights(_ household: Household, context: NSManagedObjectContext, now: Date = .now) -> [Insights.Insight] {
        ModelCache.value("r.insights|\(now.formatted(.iso8601.year().month().day()))|\(MonthKey.startDay)|\(PrivacyMode.shared.isOn)", for: household) {
            let current = MonthKey(date: now)
            let last = current.previous
            let lastTotals = categoryTotals(household, context: context, in: last.interval())
            let before = DateInterval(start: last.adding(months: -3).firstDay(), end: last.firstDay())
            let beforeTotals = categoryTotals(household, context: context, in: before)
            let beforeCount = Decimal(max(recorded((2...4).map { current.adding(months: -$0) }, household, context: context).count, 1))
            let history = budgetHistory(household, context: context, last: last, count: 4)
            let historyByName = Dictionary(history.map { ($0.category.displayName, $0) }, uniquingKeysWith: { first, _ in first })

            let names = Set(lastTotals.keys).union(beforeTotals.keys)
            let categories = names.map { name -> Insights.CategoryTrend in
                let row = historyByName[name]
                let records = row?.months.map(\.record) ?? []
                let within = ReportMath.withinBudget(records)
                return Insights.CategoryTrend(name: name, last: lastTotals[name] ?? 0,
                                              average: ((beforeTotals[name] ?? 0) / beforeCount).rounded(scale: 2),
                                              budget: records.last?.budgeted ?? 0,
                                              monthsBudgeted: within.budgeted, monthsOver: within.budgeted - within.within)
            }

            let subscriptions = RecurringStore.all(in: household, context: context)
                .filter { !$0.isPaused && $0.kind == .expense }
                .map { rule -> (name: String, monthly: Decimal) in
                    let perYear: Decimal = switch rule.cadence {
                    case .weekly: 52
                    case .monthly: 12
                    case .yearly: 1
                    }
                    return (rule.displayName, (rule.value * perYear / Decimal(max(Int(rule.interval), 1)) / 12).rounded(scale: 2))
                }

            let rates = AccountStore.savingsRates(household, context: context, months: 3, now: last.firstDay())
            let income = rates.reduce(Decimal(0)) { $0 + $1.income }
            let spent = rates.reduce(Decimal(0)) { $0 + $1.expenses }
            let savingsRate = income > 0 ? ((income - spent) / income).doubleValue : nil

            let recent = DateInterval(start: current.adding(months: -3).firstDay(), end: current.firstDay())
            let places = PlaceStore.all(in: household, context: context).map { place -> (name: String, visits: Int, total: Decimal) in
                let stats = PlaceStats.compute(PlaceStore.visits(for: place), in: recent)
                return (place.displayName, stats.visits, stats.total)
            }

            let monthName = last.labelDate().formatted(.dateTime.month(.wide))
            return Insights.generate(Insights.Input(categories: categories, subscriptions: subscriptions,
                                                    savingsRate: savingsRate, places: places, lastMonthName: monthName),
                                     format: { Money($0, household.currency).formatted(cents: false) })
        }
    }

    // MARK: - Savings and investments

    /// Money moved to savings and investments per month, and the savings rate.
    static func savingsTrend(_ household: Household, context: NSManagedObjectContext, last: MonthKey,
                             count: Int) -> [(month: MonthKey, saved: Decimal, invested: Decimal, rate: Double?)] {
        ModelCache.value("r.savings|\(last.id)|\(count)|\(MonthKey.startDay)", for: household) {
            let first = last.adding(months: -(count - 1))
            let interval = DateInterval(start: first.firstDay(), end: last.next.firstDay())
            var saved: [MonthKey: Decimal] = [:]
            var invested: [MonthKey: Decimal] = [:]
            for entry in entries(household, context: context, in: interval, kinds: [.transfer]) {
                guard let date = entry.date, !entry.paidByOther else { continue }
                let month = MonthKey(date: date)
                let target = entry.toAccount?.balanceAccount.kind
                if target == .savings { saved[month, default: 0] += entry.base }
                if target == .investment { invested[month, default: 0] += entry.base }
                // Money taken back out comes off again.
                let source = entry.account?.balanceAccount.kind
                if source == .savings { saved[month, default: 0] -= entry.base }
                if source == .investment { invested[month, default: 0] -= entry.base }
            }
            let rates = AccountStore.savingsRates(household, context: context, months: count, now: last.firstDay())
            let rateByMonth = Dictionary(rates.map { ($0.month, $0.rate) }, uniquingKeysWith: { first, _ in first })
            return (0..<count).map { offset in
                let month = first.adding(months: offset)
                return (month, saved[month] ?? 0, invested[month] ?? 0, rateByMonth[month] ?? nil)
            }
        }
    }
}
