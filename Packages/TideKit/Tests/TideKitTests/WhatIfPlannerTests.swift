import Foundation
import Testing
@testable import TideKit

@Suite("WhatIfPlanner")
struct WhatIfPlannerTests {
    @Test func retirementNeedsTwentyFiveYearsOfSpendingAtFourPercent() {
        #expect(WhatIfPlanner.retirementTarget(monthlySpending: 2_000, withdrawalRate: 0.04) == 600_000)
        #expect(WhatIfPlanner.retirementTarget(monthlySpending: 2_000, withdrawalRate: 0) == 0)
    }

    @Test func withoutGrowthItIsPlainDivision() {
        // 1,000 now, 500 a month, no growth, reach 4,000: 6 months.
        #expect(WhatIfPlanner.monthsToReach(4_000, from: 1_000, monthlySaving: 500, annualReturn: 0) == 6)
        #expect(WhatIfPlanner.monthsToReach(4_000, from: 5_000, monthlySaving: 0, annualReturn: 0) == 0)
    }

    @Test func growthShortensTheWait() throws {
        let flat = try #require(WhatIfPlanner.monthsToReach(100_000, from: 10_000, monthlySaving: 500, annualReturn: 0))
        let growing = try #require(WhatIfPlanner.monthsToReach(100_000, from: 10_000, monthlySaving: 500, annualReturn: 0.05))
        #expect(growing < flat)
    }

    @Test func noSavingAndNoGrowthNeverArrives() {
        #expect(WhatIfPlanner.monthsToReach(10_000, from: 1_000, monthlySaving: 0, annualReturn: 0) == nil)
        #expect(WhatIfPlanner.monthsToReach(10_000, from: 1_000, monthlySaving: -100, annualReturn: 0.04) == nil)
    }

    @Test func savingMoreAndSpendingLessBothHelp() throws {
        let plan = WhatIfPlanner.Plan(current: 50_000, monthlySaving: 500, monthlySpending: 2_000, annualReturn: 0.04)
        let base = try #require(WhatIfPlanner.result(plan).months)
        let more = try #require(WhatIfPlanner.result(plan, .init(extraSaving: 300)).months)
        let less = try #require(WhatIfPlanner.result(plan, .init(spendLess: 0.1)).months)
        let better = try #require(WhatIfPlanner.result(plan, .init(returnChange: 0.02)).months)
        #expect(more < base)
        #expect(less < base)   // saves 200 more a month and needs a smaller pot
        #expect(better < base)
    }

    @Test func spendingLessLowersTheRetirementTarget() {
        let plan = WhatIfPlanner.Plan(current: 0, monthlySaving: 500, monthlySpending: 2_000)
        #expect(WhatIfPlanner.result(plan, .init(spendLess: 0.25)).target == 450_000)
        #expect(WhatIfPlanner.result(plan, .none).target == 600_000)
    }

    @Test func aFixedGoalIgnoresSpending() {
        let plan = WhatIfPlanner.Plan(current: 1_000, monthlySaving: 500, monthlySpending: 2_000, annualReturn: 0, goalAmount: 4_000)
        #expect(WhatIfPlanner.result(plan).target == 4_000)
        #expect(WhatIfPlanner.result(plan).months == 6)
    }

    @Test func seriesStartsAtNowAndGrows() {
        let s = WhatIfPlanner.series(from: 1_000, monthlySaving: 100, annualReturn: 0, months: 3)
        #expect(s == [1_000, 1_100, 1_200, 1_300])
    }

    @Test func describesDurations() {
        #expect(WhatIfPlanner.describe(months: 8) == "8 months")
        #expect(WhatIfPlanner.describe(months: 24) == "2 years")
        #expect(WhatIfPlanner.describe(months: 63) == "5 years 3 months")
        #expect(WhatIfPlanner.describe(months: 1) == "1 month")
    }
}
