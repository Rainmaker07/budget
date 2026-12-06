import Foundation
import Testing
@testable import TideKit

@Suite("Planned income & net worth projection")
struct IncomePlanTests {
    @Test func expectedIncomeIsWhatsPlannedButNotReceived() {
        let lines = [
            CategoryBudgetLine(kind: .income, budgeted: 3000, actual: 1000),
            CategoryBudgetLine(kind: .income, budgeted: 200, actual: 500), // more than planned
            CategoryBudgetLine(kind: .expense, budgeted: 400, actual: 0),  // not income
        ]
        #expect(BudgetEngine.incomeExpected(lines, monthIsOver: false) == 2000)
        #expect(BudgetEngine.incomeExpected(lines, monthIsOver: true) == 0)
    }

    @Test func everyEuroAssignsPlannedIncome() {
        let lines = [CategoryBudgetLine(kind: .expense, budgeted: 2500, actual: 0)]
        let summary = BudgetEngine.summarize(mode: .everyDollar, lines: lines, incomeReceived: 1000,
                                             incomePlanned: 3000, incomeExpected: 2000,
                                             monthProgress: 0.2, daysRemaining: 20)
        #expect(summary.headline == 500)
        #expect(summary.incomePlanned == 3000)
    }

    @Test func limitsIgnorePlannedIncome() {
        let lines = [CategoryBudgetLine(kind: .expense, budgeted: 1000, actual: 200)]
        let summary = BudgetEngine.summarize(mode: .limits, lines: lines, incomeReceived: 0,
                                             incomePlanned: 3000, incomeExpected: 3000,
                                             monthProgress: 0.5, daysRemaining: 15)
        #expect(summary.headline == 800)
    }

    @Test func projectionFollowsTheAverage() {
        let result = NetWorthProjection.project(current: 10_000, monthlyNet: [400, 600, 500], months: 12)
        #expect(result.monthlyChange == 500)
        #expect(result.basedOnMonths == 3)
        #expect(result.points.count == 13)
        #expect(result.point(monthsAhead: 0)?.expected == 10_000)
        #expect(result.end?.expected == 16_000)
        let end = result.end!
        #expect(end.low < end.expected && end.high > end.expected)
        #expect(result.point(monthsAhead: 0)?.low == 10_000)
    }

    @Test func projectionWithoutHistoryStaysFlat() {
        let result = NetWorthProjection.project(current: 5_000, monthlyNet: [], months: 6)
        #expect(result.monthlyChange == 0)
        #expect(result.end?.expected == 5_000)
        #expect(result.end?.low == 5_000)
    }

    @Test func monthsToReachAMilestone() {
        #expect(NetWorthProjection.monthsToReach(25_000, from: 10_000, monthlyChange: 1_000) == 15)
        #expect(NetWorthProjection.monthsToReach(25_000, from: 10_000, monthlyChange: 1_100) == 14)
        #expect(NetWorthProjection.monthsToReach(5_000, from: 10_000, monthlyChange: -50) == 0)
        #expect(NetWorthProjection.monthsToReach(25_000, from: 10_000, monthlyChange: -50) == nil)
        #expect(NetWorthProjection.milestones(above: 12_000) == [25_000, 50_000, 100_000])
    }
}
