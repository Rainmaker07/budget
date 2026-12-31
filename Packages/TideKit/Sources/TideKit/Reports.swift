import Foundation

/// Math behind the Reports tab. Everything works on plain values so it can
/// be tested without Core Data.
public enum ReportMath {
    // MARK: - Calendar heat map

    /// Intensity 0...4 for each value: 0 for nothing spent, then 1–4 by
    /// where the value falls between the smallest and largest spending day
    /// (on a square-root scale, so one huge day doesn't wash out the rest).
    public static func heatLevels(_ values: [Decimal]) -> [Int] {
        let positive = values.filter { $0 > 0 }.map(\.doubleValue)
        guard let top = positive.max(), top > 0 else { return values.map { _ in 0 } }
        return values.map { value in
            let v = value.doubleValue
            guard v > 0 else { return 0 }
            let share = (v / top).squareRoot()
            return min(4, max(1, Int((share * 4).rounded(.up))))
        }
    }

    /// Spending per day of `month` (index 0 = the 1st).
    public static func daily(_ items: [(date: Date, amount: Decimal)], month: MonthKey,
                             calendar: Calendar = .current) -> [Decimal] {
        var days = Array(repeating: Decimal(0), count: month.numberOfDays(calendar: calendar))
        for item in items where MonthKey(date: item.date, calendar: calendar) == month {
            let day = month.dayIndex(of: item.date, calendar: calendar)
            if days.indices.contains(day - 1) { days[day - 1] += item.amount }
        }
        return days
    }

    // MARK: - Trends

    public struct Mover: Hashable, Sendable, Identifiable {
        public var key: String
        public var current: Decimal
        public var previous: Decimal
        public var change: Decimal { current - previous }
        /// Change as a fraction of `previous` (nil when there was nothing before).
        public var rate: Double? { previous > 0 ? (change / previous).doubleValue : nil }
        public var id: String { key }
    }

    /// Biggest increases and decreases between two periods, largest first.
    /// Changes smaller than `minimumChange` are left out.
    public static func movers(current: [String: Decimal], previous: [String: Decimal],
                              minimumChange: Decimal = 1, limit: Int = 5) -> (up: [Mover], down: [Mover]) {
        let keys = Set(current.keys).union(previous.keys)
        let all = keys.map { Mover(key: $0, current: current[$0] ?? 0, previous: previous[$0] ?? 0) }
            .filter { abs($0.change) >= minimumChange }
        let up = all.filter { $0.change > 0 }.sorted { ($0.change, $0.key) > ($1.change, $1.key) }
        let down = all.filter { $0.change < 0 }.sorted { ($0.change, $1.key) < ($1.change, $0.key) }
        return (Array(up.prefix(limit)), Array(down.prefix(limit)))
    }

    // MARK: - Cash flow

    public struct FlowMonth: Hashable, Sendable, Identifiable {
        public var month: MonthKey
        public var income: Decimal
        public var spending: Decimal
        public var isForecast: Bool
        public var net: Decimal { income - spending }
        public var id: String { month.id + (isForecast ? "f" : "") }

        public init(month: MonthKey, income: Decimal, spending: Decimal, isForecast: Bool = false) {
            self.month = month
            self.income = income
            self.spending = spending
            self.isForecast = isForecast
        }
    }

