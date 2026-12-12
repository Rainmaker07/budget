import Foundation

/// A subscription price that went up.
public struct PriceRise: Hashable, Sendable {
    public var old: Decimal
    public var new: Decimal
    public var date: Date

    public var increase: Decimal { new - old }

    /// What the rise costs over a year, for a subscription that costs
    /// `monthlyFactor` times its price per month (1 for monthly, 1/12 for yearly…).
    public func yearly(monthlyFactor: Decimal) -> Decimal { increase * monthlyFactor * 12 }
}

public enum PriceRises {
    /// The latest price against the one before it, if it went up. `charges`
    /// can be in any order. Only a change of at least `minimum` counts, so a
    /// currency rounding cent isn't a rise.
    public static func latest(_ charges: [(date: Date, amount: Decimal)], minimum: Decimal = Decimal(string: "0.05")!) -> PriceRise? {
        let sorted = charges.sorted { $0.date < $1.date }
        guard let last = sorted.last,
              let before = sorted.last(where: { $0.amount != last.amount }),
              last.amount - before.amount >= minimum else { return nil }
        // The date of the first charge at the new price.
        var first = last.date
        for charge in sorted.reversed() {
            if charge.amount == last.amount { first = charge.date } else { break }
        }
        return PriceRise(old: before.amount, new: last.amount, date: first)
    }
}

/// How a budget category is doing for a notification.
public enum BudgetAlert: Hashable, Sendable {
    case fine, nearing, over

    /// "Nearing" starts at 85 % of the limit.
    public static func level(budgeted: Decimal, spent: Decimal, nearingAt: Decimal = Decimal(string: "0.85")!) -> BudgetAlert {
        guard budgeted > 0 else { return .fine }
        if spent > budgeted { return .over }
        if spent >= budgeted * nearingAt { return .nearing }
        return .fine
    }
}

public enum UnusualCharge {
    /// A charge is unusual when it is at least `factor` times the median of
    /// earlier ones (needs `minimumHistory` of them) and at least `floor`.
    public static func isUnusual(_ amount: Decimal, history: [Decimal], factor: Decimal = 3, floor: Decimal = 75,
                                 minimumHistory: Int = 5) -> Bool {
        guard history.count >= minimumHistory, amount >= floor else { return false }
        let sorted = history.sorted()
        let middle = sorted.count / 2
        let median = sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
        return median > 0 && amount >= median * factor
    }
}

public enum GoalPaceCheck {
    /// Whether a goal with a deadline has less saved than a steady pace from
    /// its start would have by now (with a 10 % allowance).
    public static func isBehind(target: Decimal, saved: Decimal, start: Date, deadline: Date?, now: Date = .now) -> Bool {
        guard let deadline, target > 0, saved < target, deadline > start, now > start else { return false }
        if now >= deadline { return true }
        let elapsed = now.timeIntervalSince(start) / deadline.timeIntervalSince(start)
        let expected = target * Decimal(elapsed)
        return saved < expected * Decimal(string: "0.9")!
    }
}

public enum CheckInSchedule {
    /// When "Still using this?" is due: `months` after the last answer (or
    /// after the subscription was added). 0 months means off.
    public static func isDue(lastAnswer: Date?, addedOn: Date, months: Int, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard months > 0 else { return false }
        let base = lastAnswer ?? addedOn
        guard let due = calendar.date(byAdding: .month, value: months, to: base) else { return false }
        return now >= due
    }
}
