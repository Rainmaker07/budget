import Foundation

/// The state behind Tide's number pad. Builds an amount key by key,
/// respecting the currency's number of decimal places.
public struct AmountInput: Hashable, Sendable {
    public private(set) var integerDigits: String = ""
    public private(set) var fractionDigits: String = ""
    public private(set) var hasSeparator = false
    public var maxFractionDigits: Int
    /// Card-terminal style: every digit pushes in from the right, so typing
    /// 8 gives 0.08 and 8 5 0 gives 8.50. No decimal key.
    public private(set) var centsFirst = false
    /// All digits typed in cents-first mode, without leading zeros.
    public private(set) var centDigits: String = ""
    public static let maxIntegerDigits = 9

    public init(maxFractionDigits: Int = 2, centsFirst: Bool = false) {
        self.maxFractionDigits = maxFractionDigits
        self.centsFirst = centsFirst && maxFractionDigits > 0
    }

    public init(currency: CurrencyCode, centsFirst: Bool = false) {
        self.init(maxFractionDigits: currency.fractionDigits, centsFirst: centsFirst)
    }

    /// Starts from an existing amount (editing a transaction): 42.1 → "42.10".
    public init(value: Decimal, currency: CurrencyCode, centsFirst: Bool = false) {
        self.init(maxFractionDigits: currency.fractionDigits, centsFirst: centsFirst)
        if self.centsFirst {
            setCentsValue(value)
            return
        }
        let digits = currency.fractionDigits
        let rounded = abs(value.doubleValue) < 1e-12 ? Decimal(0) : value.rounded(scale: digits)
        guard rounded > 0 else { return }
        let text = NSDecimalNumber(decimal: rounded).description(withLocale: Locale(identifier: "en_US_POSIX"))
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        integerDigits = String(parts[0].prefix(Self.maxIntegerDigits))
        if parts.count > 1, digits > 0 {
            hasSeparator = true
            fractionDigits = String(parts[1].prefix(digits)).padding(toLength: digits, withPad: "0", startingAt: 0)
        }
    }

    public enum Key: Hashable, Sendable {
        case digit(Int)
        case separator
        case delete
    }

    /// Whether the number pad should show a decimal key.
    public var showsSeparatorKey: Bool { !centsFirst && maxFractionDigits > 0 }

    private var centsScale: Decimal {
        var scale: Decimal = 1
        for _ in 0..<maxFractionDigits { scale *= 10 }
        return scale
    }

    private mutating func setCentsValue(_ value: Decimal) {
        let minor = (max(0, value) * centsScale).rounded(scale: 0)
        let text = NSDecimalNumber(decimal: minor).stringValue
        centDigits = text == "0" ? "" : String(text.prefix(Self.maxIntegerDigits + maxFractionDigits))
    }

    public mutating func press(_ key: Key) {
        if centsFirst {
            switch key {
            case .digit(let digit):
                precondition((0...9).contains(digit))
                guard centDigits.count < Self.maxIntegerDigits + maxFractionDigits else { return }
                if digit == 0, centDigits.isEmpty { return }
                centDigits.append(String(digit))
            case .separator:
                return
            case .delete:
                if !centDigits.isEmpty { centDigits.removeLast() }
            }
            return
        }
        switch key {
        case .digit(let digit):
            precondition((0...9).contains(digit))
            if hasSeparator {
                guard fractionDigits.count < maxFractionDigits else { return }
                fractionDigits.append(String(digit))
            } else {
                guard integerDigits.count < Self.maxIntegerDigits else { return }
                if integerDigits == "0" { integerDigits = "" }
                if digit == 0, integerDigits.isEmpty {
                    integerDigits = "0"
                } else {
                    integerDigits.append(String(digit))
                }
            }
        case .separator:
            guard !hasSeparator, maxFractionDigits > 0 else { return }
            hasSeparator = true
            if integerDigits.isEmpty { integerDigits = "0" }
        case .delete:
            if !fractionDigits.isEmpty {
                fractionDigits.removeLast()
            } else if hasSeparator {
                hasSeparator = false
            } else if !integerDigits.isEmpty {
                integerDigits.removeLast()
            }
        }
    }

    /// Changes the allowed decimal places (e.g. switching EUR → JPY),
    /// trimming extra digits.
    public mutating func setMaxFractionDigits(_ digits: Int) {
        if centsFirst {
            let current = value
            maxFractionDigits = digits
            if digits == 0 { centsFirst = false; integerDigits = NSDecimalNumber(decimal: current.rounded(scale: 0)).stringValue; if integerDigits == "0" { integerDigits = "" }; centDigits = ""; return }
            setCentsValue(current)
            return
        }
        maxFractionDigits = digits
        if fractionDigits.count > digits { fractionDigits = String(fractionDigits.prefix(digits)) }
        if digits == 0 { hasSeparator = false }
    }

    public mutating func clear() {
        centDigits = ""
        integerDigits = ""
        fractionDigits = ""
        hasSeparator = false
    }

    public var isEmpty: Bool {
        centsFirst ? centDigits.isEmpty : integerDigits.isEmpty && fractionDigits.isEmpty
    }

    public var value: Decimal {
        if centsFirst {
            guard let minor = Decimal(string: centDigits.isEmpty ? "0" : centDigits) else { return 0 }
            return minor / centsScale
        }
        let text = (integerDigits.isEmpty ? "0" : integerDigits) + (fractionDigits.isEmpty ? "" : "." + fractionDigits)
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) ?? 0
    }

    /// Text as typed, using the locale's decimal separator ("12,5").
    public func displayText(locale: Locale = .current) -> String {
        let separator = locale.decimalSeparator ?? "."
        let grouping = locale.groupingSeparator ?? ""
        var integerDigits = self.integerDigits
        var fractionDigits = self.fractionDigits
        var hasSeparator = self.hasSeparator
        if centsFirst {
            let padded = String(repeating: "0", count: max(0, maxFractionDigits + 1 - centDigits.count)) + centDigits
            integerDigits = String(padded.dropLast(maxFractionDigits))
            fractionDigits = String(padded.suffix(maxFractionDigits))
            hasSeparator = true
        }
        var integer = integerDigits.isEmpty ? "0" : integerDigits
        if integer.count > 3, !grouping.isEmpty {
            var grouped = ""
            for (index, char) in integer.reversed().enumerated() {
                if index > 0, index % 3 == 0 { grouped.append(contentsOf: grouping.reversed()) }
                grouped.append(char)
            }
            integer = String(grouped.reversed())
        }
        return hasSeparator ? integer + separator + fractionDigits : integer
    }
}
