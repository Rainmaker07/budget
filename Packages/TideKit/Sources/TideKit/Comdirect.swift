import Foundation

/// Reads comdirect account exports ("Umsätze" CSV): `;`-separated, one
/// section per account ("Umsätze Girokonto", "Umsätze Tagesgeld PLUS-Konto")
/// with a header row, then rows like
/// `"06.11.2026";"06.11.2026";"Übertrag / Überweisung";"Auftraggeber: … Buchungstext: … Ref. …";"25,00"`.
/// Balance lines ("Neuer/Alter Kontostand") are ignored: only transactions
/// are imported.
public enum Comdirect {
    /// The name cash withdrawals go by in the import (so you can say which
    /// account is your wallet).
    public static let cashName = "Cash withdrawal"

    public static func isExport(_ table: CSVTable) -> Bool {
        ([table.header] + table.rows).contains(where: isHeader)
    }

    static func isHeader(_ cells: [String]) -> Bool {
        let keys = cells.map(CSVTable.normalize)
        return keys.contains("buchungstag") && keys.contains("vorgang") && keys.contains { $0.hasPrefix("umsatz") }
    }

    public struct Row: Hashable, Sendable, Identifiable {
        public var id: String
        /// The account section the row is in ("Girokonto").
        public var section: String
        public var bookingDate: Date
        /// When it happened: the card date for card payments, else the booking day.
        public var date: Date
        /// "Kartenverfügung", "Lastschrift / Belastung", "Übertrag / Überweisung - Echtzeit"…
        public var type: String
        /// Who paid you (Auftraggeber) or whom you paid (Empfänger).
        public var counterparty: String
        public var iban: String
        /// The text you or the shop gave ("Allerlei", "THALIA DEUTSCHLAND 1078, Berlin DE").
        public var memo: String
        /// Card payments: the shop, without city and country.
        public var merchant: String
        /// Signed: money out is negative.
        public var amount: Decimal

        var typeKey: String { type.lowercased() }
        public var isCardPayment: Bool { memo.contains("Karte Nr.") || typeKey.hasPrefix("kartenverf") }
        public var isCashWithdrawal: Bool { typeKey.contains("auszahlung") }
        public var isTransfer: Bool { typeKey.contains("berweisung") || typeKey.contains("bertrag") }
    }

