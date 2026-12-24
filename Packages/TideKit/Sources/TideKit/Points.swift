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
        points.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }

    /// The same without thousands separators, to fill in a text field that
    /// `parse` reads again.
    public static func editText(_ points: Decimal, locale: Locale = .current) -> String {
        points.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(locale))
    }

    /// Reads "1,99", "1.99", "12" or "1.234,5" as points.
    public static func parse(_ text: String) -> Decimal? {
        var cleaned = text.trimmingCharacters(in: .whitespaces)
        // With both separators the last one is the decimal point.
        if let last = cleaned.last(where: { $0 == "." || $0 == "," }), cleaned.contains("."), cleaned.contains(",") {
            cleaned.removeAll { $0 == (last == "," ? "." : ",") }
        }
        cleaned = cleaned.replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isNumber || $0 == "." }),
              cleaned.filter({ $0 == "." }).count <= 1 else { return nil }
        return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// What RevPoints buy at a shop: vouchers of fixed euro values at a points
/// price per euro (Amazon: 140 points per 1 €).
public enum RevRewards {
    public struct Voucher: Hashable, Sendable, Identifiable {
        public var amount: Decimal
        public var points: Decimal
        /// Points still needed (0 when it's affordable).
        public var missing: Decimal
        public var id: Decimal { amount }
        public var isAffordable: Bool { missing == 0 }
    }

    public static let defaultAmounts: [Decimal] = [5, 10, 15, 25, 50, 100]
    public static let defaultPointsPerEuro: Decimal = 140

    public static func cost(of amount: Decimal, pointsPerEuro: Decimal) -> Decimal {
        amount * pointsPerEuro
    }

    public static func vouchers(amounts: [Decimal], pointsPerEuro: Decimal, balance: Decimal) -> [Voucher] {
        amounts.sorted().map { amount in
            let points = cost(of: amount, pointsPerEuro: pointsPerEuro)
            return Voucher(amount: amount, points: points, missing: max(0, points - max(0, balance)))
        }
    }

    /// The biggest voucher the balance pays for.
    public static func best(_ vouchers: [Voucher]) -> Voucher? {
        vouchers.filter(\.isAffordable).max { $0.amount < $1.amount }
    }

    /// What the balance is worth in euros at a shop, cut to cents.
    public static func worth(_ balance: Decimal, pointsPerEuro: Decimal) -> Decimal {
        guard balance > 0, pointsPerEuro > 0 else { return 0 }
        return (balance / pointsPerEuro).rounded(scale: 2, mode: .down)
    }
}
