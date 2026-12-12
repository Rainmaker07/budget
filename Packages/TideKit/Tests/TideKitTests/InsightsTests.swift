import Foundation
import Testing
@testable import TideKit

@Suite("Insights")
struct InsightsTests {
    private func day(_ offset: Int) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + Double(offset) * 86_400) }

    private func charges(_ items: [(Int, Decimal)]) -> [(date: Date, amount: Decimal)] {
        items.map { (date: day($0.0), amount: $0.1) }
    }

    @Test func priceRiseFindsTheLatestIncrease() throws {
        let rise = try #require(PriceRises.latest(charges([(0, 10), (30, 10), (60, 12), (90, 12)])))
        #expect(rise.old == 10)
        #expect(rise.new == 12)
        #expect(rise.date == day(60))
        #expect(rise.yearly(monthlyFactor: 1) == 24)
    }

    @Test func aDropOrNoChangeIsNotARise() {
        #expect(PriceRises.latest(charges([(0, 12), (30, 10)])) == nil)
        #expect(PriceRises.latest(charges([(0, 10), (30, 10)])) == nil)
        #expect(PriceRises.latest(charges([(0, 10)])) == nil)
    }

    @Test func budgetAlertLevels() {
        #expect(BudgetAlert.level(budgeted: 100, spent: 50) == .fine)
        #expect(BudgetAlert.level(budgeted: 100, spent: 85) == .nearing)
        #expect(BudgetAlert.level(budgeted: 100, spent: 100) == .nearing)
        #expect(BudgetAlert.level(budgeted: 100, spent: 101) == .over)
        #expect(BudgetAlert.level(budgeted: 0, spent: 500) == .fine)
    }

    @Test func unusualChargesNeedHistoryAndSize() {
        let history: [Decimal] = [20, 25, 30, 22, 28]
        #expect(!UnusualCharge.isUnusual(60, history: history)) // under the floor
        #expect(UnusualCharge.isUnusual(120, history: history))
        #expect(!UnusualCharge.isUnusual(120, history: [20, 25]))   // too little history
        #expect(!UnusualCharge.isUnusual(100, history: [60, 70, 80, 90, 100])) // not 3x the median
    }

    @Test func goalPace() {
        let start = day(0), deadline = day(100)
        #expect(GoalPaceCheck.isBehind(target: 1000, saved: 100, start: start, deadline: deadline, now: day(50)))
        #expect(!GoalPaceCheck.isBehind(target: 1000, saved: 480, start: start, deadline: deadline, now: day(50)))
        #expect(!GoalPaceCheck.isBehind(target: 1000, saved: 0, start: start, deadline: nil, now: day(50)))
        #expect(GoalPaceCheck.isBehind(target: 1000, saved: 900, start: start, deadline: deadline, now: day(120)))
    }

    @Test func checkInSchedule() {
        let added = day(0)
        #expect(!CheckInSchedule.isDue(lastAnswer: nil, addedOn: added, months: 0, now: day(400)))
        #expect(!CheckInSchedule.isDue(lastAnswer: nil, addedOn: added, months: 3, now: day(30)))
        #expect(CheckInSchedule.isDue(lastAnswer: nil, addedOn: added, months: 3, now: day(100)))
        #expect(!CheckInSchedule.isDue(lastAnswer: day(90), addedOn: added, months: 3, now: day(100)))
    }
}
