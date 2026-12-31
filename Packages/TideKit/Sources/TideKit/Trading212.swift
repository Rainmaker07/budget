import Foundation

/// Reads Trading 212 "History" CSV exports. Columns are matched by name
/// because Trading 212 renames and adds columns over time.
public enum Trading212 {
    public enum EventKind: String, Sendable {
        case buy, sell, dividend, interest, deposit, withdrawal
        /// A stock split: `quantity` is the change in shares (negative for a
        /// reverse split); no money moves.
        case split
    }

    public struct Event: Hashable, Sendable, Identifiable {
        public var id: String
        public var kind: EventKind
        public var date: Date
        public var isin: String?
        public var ticker: String?
        public var name: String?
        public var quantity: Decimal?
        public var pricePerShare: Decimal?
        public var priceCurrency: CurrencyCode?
        /// In the account currency: Net Total when present, else Gross Total.
        public var total: Decimal
        public var currency: CurrencyCode
        /// Withholding tax on dividends, if any.
        public var taxes: Decimal?
        public var note: String?
    }

    public struct Skipped: Hashable, Sendable {
        public var row: Int
        public var action: String
        public var reason: String
    }

    public struct Result: Sendable {
        public var events: [Event]
        public var skipped: [Skipped]
    }

    public static func isExport(_ table: CSVTable) -> Bool {
        table.column("Action") != nil && table.column(anyOf: ["Time (UTC)", "Time"]) != nil && table.column("ID") != nil
    }

    public static func kind(forAction action: String) -> EventKind? {
        let lower = action.lowercased()
        if lower.contains("split") { return .split }
        if lower.contains("buy") { return .buy }
        if lower.contains("sell") { return .sell }
        if lower.hasPrefix("dividend") { return .dividend }
        if lower.contains("interest") { return .interest }
        if lower.contains("deposit") { return .deposit }
        if lower.contains("withdraw") { return .withdrawal }
        return nil
    }

    public static func parse(_ table: CSVTable) -> Result {
        let action = table.column("Action")
        let time = table.column(anyOf: ["Time (UTC)", "Time"])
        let isin = table.column("ISIN")
        let ticker = table.column("Ticker")
        let name = table.column("Name")
        let notes = table.column("Notes")
        let id = table.column("ID")
        let shares = table.column("No. of shares")
        let price = table.column("Price / share")
        let priceCurrency = table.column("Currency (Price / share)")
        let gross = table.column(anyOf: ["Gross Total", "Total"])
        let grossCurrency = table.column(anyOf: ["Currency (Gross Total)", "Currency (Total)"])
        let net = table.column("Net Total")
        let netCurrency = table.column("Currency (Net Total)")
        let taxes = table.column(anyOf: ["Taxes", "Withholding tax"])
        let utc = TimeZone(identifier: "UTC")!

        var events: [Event] = []
        var skipped: [Skipped] = []
        // A split comes as two rows: the old shares closed, the new ones opened.
        var splits: [String: (row: Int, action: String, event: Event, opened: Decimal?, closed: Decimal?)] = [:]
        for (index, row) in table.rows.enumerated() {
            let actionText = table.value(row, action) ?? ""
            guard let kind = Self.kind(forAction: actionText) else {
                skipped.append(Skipped(row: index + 2, action: actionText, reason: "Not a buy, sell, dividend, interest or transfer"))
                continue
            }
            guard let timeText = table.value(row, time), let date = CSVValue.date(timeText, timeZone: utc) else {
                skipped.append(Skipped(row: index + 2, action: actionText, reason: "Missing date"))
                continue
            }
            if kind == .split {
                let shareISIN = table.value(row, isin), symbol = table.value(row, ticker)
                let count = table.value(row, shares).flatMap(CSVValue.plainDecimal).map(abs)
                let isOpen = actionText.lowercased().contains("open")
                guard let count, count > 0, isOpen || actionText.lowercased().contains("close") else {
                    skipped.append(Skipped(row: index + 2, action: actionText, reason: "Stock split Tides can't read: enter it by hand"))
                    continue
                }
                let key = "split|\(shareISIN ?? symbol ?? "?")|\(timeText.prefix(10))"
                var split = splits[key] ?? (index + 2, actionText, Event(
                    id: key, kind: .split, date: date, isin: shareISIN, ticker: symbol, name: table.value(row, name),
                    quantity: nil, pricePerShare: nil, priceCurrency: table.value(row, priceCurrency).map { CurrencyCode($0) },
                    total: 0, currency: .eur, taxes: nil, note: table.value(row, notes)
                ), nil, nil)
                if isOpen { split.opened = (split.opened ?? 0) + count } else { split.closed = (split.closed ?? 0) + count }
                splits[key] = split
                continue
            }
            let netTotal = table.value(row, net).flatMap(CSVValue.plainDecimal)
            let grossTotal = table.value(row, gross).flatMap(CSVValue.plainDecimal)
            guard let total = netTotal ?? grossTotal else {
                skipped.append(Skipped(row: index + 2, action: actionText, reason: "Missing amount"))
                continue
            }
            let currency = (netTotal != nil ? table.value(row, netCurrency) : nil) ?? table.value(row, grossCurrency) ?? "EUR"
            let quantity = table.value(row, shares).flatMap(CSVValue.plainDecimal)
            if kind == .buy || kind == .sell, (quantity ?? 0) <= 0 {
                skipped.append(Skipped(row: index + 2, action: actionText, reason: "Missing number of shares"))
                continue
            }
            let rowID = table.value(row, id) ?? "\(timeText)|\(actionText)|\(total)"
            events.append(Event(
                id: rowID, kind: kind, date: date,
                isin: table.value(row, isin), ticker: table.value(row, ticker), name: table.value(row, name),
                quantity: quantity.map(abs),
                pricePerShare: table.value(row, price).flatMap(CSVValue.plainDecimal).map(abs),
                priceCurrency: table.value(row, priceCurrency).map { CurrencyCode($0) },
                total: abs(total), currency: CurrencyCode(currency),
                taxes: table.value(row, taxes).flatMap(CSVValue.plainDecimal).map(abs).flatMap { $0 > 0 ? $0 : nil },
                note: table.value(row, notes)
            ))
        }
        for split in splits.values.sorted(by: { $0.row < $1.row }) {
            guard let opened = split.opened, let closed = split.closed else {
                skipped.append(Skipped(row: split.row, action: split.action, reason: "Stock split without its other half"))
                continue
            }
            var event = split.event
            event.quantity = opened - closed
            if opened != closed { events.append(event) }
        }
        return Result(events: events, skipped: skipped)
    }

    /// A price-feed symbol guess: EUR listings of Irish/European funds on
    /// Xetra, USD stocks on US exchanges.
    public static func symbol(ticker: String?, isin: String?, priceCurrency: CurrencyCode?) -> String? {
        guard let ticker, !ticker.isEmpty else { return nil }
        if priceCurrency == .usd || isin?.hasPrefix("US") == true { return "\(ticker).US" }
        if priceCurrency == .gbp || priceCurrency == "GBX" { return "\(ticker).LSE" }
        return "\(ticker).XETRA"
    }
}