    /// Projects the next `months` months after `last`: scheduled recurring
    /// income and bills, plus the average of everything that wasn't
    /// recurring over the last three full months of `history`.
    /// - Parameters:
    ///   - history: actual months, oldest first.
    ///   - historyRecurring: the recurring part of those actuals, per month.
    ///   - scheduled: recurring items due in future months.
    public static func forecast(history: [FlowMonth], historyRecurring: [MonthKey: (income: Decimal, spending: Decimal)],
                                scheduled: [MonthKey: (income: Decimal, spending: Decimal)],
                                after last: MonthKey, months: Int) -> [FlowMonth] {
        let recent = history.filter { !$0.isForecast && $0.month <= last }.suffix(3)
        let count = Decimal(max(recent.count, 1))
        // The recurring part of a past month: what recurring items actually
        // posted, or (if they were entered by hand) what's scheduled in a
        // typical month — whichever is larger, so salaries aren't counted twice.
        let scheduledMonths = Decimal(max(scheduled.count, 1))
        let typicalIncome = scheduled.values.reduce(Decimal(0)) { $0 + $1.income } / scheduledMonths
        let typicalSpending = scheduled.values.reduce(Decimal(0)) { $0 + $1.spending } / scheduledMonths
        var otherIncome: Decimal = 0
        var otherSpending: Decimal = 0
        for month in recent {
            let recurringIncome = max(historyRecurring[month.month]?.income ?? 0, typicalIncome)
            let recurringSpending = max(historyRecurring[month.month]?.spending ?? 0, typicalSpending)
            otherIncome += max(0, month.income - recurringIncome)
            otherSpending += max(0, month.spending - recurringSpending)
        }
        otherIncome /= count
        otherSpending /= count
        return (1...max(months, 1)).map { offset in
            let month = last.adding(months: offset)
            let due = scheduled[month] ?? (0, 0)
            return FlowMonth(month: month, income: (due.income + otherIncome).rounded(scale: 2),
                             spending: (due.spending + otherSpending).rounded(scale: 2), isForecast: true)
        }
    }

    // MARK: - Year overview

    public struct YearSummary: Hashable, Sendable {
        public var income: Decimal
        public var spending: Decimal
        public var saved: Decimal { income - spending }
        public var savingsRate: Double? { income > 0 ? (saved / income).doubleValue : nil }
        /// Month with the most left over, and the one with the least.
        public var bestMonth: MonthKey?
        public var worstMonth: MonthKey?
        public var averageSpending: Decimal
    }

    /// The totals cover every month; best, worst and the average leave out
    /// the `unfinished` one.
    public static func year(_ months: [FlowMonth], unfinished: MonthKey? = nil) -> YearSummary {
        let recorded = months.filter { !$0.isForecast && ($0.income != 0 || $0.spending != 0) }
        let income = recorded.reduce(Decimal(0)) { $0 + $1.income }
        let spending = recorded.reduce(Decimal(0)) { $0 + $1.spending }
        let complete = recorded.filter { $0.month != unfinished }
        let actual = complete.isEmpty ? recorded : complete
        let best = actual.max { ($0.net, $1.month) < ($1.net, $0.month) }?.month
        let worst = actual.min { ($0.net, $0.month) < ($1.net, $1.month) }?.month
        return YearSummary(income: income, spending: spending,
                           bestMonth: actual.count > 1 ? best : nil, worstMonth: actual.count > 1 ? worst : nil,
                           averageSpending: actual.isEmpty ? 0 : (actual.reduce(Decimal(0)) { $0 + $1.spending } / Decimal(actual.count)).rounded(scale: 2))
    }

    // MARK: - Budget history

    public struct BudgetRecord: Hashable, Sendable {
        public var budgeted: Decimal
        public var actual: Decimal
        public init(budgeted: Decimal, actual: Decimal) {
            self.budgeted = budgeted
            self.actual = actual
        }
        public var isOver: Bool { budgeted > 0 && actual > budgeted }
    }

    /// Months with a budget, and how many of them stayed within it.
    public static func withinBudget(_ records: [BudgetRecord]) -> (budgeted: Int, within: Int) {
        let budgeted = records.filter { $0.budgeted > 0 }
        return (budgeted.count, budgeted.filter { !$0.isOver }.count)
    }

    // MARK: - Where money goes (flow chart)

    public struct FlowNode: Hashable, Sendable, Identifiable {
        public var key: String
        public var amount: Decimal
        /// Position in points along the column, and height.
        public var y: Double
        public var height: Double
        public var id: String { key }
    }

    public struct FlowLink: Hashable, Sendable {
        public var from: String
        public var to: String
        public var amount: Decimal
        /// Where the band leaves the source and arrives at the target, and its thickness.
        public var fromY: Double
        public var toY: Double
        /// Thickness where the band leaves the source, and where it arrives.
        public var thickness: Double
        public var toThickness: Double
    }

