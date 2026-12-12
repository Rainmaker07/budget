import Foundation

/// How much you could set aside each month, and for which goal (0.7.18).
/// It only suggests: Tide never moves money.
public enum SavingsSuggester {
    public struct GoalNeed: Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String
        /// What the goal needs each month to finish on time.
        public var monthlyNeeded: Decimal

        public init(id: String, name: String, monthlyNeeded: Decimal) {
            self.id = id
            self.name = name
            self.monthlyNeeded = monthlyNeeded
        }
    }

    public struct Share: Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var amount: Decimal
    }

    public struct Suggestion: Hashable, Sendable {
        /// Kept per month on average over the months looked at.
        public var averageKept: Decimal
        /// What to set aside (a cushion is left out).
        public var total: Decimal
        public var shares: [Share]
        /// What is left after the goals' needs are covered.
        public var leftover: Decimal
        public var basedOnMonths: Int
    }

    /// - Parameters:
    ///   - monthlyKept: income minus spending of past full months (months
    ///     before you started tracking left out).
    ///   - goals: goals with a date, what each needs per month.
    ///   - cushion: the share of what you keep that stays untouched, so one
    ///     expensive month doesn't break the plan.
    public static func suggest(monthlyKept: [Decimal], goals: [GoalNeed], cushion: Decimal = Decimal(string: "0.2")!,
                               minimumMonths: Int = 2) -> Suggestion? {
        guard monthlyKept.count >= minimumMonths else { return nil }
        let average = (monthlyKept.reduce(Decimal(0), +) / Decimal(monthlyKept.count)).rounded(scale: 2)
        guard average > 0 else { return nil }
        // Whole tens, rounded down.
        let total = (average * (1 - cushion) / 10).rounded(scale: 0, mode: .down) * 10
        guard total > 0 else { return nil }
        var remaining = total
        var shares: [Share] = []
        // Most pressing goals first.
        for goal in goals.filter({ $0.monthlyNeeded > 0 }).sorted(by: { $0.monthlyNeeded > $1.monthlyNeeded }) {
            guard remaining > 0 else { break }
            let amount = min(goal.monthlyNeeded, remaining)
            shares.append(Share(id: goal.id, name: goal.name, amount: amount))
            remaining -= amount
        }
        return Suggestion(averageKept: average, total: total, shares: shares, leftover: remaining, basedOnMonths: monthlyKept.count)
    }
}
