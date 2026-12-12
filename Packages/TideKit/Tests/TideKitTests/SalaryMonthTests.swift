import Foundation
import Testing
@testable import TideKit

/// Budget months that start on another day (0.7.17). Every call passes the
/// start day, so these never touch the app-wide setting.
@Suite("Salary-day months")
struct SalaryMonthTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    @Test func dayOneIsTheCalendarMonth() {
        #expect(MonthKey(date: date(2026, 11, 30), calendar: calendar, startDay: 1) == MonthKey(year: 2026, month: 11))
        let month = MonthKey(year: 2026, month: 11)
        #expect(month.interval(calendar: calendar, startDay: 1).start == date(2026, 11, 1, hour: 0))
        #expect(month.numberOfDays(calendar: calendar, startDay: 1) == 30)
    }

    @Test func aLateStartDayNamesTheMonthItEndsIn() {
        // Pay on the 25th: "November" is 25 Oct – 24 Nov.
        let november = MonthKey(year: 2026, month: 11)
        #expect(MonthKey(date: date(2026, 10, 24), calendar: calendar, startDay: 25) == MonthKey(year: 2026, month: 10))
        #expect(MonthKey(date: date(2026, 10, 25), calendar: calendar, startDay: 25) == november)
        #expect(MonthKey(date: date(2026, 11, 24), calendar: calendar, startDay: 25) == november)
        #expect(MonthKey(date: date(2026, 11, 25), calendar: calendar, startDay: 25) == november.next)
        let range = november.interval(calendar: calendar, startDay: 25)
        #expect(range.start == date(2026, 10, 25, hour: 0))
        #expect(range.end == date(2026, 11, 25, hour: 0))
        #expect(november.numberOfDays(calendar: calendar, startDay: 25) == 31)
    }

    @Test func anEarlyStartDayNamesTheMonthItStartsIn() {
        // Starting on the 5th: "November" is 5 Nov – 4 Dec.
        let november = MonthKey(year: 2026, month: 11)
        #expect(MonthKey(date: date(2026, 11, 4), calendar: calendar, startDay: 5) == MonthKey(year: 2026, month: 10))
        #expect(MonthKey(date: date(2026, 11, 5), calendar: calendar, startDay: 5) == november)
        #expect(MonthKey(date: date(2026, 12, 4), calendar: calendar, startDay: 5) == november)
        let range = november.interval(calendar: calendar, startDay: 5)
        #expect(range.start == date(2026, 11, 5, hour: 0))
        #expect(range.end == date(2026, 12, 5, hour: 0))
    }

    @Test func everyDateBelongsToExactlyOneMonthWhoseIntervalHoldsIt() {
        for startDay in [1, 2, 5, 15, 16, 25, 28] {
            var current = date(2026, 1, 1)
            while current < date(2027, 3, 1) {
                let month = MonthKey(date: current, calendar: calendar, startDay: startDay)
                let range = month.interval(calendar: calendar, startDay: startDay)
                #expect(range.contains(current), "start \(startDay), \(current)")
                current = current.addingTimeInterval(86_400 * 3)
            }
        }
    }

    @Test func monthsFollowOnWithoutGapsOrOverlap() {
        for startDay in [1, 7, 25, 28] {
            let month = MonthKey(year: 2026, month: 2)
            for step in 0..<14 {
                let a = month.adding(months: step), b = a.next
                #expect(a.interval(calendar: calendar, startDay: startDay).end == b.interval(calendar: calendar, startDay: startDay).start)
            }
        }
    }

    @Test func dayIndexCountsFromTheStartOfTheMonth() {
        let november = MonthKey(year: 2026, month: 11)
        #expect(november.dayIndex(of: date(2026, 10, 25), calendar: calendar, startDay: 25) == 1)
        #expect(november.dayIndex(of: date(2026, 11, 24), calendar: calendar, startDay: 25) == 31)
        #expect(november.calendarDay(ofDay: 1, calendar: calendar, startDay: 25) == 25)
        #expect(november.calendarDay(ofDay: 8, calendar: calendar, startDay: 25) == 1)
    }

    @Test func daysRemainingAndProgress() {
        let november = MonthKey(year: 2026, month: 11)
        #expect(november.daysRemaining(from: date(2026, 11, 24), calendar: calendar, startDay: 25) == 1)
        #expect(november.daysRemaining(from: date(2026, 10, 25), calendar: calendar, startDay: 25) == 31)
        #expect(november.daysRemaining(from: date(2026, 11, 25), calendar: calendar, startDay: 25) == 0)
        #expect(november.progress(at: date(2026, 10, 24), calendar: calendar, startDay: 25) == 0)
        #expect(november.progress(at: date(2026, 11, 26), calendar: calendar, startDay: 25) == 1)
    }

    @Test func labelDateIsAlwaysTheCalendarMonth() {
        let november = MonthKey(year: 2026, month: 11)
        #expect(november.labelDate(calendar: calendar) == date(2026, 11, 1, hour: 0))
    }

    @Test func startDaysAreKeptInRange() {
        #expect(MonthKey.clampedStartDay(0) == 1)
        #expect(MonthKey.clampedStartDay(31) == 28)
        #expect(MonthKey.clampedStartDay(25) == 25)
    }
}