    public struct FlowLayout: Hashable, Sendable {
        public var sources: [FlowNode]
        public var targets: [FlowNode]
        public var links: [FlowLink]
    }

    /// Lays out a two-column flow: each source feeds every target in
    /// proportion to the target's share. Both columns are scaled to the larger
    /// total, so a gap shows money that wasn't spent (or was overspent).
    public static func flow(sources: [(String, Decimal)], targets: [(String, Decimal)],
                            height: Double, gap: Double = 6, minNode: Double = 0) -> FlowLayout {
        let src = sources.filter { $0.1 > 0 }
        let dst = targets.filter { $0.1 > 0 }
        let srcTotal = src.reduce(Decimal(0)) { $0 + $1.1 }
        let dstTotal = dst.reduce(Decimal(0)) { $0 + $1.1 }
        let total = max(srcTotal, dstTotal)
        guard total > 0 else { return FlowLayout(sources: [], targets: [], links: []) }
        let maxCount = max(src.count, dst.count)
        // Every node gets at least `minNode` (room for its label); the rest of
        // the height is shared in proportion to the amounts.
        let usable = max(height - gap * Double(max(maxCount - 1, 0)) - minNode * Double(maxCount), 1)
        let scale = usable / total.doubleValue

        func column(_ items: [(String, Decimal)]) -> [FlowNode] {
            var y = 0.0
            return items.map { item in
                let h = max(minNode + item.1.doubleValue * scale, 1)
                defer { y += h + gap }
                return FlowNode(key: item.0, amount: item.1, y: y, height: h)
            }
        }
        let left = column(src)
        let right = column(dst)

        var links: [FlowLink] = []
        var targetOffset = Dictionary(right.map { ($0.key, 0.0) }, uniquingKeysWith: { first, _ in first })
        let flowing = min(srcTotal, dstTotal)
        for source in left {
            var sourceOffset = 0.0
            let sourceShare = source.amount / srcTotal
            for target in right {
                let amount = (flowing * sourceShare * (target.amount / dstTotal)).rounded(scale: 2)
                guard amount > 0 else { continue }
                // Bands fill their share of each node, so they can be thicker
                // at one end when a node has its minimum height.
                let fromThickness = source.height * (amount / source.amount).doubleValue
                let received = flowing * (target.amount / dstTotal)
                let toThickness = target.height * (amount / received).doubleValue
                links.append(FlowLink(from: source.key, to: target.key, amount: amount,
                                      fromY: source.y + sourceOffset, toY: target.y + (targetOffset[target.key] ?? 0),
                                      thickness: fromThickness, toThickness: toThickness))
                sourceOffset += fromThickness
                targetOffset[target.key, default: 0] += toThickness
            }
        }
        return FlowLayout(sources: left, targets: right, links: links)
    }
}

