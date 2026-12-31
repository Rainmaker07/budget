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

    struct Point: Identifiable, Codable {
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

    /// Builds the summary for a time frame. The day-by-day series (up to 3
    /// years) is worked out once per account in the background and kept, so
    /// switching time frames only slices it.
    static func summary(for account: Account, range: Range, now: Date = .now) async -> Summary {
        let start = range.start(now: now)
        var points: [Point]
        if range == .day {
            points = intraday(account, from: start, now: now)
        } else {
            let series = await InvestmentSeriesCache.shared.series(for: account, now: now)
            points = series.filter { $0.date >= Calendar.current.startOfDay(for: start) }
            if range.step > 1, points.count > 400 {
                let stride = Int((Double(points.count) / 300).rounded(.up))
                let last = points.last
                points = points.enumerated().filter { $0.offset % stride == 0 }.map(\.element)
                if let last, points.last?.date != last.date { points.append(last) }
            }
        }
        return summarize(points, account: account, range: range)
    }

    /// Synchronous version (tests; computes the series on the spot).
    static func summarySync(for account: Account, range: Range, now: Date = .now) -> Summary {
        let start = range.start(now: now)
        let points = range == .day ? intraday(account, from: start, now: now)
            : series(account, from: start, now: now)
        return summarize(points, account: account, range: range)
    }

    private static func summarize(_ input: [Point], account: Account, range: Range) -> Summary {
        var points = input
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
        return Summary(points: thinned(points, to: 400), gain: gain, rate: rate)
    }

    /// At most `limit` points for the chart (a phone can't show more): every
    /// n-th, keeping the first and last.
    static func thinned(_ points: [Point], to limit: Int) -> [Point] {
        guard points.count > limit, limit > 2 else { return points }
        let step = Double(points.count - 1) / Double(limit - 1)
        var result: [Point] = []
        result.reserveCapacity(limit)
        for index in 0..<limit {
            result.append(points[min(points.count - 1, Int((Double(index) * step).rounded()))])
        }
        return result
    }

    private static func point(_ account: Account, at date: Date) -> Point {
        let portfolio = InvestmentStore.portfolio(account, until: date)
        return Point(date: date, value: portfolio.total, putIn: portfolio.putIn)
    }

    /// Everything the one-pass calculation needs, as plain values.
    static func timeline(for account: Account) -> PortfolioTimeline {
        let account = account.balanceAccount
        let isMetals = account.kind == .metals
        let calendar = Calendar.current
        let holdings = account.holdingList.map { holding -> PortfolioTimeline.Holding in
            let trades = holding.tradeList.compactMap { trade -> (date: Date, quantity: Decimal, price: Decimal)? in
                guard let date = trade.date else { return nil }
                let quantity = trade.quantity?.decimalValue ?? 0
                return (date, trade.side == .sell ? -quantity : quantity, trade.price?.decimalValue ?? 0)
            }
            let closes = holding.priceList.compactMap { point -> (date: Date, price: Decimal)? in
                guard let day = point.dayID.flatMap({ ISO8601DateFormatter.day.date(from: $0) }), let close = point.close?.decimalValue else { return nil }
                return (calendar.startOfDay(for: day), close)
            }
            let multiplier = holding.isMetal
                ? Metal.pureGrams(unitGrams: holding.unitGrams?.decimalValue ?? 0, fineness: holding.fineness?.decimalValue ?? 0, pieces: 1)
                : 1
            return PortfolioTimeline.Holding(trades: trades, closes: closes, multiplier: multiplier, usesFirstCloseBefore: holding.isMetal)
        }
        var events: [PortfolioTimeline.CashEvent] = []
        for entry in AccountStore.entries(for: account) {
            guard let date = entry.date else { continue }
            let flow = AccountStore.flow(of: entry, for: account)
            guard flow != 0 else { continue }
            events.append(.init(date: date, cash: flow, putIn: entry.kind == .transfer ? flow : 0))
        }
        for holding in account.holdingList {
            for trade in holding.tradeList {
                guard let date = trade.date else { continue }
                let amount = trade.amount?.decimalValue ?? 0
                events.append(.init(date: date, cash: trade.side == .buy ? -amount : amount))
            }
        }
        let start = account.opening + (account.cashAdjustment?.decimalValue ?? 0)
        return PortfolioTimeline(holdings: holdings, events: isMetals ? [] : events,
                                 startingCash: start, startingPutIn: isMetals ? 0 : start, countsCash: !isMetals)
    }

    /// End-of-day points from `start` to yesterday, then now.
    static func dates(from start: Date, now: Date) -> [Date] {
        let calendar = Calendar.current
        var dates: [Date] = []
        var day = calendar.startOfDay(for: start)
        let today = calendar.startOfDay(for: now)
        while day < today {
            dates.append(calendar.date(byAdding: .day, value: 1, to: day)!.addingTimeInterval(-1))
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? today
        }
        return dates
    }

    /// The series computed on the spot (used by tests and as the reference).
    static func series(_ account: Account, from start: Date, now: Date) -> [Point] {
        let timeline = timeline(for: account)
        var points = timeline.points(at: dates(from: start, now: now)).map { Point(date: $0.date, value: $0.value, putIn: $0.putIn) }
        points.append(point(account, at: now))
        return points
    }

    /// The old per-day calculation, kept to check the fast one in tests.
    static func referenceSeries(_ account: Account, from start: Date, now: Date) -> [Point] {
        dates(from: start, now: now).map { point(account, at: $0) }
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
