import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// European Central Bank reference rates: for each day, how many units of
/// each currency one euro buys. Published around 16:00 CET on working days.
public struct ECBRates: Hashable, Sendable {
    /// Day (start of day, UTC) → currency → units per 1 EUR.
    public private(set) var days: [Date: [CurrencyCode: Decimal]]
    /// The published days in order, so a date is found without looking at all.
    private var order: [Date]

    public init(days: [Date: [CurrencyCode: Decimal]]) {
        self.days = days
        order = days.keys.sorted()
    }

    public var latestDate: Date? { order.last }
    public var earliestDate: Date? { order.first }

    /// The published day a date uses: the latest on or before it, or the
    /// earliest there is if the date is older.
    func day(for date: Date) -> Date? {
        var low = 0, high = order.count
        while low < high {
            let middle = (low + high) / 2
            if order[middle] <= date { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? order[low - 1] : order.first
    }

    /// Whether the rates reach back to `date`. The ECB publishes nothing on
    /// weekends and holidays, so a few days' gap counts as reaching it.
    public func covers(_ date: Date) -> Bool {
        guard let earliestDate else { return false }
        return earliestDate <= date.addingTimeInterval(6 * 86_400)
    }

    /// Both sets of days; where a day is in both, `newer` counts.
    public func merging(_ newer: ECBRates) -> ECBRates {
        ECBRates(days: days.merging(newer.days) { _, new in new })
    }

    /// Only the days from `date` on.
    public func trimmed(from date: Date) -> ECBRates {
        ECBRates(days: days.filter { $0.key >= date })
    }

    /// The longest stretch without a published day (0 with fewer than two days).
    public var longestGap: TimeInterval {
        zip(order, order.dropFirst()).map { $1.timeIntervalSince($0) }.max() ?? 0
    }
    public var isEmpty: Bool { days.isEmpty }

    /// The rate from `from` to `to` on the latest published day on or before
    /// `date` (or the earliest day available if `date` is older).
    public func rate(from: CurrencyCode, to: CurrencyCode, on date: Date) -> ExchangeRate? {
        guard from != to else { return ExchangeRate(from: from, to: to, rate: 1, date: date) }
        guard let day = day(for: date),
              let table = days[day] else { return nil }
        func perEuro(_ code: CurrencyCode) -> Decimal? { code == .eur ? 1 : table[code] }
        guard let fromPerEuro = perEuro(from), let toPerEuro = perEuro(to), fromPerEuro > 0 else { return nil }
        return ExchangeRate(from: from, to: to, rate: (toPerEuro / fromPerEuro).rounded(scale: 6), date: day)
    }

    /// Parses the ECB XML feeds (`eurofxref-daily.xml`, `eurofxref-hist-90d.xml`,
    /// `eurofxref-hist.xml`).
    public static func parse(_ data: Data) -> ECBRates? {
        let delegate = ECBParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), !delegate.days.isEmpty else { return nil }
        return ECBRates(days: delegate.days)
    }

    public static let dailyURL = URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")!
    public static let ninetyDayURL = URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-hist-90d.xml")!
    /// Every working day since 1999.
    public static let historyURL = URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-hist.xml")!
}

private final class ECBParserDelegate: NSObject, XMLParserDelegate {
    var days: [Date: [CurrencyCode: Decimal]] = [:]
    private var currentDay: Date?

    nonisolated(unsafe) private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        guard elementName == "Cube" || elementName.hasSuffix(":Cube") else { return }
        if let time = attributes["time"] {
            currentDay = Self.dayFormatter.date(from: time)
        } else if let day = currentDay, let currency = attributes["currency"], let rateText = attributes["rate"],
                  let rate = Decimal(string: rateText, locale: Locale(identifier: "en_US_POSIX")), rate > 0 {
            days[day, default: [:]][CurrencyCode(currency)] = rate
        }
    }
}

/// Kept on the device as a small JSON file: day → currency → units per euro.
extension ECBRates: Codable {
    public init(from decoder: Decoder) throws {
        let stored = try decoder.singleValueContainer().decode([String: [String: String]].self)
        var days: [Date: [CurrencyCode: Decimal]] = [:]
        for (day, table) in stored {
            guard let seconds = TimeInterval(day) else { continue }
            days[Date(timeIntervalSince1970: seconds)] = Dictionary(uniqueKeysWithValues: table.compactMap { code, text in
                Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")).map { (CurrencyCode(code), $0) }
            })
        }
        self.init(days: days)
    }

    public func encode(to encoder: Encoder) throws {
        let stored = Dictionary(uniqueKeysWithValues: days.map { day, table in
            (String(Int(day.timeIntervalSince1970)),
             Dictionary(uniqueKeysWithValues: table.map { ($0.key.rawValue, "\($0.value)") }))
        })
        var container = encoder.singleValueContainer()
        try container.encode(stored)
    }
}