/// Rule-based tips, worked out on the phone.
public enum Insights {
    public struct Insight: Hashable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case spendingUp, spendingDown, overBudget, subscriptions, savingsRate, frequentPlace, unbudgeted }
        public var kind: Kind
        public var title: String
        public var detail: String
        public var amount: Decimal?
        public var symbol: String
        public var id: String { kind.rawValue + title }
    }

    public struct CategoryTrend: Hashable, Sendable {
        public var name: String
        /// Last full month.
        public var last: Decimal
        /// Average of the three months before it.
        public var average: Decimal
        public var budget: Decimal
        /// Budgeted months in the last 4, and how many went over.
        public var monthsBudgeted: Int
        public var monthsOver: Int

        public init(name: String, last: Decimal, average: Decimal, budget: Decimal = 0,
                    monthsBudgeted: Int = 0, monthsOver: Int = 0) {
            self.name = name
            self.last = last
            self.average = average
            self.budget = budget
            self.monthsBudgeted = monthsBudgeted
            self.monthsOver = monthsOver
        }
    }

    public struct Input: Sendable {
        public var categories: [CategoryTrend]
        /// Recurring expenses, per month.
        public var subscriptions: [(name: String, monthly: Decimal)]
        public var savingsRate: Double?
        public var places: [(name: String, visits: Int, total: Decimal)]
        public var lastMonthName: String

        public init(categories: [CategoryTrend], subscriptions: [(name: String, monthly: Decimal)] = [],
                    savingsRate: Double? = nil, places: [(name: String, visits: Int, total: Decimal)] = [],
                    lastMonthName: String = "last month") {
            self.categories = categories
            self.subscriptions = subscriptions
            self.savingsRate = savingsRate
            self.places = places
            self.lastMonthName = lastMonthName
        }
    }

    /// Tips ordered by how much money they're about.
    public static func generate(_ input: Input, format: (Decimal) -> String) -> [Insight] {
        var tips: [Insight] = []

        for category in input.categories {
            let oftenOver = category.monthsBudgeted >= 3 && category.monthsOver * 4 >= category.monthsBudgeted * 3 && category.budget > 0
            let change = category.last - category.average
            if category.average > 0, change >= 30, change / category.average >= 0.25 {
                let percent = Int(((change / category.average).doubleValue * 100).rounded())
                tips.append(Insight(kind: .spendingUp, title: "\(category.name) up \(percent)\u{00A0}%",
                                    detail: "\(format(category.last)) in \(input.lastMonthName) vs. \(format(category.average)) on average before. Bringing it back would save \(format(change)) a month.",
                                    amount: change, symbol: "arrow.up.right"))
            } else if !oftenOver, category.last > 0, category.average > 0, -change >= 30, -change / category.average >= 0.25 {
                let percent = Int(((-change / category.average).doubleValue * 100).rounded())
                tips.append(Insight(kind: .spendingDown, title: "\(category.name) down \(percent)\u{00A0}%",
                                    detail: "Nice: \(format(-change)) less than your average.",
                                    amount: -change, symbol: "arrow.down.right"))
            }
            if oftenOver {
                tips.append(Insight(kind: .overBudget, title: "\(category.name) is over budget most months",
                                    detail: "Over in \(category.monthsOver) of the last \(category.monthsBudgeted) months. A budget of \(format(category.average)) would match what you really spend, or look for a cheaper habit.",
                                    amount: max(0, category.average - category.budget), symbol: "exclamationmark.triangle"))
            }
            if category.budget == 0, category.monthsBudgeted == 0, category.average >= 100 {
                tips.append(Insight(kind: .unbudgeted, title: "No budget for \(category.name)",
                                    detail: "You spend about \(format(category.average)) a month here. A budget helps you see it coming.",
                                    amount: category.average, symbol: "slider.horizontal.3"))
            }
        }

        let monthly = input.subscriptions.reduce(Decimal(0)) { $0 + $1.monthly }
        if input.subscriptions.count >= 3, monthly > 0 {
            let names = input.subscriptions.sorted { $0.monthly > $1.monthly }.prefix(3).map(\.name).joined(separator: ", ")
            tips.append(Insight(kind: .subscriptions, title: "\(format(monthly)) a month in recurring bills",
                                detail: "\(format(monthly * 12)) a year across \(input.subscriptions.count) items (biggest: \(names)). Worth a look now and then: prices creep up.",
                                amount: monthly, symbol: "repeat"))
        }

        if let rate = input.savingsRate, rate < 0.1 {
            tips.append(Insight(kind: .savingsRate,
                                title: rate < 0 ? "You spent more than you earned" : "Savings rate \(Int((rate * 100).rounded()))\u{00A0}%",
                                detail: "Aim for at least 10–20 % of income. Set up a savings goal and a recurring transfer on payday.",
                                amount: nil, symbol: "banknote"))
        }

        if let place = input.places.filter({ $0.visits >= 8 }).max(by: { $0.total < $1.total }) {
            tips.append(Insight(kind: .frequentPlace, title: "\(place.visits) visits to \(place.name)",
                                detail: "\(format(place.total)) in the last 3 months, about \(format((place.total / Decimal(place.visits)).rounded(scale: 2))) each time.",
                                amount: place.total / 3, symbol: "storefront"))
        }

        return tips.sorted { ($0.amount ?? 0) > ($1.amount ?? 0) }
    }
}
