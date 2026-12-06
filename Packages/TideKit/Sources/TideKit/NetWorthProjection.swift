import Foundation

/// Net worth ahead, from how much was kept each month (income minus
/// spending) in the past. A simple straight line with a widening range:
/// it doesn't guess investment growth, price changes or interest.
public enum NetWorthProjection {
    public struct Point: Hashable, Sendable {
        /// Months from now (0 = now).
        public var monthsAhead: Int
        public var expected: Decimal
        /// One typical month-to-month swing either side, growing with time.
        public var low: Decimal
        public var high: Decimal
    }

    public struct Result: Hashable, Sendable {
        /// Average kept per month (negative: spending more than income).
        public var monthlyChange: Decimal
        /// Typical swing of a single month around the average.
        public var monthlySpread: Decimal
        /// How many past months the average is based on.
        public var basedOnMonths: Int
        /// One point per month, from now (0) to the horizon.
        public var points: [Point]

        public var end: Point? { points.last }

        public func point(monthsAhead: Int) -> Point? {
            points.first { $0.monthsAhead == monthsAhead }
        }
    }

    /// - Parameters:
    ///   - current: net worth now.
    ///   - monthlyNet: income minus spending for past months (any order).
    ///     Months with nothing at all (before you started tracking) should
    ///     be left out by the caller.
    ///   - months: how far ahead.
    public static func project(current: Decimal, monthlyNet: [Decimal], months: Int) -> Result {
        let count = monthlyNet.count
        let average = count > 0 ? (monthlyNet.reduce(Decimal(0), +) / Decimal(count)).rounded(scale: 2) : 0
        var spread: Decimal = 0
        if count > 1 {
            let mean = average.doubleValue
            let variance = monthlyNet.map { pow($0.doubleValue - mean, 2) }.reduce(0, +) / Double(count - 1)
            spread = Decimal(variance.squareRoot()).rounded(scale: 2)
        }
        let horizon = max(0, months)
        let points = (0...horizon).map { ahead -> Point in
            let expected = current + average * Decimal(ahead)
            // Month-to-month swings partly cancel out: the range grows with √months.
            let range = Decimal(spread.doubleValue * Double(ahead).squareRoot()).rounded(scale: 2)
            return Point(monthsAhead: ahead, expected: expected, low: expected - range, high: expected + range)
        }
        return Result(monthlyChange: average, monthlySpread: spread, basedOnMonths: count, points: points)
    }

    /// Months until net worth reaches `target` at `monthlyChange` a month;
    /// 0 if already there, nil if it never will at this pace.
    public static func monthsToReach(_ target: Decimal, from current: Decimal, monthlyChange: Decimal) -> Int? {
        if current >= target { return 0 }
        guard monthlyChange > 0 else { return nil }
        let months = ((target - current) / monthlyChange).doubleValue
        return Int(months.rounded(.up))
    }

    /// The next round milestones above `current` (e.g. 25k, 50k, 100k…).
    public static func milestones(above current: Decimal, count: Int = 3) -> [Decimal] {
        let steps: [Decimal] = [1_000, 5_000, 10_000, 25_000, 50_000, 100_000, 250_000, 500_000,
                                1_000_000, 2_500_000, 5_000_000, 10_000_000]
        return Array(steps.filter { $0 > current }.prefix(count))
    }
}
