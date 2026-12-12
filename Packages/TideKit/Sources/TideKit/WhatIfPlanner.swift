import Foundation

/// When could you stop working, or reach an amount, given what you keep each
/// month: with sliders for saving more, spending less and returns (0.7.18).
/// Simple on purpose: a steady yearly return, compounded monthly, and the
/// common "4 % rule" for how much a retirement needs.
public enum WhatIfPlanner {
    /// Where things stand.
    public struct Plan: Hashable, Sendable {
        /// Net worth now.
        public var current: Decimal
        /// What you keep each month now (can be 0 or negative).
        public var monthlySaving: Decimal
        /// What you spend each month now.
        public var monthlySpending: Decimal
        /// Expected yearly return on what you've saved, e.g. 0.04.
        public var annualReturn: Double
        /// What you could take out each year without running out, e.g. 0.04.
        public var withdrawalRate: Double
        /// A fixed amount to reach; nil means "enough to stop working".
        public var goalAmount: Decimal?

        public init(current: Decimal, monthlySaving: Decimal, monthlySpending: Decimal, annualReturn: Double = 0.04,
                    withdrawalRate: Double = 0.04, goalAmount: Decimal? = nil) {
            self.current = current
            self.monthlySaving = monthlySaving
            self.monthlySpending = monthlySpending
            self.annualReturn = annualReturn
            self.withdrawalRate = withdrawalRate
            self.goalAmount = goalAmount
        }
    }

    /// What you change in the sliders.
    public struct Change: Hashable, Sendable {
        /// Saving this much more each month.
        public var extraSaving: Decimal
        /// Spending this share less (0.1 = 10 % less); the money saved is
        /// kept, and a retirement then needs less too.
        public var spendLess: Double
        /// Added to the yearly return (0.01 = one point more).
        public var returnChange: Double

        public init(extraSaving: Decimal = 0, spendLess: Double = 0, returnChange: Double = 0) {
            self.extraSaving = extraSaving
            self.spendLess = spendLess
            self.returnChange = returnChange
        }

        public static let none = Change()
    }

    public struct Result: Hashable, Sendable {
        /// What has to be reached.
        public var target: Decimal
        public var monthlySaving: Decimal
        public var annualReturn: Double
        /// Months until the target is reached; 0 if already there, nil if
        /// not within `maxMonths`.
        public var months: Int?
    }

    public static let maxMonths = 1_200

    /// What a retirement needs: a year of spending divided by the withdrawal rate.
    public static func retirementTarget(monthlySpending: Decimal, withdrawalRate: Double) -> Decimal {
        guard withdrawalRate > 0 else { return 0 }
        return (monthlySpending * 12 / Decimal(withdrawalRate)).rounded(scale: 0)
    }

    public static func result(_ plan: Plan, _ change: Change = .none) -> Result {
        let spendLess = min(max(change.spendLess, 0), 1)
        let spending = plan.monthlySpending * Decimal(1 - spendLess)
        let saving = plan.monthlySaving + change.extraSaving + plan.monthlySpending * Decimal(spendLess)
        let annual = max(-0.5, plan.annualReturn + change.returnChange)
        let target = plan.goalAmount ?? retirementTarget(monthlySpending: spending, withdrawalRate: plan.withdrawalRate)
        return Result(target: target, monthlySaving: saving, annualReturn: annual,
                      months: monthsToReach(target, from: plan.current, monthlySaving: saving, annualReturn: annual))
    }

    /// Months until `current` grows to `target`; 0 if already there, nil if
    /// it doesn't within 100 years.
    public static func monthsToReach(_ target: Decimal, from current: Decimal, monthlySaving: Decimal, annualReturn: Double) -> Int? {
        if current >= target { return 0 }
        let rate = monthlyRate(annualReturn)
        var balance = current.doubleValue
        let goal = target.doubleValue
        let saving = monthlySaving.doubleValue
        // Nothing to add and nothing growing: it never gets there.
        if saving <= 0 && (balance <= 0 || rate <= 0) { return nil }
        for month in 1...maxMonths {
            balance = balance * (1 + rate) + saving
            if balance >= goal { return month }
        }
        return nil
    }

    /// The balance at the end of each month, from now (index 0) on.
    public static func series(from current: Decimal, monthlySaving: Decimal, annualReturn: Double, months: Int) -> [Decimal] {
        let rate = monthlyRate(annualReturn)
        var balance = current.doubleValue
        var result = [current]
        for _ in 0..<max(0, months) {
            balance = balance * (1 + rate) + monthlySaving.doubleValue
            result.append(Decimal(balance).rounded(scale: 2))
        }
        return result
    }

    /// The monthly rate that compounds to a yearly one.
    public static func monthlyRate(_ annual: Double) -> Double {
        pow(1 + annual, 1.0 / 12.0) - 1
    }

    /// "5 years 3 months", "8 months".
    public static func describe(months: Int) -> String {
        let years = months / 12, rest = months % 12
        switch (years, rest) {
        case (0, let m): return m == 1 ? "1 month" : "\(m) months"
        case (let y, 0): return y == 1 ? "1 year" : "\(y) years"
        case (let y, let m): return "\(y == 1 ? "1 year" : "\(y) years") \(m == 1 ? "1 month" : "\(m) months")"
        }
    }
}
