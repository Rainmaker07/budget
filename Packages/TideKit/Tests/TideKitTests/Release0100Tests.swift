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

    // MARK: Recaps

    private func calendarDay(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    @Test func recapPeriodsKnowTheirNeighbours() {
        #expect(RecapPeriod(id: "2026-12") == .month(MonthKey(year: 2026, month: 12)))
        #expect(RecapPeriod(id: "2026") == .year(2026))
        #expect(RecapPeriod(id: "soon") == nil)
        #expect(RecapPeriod.month(MonthKey(year: 2026, month: 12)).next.id == "2027-01")
        #expect(RecapPeriod.year(2026).months.count == 12)
        #expect(RecapPeriod.fresh(at: calendarDay(2027, 1, 3)).map(\.id) == ["2026", "2026-12"])
        #expect(RecapPeriod.fresh(at: calendarDay(2027, 1, 12)).map(\.id) == ["2026"])
        #expect(RecapPeriod.fresh(at: calendarDay(2027, 3, 12)).isEmpty)
    }

    private func facts() -> RecapFacts {
        var facts = RecapFacts()
        facts.previousName = "November"
        facts.income = 3000
        facts.spent = 2000
        facts.spentBefore = 2300
        facts.usual = 2010
        facts.categories = [
            .init(name: "Home", amount: 1000, before: 1000, budget: 1000),
            .init(name: "Food", amount: 600, before: 900, budget: 500),
            .init(name: "Fun", amount: 400, before: 400, budget: 0),
        ]
        facts.places = [.init(name: "Bakery", amount: 30, count: 10), .init(name: "Sofa House", amount: 400, count: 1)]
        return facts
    }

    @Test func aRecapSaysWhatHappened() {
        let lines = Recap.lines(facts()) { "\($0)" }
        let byID = Dictionary(uniqueKeysWithValues: lines.map { ($0.id, $0) })
        #expect(byID["left"]?.title == "You kept 1000")
        #expect(byID["left"]?.text.contains("33 %") == true)
        #expect(byID["before"]?.title == "300 less spent than in November")
        #expect(byID["before"]?.text.contains("usual month") == true)
        #expect(byID["top"]?.title == "Most went to Home")
        #expect(byID["mover"]?.tone == .good)
        #expect(byID["budgets"]?.title == "1 of 2 budgets kept")
        #expect(byID["budgets"]?.text == "Over: Food by 100.")
        #expect(byID["place"]?.title == "10 times at Bakery")
        #expect(byID["months"] == nil)
    }

    @Test func aRecapStaysQuietAboutWhatItDoesNotKnow() {
        var empty = RecapFacts()
        #expect(Recap.lines(empty) { "\($0)" }.isEmpty)
        empty.spent = 50
        #expect(Recap.lines(empty) { "\($0)" }.map(\.id) == ["left"])
    }

    @Test func aYearNamesItsMonths() {
        var facts = facts()
        facts.isYear = true
        facts.months = [.init(name: "January", amount: 500), .init(name: "February", amount: 900), .init(name: "March", amount: 600)]
        facts.worthBefore = 10
        facts.worthAfter = 5
        let byID = Dictionary(uniqueKeysWithValues: Recap.lines(facts) { "\($0)" }.map { ($0.id, $0) })
        #expect(byID["months"]?.title == "February cost the most")
        #expect(byID["worth"]?.title == "Net worth down 5")
        #expect(byID["worth"]?.tone == .careful)
    }
}
