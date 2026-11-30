import Foundation

/// What Tide reads from a scanned receipt: the total, date, shop and currency.
public struct ReceiptDetails: Equatable, Sendable {
    public var total: Decimal?
    public var currency: CurrencyCode?
    public var date: Date?
    public var merchant: String?

    public init(total: Decimal? = nil, currency: CurrencyCode? = nil, date: Date? = nil, merchant: String? = nil) {
        self.total = total
        self.currency = currency
        self.date = date
        self.merchant = merchant
    }
}

/// Reads recognized receipt text (lines, top to bottom). German and English
/// receipts: "SUMME", "Gesamt", "Total", "Zu zahlen"…
public enum ReceiptParser {
    static let totalWords = ["zu zahlen", "gesamtbetrag", "endbetrag", "zahlbetrag", "gesamtsumme", "summe", "gesamt",
                             "grand total", "amount due", "total", "betrag", "to pay", "balance due"]
    static let notTotalWords = ["zwischensumme", "subtotal", "sub total", "mwst", "ust", "netto", "steuer", "tax", "vat",
                                "rückgeld", "rueckgeld", "change", "gegeben", "tip", "trinkgeld", "rabatt", "discount", "pfand"]
    static let notMerchantWords = ["kassenbon", "beleg", "rechnung", "receipt", "invoice", "quittung", "tel", "fax", "www",
                                   "http", "ust-id", "steuer", "str.", "straße", "strasse", "filiale", "kasse", "datum", "uhrzeit",
                                   "willkommen", "welcome", "bon-nr", "@"]

    public static func parse(_ lines: [String], calendar: Calendar = .current) -> ReceiptDetails {
        let cleaned = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return ReceiptDetails(total: total(in: cleaned), currency: currency(in: cleaned),
                              date: date(in: cleaned, calendar: calendar), merchant: merchant(in: cleaned))
    }

    // MARK: Total

    static func total(in lines: [String]) -> Decimal? {
        for word in totalWords {
            for (index, line) in lines.enumerated() {
                let lower = line.lowercased()
                guard lower.contains(word), !notTotalWords.contains(where: { lower.contains($0) }) else { continue }
                if let amount = amounts(in: line).last { return amount }
                // The amount is often on the next line (two-column receipts).
                if index + 1 < lines.count, let amount = amounts(in: lines[index + 1]).first { return amount }
            }
        }
        // No keyword: the largest amount with cents.
        return lines.flatMap { amounts(in: $0) }.max()
    }

    /// Money amounts in a line: "12,34", "1.234,56", "1,234.56", "12.34 €", "-3,00".
    public static func amounts(in line: String) -> [Decimal] {
        let pattern = #"(?<![\d.,])(\d{1,3}(?:[.,\s]\d{3})*|\d+)[.,](\d{2})(?![\d])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(line.startIndex..., in: line)
        return regex.matches(in: line, range: range).compactMap { match in
            guard let whole = Range(match.range(at: 1), in: line), let cents = Range(match.range(at: 2), in: line) else { return nil }
            let digits = line[whole].filter(\.isNumber)
            return Decimal(string: "\(digits).\(line[cents])", locale: Locale(identifier: "en_US_POSIX"))
        }
    }

    // MARK: Currency

    static func currency(in lines: [String]) -> CurrencyCode? {
        let text = lines.joined(separator: " ")
        let upper = text.uppercased()
        if text.contains("€") || upper.contains("EUR") { return .eur }
        if text.contains("£") || upper.contains("GBP") { return CurrencyCode("GBP") }
        if upper.contains("CHF") { return CurrencyCode("CHF") }
        if upper.contains("USD") || text.contains("$") { return .usd }
        if upper.contains("INR") || text.contains("₹") { return CurrencyCode("INR") }
        return nil
    }

    // MARK: Date

    static func date(in lines: [String], calendar: Calendar) -> Date? {
        let patterns: [(String, (Int, Int, Int))] = [
            (#"(\d{1,2})\.(\d{1,2})\.(\d{4})"#, (1, 2, 3)),
            (#"(\d{4})-(\d{2})-(\d{2})"#, (3, 2, 1)),
            (#"(\d{1,2})/(\d{1,2})/(\d{4})"#, (1, 2, 3)),
            (#"(\d{1,2})\.(\d{1,2})\.(\d{2})(?!\d)"#, (1, 2, 3)),
        ]
        for line in lines {
            for (pattern, order) in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern),
                      let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
                func part(_ i: Int) -> Int? { Range(match.range(at: i), in: line).flatMap { Int(line[$0]) } }
                guard let day = part(order.0), let month = part(order.1), var year = part(order.2),
                      (1...31).contains(day), (1...12).contains(month) else { continue }
                if year < 100 { year += 2000 }
                var components = DateComponents(year: year, month: month, day: day, hour: 12)
                if let time = self.time(in: line) {
                    components.hour = time.hour
                    components.minute = time.minute
                }
                if let date = calendar.date(from: components) { return date }
            }
        }
        return nil
    }

    static func time(in line: String) -> (hour: Int, minute: Int)? {
        guard let regex = try? NSRegularExpression(pattern: #"(?<!\d)([01]?\d|2[0-3]):([0-5]\d)(?!\d)"#),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let h = Range(match.range(at: 1), in: line), let m = Range(match.range(at: 2), in: line),
              let hour = Int(line[h]), let minute = Int(line[m]) else { return nil }
        return (hour, minute)
    }

    // MARK: Shop

    static func merchant(in lines: [String]) -> String? {
        for line in lines.prefix(6) {
            let lower = line.lowercased()
            let letters = line.filter(\.isLetter).count
            let digits = line.filter(\.isNumber).count
            guard letters >= 3, digits <= letters / 2, !notMerchantWords.contains(where: { lower.contains($0) }),
                  amounts(in: line).isEmpty else { continue }
            return line.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
        }
        return nil
    }
}
