import Foundation

/// A special RevPoints rate: for one person, one place, or one person at one place.
public struct PointsRule: Hashable, Sendable {
    public var member: String?
    public var place: String?
    /// Points per 1 unit of the home currency.
    public var pointsPerEuro: Decimal

    public init(member: String? = nil, place: String? = nil, pointsPerEuro: Decimal) {
        self.member = member
        self.place = place
        self.pointsPerEuro = pointsPerEuro
    }
}

/// RevPoints rates and amounts. Points keep decimals, as Revolut shows them.
public enum RevPoints {
    /// The rate for a transaction. The most specific rule wins: the person at
    /// the place, then the place, then the person, then the account's rate.
    public static func rate(account: Decimal, rules: [PointsRule], member: String?, place: String?) -> Decimal {
        if let place, let member,
           let rule = rules.first(where: { $0.place == place && $0.member == member }) { return rule.pointsPerEuro }
        if let place, let rule = rules.first(where: { $0.place == place && $0.member == nil }) { return rule.pointsPerEuro }
        if let member, let rule = rules.first(where: { $0.member == member && $0.place == nil }) { return rule.pointsPerEuro }
        return account
    }

    /// Points for spending `amount` at `rate`, cut to two decimals like
    /// Revolut (15,45 € at 1 per 2 € = 7,725 → 7,72).
    public static func points(for amount: Decimal, rate: Decimal) -> Decimal {
        guard amount > 0, rate > 0 else { return 0 }
        // A hair added first so repeating rates (1 per 3 € = 0,333…) don't
        // lose a cent: 9 € × 0,333… is 3 points, not 2,99.
        let tiny = Decimal(sign: .plus, exponent: -9, significand: 1)
        return (amount * rate + tiny).rounded(scale: 2, mode: .down)
    }

    /// "1 point per 10 €" or "3 points per 1 €".
    public static func describe(_ rate: Decimal, currencySymbol: String = "€") -> String {
        guard rate > 0 else { return "No points" }
        let parts = parts(of: rate)
        let points = format(parts.points)
        return "\(points) \(parts.points == 1 ? "point" : "points") per \(format(parts.euros)) \(currencySymbol)"
    }

    /// How a rate reads: below 1 point per euro as "1 per X", else "X per 1".
    public static func parts(of rate: Decimal) -> (points: Decimal, euros: Decimal) {
        guard rate > 0 else { return (0, 1) }
        if rate < 1 { return (1, (1 / rate).rounded(scale: 2)) }
        return (rate.rounded(scale: 4), 1)
    }

    /// Points per euro from "`points` per `euros`".
    public static func rate(points: Decimal, per euros: Decimal) -> Decimal? {
        guard points > 0, euros > 0 else { return nil }
        return points / euros
    }

    /// "1,99" style text for an amount of points.
    public static func format(_ points: Decimal, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(decimal: points)) ?? "\(points)"
    }

    /// Reads "1,99", "1.99" or "12" as points.
    public static func parse(_ text: String) -> Decimal? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isNumber || $0 == "." }),
              cleaned.filter({ $0 == "." }).count <= 1 else { return nil }
        return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
    }
}
