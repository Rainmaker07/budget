import Foundation

/// A parsed CSV file: a header row and data rows (RFC 4180 quoting).
public struct CSVTable: Hashable, Sendable {
    public var header: [String]
    public var rows: [[String]]

    public init(header: [String], rows: [[String]]) {
        self.header = header
        self.rows = rows
    }

    /// The column index for a header name, ignoring case and spacing.
    public func column(_ name: String) -> Int? {
        let wanted = Self.normalize(name)
        return header.firstIndex { Self.normalize($0) == wanted }
    }

    /// The first column whose header matches any of `names`.
    public func column(anyOf names: [String]) -> Int? {
        names.lazy.compactMap { column($0) }.first
    }

    public func value(_ row: [String], _ index: Int?) -> String? {
        guard let index, index < row.count else { return nil }
        let value = row[index].trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    static func normalize(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Parses CSV text. Detects `,` `;` or tab as the separator from the
    /// header line. Handles quotes, escaped quotes and newlines in quotes.
    public static func parse(_ text: String, separator: Character? = nil) -> CSVTable? {
        var text = text
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r" }
        let candidates: [Character] = [",", ";", "\t"]
        let separator = separator ?? candidates.max { lhs, rhs in
            firstLine.filter { $0 == lhs }.count < firstLine.filter { $0 == rhs }.count
        } ?? ","

        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = Array(text).makeIterator()
        var pending: Character? = nil

        func endRow() {
            row.append(field)
            field = ""
            if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
            row = []
        }

        while let char = pending ?? iterator.next() {
            pending = nil
            if inQuotes {
                if char == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" { field.append("\"") } else { inQuotes = false; pending = next }
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(char)
                }
            } else if char == "\"" {
                inQuotes = true
            } else if char == separator {
                row.append(field)
                field = ""
            } else if char == "\n" || char == "\r\n" {
                endRow()
            } else if char == "\r" {
                if let next = iterator.next(), next != "\n" { pending = next }
                endRow()
            } else {
                field.append(char)
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }

        guard let header = rows.first else { return nil }
        return CSVTable(header: header.map { $0.trimmingCharacters(in: .whitespaces) }, rows: Array(rows.dropFirst()))
    }

    /// Writes CSV text with `,` separators, quoting fields when needed.
    public static func write(header: [String], rows: [[String]]) -> String {
        func quote(_ field: String) -> String {
            guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return ([header] + rows).map { $0.map(quote).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }
}

/// Parsing dates and amounts as banks write them.
public enum CSVValue {
    /// Date formats tried in order, most specific first.
    public static let dateFormats = [
        "yyyy-MM-dd HH:mm:ssXXXXX", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss",
        "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "dd.MM.yyyy HH:mm", "dd.MM.yyyy", "dd.MM.yy", "dd/MM/yyyy", "MM/dd/yyyy", "d.M.yyyy",
    ]

    /// Parses a date, trying `format` first, then the common formats.
    public static func date(_ text: String, format: String? = nil, timeZone: TimeZone = .current) -> Date? {
        for candidate in ([format].compactMap { $0 } + dateFormats) {
            let parser = formatter(candidate, timeZone)
            if let date = parser.date(from: text.trimmingCharacters(in: .whitespaces)), isPlausible(date) { return date }
        }
        return nil
    }

    private static let formatterLock = NSLock()
    nonisolated(unsafe) private static var formatters: [String: DateFormatter] = [:]

    /// One formatter per format: building one for every row of a file is slow.
    private static func formatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        let key = "\(format)|\(timeZone.identifier)"
        if let held = formatters[key] { return held }
        let made = DateFormatter()
        made.locale = Locale(identifier: "en_US_POSIX")
        made.timeZone = timeZone
        made.dateFormat = format
        formatters[key] = made
        return made
    }

    /// "01.02.26" also fits "dd.MM.yyyy" as the year 26: not a bank date.
    private static func isPlausible(_ date: Date) -> Bool {
        Calendar(identifier: .gregorian).component(.year, from: date) >= 1900
    }

    /// A number from a file that writes plain decimals (Trading 212):
    /// "0.123" is a fraction, not one hundred and twenty-three.
    public static func plainDecimal(_ text: String) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let plain = !trimmed.isEmpty && trimmed.allSatisfy { $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-") }
            && trimmed.filter { $0 == "." }.count <= 1
        if plain, let value = Decimal(string: trimmed, locale: Locale(identifier: "en_US_POSIX")) { return value }
        return amount(text)
    }

    /// Finds the first date format that parses every sample.
    public static func detectDateFormat(_ samples: [String]) -> String? {
        let samples = samples.filter { !$0.isEmpty }.prefix(20)
        guard !samples.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return dateFormats.first { format in
            formatter.dateFormat = format
            return samples.allSatisfy { formatter.date(from: $0.trimmingCharacters(in: .whitespaces)).map(isPlausible) ?? false }
        }
    }

    /// Parses "-1.234,56", "1,234.56", "(12.50)", "12,5 €" or "+40". Signed.
    public static func amount(_ text: String) -> Decimal? {
        var text = text.trimmingCharacters(in: .whitespaces)
        var negative = false
        if text.hasPrefix("("), text.hasSuffix(")") { negative = true; text = String(text.dropFirst().dropLast()) }
        if text.contains("-") || text.contains("−") { negative.toggle() }
        let kept = text.filter { $0.isNumber || $0 == "," || $0 == "." }
        guard kept.contains(where: \.isNumber) else { return nil }
        var normalized = kept.filter(\.isNumber)
        if let last = kept.lastIndex(where: { $0 == "," || $0 == "." }) {
            let tail = kept[kept.index(after: last)...].filter(\.isNumber)
            let separators = kept.filter { $0 == "," || $0 == "." }
            // With both "," and "." the last one is the decimal point.
            // With one kind and exactly 3 digits after it, it's a thousands
            // separator ("1.234" = 1234); otherwise it's the decimal point.
            let isDecimal = Set(separators).count == 2 || (tail.count != 3 && !tail.isEmpty)
            if isDecimal {
                let whole = kept[..<last].filter(\.isNumber)
                normalized = (whole.isEmpty ? "0" : String(whole)) + "." + tail
            }
        }
        guard let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return negative ? -value : value
    }
}