    public static func parse(_ table: CSVTable, timeZone: TimeZone = .current) -> (rows: [Row], skipped: [Revolut.Skipped]) {
        var rows: [Row] = []
        var skipped: [Revolut.Skipped] = []
        var section = ""
        var columns: [String: Int] = [:]

        for (index, cells) in ([table.header] + table.rows).enumerated() {
            let first = cells.first?.trimmingCharacters(in: .whitespaces) ?? ""
            if isHeader(cells) {
                columns = [:]
                for (position, cell) in cells.enumerated() {
                    let key = CSVTable.normalize(cell)
                    if key == "buchungstag" { columns["booking"] = position }
                    else if key.hasPrefix("wertstellung") { columns["value"] = position }
                    else if key == "vorgang" { columns["type"] = position }
                    else if key == "buchungstext" { columns["text"] = position }
                    else if key.hasPrefix("umsatz") { columns["amount"] = position }
                }
                continue
            }
            if first.lowercased().hasPrefix("ums"), cells.count >= 2, cells[1].contains("Zeitraum") {
                // "Umsätze Girokonto" → "Girokonto".
                section = first.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init) ?? first
                columns = [:]
                continue
            }
            guard let bookingColumn = columns["booking"], let day = date(cell(cells, bookingColumn), timeZone: timeZone) else { continue }

            let text = cell(cells, columns["text"])
            let amountText = cell(cells, columns["amount"])
            guard let amount = Sparkasse.amount(amountText) else {
                skipped.append(.init(row: index + 1, description: text, reason: "No amount"))
                continue
            }
            let type = cell(cells, columns["type"])
            let parsed = fields(of: text)
            let memo = parsed.memo
            let isCard = memo.contains("Karte Nr.") || type.lowercased().hasPrefix("kartenverf")
            let moment = (isCard ? cardDate(in: memo, near: day, timeZone: timeZone) : nil)
                ?? Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
            let reference = parsed.reference.isEmpty
                ? "h\(Sparkasse.stableHash("\(first)|\(amountText)|\(text)"))" : parsed.reference
            rows.append(Row(
                id: "comdirect|\(section)|\(reference)", section: section, bookingDate: day, date: moment, type: type,
                counterparty: parsed.name, iban: parsed.iban, memo: memo,
                merchant: isCard ? merchant(from: memo) : "", amount: amount
            ))
        }
        // The same reference twice (shouldn't happen) stays apart.
        var seen: [String: Int] = [:]
        for index in rows.indices {
            let count = seen[rows[index].id, default: 0]
            seen[rows[index].id] = count + 1
            if count > 0 { rows[index].id += "#\(count + 1)" }
        }
        return (rows, skipped)
    }

    private static func cell(_ cells: [String], _ index: Int?) -> String {
        guard let index, index < cells.count else { return "" }
        return cells[index].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "06.11.2026" (only a full date counts as a transaction row).
    static func date(_ text: String, timeZone: TimeZone) -> Date? {
        let parts = text.split(separator: ".")
        guard parts.count == 3, parts[2].count == 4, parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return nil }
        return Sparkasse.date(text, timeZone: timeZone)
    }

    private static let labels = try? NSRegularExpression(
        pattern: #"(Auftraggeber:|Empf.nger:|Kto/IBAN:|BLZ/BIC:|Buchungstext:)"#)

    /// The labelled parts of a Buchungstext:
    /// "Empfänger: NAME Kto/IBAN: DE… BLZ/BIC: … Buchungstext: MEMO Ref. CODE".
    static func fields(of text: String) -> (name: String, iban: String, memo: String, reference: String) {
        var body = Sparkasse.collapse(text)
        var reference = ""
        if let match = body.range(of: #"\bRef\.\s+(\S+)\s*$"#, options: .regularExpression) {
            let tail = String(body[match])
            reference = tail.replacingOccurrences(of: "Ref.", with: "").trimmingCharacters(in: .whitespaces)
            body.removeSubrange(match)
        }
        guard let regex = labels else {
            return ("", "", body, reference)
        }
        let whole = NSRange(body.startIndex..., in: body)
        let matches = regex.matches(in: body, range: whole)
        var values: [String: String] = [:]
        for (position, match) in matches.enumerated() {
            guard let label = Range(match.range, in: body) else { continue }
            let end = position + 1 < matches.count ? Range(matches[position + 1].range, in: body)!.lowerBound : body.endIndex
            let key = String(body[label]).lowercased().hasPrefix("empf") ? "auftraggeber" : String(body[label]).dropLast().lowercased()
            if values[key] == nil { values[key] = String(body[label.upperBound..<end]).trimmingCharacters(in: .whitespaces) }
        }
        return (values["auftraggeber"] ?? "", (values["kto/iban"] ?? "").replacingOccurrences(of: " ", with: ""),
                values["buchungstext"] ?? "", reference)
    }

    /// "THALIA DEUTSCHLAND 1078, Berlin DE Karte Nr. …" → "Thalia Deutschland".
    static func merchant(from memo: String) -> String {
        var text = memo
        if let range = text.range(of: " Karte Nr.") { text = String(text[..<range.lowerBound]) }
        // "SHOP, CITY CC": the shop is what's before the last comma.
        if let comma = text.lastIndex(of: ",") { text = String(text[..<comma]) }
        text = text.trimmingCharacters(in: .whitespaces)
        let upper = text.uppercased()
        if upper.contains("UBER") { return "Uber" }
        for prefix in ["ZETTLE_*", "SUMUP *", "SUMUP*", "SQ *", "PAYPAL *"] where upper.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        // Terminal and shop codes ("RTL-S96SAY87") aren't part of the name.
        let words = text.split(separator: " ").map(String.init)
        let plain = words.filter { !($0.contains(where: \.isNumber) && $0.contains(where: \.isLetter)) }
        if !plain.isEmpty { text = plain.joined(separator: " ") }
        return Sparkasse.placeName(text)
    }

    /// The day a card payment was made: "… Visa-Debitkarte 2026-05-08 00:00:00 …".
    static func cardDate(in memo: String, near booking: Date, timeZone: TimeZone) -> Date? {
        guard let range = memo.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) else { return nil }
        let parts = memo[range].split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) else { return nil }
        // Only if it's a plausible earlier day (not a booking in the future).
        let gap = booking.timeIntervalSince(day)
        return gap >= -86_400 && gap <= 14 * 86_400 ? min(day, booking) : nil
    }

    /// Your accounts (sections) in the file that have transactions.
    public static func sections(in rows: [Row]) -> [String] {
        var result: [String] = []
        for row in rows where !result.contains(row.section) { result.append(row.section) }
        return result
    }

    /// Who sent or got money by transfer (and "Cash withdrawal"), most
    /// frequent first. Could be your own accounts.
    public static func names(in rows: [Row]) -> [String] {
        var all: [String] = []
        for row in rows {
            if row.isCashWithdrawal { all.append(cashName) }
            else if row.isTransfer, !row.counterparty.isEmpty { all.append(row.counterparty) }
        }
        let counts = Dictionary(grouping: all, by: Revolut.nameKey).mapValues(\.count)
        var result: [String] = []
        for name in all where !result.contains(where: { Revolut.nameKey($0) == Revolut.nameKey(name) }) { result.append(name) }
        return result.sorted { counts[Revolut.nameKey($0), default: 0] > counts[Revolut.nameKey($1), default: 0] }
    }

    /// What an incoming transfer from someone who isn't one of your accounts becomes.
    public enum Incoming: Hashable, Sendable {
        case income
        /// A gift or payment by someone outside the household (balance only).
        case paidBy(String)
        case skip
    }

    /// Turns rows into items for the shared bank import.
    /// - Parameters:
    ///   - accountForSection: section title → Tide account key.
    ///   - accountForName: `Revolut.nameKey` of a name or IBAN → account key (your own accounts).
    ///   - incoming: `Revolut.nameKey` of a sender → what their money becomes
    ///     (income unless said otherwise).
    public static func plan(_ rows: [Row], accountForSection: [String: String], accountForName: [String: String],
                            incoming: [String: Incoming] = [:]) -> [Revolut.Item] {
        rows.map { row in
            let own = accountForSection[row.section]
            let isOut = row.amount < 0
            let name = row.isCashWithdrawal ? cashName : row.counterparty
            let other = name.isEmpty ? nil : accountForName[Revolut.nameKey(name)]
                ?? (row.iban.isEmpty ? nil : accountForName[Revolut.nameKey(row.iban)])
            let payee: String
            if row.isCardPayment { payee = row.merchant.isEmpty ? "comdirect" : row.merchant }
            else if name.isEmpty { payee = row.memo.isEmpty ? "comdirect" : Sparkasse.placeName(row.memo) }
            else { payee = Sparkasse.placeName(name) }
            var item = Revolut.Item(rowIDs: [row.id], kind: isOut ? .expense : .income, date: row.date, amount: abs(row.amount),
                                    currency: .eur, description: row.memo, payee: payee,
                                    account: own, toAccount: nil, isInterest: false, note: nil)
            item.isCardPayment = row.isCardPayment
            if let other, other != own {
                item.kind = .transfer
                item.payee = name
                item.account = isOut ? own : other
                item.toAccount = isOut ? other : own
            } else if !isOut, row.isTransfer, !name.isEmpty {
                switch incoming[Revolut.nameKey(name)] ?? .income {
                case .income: break
                case .paidBy(let person):
                    item.kind = .transfer
                    item.payee = name
                    item.account = nil
                    item.toAccount = own
                    item.paidBy = person
                case .skip:
                    item.kind = .skip
                    item.note = "Skipped by you"
                }
            }
            if own == nil, item.kind != .skip { item.note = "Choose an account for “\(row.section)”" }
            if row.amount == 0 {
                item.kind = .skip
                item.note = "Zero amount"
            }
            return item
        }
    }
}
