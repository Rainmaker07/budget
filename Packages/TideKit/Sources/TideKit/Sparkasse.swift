import Foundation

/// Reads Sparkasse account exports (CSV-CAMT, English or German headers):
/// `;`-separated, dates like 11.11.26, amounts in cents ("-11000" =
/// −110,00 €) or with decimals ("-110,00"). Only booked rows are imported.
public enum Sparkasse {
    static let columns: [String: [String]] = [
        "account": ["Ordering account", "Auftragskonto"],
        "booking": ["Booking", "Buchungstag"],
        "value": ["Value date", "Valutadatum"],
        "text": ["Booking text", "Buchungstext"],
        "reference": ["Reference", "Verwendungszweck"],
        "creditor": ["Creditor ID", "Glaeubiger ID", "Gläubiger ID"],
        "mandate": ["Mandate reference", "Mandatsreferenz"],
        "payee": ["Beneficiary/Payer", "Beguenstigter/Zahlungspflichtiger", "Begünstigter/Zahlungspflichtiger"],
        "iban": ["Account number/IBAN", "Kontonummer/IBAN", "Kontonummer"],
        "amount": ["Amount", "Betrag"],
        "currency": ["Currency", "Waehrung", "Währung"],
        "info": ["Info"],
    ]

    public static func isExport(_ table: CSVTable) -> Bool {
        ["account", "booking", "text", "payee", "amount"].allSatisfy { table.column(anyOf: columns[$0] ?? []) != nil }
    }

    public struct Row: Hashable, Sendable, Identifiable {
        public var id: String
        /// Your account (IBAN) the row belongs to.
        public var account: String
        public var date: Date
        public var bookingText: String
        public var reference: String
        public var creditorID: String
        public var mandate: String
        public var payee: String
        public var iban: String
        /// Signed: money out is negative.
        public var amount: Decimal
        public var currency: CurrencyCode
        public var isBooked: Bool

        var textKey: String { bookingText.uppercased() }
        public var isFee: Bool { textKey.contains("ENTGELT") || (textKey.contains("ABSCHLUSS") && payee.isEmpty && amount < 0) }
        public var isInterest: Bool { textKey.contains("ZINS") || (textKey.contains("ABSCHLUSS") && payee.isEmpty && amount > 0) }
        public var isCardPayment: Bool { textKey.contains("KARTENZAHLUNG") || textKey.contains("DEBITK") || textKey.contains("GIROCARD") }
        public var isDirectDebit: Bool { textKey.contains("LASTSCHRIFT") }
        /// Transfers you or someone else made (could be between your own accounts).
        public var isTransfer: Bool {
            ["UEBERWEISUNG", "ÜBERWEISUNG", "GUTSCHRIFT", "DAUERAUFTRAG", "UMBUCHUNG"].contains { textKey.contains($0) } && !isDirectDebit
        }
    }

    public static func parse(_ table: CSVTable, timeZone: TimeZone = .current) -> (rows: [Row], skipped: [Revolut.Skipped]) {
        func column(_ key: String) -> Int? { table.column(anyOf: columns[key] ?? []) }
        let account = column("account"), booking = column("booking"), value = column("value"), text = column("text")
        let reference = column("reference"), creditor = column("creditor"), mandate = column("mandate")
        let payee = column("payee"), iban = column("iban"), amount = column("amount"), currency = column("currency")
        let info = column("info")

        var rows: [Row] = []
        var skipped: [Revolut.Skipped] = []
        for (index, cells) in table.rows.enumerated() {
            let payeeText = (table.value(cells, payee) ?? "").trimmingCharacters(in: .whitespaces)
            let referenceText = collapse(table.value(cells, reference) ?? "")
            let label = payeeText.isEmpty ? (table.value(cells, text) ?? "") : payeeText
            let bookingText = table.value(cells, booking) ?? ""
            guard let day = Sparkasse.date(bookingText, timeZone: timeZone)
                    ?? table.value(cells, value).flatMap({ Sparkasse.date($0, timeZone: timeZone) }) else {
                skipped.append(.init(row: index + 2, description: label, reason: "No date"))
                continue
            }
            guard let amountText = table.value(cells, amount), let signed = Sparkasse.amount(amountText) else {
                skipped.append(.init(row: index + 2, description: label, reason: "No amount"))
                continue
            }
            let infoText = (table.value(cells, info) ?? "").lowercased()
            let booked = infoText.isEmpty || !(infoText.contains("not") || infoText.contains("vorgemerkt") || infoText.contains("pending"))
            if !booked {
                skipped.append(.init(row: index + 2, description: label, reason: "Not booked yet"))
                continue
            }
            let ownAccount = table.value(cells, account) ?? ""
            let moment = time(in: referenceText, on: day, timeZone: timeZone)
                ?? Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
            let fingerprint = stableHash("\(payeeText)|\(referenceText)|\(table.value(cells, mandate) ?? "")")
            rows.append(Row(
                id: "sparkasse|\(ownAccount)|\(bookingText)|\(amountText)|\(fingerprint)",
                account: ownAccount, date: moment, bookingText: table.value(cells, text) ?? "", reference: referenceText,
                creditorID: table.value(cells, creditor) ?? "", mandate: table.value(cells, mandate) ?? "",
                payee: payeeText, iban: (table.value(cells, iban) ?? "").replacingOccurrences(of: " ", with: ""),
                amount: signed, currency: CurrencyCode(table.value(cells, currency).flatMap { $0.isEmpty ? nil : $0 } ?? "EUR"),
                isBooked: true
            ))
        }
        // Rows with identical content on one day (two equal charges) stay apart.
        var seen: [String: Int] = [:]
        for index in rows.indices {
            let count = seen[rows[index].id, default: 0]
            seen[rows[index].id] = count + 1
            if count > 0 { rows[index].id += "#\(count + 1)" }
        }
        return (rows, skipped)
    }

