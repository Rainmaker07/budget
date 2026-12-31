import Foundation

/// One buy or sell of a security.
public struct TradeRecord: Hashable, Sendable {
    /// A split changes the number of shares (quantity is the change, amount 0).
    public enum Side: String, Codable, Sendable { case buy, sell, split }

    public var date: Date
    public var side: Side
    public var quantity: Decimal
    /// What the trade cost or brought in, in the account's currency, fees included.
    public var amount: Decimal

    public init(date: Date, side: Side, quantity: Decimal, amount: Decimal) {
        self.date = date
        self.side = side
        self.quantity = quantity
        self.amount = amount
    }
}

/// A holding's position worked out from its trades (average cost method).
public struct Position: Hashable, Sendable {
    public var quantity: Decimal = 0
    /// What the shares still held cost (average cost × quantity).
    public var costBasis: Decimal = 0
    /// Gains (or losses) locked in by selling.
    public var realizedGain: Decimal = 0
    /// Everything paid for buys minus everything received from sells.
    public var netInvested: Decimal = 0
    public var totalBought: Decimal = 0
    public var totalSold: Decimal = 0
    /// What the shares that were sold had cost (average cost at each sale).
    public var costOfSold: Decimal = 0

    public init() {}

    /// Return on what was sold: realized gain (plus `income`, e.g. dividends)
    /// as a fraction of what the sold shares cost.
    public func realizedReturn(income: Decimal = 0) -> Double? {
        costOfSold > 0 ? ((realizedGain + income) / costOfSold).doubleValue : nil
    }

    public var averageCost: Decimal {
        quantity > 0 ? (costBasis / quantity).rounded(scale: 4) : 0
    }

    public var isClosed: Bool { quantity <= Decimal(string: "0.0000001")! }

    public func value(at price: Decimal) -> Decimal { (quantity * price).rounded(scale: 2) }

    public func unrealizedGain(at price: Decimal) -> Decimal { value(at: price) - costBasis }

    /// Unrealized gain as a fraction of cost.
    public func unrealizedReturn(at price: Decimal) -> Double? {
        costBasis > 0 ? (unrealizedGain(at: price) / costBasis).doubleValue : nil
    }

    /// Builds the position from trades in date order.
    public static func from(_ trades: [TradeRecord]) -> Position {
        var position = Position()
        for trade in trades.sorted(by: { $0.date < $1.date }) {
            switch trade.side {
            case .buy:
                position.quantity += trade.quantity
                position.costBasis += trade.amount
                position.netInvested += trade.amount
                position.totalBought += trade.amount
            case .sell:
                let sold = min(trade.quantity, position.quantity)
                let cost = position.quantity > 0 ? (position.costBasis * sold / position.quantity).rounded(scale: 2) : 0
                position.realizedGain += trade.amount - cost
                position.costOfSold += cost
                position.costBasis -= cost
                position.quantity -= sold
                position.netInvested -= trade.amount
                position.totalSold += trade.amount
                if position.isClosed { position.quantity = 0; position.costBasis = 0 }
            case .split:
                // The same money in more (or fewer) shares.
                if position.quantity > 0 { position.quantity = max(0, position.quantity + trade.quantity) }
            }
        }
        return position
    }

    /// Shares held at the end of `date`.
    public static func quantity(of trades: [TradeRecord], at date: Date) -> Decimal {
        trades.filter { $0.date <= date }.reduce(Decimal(0)) { $0 + ($1.side == .sell ? -$1.quantity : $1.quantity) }
    }
}

/// An investment account's money, worked out from what came in from other
/// accounts. Every euro counts once: a reinvested dividend is part of the
/// value of the shares it bought, a paid-out one stays in cash.
public struct PortfolioSummary: Hashable, Sendable {
    /// Market value of the shares held.
    public var holdingsValue: Decimal = 0
    /// What the shares held cost.
    public var costBasis: Decimal = 0
    /// Deposits minus withdrawals (including any opening balance).
    public var putIn: Decimal = 0
    /// The part of `putIn` paid in by someone else (a gift isn't a gain).
    public var fromOthers: Decimal = 0
    public var dividends: Decimal = 0
    public var interest: Decimal = 0
    /// Gains locked in by selling.
    public var realized: Decimal = 0
    /// Everything spent on buys minus everything received from sells.
    public var netTraded: Decimal = 0
    /// Other money booked on the account (fees as negative).
    public var other: Decimal = 0

