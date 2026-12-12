import Foundation

/// A span of dates to filter transactions by.
public enum TimeFrame: Hashable, Sendable {
    case any
    case thisMonth
    case lastMonth
    case lastThreeMonths
    case thisYear
    case lastYear
    /// One month (from tapping a month elsewhere).
    case month(MonthKey)
    /// From one day to another, both included. Either end can be open.
    case custom(from: Date?, to: Date?)

    /// The presets shown in the filter menu.
    public static let presets: [TimeFrame] = [.any, .thisMonth, .lastMonth, .lastThreeMonths, .thisYear, .lastYear]

    public var isAny: Bool { self == .any }

    /// The dates it covers (end excluded), or nil for any time.
    public func interval(now: Date = .now, calendar: Calendar = .current) -> DateInterval? {
        let current = MonthKey(date: now, calendar: calendar)
        switch self {
        case .any:
            return nil
        case .thisMonth:
            return current.interval(calendar: calendar)
        case .lastMonth:
            return current.previous.interval(calendar: calendar)
        case .lastThreeMonths:
            return DateInterval(start: current.adding(months: -2).firstDay(calendar: calendar),
                                end: current.next.firstDay(calendar: calendar))
        case .thisYear:
            return year(current.year, calendar: calendar)
        case .lastYear:
            return year(current.year - 1, calendar: calendar)
        case .month(let month):
            return month.interval(calendar: calendar)
        case .custom(let from, let to):
            guard from != nil || to != nil else { return nil }
            let start = from.map { calendar.startOfDay(for: $0) } ?? .distantPast
            let end = to.flatMap { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0)) } ?? .distantFuture
            return DateInterval(start: min(start, end), end: max(start, end))
        }
    }

    public func contains(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let interval = interval(now: now, calendar: calendar) else { return true }
        return date >= interval.start && date < interval.end
    }

    /// "This month", "Mar 2026", "1 Mar – 15 Apr 2026".
    public func title(calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch self {
        case .any: return "Any time"
        case .thisMonth: return "This month"
        case .lastMonth: return "Last month"
        case .lastThreeMonths: return "Last 3 months"
        case .thisYear: return "This year"
        case .lastYear: return "Last year"
        case .month(let month):
            var style = Date.FormatStyle.dateTime.month(.wide).year()
            style.locale = locale
            style.calendar = calendar
            return month.labelDate(calendar: calendar).formatted(style)
        case .custom(let from, let to):
            var style = Date.FormatStyle.dateTime.day().month(.abbreviated).year()
            style.locale = locale
            style.calendar = calendar
            switch (from, to) {
            case let (from?, to?): return "\(from.formatted(style)) – \(to.formatted(style))"
            case let (from?, nil): return "From \(from.formatted(style))"
            case let (nil, to?): return "Until \(to.formatted(style))"
            default: return "Any time"
            }
        }
    }

    private func year(_ year: Int, calendar: Calendar) -> DateInterval {
        DateInterval(start: MonthKey(year: year, month: 1).firstDay(calendar: calendar),
                     end: MonthKey(year: year + 1, month: 1).firstDay(calendar: calendar))
    }
}
