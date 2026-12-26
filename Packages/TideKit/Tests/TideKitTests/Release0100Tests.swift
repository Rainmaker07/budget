import Foundation
import Testing
@testable import TideKit

/// 0.10.0
@Suite("0.10.0")
struct Release0100KitTests {
    private let usd = CurrencyCode("USD")

    private func day(_ number: Int) -> Date { Date(timeIntervalSince1970: Double(number) * 86_400) }

    private func rates(_ pairs: [(Int, Decimal)]) -> ECBRates {
        ECBRates(days: Dictionary(uniqueKeysWithValues: pairs.map { (day($0.0), [usd: $0.1]) }))
    }

    @Test func aRateIsTheLatestPublishedDayOnOrBefore() {
        let rates = rates([(10, 1.1), (11, 1.2), (14, 1.4)])
        #expect(rates.rate(from: .eur, to: usd, on: day(11))?.rate == 1.2)
        #expect(rates.rate(from: .eur, to: usd, on: day(13))?.rate == 1.2)
        #expect(rates.rate(from: .eur, to: usd, on: day(20))?.rate == 1.4)
        #expect(rates.rate(from: .eur, to: usd, on: day(1))?.rate == 1.1)
        #expect(ECBRates(days: [:]).rate(from: .eur, to: usd, on: day(1)) == nil)
    }

    @Test func ratesKnowHowFarBackTheyReach() {
        let rates = rates([(100, 1), (101, 1), (110, 1)])
        #expect(rates.covers(day(100)))
        #expect(rates.covers(day(97)))
        #expect(!rates.covers(day(50)))
        #expect(rates.longestGap == 9 * 86_400)
    }

    @Test func newerRatesWinWhenMerged() {
        let merged = rates([(1, 1), (2, 1)]).merging(rates([(2, 2), (3, 3)]))
        #expect(merged.days.count == 3)
        #expect(merged.rate(from: .eur, to: usd, on: day(2))?.rate == 2)
        #expect(merged.trimmed(from: day(2)).earliestDate == day(2))
    }

    @Test func ratesSurviveBeingSaved() throws {
        let rates = rates([(1, 1.0825), (2, 0.9)])
        #expect(try JSONDecoder().decode(ECBRates.self, from: JSONEncoder().encode(rates)) == rates)
    }

    @Test func addAgainOffersWhatIsBoughtOften() {
        func item(_ id: Int, _ key: String, _ on: Int) -> FrequentPurchases.Item<Int> { .init(id: id, key: key, date: day(on)) }
        let ids = FrequentPurchases.rank([
            item(1, "coffee", 1), item(2, "coffee", 5), item(3, "coffee", 3),
            item(4, "bread", 6), item(5, "bread", 7), item(6, "sofa", 8), item(7, "tram", 2), item(8, "tram", 9),
        ])
        #expect(ids == [2, 8, 5])
        #expect(FrequentPurchases.rank([item(1, "a", 1), item(2, "a", 2)], limit: 0).isEmpty)
    }

    @Test func theStatusSaysHowTheMonthIsGoing() {
        func status(_ spent: Decimal, bills: Decimal = 0, month: Double) -> BudgetPace.Status {
            var summary = MonthSummary.empty(mode: .limits)
            summary.expenseBudgeted = 1000
            summary.expenseSpent = spent
            summary.upcomingBills = bills
            return BudgetPace(summary: summary, monthProgress: month).status
        }
        #expect(status(300, month: 0.3) == .onTrack)
        #expect(status(315, month: 0.3) == .onTrack)
        #expect(status(370, month: 0.3) == .slightlyAhead)
        #expect(status(450, month: 0.3) == .ahead)
        #expect(status(700, bills: 400, month: 0.8) == .short)
        #expect(status(1100, bills: 400, month: 0.8) == .over)
        #expect(status(990, month: 1) == .onTrack)
    }

    @Test func beingShortForBillsIsNotOverBudget() {
        var summary = MonthSummary.empty(mode: .limits)
        summary.expenseBudgeted = 1000
        summary.expenseSpent = 700
        summary.upcomingBills = 400
        summary.headline = -100
        #expect(summary.headlineTitle == "Short, after bills")
        summary.expenseSpent = 1200
        summary.headline = -600
        #expect(summary.headlineTitle == "Over budget")
    }
}