    public init() {}

    /// Uninvested money: what came in and was earned, minus what's in shares.
    public var cash: Decimal { putIn + dividends + interest + other - netTraded }
    public var total: Decimal { holdingsValue + cash }
    public var unrealized: Decimal { holdingsValue - costBasis }
    public var totalReturn: Decimal { total - putIn }
    /// Total return as a fraction of what you put in.
    public var totalReturnRate: Double? { putIn > 0 ? (totalReturn / putIn).doubleValue : nil }
}

/// When Xetra is open (Frankfurt, Mon–Fri 09:00–17:30). Public holidays aren't
/// tracked: on those days refreshes simply return the last close.
public enum MarketHours {
    public static let timeZone = TimeZone(identifier: "Europe/Berlin")!

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    public static func isTradingDay(_ date: Date) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        return weekday != 1 && weekday != 7
    }

    public static func isOpen(at date: Date) -> Bool {
        guard isTradingDay(date) else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return minutes >= 9 * 60 && minutes < 17 * 60 + 30
    }

    /// The most recent close at or before `date` (17:30 Frankfurt time).
    public static func lastClose(before date: Date) -> Date {
        var day = calendar.startOfDay(for: date)
        for _ in 0..<10 {
            if isTradingDay(day), let close = calendar.date(bySettingHour: 17, minute: 30, second: 0, of: day), close <= date {
                return close
            }
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return day
    }

    /// A price is stale if it's from before the last close (or, during
    /// trading, older than twice the refresh interval).
    public static func isStale(priceTime: Date?, now: Date, refreshInterval: TimeInterval) -> Bool {
        guard let priceTime else { return true }
        if isOpen(at: now) { return now.timeIntervalSince(priceTime) > max(2 * refreshInterval, 3600) }
        return priceTime < lastClose(before: now).addingTimeInterval(-15 * 60)
    }

    // MARK: Two price updates a day (0.6.6)

    /// A trading day as `yyyy-MM-dd` in Frankfurt time (how daily closes are keyed).
    public static func dayID(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Whether a quote taken at `time` is the closing price (17:30 or later on a trading day).
    public static func isClosingPrice(at time: Date) -> Bool {
        guard isTradingDay(time) else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0) >= 17 * 60 + 30
    }

    /// The latest of the two update moments at or before `now`: 9:20 (Xetra
    /// has opened; prices are 15 minutes delayed) and 17:50 (after the
    /// close and the closing auction), on trading days.
    public static func latestPriceMoment(before now: Date) -> Date? {
        var day = now
        for _ in 0..<10 {
            if isTradingDay(day) {
                let open = calendar.date(bySettingHour: 9, minute: 20, second: 0, of: day)!
                let close = calendar.date(bySettingHour: 17, minute: 50, second: 0, of: day)!
                if close <= now { return close }
                if open <= now { return open }
            }
            day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: day))!
                .addingTimeInterval(23 * 3600 + 59 * 60)
        }
        return nil
    }

    /// True if prices were last fetched before the latest update moment, so
    /// each symbol is fetched at most twice a day.
    public static func needsPriceUpdate(lastFetch: Date?, now: Date) -> Bool {
        guard let lastFetch else { return true }
        guard let moment = latestPriceMoment(before: now) else { return false }
        return lastFetch < moment
    }

    /// A price is out of date when it is older than the latest update moment
    /// (with half an hour for the 15-minute delay).
    public static func isPriceStale(priceTime: Date?, now: Date) -> Bool {
        guard let priceTime else { return true }
        guard let moment = latestPriceMoment(before: now) else { return false }
        return priceTime < moment.addingTimeInterval(-30 * 60)
    }

    /// Whether the daily history has to be asked for: the first time, or
    /// when closes are missing. Today's close alone is not missing: the
    /// evening quote provides it.
    public static func needsHistory(lastDayID: String?, now: Date) -> Bool {
        guard let lastDayID else { return true }
        let close = lastClose(before: now)
        let closeDay = dayID(close)
        if lastDayID >= closeDay { return false }
        var before = calendar.date(byAdding: .day, value: -1, to: close)!
        for _ in 0..<10 where !isTradingDay(before) {
            before = calendar.date(byAdding: .day, value: -1, to: before)!
        }
        return !(closeDay == dayID(now) && lastDayID == dayID(before))
    }

    /// Whether to fetch a new price now.
    public static func shouldRefresh(priceTime: Date?, now: Date, refreshInterval: TimeInterval) -> Bool {
        guard let priceTime else { return true }
        if isOpen(at: now) { return now.timeIntervalSince(priceTime) >= refreshInterval }
        // Outside trading: only if we don't have the last close yet.
        return priceTime < lastClose(before: now)
    }
}

