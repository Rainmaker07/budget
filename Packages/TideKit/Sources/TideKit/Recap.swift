import Foundation

/// The month or year a recap is about.
public enum RecapPeriod: Hashable, Sendable, Identifiable {
    case month(MonthKey)
    case year(Int)

    /// "2026-11" or "2026".
    public var id: String {
        switch self {
        case .month(let month): month.id
        case .year(let year): String(year)
        }
    }

    public init?(id: String) {
        if let month = MonthKey(id: id) {
            self = .month(month)
        } else if id.count == 4, let year = Int(id) {
            self = .year(year)
        } else {
            return nil
        }
    }

    public var previous: RecapPeriod { shifted(by: -1) }
    public var next: RecapPeriod { shifted(by: 1) }

    private func shifted(by offset: Int) -> RecapPeriod {
        switch self {
        case .month(let month): .month(month.adding(months: offset))
        case .year(let year): .year(year + offset)
        }
    }

    public var months: [MonthKey] {
        switch self {
        case .month(let month): [month]
        case .year(let year): (1...12).map { MonthKey(year: year, month: $0) }
        }
    }

    public var interval: DateInterval {
        DateInterval(start: months[0].firstDay(), end: months[months.count - 1].next.firstDay())
    }

    public func isOver(at now: Date) -> Bool { interval.end <= now }

    /// The last month, and the last year, that are over.
    public static func latestMonth(at now: Date) -> RecapPeriod { .month(MonthKey(date: now).previous) }
    public static func latestYear(at now: Date) -> RecapPeriod { .year(MonthKey(date: now).year - 1) }

    /// What to point out on Home: in a month's first week the month before,
    /// and in January's first two weeks the year.
    public static func fresh(at now: Date) -> [RecapPeriod] {
        let month = MonthKey(date: now)
        let day = month.dayIndex(of: now)
        var periods: [RecapPeriod] = []
        if month.month == 1, day <= 14 { periods.append(latestYear(at: now)) }
        if day <= 7 { periods.append(latestMonth(at: now)) }
        return periods
    }
}

/// The figures a recap is written from.
public struct RecapFacts: Sendable {
    public struct Category: Hashable, Sendable {
        public var name: String
        public var amount: Decimal
        public var before: Decimal
        /// 0: no budget.
        public var budget: Decimal
        /// Spent in the months that had a budget.
        public var budgetSpent: Decimal

        public init(name: String, amount: Decimal, before: Decimal, budget: Decimal, budgetSpent: Decimal? = nil) {
            self.name = name
            self.amount = amount
            self.before = before
            self.budget = budget
            self.budgetSpent = budgetSpent ?? amount
        }
    }

    public struct Named: Hashable, Sendable {
        public var name: String
        public var amount: Decimal
        public var count: Int

        public init(name: String, amount: Decimal, count: Int = 1) {
            self.name = name
            self.amount = amount
            self.count = count
        }
    }

    public var isYear = false
    /// "November" or "2025": what this period is compared with.
    public var previousName = ""
    public var income: Decimal = 0
    public var spent: Decimal = 0
    /// Moved to savings and investments.
    public var saved: Decimal = 0
    /// Nil: nothing was recorded then.
    public var spentBefore: Decimal?
    /// A usual month: the average of the three before (months only).
    public var usual: Decimal?
    public var categories: [Category] = []
    public var biggest: Named?
    public var places: [Named] = []
    public var daysWithoutSpending = 0
    /// Spending per month, in order (years only).
    public var months: [Named] = []
    public var worthBefore: Decimal?
    public var worthAfter: Decimal?

    public init() {}
}

/// A month or a year in plain words. Fixed rules on your own figures, worked
/// out on the device.
public enum Recap {
    public enum Tone: Hashable, Sendable { case good, neutral, careful }

    public struct Line: Hashable, Sendable, Identifiable {
        public var id: String
        public var symbol: String
        public var title: String
        public var text: String
        public var tone: Tone
    }

    /// Differences smaller than this share are "about the same".
    static let sameShare = 0.03

