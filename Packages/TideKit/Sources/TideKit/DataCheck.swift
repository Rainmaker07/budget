import Foundation

/// The arithmetic behind "Check my data".
public enum DataCheckMath {
    /// How far off a price or quantity is that was read without its decimal
    /// point: "103.375" as 103375 is 1000 times too big. Nil when `value`
    /// is within an ordinary range of `reference`.
    public static func misreadFactor(_ value: Decimal, reference: Decimal) -> Decimal? {
        guard value > 0, reference > 0 else { return nil }
        let ratio = (value / reference).doubleValue
        guard ratio >= 80 else { return nil }
        let power = min(6, max(2, Int(log10(ratio).rounded())))
        return pow(Decimal(10), power)
    }

    public static func median(_ values: [Decimal]) -> Decimal? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}
