import Foundation

/// One buy or sell of a security.
public struct TradeRecord: Hashable, Sendable {
    public enum Side: String, Codable, Sendable { case buy, sell }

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
            }
        }
        return position
    }

    /// Shares held at the end of `date`.
    public static func quantity(of trades: [TradeRecord], at date: Date) -> Decimal {
        trades.filter { $0.date <= date }.reduce(Decimal(0)) { $0 + ($1.side == .buy ? $1.quantity : -$1.quantity) }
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

    /// Whether to fetch a new price now.
    public static func shouldRefresh(priceTime: Date?, now: Date, refreshInterval: TimeInterval) -> Bool {
        guard let priceTime else { return true }
        if isOpen(at: now) { return now.timeIntervalSince(priceTime) >= refreshInterval }
        // Outside trading: only if we don't have the last close yet.
        return priceTime < lastClose(before: now)
    }
}