    public static func lines(_ facts: RecapFacts, money: (Decimal) -> String) -> [Line] {
        var lines: [Line] = []
        let period = facts.isYear ? "year" : "month"

        // What was left.
        if facts.income > 0 {
            let left = facts.income - facts.spent
            let share = Int((abs(left) / facts.income).doubleValue * 100 + 0.5)
            let flow = "\(money(facts.income)) came in and \(money(facts.spent)) went out."
            lines.append(left >= 0
                ? Line(id: "left", symbol: "drop.fill", title: "You kept \(money(left))",
                       text: "\(flow) That's \(share) % of your income.", tone: .good)
                : Line(id: "left", symbol: "drop", title: "\(money(-left)) more went out than came in",
                       text: flow, tone: .careful))
        } else if facts.spent > 0 {
            lines.append(Line(id: "left", symbol: "drop", title: "You spent \(money(facts.spent))",
                              text: "No income was recorded this \(period).", tone: .neutral))
        }

        // Compared with before.
        if let before = facts.spentBefore, before > 0 {
            var text = ""
            if let usual = facts.usual, usual > 0 {
                text = switch compare(facts.spent, usual) {
                case 0: "And about what a usual month costs (\(money(usual)))."
                case ..<0: "A usual month costs \(money(usual)), so \(money(usual - facts.spent)) less than usual."
                default: "A usual month costs \(money(usual)), so \(money(facts.spent - usual)) more than usual."
                }
            }
            let then = "\(facts.previousName): \(money(before))."
            switch compare(facts.spent, before) {
            case 0:
                lines.append(Line(id: "before", symbol: "equal", title: "Spending like \(facts.previousName)",
                                  text: join(then, text), tone: .neutral))
            case ..<0:
                lines.append(Line(id: "before", symbol: "arrow.down.right", title: "\(money(before - facts.spent)) less spent than in \(facts.previousName)",
                                  text: join(then, text), tone: .good))
            default:
                lines.append(Line(id: "before", symbol: "arrow.up.right", title: "\(money(facts.spent - before)) more spent than in \(facts.previousName)",
                                  text: join(then, text), tone: .careful))
            }
        }

        // Where it went.
        let top = facts.categories.filter { $0.amount > 0 }.sorted { $0.amount > $1.amount }
        if let first = top.first, facts.spent > 0 {
            let share = Int((first.amount / facts.spent).doubleValue * 100 + 0.5)
            let others = top.dropFirst().prefix(2).map { "\($0.name) (\(money($0.amount)))" }
            lines.append(Line(id: "top", symbol: "chart.pie.fill", title: "Most went to \(first.name)",
                              text: "\(money(first.amount)), \(share) % of your spending."
                                + (others.isEmpty ? "" : " Then \(others.joined(separator: " and "))."), tone: .neutral))
        }

        // The biggest change in one category.
        if facts.spentBefore ?? 0 > 0,
           let mover = facts.categories.max(by: { abs($0.amount - $0.before) < abs($1.amount - $1.before) }) {
            let change = mover.amount - mover.before
            if abs(change) >= 20, abs(change).doubleValue >= facts.spent.doubleValue * 0.02 {
                lines.append(Line(id: "mover", symbol: change > 0 ? "chart.line.uptrend.xyaxis" : "chart.line.downtrend.xyaxis",
                                  title: "\(mover.name) changed most",
                                  text: "\(money(mover.amount)), \(money(abs(change))) \(change > 0 ? "more" : "less") than in \(facts.previousName).",
                                  tone: change > 0 ? .careful : .good))
            }
        }

        // Budgets.
        let budgeted = facts.categories.filter { $0.budget > 0 }
        if !budgeted.isEmpty {
            let over = budgeted.filter { $0.budgetSpent > $0.budget }.sorted { $0.budgetSpent - $0.budget > $1.budgetSpent - $1.budget }
            let named = over.prefix(3).map { "\($0.name) by \(money($0.budgetSpent - $0.budget))" }.joined(separator: ", ")
            lines.append(over.isEmpty
                ? Line(id: "budgets", symbol: "checkmark.seal.fill",
                       title: budgeted.count == 1 ? "Your budget was kept" : "All \(budgeted.count) budgets kept",
                       text: "\(money(budgeted.reduce(0) { $0 + $1.budget - $1.budgetSpent })) was left in them.", tone: .good)
                : Line(id: "budgets", symbol: "checklist", title: "\(budgeted.count - over.count) of \(budgeted.count) budgets kept",
                       text: "Over: \(named)\(over.count > 3 ? " and \(over.count - 3) more" : "").", tone: .careful))
        }

        // Years: the months apart.
        let spentMonths = facts.months.filter { $0.amount > 0 }
        if facts.isYear, spentMonths.count >= 3, let most = spentMonths.max(by: { $0.amount < $1.amount }),
           let least = spentMonths.min(by: { $0.amount < $1.amount }) {
            lines.append(Line(id: "months", symbol: "calendar", title: "\(most.name) cost the most",
                              text: "\(money(most.amount)). The quietest was \(least.name) with \(money(least.amount)); a month cost \(money((facts.spent / Decimal(spentMonths.count)).rounded(scale: 2))) on average.",
                              tone: .neutral))
        }

        if facts.saved > 0 {
            lines.append(Line(id: "saved", symbol: "banknote.fill", title: "\(money(facts.saved)) put aside",
                              text: "Moved to savings and investments this \(period).", tone: .good))
        }

        if let before = facts.worthBefore, let after = facts.worthAfter, before != after {
            lines.append(Line(id: "worth", symbol: "chart.line.uptrend.xyaxis",
                              title: "Net worth \(after > before ? "up" : "down") \(money(abs(after - before)))",
                              text: "From \(money(before)) to \(money(after)).", tone: after > before ? .good : .careful))
        }

        if let biggest = facts.biggest {
            lines.append(Line(id: "biggest", symbol: "bag.fill", title: "Biggest purchase: \(biggest.name)",
                              text: "\(money(biggest.amount)) in one go.", tone: .neutral))
        }

        if let place = facts.places.max(by: { ($0.count, $0.amount) < ($1.count, $1.amount) }), place.count >= 3 {
            lines.append(Line(id: "place", symbol: "storefront.fill", title: "\(place.count) times at \(place.name)",
                              text: "\(money(place.amount)) in all, about \(money((place.amount / Decimal(place.count)).rounded(scale: 2))) a visit.", tone: .neutral))
        }

        if facts.daysWithoutSpending > 0, facts.spent > 0 {
            lines.append(Line(id: "quiet", symbol: "moon.stars.fill",
                              title: "\(facts.daysWithoutSpending) \(facts.daysWithoutSpending == 1 ? "day" : "days") without spending",
                              text: "Not a single purchase or bill.", tone: .good))
        }
        return lines
    }

    /// -1 less, 0 about the same, 1 more.
    static func compare(_ value: Decimal, _ other: Decimal) -> Int {
        guard other > 0 else { return value > 0 ? 1 : 0 }
        let share = ((value - other) / other).doubleValue
        return abs(share) <= sameShare ? 0 : share < 0 ? -1 : 1
    }

    private static func join(_ first: String, _ second: String) -> String {
        second.isEmpty ? first : "\(first) \(second)"
    }
}
