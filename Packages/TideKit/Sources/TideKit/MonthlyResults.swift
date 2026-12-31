import Foundation

extension PortfolioTimeline {
    /// Each holding's value at the end of `date` (same pricing as `points(at:)`).
    public func holdingValues(at date: Date) -> [Decimal] {
        holdings.map { holding in
            var quantity: Decimal = 0
            var lastTradePrice: Decimal?
            for trade in holding.trades where trade.date <= date {
                lastTradePrice = Self.price(after: trade, held: quantity, last: lastTradePrice)
                quantity += trade.quantity
            }
            guard quantity > 0 else { return 0 }
            let close = holding.closes.last { $0.date <= date }?.price
            let price = close ?? (holding.usesFirstCloseBefore ? holding.closes.first?.price : lastTradePrice)
            guard let price else { return 0 }
            return (quantity * holding.multiplier * price).rounded(scale: 2)
        }
    }

    /// Each holding's gain between two moments: value change, minus what
    /// was bought, plus what was sold in between (dividends not included).
    public func holdingProfits(from start: Date, to end: Date) -> [Decimal] {
        let before = holdingValues(at: start)
        let after = holdingValues(at: end)
        return holdings.indices.map { h in
            let flows = holdings[h].trades.filter { $0.date > start && $0.date <= end }
                .reduce(Decimal(0)) { $0 + $1.quantity * $1.price * holdings[h].multiplier }
            return (after[h] - before[h] - flows).rounded(scale: 2)
        }
    }
}

/// Investment profit and loss per month: how much the value changed, not
/// counting money you put in or took out. Dividends and interest count.
public enum MonthlyResults {
    public struct Month: Hashable, Sendable, Identifiable {
        public var month: MonthKey
        public var startValue: Decimal
        public var endValue: Decimal
        /// Money put in during the month (negative = taken out).
        public var putIn: Decimal
        public var id: String { month.id }

        public var profit: Decimal { endValue - startValue - putIn }

        /// Profit as a share of what was invested during the month (start
        /// value plus money added); nil when nothing was invested.
        public var rate: Double? {
            let base = startValue + max(putIn, 0)
            guard base > 0 else { return nil }
            return profit.doubleValue / base.doubleValue
        }

        public init(month: MonthKey, startValue: Decimal, endValue: Decimal, putIn: Decimal) {
            self.month = month
            self.startValue = startValue
            self.endValue = endValue
            self.putIn = putIn
        }
    }

    /// The moments to evaluate: the end of the month before `first`, then the
    /// end of each month up to `last` (the current month ends at `now`).
    public static func boundaries(first: MonthKey, last: MonthKey, now: Date, calendar: Calendar = .current) -> [Date] {
        var dates = [first.firstDay(calendar: calendar).addingTimeInterval(-1)]
        var month = first
        while month <= last {
            dates.append(min(month.next.firstDay(calendar: calendar).addingTimeInterval(-1), now))
            month = month.next
        }
        return dates
    }

    /// Months from points at `boundaries` (one more point than months).
    public static func months(_ points: [PortfolioTimeline.Point], first: MonthKey) -> [Month] {
        guard points.count > 1 else { return [] }
        return (1..<points.count).map { index in
            Month(month: first.adding(months: index - 1), startValue: points[index - 1].value, endValue: points[index].value,
                  putIn: points[index].putIn - points[index - 1].putIn)
        }
    }

    /// Adds up several accounts' months (same months in each).
    public static func combine(_ accounts: [[Month]]) -> [Month] {
        guard let first = accounts.first else { return [] }
        return first.indices.map { index in
            accounts.reduce(Month(month: first[index].month, startValue: 0, endValue: 0, putIn: 0)) { total, months in
                guard index < months.count else { return total }
                return Month(month: total.month, startValue: total.startValue + months[index].startValue,
                             endValue: total.endValue + months[index].endValue, putIn: total.putIn + months[index].putIn)
            }
        }
    }

    public struct Year: Hashable, Sendable, Identifiable {
        public var year: Int
        public var profit: Decimal
        public var months: [Month]
        public var id: Int { year }
    }

    /// Months grouped by year, newest year first.
    public static func years(_ months: [Month]) -> [Year] {
        Dictionary(grouping: months, by: \.month.year)
            .map { Year(year: $0.key, profit: $0.value.reduce(Decimal(0)) { $0 + $1.profit }, months: $0.value.sorted { $0.month > $1.month }) }
            .sorted { $0.year > $1.year }
    }
}
