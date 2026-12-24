import Foundation
import Testing
@testable import TideKit

/// 0.9.3: fixes and speed-ups from going through all of the code.
@Suite("0.9.3")
struct AuditTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    @Test func anEndedScheduleStillKnowsTheDateAfter() {
        let gym = Recurrence(cadence: .monthly, start: day(2026, 1, 10), end: day(2026, 3, 31))
        #expect(gym.next(after: day(2026, 2, 10), calendar: calendar) == day(2026, 3, 10))
        #expect(gym.next(after: day(2026, 3, 10), calendar: calendar) == nil)
        #expect(gym.following(day(2026, 3, 10), calendar: calendar) == day(2026, 4, 10))
    }

    /// Skipping ahead must give what walking from the start gives.
    @Test func skippingAheadMissesNothing() {
        for cadence in [Cadence.weekly, .monthly, .yearly] {
            for interval in 1...3 {
                let rule = Recurrence(cadence: cadence, interval: interval, start: day(2020, 1, 31))
                let all = rule.occurrences(from: day(2020, 1, 1), through: day(2032, 1, 1), calendar: calendar, limit: 5_000)
                for offset in stride(from: 0, to: 3_000, by: 37) {
                    let date = calendar.date(byAdding: .day, value: offset, to: day(2020, 1, 31))!
                    #expect(rule.following(date, calendar: calendar) == all.first { $0 > date })
                }
            }
        }
    }

    @Test func pointsReadBackWhatTheFieldShows() {
        for locale in [Locale(identifier: "de_DE"), Locale(identifier: "en_US")] {
            for points in [Decimal(12), Decimal(string: "1.5")!, Decimal(string: "1234.5")!] {
                #expect(RevPoints.parse(RevPoints.editText(points, locale: locale)) == points)
            }
        }
        #expect(RevPoints.parse("1.234,5") == Decimal(string: "1234.5"))
        #expect(RevPoints.parse("1,234.5") == Decimal(string: "1234.5"))
    }

    @Test func monthsKeepTheirID() {
        #expect(MonthKey(year: 2026, month: 3).id == "2026-03")
        #expect(MonthKey(year: 2026, month: 12).id == "2026-12")
    }

    @Test func germanWordsWithUmlautsAreUnderstood() {
        let now = day(2026, 6, 15)
        let over = SearchParser.parse("Groceries über 50", vocabulary: SearchVocabulary(categories: ["Groceries"]), now: now, calendar: calendar)
        #expect(over.minAmount == 50)
        let march = SearchParser.parse("Groceries im März", vocabulary: SearchVocabulary(categories: ["Groceries"]), now: now, calendar: calendar)
        #expect(march.interval?.start == calendar.date(from: DateComponents(year: 2026, month: 3, day: 1)))
    }
}
