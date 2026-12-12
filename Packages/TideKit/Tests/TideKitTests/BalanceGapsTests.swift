import Testing
@testable import TideKit

@Suite("BalanceGaps")
struct BalanceGapsTests {
    private func m(_ year: Int, _ month: Int) -> MonthKey { MonthKey(year: year, month: month) }

    @Test func monthsWithNeitherAreMissing() {
        let gaps = BalanceGaps.missing(activeMonths: [m(2026, 1), m(2026, 4)], enteredMonths: [m(2026, 2)], through: m(2026, 5))
        #expect(gaps == [m(2026, 3), m(2026, 5)])
    }

    @Test func nothingKnownMeansNoGaps() {
        #expect(BalanceGaps.missing(activeMonths: [], enteredMonths: [], through: m(2026, 5)).isEmpty)
    }

    @Test func aClosedAccountStopsAtItsLastKnownMonth() {
        let gaps = BalanceGaps.missing(activeMonths: [], enteredMonths: [m(2025, 1), m(2025, 3)], through: m(2026, 5), closed: true)
        #expect(gaps == [m(2025, 2)])
    }

    @Test func enteredMonthsFillTheGapsOfAnAccountWithoutTransactions() {
        let months = (1...6).map { m(2025, $0) }
        let gaps = BalanceGaps.missing(activeMonths: [], enteredMonths: Set(months), through: m(2025, 6))
        #expect(gaps.isEmpty)
    }

    @Test func aFutureStartGivesNothing() {
        #expect(BalanceGaps.missing(activeMonths: [m(2027, 1)], enteredMonths: [], through: m(2026, 5)).isEmpty)
    }
}