/// Gold, silver, platinum and palladium: weights, purity and value.
public enum Metal: String, CaseIterable, Sendable, Identifiable {
    case gold, silver, platinum, palladium

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }

    /// Grams in one troy ounce.
    public static let gramsPerTroyOunce = Decimal(string: "31.1034768")!

    /// EODHD spot symbols (price per troy ounce in US dollars).
    public var spotSymbol: String {
        switch self {
        case .gold: "XAUUSD.FOREX"
        case .silver: "XAGUSD.FOREX"
        case .platinum: "XPTUSD.FOREX"
        case .palladium: "XPDUSD.FOREX"
        }
    }

    /// Weight units for entering pieces.
    public enum Unit: String, CaseIterable, Sendable, Identifiable {
        case gram, kilogram, troyOunce
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .gram: "g"
            case .kilogram: "kg"
            case .troyOunce: "oz"
            }
        }
        public func grams(_ amount: Decimal) -> Decimal {
            switch self {
            case .gram: amount
            case .kilogram: amount * 1000
            case .troyOunce: amount * Metal.gramsPerTroyOunce
            }
        }
    }

    /// Common purities: 999.9 bars, 916.7 (22 ct, e.g. Krugerrand), 900 (old coins), 585 (14 ct).
    public static let finenessPresets: [Decimal] = [
        Decimal(string: "0.9999")!, Decimal(string: "0.999")!, Decimal(string: "0.9167")!,
        Decimal(string: "0.900")!, Decimal(string: "0.750")!, Decimal(string: "0.585")!,
    ]

    /// Pure metal in grams: weight of one piece × purity × pieces.
    public static func pureGrams(unitGrams: Decimal, fineness: Decimal, pieces: Decimal) -> Decimal {
        let purity = fineness > 0 && fineness <= 1 ? fineness : Decimal(string: "0.9999")!
        return unitGrams * purity * pieces
    }

    /// Price per gram from a price per troy ounce.
    public static func perGram(fromOunce price: Decimal) -> Decimal {
        (price / gramsPerTroyOunce).rounded(scale: 4)
    }

    /// When gold is updated: once after Xetra opens (9:00) and once after it
    /// closes (17:30) on trading days. True if the last price is older than
    /// the latest of those moments.
    public static func needsUpdate(lastUpdate: Date?, now: Date) -> Bool {
        guard let last = lastUpdate else { return true }
        guard let moment = latestUpdateMoment(before: now) else { return false }
        return last < moment
    }

    /// The latest market open or close at or before `now`.
    public static func latestUpdateMoment(before now: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketHours.timeZone
        var day = now
        for _ in 0..<10 {
            if MarketHours.isTradingDay(day) {
                let open = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)!
                let close = calendar.date(bySettingHour: 17, minute: 30, second: 0, of: day)!
                if close <= now { return close }
                if open <= now { return open }
            }
            day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: day))!
                .addingTimeInterval(23 * 3600 + 59 * 60)
        }
        return nil
    }
}

/// Returns over a period, for the investment chart.
public enum PeriodReturn {
    public struct Flow: Hashable, Sendable {
        public var date: Date
        /// Money you put in (positive) or took out (negative).
        public var amount: Decimal
        public init(date: Date, amount: Decimal) {
            self.date = date
            self.amount = amount
        }
    }

    /// Gain over the period with deposits and withdrawals taken out.
    public static func gain(startValue: Decimal, endValue: Decimal, flows: [Flow]) -> Decimal {
        endValue - startValue - flows.reduce(Decimal(0)) { $0 + $1.amount }
    }

