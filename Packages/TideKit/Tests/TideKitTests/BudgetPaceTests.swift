import Foundation
import Testing
@testable import TideKit

@Suite("Budget pace")
struct BudgetPaceTests {
    private func summary(budgeted: Decimal, spent: Decimal, bills: Decimal = 0) -> MonthSummary {
        var summary = MonthSummary.empty(mode: .limits)
        summary.expenseBudgeted = budgeted
        summary.expenseSpent = spent
        summary.upcomingBills = bills
        return summary
    }

    @Test func partWaySpentWithBills() {
        let pace = BudgetPace(summary: summary(budgeted: 3160, spent: 1935, bills: 180), monthProgress: 0.32)
        #expect(pace.left == 1225)
        #expect(abs(pace.spent - 0.6123) < 0.001)
        #expect(abs(pace.bills - 0.0570) < 0.001)
        #expect(pace.today == 0.32)
        #expect(pace.spentPercent == 61)
    }

    @Test func overBudgetCapsTheBar() {
        let pace = BudgetPace(summary: summary(budgeted: 1000, spent: 1200, bills: 50), monthProgress: 0.5)
        #expect(pace.left == -200)
        #expect(pace.spent == 1)
        #expect(pace.bills == 0)
        #expect(pace.spentPercent == 120)
    }

    @Test func todayOnlyForTheCurrentMonth() {
        let s = summary(budgeted: 100, spent: 10)
        #expect(BudgetPace(summary: s, monthProgress: 0).today == nil)
        #expect(BudgetPace(summary: s, monthProgress: 1).today == nil)
    }

    @Test func noBudget() {
        let pace = BudgetPace(summary: summary(budgeted: 0, spent: 40), monthProgress: 0.5)
        #expect(pace.spent == 0)
        #expect(pace.today == nil)
    }
}
