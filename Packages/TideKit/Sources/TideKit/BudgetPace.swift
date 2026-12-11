import Foundation

/// The figures behind Plan's top tile: what's left of the expense budget,
/// how much of it is spent and promised to bills, and where "today" sits.
public struct BudgetPace: Hashable, Sendable {
    /// Budgeted minus spent (negative when over budget).
    public var left: Decimal
    /// Share of the budget spent, 0...1 (capped for drawing).
    public var spent: Double
    /// Share of the budget that bills still to come will take, after `spent`.
    public var bills: Double
    /// How far through the month today is, 0...1; nil when the month shown
    /// isn't the current one.
    public var today: Double?
    /// Share of the budget actually spent, uncapped (for the "61% spent" text).
    public var spentPercent: Int

    public init(summary: MonthSummary, monthProgress: Double) {
        left = summary.expenseBudgeted - summary.expenseSpent
        guard summary.expenseBudgeted > 0 else {
            spent = 0; bills = 0; today = nil; spentPercent = 0
            return
        }
        let budget = summary.expenseBudgeted
        let spentShare = max(0, (summary.expenseSpent / budget).doubleValue)
        spent = min(1, spentShare)
        bills = min(1 - spent, max(0, (summary.upcomingBills / budget).doubleValue))
        today = monthProgress > 0 && monthProgress < 1 ? monthProgress : nil
        spentPercent = Int((spentShare * 100).rounded())
    }
}
