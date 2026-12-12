import Foundation
import Testing
@testable import TideKit

@Suite("SearchParser")
struct SearchParserTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    private let vocabulary = SearchVocabulary(
        categories: ["Groceries", "Restaurants", "Eating Out", "Rent"],
        places: ["REWE", "Lidl", "Café Müller"],
        tags: ["Holiday 2026", "Tax"])

    private func parse(_ text: String, ignored: Set<String> = [], now: Date? = nil) -> ParsedSearch {
        SearchParser.parse(text, vocabulary: vocabulary, ignored: ignored, now: now ?? date(2026, 12, 12),
                           calendar: calendar, startDay: 1)
    }

    @Test func groceriesBoughtInMarch() throws {
        let result = parse("groceries bought in march")
        #expect(result.categories == ["Groceries"])
        let interval = try #require(result.interval)
        #expect(interval.start == calendar.date(from: DateComponents(year: 2026, month: 3, day: 1)))
        #expect(interval.end == calendar.date(from: DateComponents(year: 2026, month: 4, day: 1)))
        #expect(result.text == "")
        #expect(result.income == false)
        #expect(result.chips.map(\.kind).contains(.date))
    }

    @Test func restaurantsOverFiftyEurosLastYear() throws {
        let result = parse("restaurants over 50 euros last year")
        #expect(result.categories == ["Restaurants"])
        #expect(result.minAmount == 50)
        #expect(result.maxAmount == nil)
        let interval = try #require(result.interval)
        #expect(calendar.component(.year, from: interval.start) == 2025)
        #expect(result.text == "")
    }

    @Test func aMonthInTheFutureMeansLastYear() throws {
        let result = parse("rewe in december", now: date(2026, 3, 10))
        let interval = try #require(result.interval)
        #expect(calendar.component(.year, from: interval.start) == 2025)
        #expect(result.places == ["REWE"])
    }

    @Test func explicitYearsAndMonths() throws {
        let result = parse("rent march 2025")
        let interval = try #require(result.interval)
        #expect(interval.start == calendar.date(from: DateComponents(year: 2025, month: 3, day: 1)))
        let year = parse("lidl 2024")
        #expect(year.interval?.start == calendar.date(from: DateComponents(year: 2024, month: 1, day: 1)))
    }

    @Test func amountRanges() {
        #expect(parse("rewe under 20").maxAmount == 20)
        #expect(parse("rewe more than 12,50").minAmount == Decimal(string: "12.5"))
        let between = parse("rewe between 10 and 30 euros")
        #expect(between.minAmount == 10)
        #expect(between.maxAmount == 30)
        #expect(between.text == "")
    }

    @Test func relativeDates() throws {
        let lastMonth = try #require(parse("lidl last month").interval)
        #expect(lastMonth.start == calendar.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        let thirty = try #require(parse("lidl last 30 days").interval)
        #expect(thirty.end > date(2026, 12, 12))
        let yesterday = try #require(parse("tax yesterday").interval)
        #expect(yesterday.duration == 86_400)
    }

    @Test func tagsAndPlacesAndSingularNames() {
        let result = parse("holiday 2026 café müller")
        #expect(result.tags == ["Holiday 2026"])
        #expect(result.places == ["Café Müller"])
        #expect(parse("grocery lidl").categories == ["Groceries"])
        #expect(parse("eating out in november").categories == ["Eating Out"])
    }

    @Test func incomeWords() {
        #expect(parse("income last month").income == true)
        #expect(parse("what did i spend on rent").text == "what did i spend")
    }

    @Test func oneWordStaysAPlainSearch() {
        let result = parse("rewe")
        #expect(result.chips.isEmpty)
        #expect(result.text == "rewe")
        #expect(parse("zzz").text == "zzz")
    }

    @Test func unknownWordsStayAsText() {
        let result = parse("pizza bought in march")
        #expect(result.text == "pizza")
        #expect(result.interval != nil)
    }

    @Test func removedChipsGoBackToText() {
        let all = parse("groceries bought in march")
        let id = all.chips.first(where: { $0.kind == .date })!.id
        let without = parse("groceries bought in march", ignored: [id])
        #expect(without.interval == nil)
        #expect(without.categories == ["Groceries"])
        #expect(without.text.lowercased().contains("march"))
    }

    @Test func shortMonthNamesNeedAYear() {
        // "may" and "mar" are everyday words.
        #expect(parse("rent may").interval == nil)
        #expect(parse("rent may 2025").interval != nil)
        #expect(parse("rent december").interval != nil)
    }

    @Test func numbersInDifferentFormats() {
        #expect(SearchParser.number("1.234,50") == Decimal(string: "1234.5"))
        #expect(SearchParser.number("1,234.50") == Decimal(string: "1234.5"))
        #expect(SearchParser.number("50") == 50)
        #expect(SearchParser.number("€50") == 50)
        #expect(SearchParser.number("abc") == nil)
    }
}