    /// "11.11.26" (two-digit year) or "11.11.2026".
    public static func date(_ text: String, timeZone: TimeZone = .current) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ".")
        guard parts.count == 3, let day = Int(parts[0]), let month = Int(parts[1]), var year = Int(parts[2]) else {
            return CSVValue.date(trimmed, timeZone: timeZone)
        }
        if parts[2].count == 2 { year += 2000 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    /// "-11000" (cents) → −110; "-110,00" or "-1.234,56" as written.
    public static func amount(_ text: String) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.contains(",") || trimmed.contains(".") { return CSVValue.amount(trimmed) }
        guard let cents = CSVValue.amount(trimmed) else { return nil }
        return cents / 100
    }

    private static let timePattern = try? NSRegularExpression(
        pattern: #"(\d{2})\.(\d{2})\.(\d{4}),?\s+(\d{1,2})[.:](\d{2})\s*UHR"#, options: [.caseInsensitive])

    /// "… DATUM 11.11.2026, 09.58 UHR" → that moment, if it's within a few days of the booking.
    static func time(in reference: String, on day: Date, timeZone: TimeZone) -> Date? {
        guard let regex = timePattern,
              let match = regex.firstMatch(in: reference, range: NSRange(reference.startIndex..., in: reference)) else { return nil }
        func part(_ i: Int) -> Int? { Range(match.range(at: i), in: reference).flatMap { Int(reference[$0]) } }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let d = part(1), let m = part(2), let y = part(3), let h = part(4), let min = part(5),
              let date = calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min)),
              abs(date.timeIntervalSince(day)) < 10 * 86_400 else { return nil }
        return date
    }

    static func collapse(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A hash that's the same on every launch (for duplicate checks).
    static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 36)
    }

    /// Your accounts (IBANs) in the file.
    public static func accounts(in rows: [Row]) -> [String] {
        var result: [String] = []
        for row in rows where !result.contains(row.account) { result.append(row.account) }
        return result
    }

    /// Who you sent money to or got money from by transfer (could be your
    /// own accounts), most frequent first.
    public static func names(in rows: [Row]) -> [String] {
        let names = rows.filter { $0.isTransfer && !$0.payee.isEmpty }.map(\.payee)
        let counts = Dictionary(grouping: names, by: Revolut.nameKey).mapValues(\.count)
        var result: [String] = []
        for name in names where !result.contains(where: { Revolut.nameKey($0) == Revolut.nameKey(name) }) { result.append(name) }
        return result.sorted { counts[Revolut.nameKey($0), default: 0] > counts[Revolut.nameKey($1), default: 0] }
    }

    /// A shop name from a payee like "REWE SAGT DANKE 12345" or "PayPal (Europe) S.a.r.l. et Cie., S.C.A.".
    public static func placeName(_ payee: String) -> String {
        var words = payee.split(separator: " ").map(String.init)
        let drop = ["SAGT", "DANKE", "GMBH", "AG", "KG", "SE", "OHG", "EU", "MARKT", "FILIALE", "SAGTDANKE"]
        if let index = words.firstIndex(where: { drop.contains($0.uppercased().filter(\.isLetter)) }), index > 0 {
            words = Array(words[..<index])
        }
        words = words.filter { !$0.allSatisfy(\.isNumber) }
        let name = words.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        guard !name.isEmpty else { return payee }
        // SHOUTING names become Title case; mixed case stays as written.
        return name == name.uppercased() && name.count > 3 ? name.capitalized : name
    }

    /// Turns rows into items for the shared bank import.
    /// - Parameters:
    ///   - accountForIBAN: your IBAN in the file → Tide account key.
    ///   - accountForName: `Revolut.nameKey` of a name or IBAN → account key (your other accounts).
    public static func plan(_ rows: [Row], accountForIBAN: [String: String], accountForName: [String: String]) -> [Revolut.Item] {
        rows.map { row in
            let own = accountForIBAN[row.account]
            let other = accountForName[Revolut.nameKey(row.payee)]
                ?? (row.iban.isEmpty ? nil : accountForName[Revolut.nameKey(row.iban)])
            let isOut = row.amount < 0
            var item = Revolut.Item(rowIDs: [row.id], kind: isOut ? .expense : .income, date: row.date, amount: abs(row.amount),
                                    currency: row.currency, description: row.reference,
                                    payee: row.payee.isEmpty ? "Sparkasse" : placeName(row.payee),
                                    account: own, toAccount: nil, isInterest: row.isInterest, note: nil)
            item.isFee = row.isFee
            item.isCardPayment = row.isCardPayment
            item.mandate = row.mandate.isEmpty ? nil : row.mandate
            if let other, other != own {
                item.kind = .transfer
                item.payee = row.payee
                item.account = isOut ? own : other
                item.toAccount = isOut ? other : own
            }
            if own == nil { item.note = "Choose an account for \(row.account)" }
            if row.amount == 0 {
                item.kind = .skip
                item.note = "Zero amount"
            }
            return item
        }
    }
}
