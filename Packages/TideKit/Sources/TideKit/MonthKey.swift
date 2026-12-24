import Foundation

/// A budget month, used to key budgets, snapshots and reports.
/// Its `id` ("2026-11") is what gets stored in the database.
///
/// Usually a calendar month. With a start day other than 1 (0.7.17, for
/// people paid on the 25th, say) a month runs from that day to the day
/// before it a month later, and is named after the calendar month holding
/// most of its days: with day 25, "November" is 25 Oct – 24 Nov; with day 5,
/// "November" is 5 Nov – 4 Dec.
public struct MonthKey: Hashable, Codable, Sendable, Comparable, Identifiable {
    public let year: Int
    public let month: Int

    /// The day a budget month starts on, 1...28. The app sets it from
    /// Settings when it starts and when it changes; everything below uses it
    /// unless a start day is passed in.
    public nonisolated(unsafe) static var startDay = 1

    /// Keeps a start day in 1...28.
    public static func clampedStartDay(_ day: Int) -> Int { min(28, max(1, day)) }

    public init(year: Int, month: Int) {
        precondition((1...12).contains(month), "Month must be 1...12")
        self.year = year
        self.month = month
    }

    public init(date: Date, calendar: Calendar = .current, startDay: Int = MonthKey.startDay) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let named = MonthKey(year: parts.year!, month: parts.month!)
        let start = MonthKey.clampedStartDay(startDay)
        if start == 1 {
            self = named
        } else if start <= 15 {
            self = parts.day! < start ? named.previous : named
        } else {
            self = parts.day! >= start ? named.next : named
        }
    }

    /// Parses "2026-11".
    public init?(id: String) {
        let parts = id.split(separator: "-")
        guard parts.count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              (1...12).contains(month) else { return nil }
        self.init(year: year, month: month)
    }

    public var id: String {
        // Built often (cache keys), so without a format string.
        let years = String(year)
        return String(repeating: "0", count: max(0, 4 - years.count)) + years + (month < 10 ? "-0" : "-") + String(month)
    }

    public var next: MonthKey { adding(months: 1) }
    public var previous: MonthKey { adding(months: -1) }

    public func adding(months: Int) -> MonthKey {
        let index = year * 12 + (month - 1) + months
        let newYear = index >= 0 ? index / 12 : (index - 11) / 12
        return MonthKey(year: newYear, month: index - newYear * 12 + 1)
    }

    /// The first day of the month: the start day's date (the 25th of the
    /// month before, for "November" starting on the 25th).
    public func firstDay(calendar: Calendar = .current, startDay: Int = MonthKey.startDay) -> Date {
        let start = MonthKey.clampedStartDay(startDay)
        if start == 1 { return calendar.date(from: DateComponents(year: year, month: month, day: 1))! }
        let base = start <= 15 ? self : previous
        return calendar.date(from: DateComponents(year: base.year, month: base.month, day: start))!
    }

    /// The first day of the *calendar* month with this name, for showing the
    /// month's name and placing it on a chart axis.
    public func labelDate(calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: 1))!
    }

    /// Start of the month (inclusive) to start of the next month (exclusive).
    public func interval(calendar: Calendar = .current, startDay: Int = MonthKey.startDay) -> DateInterval {
        DateInterval(start: firstDay(calendar: calendar, startDay: startDay),
                     end: next.firstDay(calendar: calendar, startDay: startDay))
    }

    public func numberOfDays(calendar: Calendar = .current, startDay: Int = MonthKey.startDay) -> Int {
        let range = interval(calendar: calendar, startDay: startDay)
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: range.start),
                                       to: calendar.startOfDay(for: range.end)).day!
    }

    /// The 1-based position of `date`'s day within this month (day 1 is the
    /// first day of the month, whatever its date).
    public func dayIndex(of date: Date, calendar: Calendar = .current, startDay: Int = MonthKey.startDay) -> Int {
        let start = calendar.startOfDay(for: firstDay(calendar: calendar, startDay: startDay))
        return (calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day ?? 0) + 1
    }

    /// The date of the `day`th day of the month (1-based).
    public func date(ofDay day: Int, calendar: Calendar = .current, startDay: Int = MonthKey.startDay) -> Date {
        calendar.date(byAdding: .day, value: day - 1, to: firstDay(calendar: calendar, startDay: startDay))
            ?? firstDay(calendar: calendar, startDay: startDay)
    }

    /// The day of the calendar month (the number printed on a calendar) of
    /// the `day`th day of the month.
    public func calendarDay(ofDay day: Int, calendar: Calendar = .current, startDay: Int = MonthKey.startDay) -> Int {
        calendar.component(.day, from: date(ofDay: day, calendar: calendar, startDay: startDay))
    }

    /// How far through the month `date` is, 0...1.
    public func progress(at date: Date, calendar: Calendar = .current, startDay: Int = MonthKey.startDay) -> Double {
        let range = interval(calendar: calendar, startDay: startDay)
        if date <= range.start { return 0 }
        if date >= range.end { return 1 }
        return date.timeIntervalSince(range.start) / range.duration
    }

    /// Days left including today, minimum 0.
    public func daysRemaining(from date: Date, calendar: Calendar = .current, startDay: Int = MonthKey.startDay) -> Int {
        let range = interval(calendar: calendar, startDay: startDay)
        if date < range.start { return numberOfDays(calendar: calendar, startDay: startDay) }
        if date >= range.end { return 0 }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                       to: calendar.startOfDay(for: range.end)).day!
    }

    public static func < (lhs: MonthKey, rhs: MonthKey) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}