    /// Money-weighted annual rate (XIRR) for a period that starts with
    /// `startValue` invested at `start`, has `flows` in between and is worth
    /// `endValue` at `end`. Nil when there's nothing to measure.
    public static func annualRate(start: Date, startValue: Decimal, flows: [Flow], end: Date, endValue: Decimal) -> Double? {
        // Cash flows from your side: putting money in is negative, the final value positive.
        var cash: [(years: Double, amount: Double)] = []
        if startValue > 0 { cash.append((0, -startValue.doubleValue)) }
        for flow in flows where flow.date >= start && flow.date <= end {
            cash.append((flow.date.timeIntervalSince(start) / (365.25 * 86_400), -flow.amount.doubleValue))
        }
        cash.append((end.timeIntervalSince(start) / (365.25 * 86_400), endValue.doubleValue))
        guard cash.contains(where: { $0.amount < 0 }), cash.contains(where: { $0.amount > 0 }),
              end.timeIntervalSince(start) > 86_400 / 2 else { return nil }

        func npv(_ rate: Double) -> Double {
            cash.reduce(0) { $0 + $1.amount / pow(1 + rate, $1.years) }
        }
        // Bisection on a wide bracket: robust for any sign pattern that has a root.
        var low = -0.9999, high = 100.0
        var fLow = npv(low), fHigh = npv(high)
        guard fLow.isFinite, fHigh.isFinite, fLow * fHigh < 0 else { return nil }
        for _ in 0..<200 {
            let mid = (low + high) / 2
            let fMid = npv(mid)
            if abs(fMid) < 1e-9 { return mid }
            if fLow * fMid < 0 { high = mid; fHigh = fMid } else { low = mid; fLow = fMid }
        }
        return (low + high) / 2
    }

    /// The money-weighted return for the period itself (not per year).
    public static func periodRate(start: Date, startValue: Decimal, flows: [Flow], end: Date, endValue: Decimal) -> Double? {
        guard let annual = annualRate(start: start, startValue: startValue, flows: flows, end: end, endValue: endValue) else { return nil }
        let years = end.timeIntervalSince(start) / (365.25 * 86_400)
        return pow(1 + annual, years) - 1
    }
}

/// Expected dividends, from how a holding has paid before.
public enum DividendForecast {
    public struct Payment: Hashable, Sendable {
        public var date: Date
        public var amount: Decimal
        public var perShare: Decimal
        public init(date: Date, amount: Decimal, perShare: Decimal) {
            self.date = date
            self.amount = amount
            self.perShare = perShare
        }
    }

    /// Days between payments: monthly, quarterly, twice a year or yearly,
    /// from the typical gap in the history. Nil with fewer than 2 payments.
    public static func interval(of dates: [Date]) -> Int? {
        let sorted = dates.sorted()
        guard sorted.count >= 2 else { return nil }
        let gaps = zip(sorted.dropFirst(), sorted).map { $0.timeIntervalSince($1) / 86_400 }.sorted()
        let median = gaps[gaps.count / 2]
        return [30, 91, 182, 365].min { abs(Double($0) - median) < abs(Double($1) - median) }
    }

    /// Payments expected after `now` for `months` months: the last amount per
    /// share × the shares held now, on the usual rhythm.
    public static func upcoming(history: [Payment], shares: Decimal, now: Date, months: Int = 12,
                                calendar: Calendar = .current) -> [Payment] {
        guard shares > 0, let last = history.max(by: { $0.date < $1.date }),
              let days = interval(of: history.map(\.date)) else { return [] }
        let end = calendar.date(byAdding: .month, value: months, to: now) ?? now
        var result: [Payment] = []
        var date = last.date
        for _ in 0..<60 {
            guard let next = calendar.date(byAdding: .day, value: days, to: date) else { break }
            date = next
            if date > end { break }
            if date > now {
                result.append(Payment(date: date, amount: (last.perShare * shares).rounded(scale: 2), perShare: last.perShare))
            }
        }
        return result
    }
}

/// An account's value and what was put in, day by day, worked out in one
/// pass over its events (instead of recalculating everything per day).
public struct PortfolioTimeline: Sendable {
    public struct Holding: Sendable {
        /// Share (or piece) changes: buys positive, sells negative.
        public var trades: [(date: Date, quantity: Decimal, price: Decimal)]
        /// Daily closes, oldest first (the date is any moment of that day).
        public var closes: [(date: Date, price: Decimal)]
        /// Value per unit of price: 1 for shares, pure grams per piece for metals.
        public var multiplier: Decimal
        /// Metals: before the first close, value with the earliest close.
        public var usesFirstCloseBefore: Bool

