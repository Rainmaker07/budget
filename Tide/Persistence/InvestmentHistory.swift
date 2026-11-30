import CoreData
import Foundation
import TideKit

/// Prices Tide fetched during today, for the 1D chart (the free price plan
/// has no intraday history). Kept on this iPhone for the current day only.
@MainActor
enum IntradayLog {
    private static var key: String { "intraday.\(Date.now.formatted(.iso8601.year().month().day()))" }

    static func record(_ holding: Holding, price: Decimal, at time: Date) {
        guard Calendar.current.isDateInToday(time) else { return }
        var log = UserDefaults.standard.dictionary(forKey: key) as? [String: [[Double]]] ?? [:]
        let id = holding.objectID.uriRepresentation().absoluteString
        var points = log[id] ?? []
        points.append([time.timeIntervalSince1970, price.doubleValue])
        log[id] = Array(points.suffix(48))
        UserDefaults.standard.set(log, forKey: key)
    }

    /// Today's (time, price) points for a holding, oldest first.
    static func points(for holding: Holding) -> [(time: Date, price: Decimal)] {
        let log = UserDefaults.standard.dictionary(forKey: key) as? [String: [[Double]]] ?? [:]
        return (log[holding.objectID.uriRepresentation().absoluteString] ?? []).compactMap { pair in
            guard pair.count == 2 else { return nil }
            return (Date(timeIntervalSince1970: pair[0]), Decimal(pair[1]))
        }
        .sorted { $0.time < $1.time }
    }
}

/// The investment chart: value or profit/loss over a time frame, with the
/// return and money-weighted rate of return for it.
@MainActor
enum InvestmentHistory {
    enum Range: String, CaseIterable, Identifiable {
        case day = "1D", week = "1W", month = "1M", threeMonths = "3M", ytd = "YTD", year = "1Y", threeYears = "3Y"
        var id: String { rawValue }

        func start(now: Date, calendar: Calendar = .current) -> Date {
            switch self {
            case .day: MarketHours.lastClose(before: calendar.startOfDay(for: now))
            case .week: calendar.date(byAdding: .day, value: -7, to: now) ?? now
            case .month: calendar.date(byAdding: .month, value: -1, to: now) ?? now
            case .threeMonths: calendar.date(byAdding: .month, value: -3, to: now) ?? now
            case .ytd: calendar.date(from: DateComponents(year: calendar.component(.year, from: now), month: 1, day: 1)) ?? now
            case .year: calendar.date(byAdding: .year, value: -1, to: now) ?? now
            case .threeYears: calendar.date(byAdding: .year, value: -3, to: now) ?? now
            }
        }

        /// Days between chart points.
        var step: Int {
            switch self {
            case .day, .week, .month, .threeMonths, .ytd: 1
            case .year: 2
            case .threeYears: 7
            }
        }

        /// Whether the rate is shown per year.
        var isAnnual: Bool { self == .threeYears }
    }

    struct Point: Identifiable {
        var date: Date
        var value: Decimal
        var putIn: Decimal
        var profit: Decimal { value - putIn }
        var id: Date { date }
    }

    struct Summary {
        var points: [Point]
        var gain: Decimal
        /// Money-weighted return for the period (per year for 3Y).
        var rate: Double?
    }

    static func summary(for account: Account, range: Range, now: Date = .now) -> Summary {
        let start = range.start(now: now)
        var points = range == .day ? intraday(account, from: start, now: now) : daily(account, range: range, from: start, now: now)
        // Nothing before the first deposit.
        if let first = points.firstIndex(where: { $0.value != 0 || $0.putIn != 0 }), first > 0 {
            points.removeFirst(max(0, first - 1))
        }
        guard let first = points.first, let last = points.last else { return Summary(points: [], gain: 0, rate: nil) }
        let flows = AccountStore.entries(for: account).compactMap { entry -> PeriodReturn.Flow? in
            guard entry.kind == .transfer, let date = entry.date, date > first.date, date <= last.date else { return nil }
            return PeriodReturn.Flow(date: date, amount: AccountStore.flow(of: entry, for: account))
        }
        let gain = PeriodReturn.gain(startValue: first.value, endValue: last.value, flows: flows)
        let rate = range.isAnnual
            ? PeriodReturn.annualRate(start: first.date, startValue: first.value, flows: flows, end: last.date, endValue: last.value)
            : PeriodReturn.periodRate(start: first.date, startValue: first.value, flows: flows, end: last.date, endValue: last.value)
        return Summary(points: points, gain: gain, rate: rate)
    }

    private static func point(_ account: Account, at date: Date) -> Point {
        let portfolio = InvestmentStore.portfolio(account, until: date)
        return Point(date: date, value: portfolio.total, putIn: portfolio.putIn)
    }

    private static func daily(_ account: Account, range: Range, from start: Date, now: Date) -> [Point] {
        let calendar = Calendar.current
        var points: [Point] = []
        var day = calendar.startOfDay(for: start)
        while day < calendar.startOfDay(for: now) {
            let endOfDay = calendar.date(byAdding: .day, value: 1, to: day)!.addingTimeInterval(-1)
            points.append(point(account, at: endOfDay))
            day = calendar.date(byAdding: .day, value: range.step, to: day) ?? now
        }
        points.append(point(account, at: now))
        return points
    }

    /// Yesterday's close, each price Tide fetched today, and now.
    private static func intraday(_ account: Account, from close: Date, now: Date) -> [Point] {
        var points = [point(account, at: close)]
        let holdings = account.holdingList.filter { !$0.position.isClosed }
        let logs = Dictionary(uniqueKeysWithValues: holdings.map { ($0.objectID, IntradayLog.points(for: $0)) })
        let times = Set(logs.values.flatMap { $0.map(\.time) }).sorted()
        let current = InvestmentStore.portfolio(account)
        let cash = current.cash
        for time in times where time < now.addingTimeInterval(-60) {
            var value = cash
            for holding in holdings {
                let price = logs[holding.objectID]?.last(where: { $0.time <= time })?.price
                    ?? InvestmentStore.price(of: holding, at: close) ?? 0
                value += (holding.position.quantity * price).rounded(scale: 2)
            }
            points.append(Point(date: time, value: value, putIn: current.putIn))
        }
        points.append(Point(date: now, value: current.total, putIn: current.putIn))
        return points
    }
}
