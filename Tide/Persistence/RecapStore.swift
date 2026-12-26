import CoreData
import Foundation
import TideKit

/// Gathers what a month's or year's recap is written from.
@MainActor
enum RecapStore {
    static func title(_ period: RecapPeriod) -> String {
        switch period {
        case .month(let month): month.labelDate().formatted(.dateTime.month(.wide).year())
        case .year(let year): String(year)
        }
    }

    /// "November", or "November 2025" when it's another year than `period`.
    private static func shortTitle(_ month: MonthKey, besides other: MonthKey) -> String {
        month.year == other.year ? month.labelDate().formatted(.dateTime.month(.wide)) : title(.month(month))
    }

    /// Whether there's anything to look back on.
    static func hasData(_ period: RecapPeriod, _ household: Household, context: NSManagedObjectContext) -> Bool {
        period.months.contains {
            let totals = MonthTotalsCache.shared.totals(for: $0, household: household, context: context)
            return totals.spending != 0 || totals.income != 0
        }
    }

    static func facts(_ period: RecapPeriod, _ household: Household, context: NSManagedObjectContext, now: Date = .now) -> RecapFacts {
        func flow(_ month: MonthKey) -> ReportMath.FlowMonth {
            let totals = MonthTotalsCache.shared.totals(for: month, household: household, context: context)
            return ReportMath.FlowMonth(month: month, income: totals.income, spending: totals.spending)
        }
        let current = MonthKey(date: now)
        // A year that isn't over is compared with the same months before.
        let months = period.months.filter { $0 <= current }
        let monthsBefore = months.map { month in
            switch period {
            case .month: month.previous
            case .year: month.adding(months: -12)
            }
        }
        var facts = RecapFacts()
        guard let first = months.first, let last = months.last else { return facts }
        let flows = months.map(flow), before = monthsBefore.map(flow)
        facts.income = flows.reduce(0) { $0 + $1.income }
        facts.spent = flows.reduce(0) { $0 + $1.spending }
        let spentBefore = before.reduce(Decimal(0)) { $0 + $1.spending }
        facts.spentBefore = spentBefore > 0 ? spentBefore : nil

        switch period {
        case .month(let month):
            facts.previousName = shortTitle(month.previous, besides: month)
            let earlier = (1...3).map { flow(month.adding(months: -$0)).spending }.filter { $0 > 0 }
            if earlier.count == 3 { facts.usual = (earlier.reduce(0, +) / 3).rounded(scale: 2) }
        case .year(let year):
            facts.isYear = true
            facts.previousName = String(year - 1)
            facts.months = flows.map { .init(name: $0.month.labelDate().formatted(.dateTime.month(.wide)), amount: $0.spending) }
        }

        let rows = ReportsStore.budgetHistory(household, context: context, last: last, count: months.count)
        let rowsBefore = Dictionary(ReportsStore.budgetHistory(household, context: context, last: monthsBefore[monthsBefore.count - 1], count: months.count)
            .map { ($0.id, $0.months.reduce(Decimal(0)) { $0 + $1.record.actual }) }, uniquingKeysWith: { first, _ in first })
        facts.categories = rows.map { row in
            RecapFacts.Category(name: row.category.displayName,
                                amount: row.months.reduce(0) { $0 + $1.record.actual },
                                before: rowsBefore[row.id] ?? 0,
                                budget: row.months.reduce(0) { $0 + $1.record.budgeted })
        }

        let interval = DateInterval(start: first.firstDay(), end: last.next.firstDay())
        let entries = ReportsStore.entries(household, context: context, in: interval, kinds: [.expense]).filter { $0.counted > 0 }
        // Rent is no "purchase": recurring items are left out here.
        if let biggest = entries.filter({ $0.recurringRule == nil }).max(by: { $0.counted < $1.counted }) {
            facts.biggest = .init(name: biggest.title, amount: biggest.counted)
        }
        var places: [NSManagedObjectID: RecapFacts.Named] = [:]
        for entry in entries where entry.recurringRule == nil {
            guard let place = entry.place else { continue }
            places[place.objectID, default: .init(name: place.displayName, amount: 0, count: 0)].amount += entry.counted
            places[place.objectID]?.count += 1
        }
        facts.places = Array(places.values)

        let calendar = Calendar.current
        let end = min(interval.end, calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now)
        let days = calendar.dateComponents([.day], from: interval.start, to: end).day ?? 0
        let spentDays = Set(entries.compactMap { $0.date.map(calendar.startOfDay) }).count
        facts.daysWithoutSpending = max(0, days - spentDays)

        facts.saved = ReportsStore.savingsTrend(household, context: context, last: last, count: months.count)
            .reduce(Decimal(0)) { $0 + $1.saved + $1.invested }
        if facts.isYear {
            facts.worthBefore = AccountStore.netWorth(household, at: interval.start).total
            facts.worthAfter = AccountStore.netWorth(household, at: min(interval.end, now)).total
        }
        return facts
    }

    // MARK: Pointing it out

    /// Recaps you have opened or put away.
    private static var seen: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: SettingsKey.recapsSeen) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: SettingsKey.recapsSeen) }
    }

    static func markSeen(_ period: RecapPeriod) { seen.insert(period.id) }

    /// The recaps Home points out now.
    static func fresh(_ household: Household, context: NSManagedObjectContext, now: Date = .now) -> [RecapPeriod] {
        let seen = seen
        return RecapPeriod.fresh(at: now).filter { !seen.contains($0.id) && hasData($0, household, context: context) }
    }
}