        public init(trades: [(date: Date, quantity: Decimal, price: Decimal)], closes: [(date: Date, price: Decimal)],
                    multiplier: Decimal = 1, usesFirstCloseBefore: Bool = false) {
            self.trades = trades.sorted { $0.date < $1.date }
            self.closes = closes.sorted { $0.date < $1.date }
            self.multiplier = multiplier
            self.usesFirstCloseBefore = usesFirstCloseBefore
        }
    }

    /// Money moving in the account's cash: deposits (also counted as put in),
    /// dividends, interest, buys (negative), sells.
    public struct CashEvent: Sendable {
        public var date: Date
        public var cash: Decimal
        public var putIn: Decimal
        public init(date: Date, cash: Decimal, putIn: Decimal = 0) {
            self.date = date
            self.cash = cash
            self.putIn = putIn
        }
    }

    public struct Point: Hashable, Sendable {
        public var date: Date
        public var value: Decimal
        public var putIn: Decimal
        public var profit: Decimal { value - putIn }

        public init(date: Date, value: Decimal, putIn: Decimal) {
            self.date = date
            self.value = value
            self.putIn = putIn
        }
    }

    public var holdings: [Holding]
    public var events: [CashEvent]
    /// Cash and put in before any event (opening balance and corrections).
    public var startingCash: Decimal
    public var startingPutIn: Decimal
    /// Whether cash counts in the value (not for metals).
    public var countsCash: Bool

    public init(holdings: [Holding], events: [CashEvent], startingCash: Decimal, startingPutIn: Decimal, countsCash: Bool = true) {
        self.holdings = holdings
        self.events = events.sorted { $0.date < $1.date }
        self.startingCash = startingCash
        self.startingPutIn = startingPutIn
        self.countsCash = countsCash
    }

    /// The last traded price after `trade`. A split (no price) divides the
    /// earlier one over the new number of shares.
    static func price(after trade: (date: Date, quantity: Decimal, price: Decimal), held: Decimal, last: Decimal?) -> Decimal? {
        guard trade.price == 0 else { return trade.price }
        guard let last, held > 0, held + trade.quantity > 0 else { return last }
        return (last * held / (held + trade.quantity)).rounded(scale: 4)
    }

    /// Value and put-in at the end of each date (dates oldest first).
    public func points(at dates: [Date]) -> [Point] {
        let dates = dates.sorted()
        var result: [Point] = []
        result.reserveCapacity(dates.count)
        var cash = startingCash
        var putIn = startingPutIn
        var eventIndex = 0
        var quantity = [Decimal](repeating: 0, count: holdings.count)
        var tradeIndex = [Int](repeating: 0, count: holdings.count)
        var closeIndex = [Int](repeating: 0, count: holdings.count)
        var lastTradePrice = [Decimal?](repeating: nil, count: holdings.count)

        for date in dates {
            while eventIndex < events.count, events[eventIndex].date <= date {
                cash += events[eventIndex].cash
                putIn += events[eventIndex].putIn
                eventIndex += 1
            }
            var value: Decimal = countsCash ? cash : 0
            for (h, holding) in holdings.enumerated() {
                while tradeIndex[h] < holding.trades.count, holding.trades[tradeIndex[h]].date <= date {
                    let trade = holding.trades[tradeIndex[h]]
                    lastTradePrice[h] = Self.price(after: trade, held: quantity[h], last: lastTradePrice[h])
                    quantity[h] += trade.quantity
                    tradeIndex[h] += 1
                }
                while closeIndex[h] < holding.closes.count, holding.closes[closeIndex[h]].date <= date {
                    closeIndex[h] += 1
                }
                guard quantity[h] > 0 else { continue }
                let price: Decimal?
                if closeIndex[h] > 0 {
                    price = holding.closes[closeIndex[h] - 1].price
                } else if holding.usesFirstCloseBefore {
                    price = holding.closes.first?.price
                } else {
                    price = lastTradePrice[h]
                }
                guard let price else { continue }
                value += (quantity[h] * holding.multiplier * price).rounded(scale: 2)
            }
            result.append(Point(date: date, value: value, putIn: putIn))
        }
        return result
    }
}
