import Foundation

/// Countries (ISO 3166-1 alpha-2 codes like "DE", "IN") for where money was spent.
public enum Country {
    /// 🇩🇪 for "DE".
    public static func flag(_ code: String) -> String {
        let base: UInt32 = 127_397
        return code.uppercased().unicodeScalars.compactMap { UnicodeScalar(base + $0.value) }
            .map { String($0) }.joined()
    }

    public static func name(_ code: String, locale: Locale = .current) -> String {
        locale.localizedString(forRegionCode: code.uppercased()) ?? code.uppercased()
    }

    /// All countries, sorted by localized name.
    public static func all(locale: Locale = .current) -> [String] {
        Locale.Region.isoRegions
            .map(\.identifier)
            .filter { $0.count == 2 && $0.allSatisfy(\.isLetter) }
            .sorted { name($0, locale: locale) < name($1, locale: locale) }
    }

    /// Number of countries used for "% of the world" (UN members).
    public static let worldCount = 195

    /// The country a currency most likely means. Nil for currencies used in
    /// many countries (EUR, XOF…), where the last-used country is a better guess.
    public static func forCurrency(_ currency: CurrencyCode) -> String? {
        currencyCountries[currency.rawValue]
    }

    static let currencyCountries: [String: String] = [
        "USD": "US", "GBP": "GB", "CHF": "CH", "SEK": "SE", "DKK": "DK", "NOK": "NO", "PLN": "PL",
        "CZK": "CZ", "HUF": "HU", "RON": "RO", "BGN": "BG", "ISK": "IS", "TRY": "TR", "JPY": "JP",
        "CNY": "CN", "HKD": "HK", "KRW": "KR", "INR": "IN", "IDR": "ID", "THB": "TH", "VND": "VN",
        "MYR": "MY", "SGD": "SG", "PHP": "PH", "AUD": "AU", "NZD": "NZ", "CAD": "CA", "MXN": "MX",
        "BRL": "BR", "ARS": "AR", "CLP": "CL", "COP": "CO", "PEN": "PE", "ZAR": "ZA", "EGP": "EG",
        "MAD": "MA", "AED": "AE", "SAR": "SA", "QAR": "QA", "ILS": "IL", "JOD": "JO", "LKR": "LK",
        "NPR": "NP", "PKR": "PK", "BDT": "BD", "KES": "KE", "TZS": "TZ", "GEL": "GE", "UAH": "UA",
        "RSD": "RS", "BAM": "BA", "MKD": "MK", "ALL": "AL", "TWD": "TW",
    ]

    /// Picks a country for a new transaction: the place's country, else the
    /// currency's, else the last one used, else home.
    public static func suggest(placeCountry: String?, currency: CurrencyCode, home: String,
                               homeCurrency: CurrencyCode, lastUsed: String?) -> String {
        if let placeCountry { return placeCountry }
        if currency != homeCurrency, let byCurrency = forCurrency(currency) { return byCurrency }
        if currency != homeCurrency, let lastUsed { return lastUsed }
        return home
    }
}

/// A trip: consecutive days of spending outside the home country.
public struct DetectedTrip: Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var countries: [String]
    public var total: Decimal

    /// Groups foreign spending into trips. Days within `maxGap` days of each
    /// other belong to the same trip.
    public static func detect(_ spending: [(date: Date, country: String, amount: Decimal)], home: String,
                              maxGap: Int = 3, calendar: Calendar = .current) -> [DetectedTrip] {
        let abroad = spending.filter { $0.country.uppercased() != home.uppercased() }.sorted { $0.date < $1.date }
        var trips: [DetectedTrip] = []
        for item in abroad {
            if var last = trips.last,
               let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: last.end),
                                                 to: calendar.startOfDay(for: item.date)).day,
               gap <= maxGap {
                last.end = item.date
                last.total += item.amount
                if !last.countries.contains(item.country) { last.countries.append(item.country) }
                trips[trips.count - 1] = last
            } else {
                trips.append(DetectedTrip(start: item.date, end: item.date, countries: [item.country], total: item.amount))
            }
        }
        return trips
    }
}

/// Cumulative spending by day of month, for "this month vs last month".
public enum SpendingComparison {
    /// Running totals for days 1...daysInMonth from (date, amount) pairs in one month.
    public static func cumulative(_ items: [(date: Date, amount: Decimal)], month: MonthKey,
                                  calendar: Calendar = .current) -> [Decimal] {
        let days = month.numberOfDays(calendar: calendar)
        var daily = Array(repeating: Decimal(0), count: days)
        for item in items {
            let day = month.dayIndex(of: item.date, calendar: calendar)
            guard (1...days).contains(day), MonthKey(date: item.date, calendar: calendar) == month else { continue }
            daily[day - 1] += item.amount
        }
        var running: Decimal = 0
        return daily.map { running += $0; return running }
    }

    /// The running total on `day`, using the month's last day if it's shorter
    /// (day 31 of a 30-day month reads day 30).
    public static func total(_ series: [Decimal], onDay day: Int) -> Decimal {
        guard !series.isEmpty, day > 0 else { return 0 }
        return series[min(day, series.count) - 1]
    }

    /// Average of several cumulative series, day by day (for "average of the
    /// last 3 months"). Shorter months repeat their last value.
    public static func average(_ series: [[Decimal]], days: Int) -> [Decimal] {
        guard !series.isEmpty else { return Array(repeating: 0, count: days) }
        return (1...max(1, days)).map { day in
            series.reduce(Decimal(0)) { $0 + total($1, onDay: day) } / Decimal(series.count)
        }
    }
}
