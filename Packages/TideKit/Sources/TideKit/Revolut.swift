import Foundation

/// Reads Revolut account statements (CSV). One file can hold several
/// "products" (the current account, savings pockets…); each maps to one
/// Tide account. Moves between your own accounts become transfers, and the
/// two sides Revolut lists for one move become a single transfer.
public enum Revolut {
    public static func isExport(_ table: CSVTable) -> Bool {
        ["Type", "Product", "Started Date", "Description", "Amount", "State"].allSatisfy { table.column($0) != nil }
    }

    public struct Row: Hashable, Sendable, Identifiable {
        public var id: String
        public var type: String
        public var product: String
        public var date: Date
        public var description: String
        /// Signed: money out is negative.
        public var amount: Decimal
        public var fee: Decimal
        public var currency: CurrencyCode
        public var state: String

        public var isCompleted: Bool { state.uppercased() == "COMPLETED" }
        /// "CARD_PAYMENT", "Card Payment" → "cardpayment".
        public var typeKey: String { type.lowercased().filter(\.isLetter) }
    }

    public struct Skipped: Hashable, Sendable {
        public var row: Int
        public var description: String
        public var reason: String
    }

    public static func parse(_ table: CSVTable, timeZone: TimeZone = .current) -> (rows: [Row], skipped: [Skipped]) {
        let type = table.column("Type")
        let product = table.column("Product")
        let started = table.column("Started Date")
        let completed = table.column("Completed Date")
        let description = table.column("Description")
        let amount = table.column("Amount")
        let fee = table.column("Fee")
        let currency = table.column("Currency")
        let state = table.column("State")

        var rows: [Row] = []
        var skipped: [Skipped] = []
        /// Two identical rows (same second, amount and text) are two payments.
        var seen: [String: Int] = [:]
        for (index, cells) in table.rows.enumerated() {
            let text = table.value(cells, description) ?? ""
            let startedText = table.value(cells, started) ?? ""
            // When it happened is the Started Date; Completed Date is when
            // Revolut settled it (often hours later) and only fills in.
            guard let date = CSVValue.date(startedText, timeZone: timeZone)
                    ?? table.value(cells, completed).flatMap({ CSVValue.date($0, timeZone: timeZone) }) else {
                skipped.append(Skipped(row: index + 2, description: text, reason: "No date"))
                continue
            }
            guard let amountText = table.value(cells, amount), let value = CSVValue.amount(amountText) else {
                skipped.append(Skipped(row: index + 2, description: text, reason: "No amount"))
                continue
            }
            let productName = table.value(cells, product) ?? "Current"
            var id = "revolut|\(productName)|\(startedText)|\(amountText)|\(text)"
            seen[id, default: 0] += 1
            if let count = seen[id], count > 1 { id += "#\(count)" }
            rows.append(Row(
                id: id,
                type: table.value(cells, type) ?? "",
                product: productName,
                date: date,
                description: text,
                amount: value,
                fee: abs(table.value(cells, fee).flatMap(CSVValue.amount) ?? 0),
                currency: CurrencyCode(table.value(cells, currency) ?? "EUR"),
                state: table.value(cells, state) ?? "COMPLETED"
            ))
        }
        return (rows, skipped)
    }

    /// The Started Date stored in an imported row's ID
    /// ("revolut|product|started|amount|description"); for a matched pair
    /// ("id & id") the earlier one.
    public static func startedDate(fromImportID id: String, timeZone: TimeZone = .current) -> Date? {
        id.components(separatedBy: " & ").compactMap { part -> Date? in
            let fields = part.components(separatedBy: "|")
            guard fields.count >= 3, fields[0] == "revolut" else { return nil }
            return CSVValue.date(fields[2], timeZone: timeZone)
        }.min()
    }

    /// A currency exchange between pockets: type "Exchange", or a description
    /// that's only a currency ("USD", "To USD", "Exchanged to USD", "From EUR").
    public static func isExchange(_ row: Row) -> Bool {
        row.typeKey == "exchange" || exchangeCurrency(in: row.description) != nil
    }

    /// The other currency named in an exchange description, e.g. "USD" in
    /// "Exchanged to USD".
    public static func exchangeCurrency(in description: String) -> CurrencyCode? {
        var text = description.trimmingCharacters(in: .whitespaces)
        for prefix in ["exchanged to ", "exchanged from ", "exchange to ", "exchange from ", "to ", "from "]
        where text.lowercased().hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        // Written as a code ("USD"), so a name like "Bob" isn't a currency.
        let code = text.trimmingCharacters(in: .whitespaces)
        guard code.count == 3, code.allSatisfy({ $0.isUppercase && $0.isASCII && $0.isLetter }),
              Locale.commonISOCurrencyCodes.contains(code) else { return nil }
        return CurrencyCode(code)
    }

    /// The other party named in a description: "To Instant Access Savings",
    /// "Transfer to F", "From Alex", "Payment from …", "Top-Up by *1234",
    /// "Net Interest Paid to 'Savings' for …".
    public static func counterparty(_ description: String) -> String? {
        let text = description.trimmingCharacters(in: .whitespaces)
        let lower = text.lowercased()
        if let range = lower.range(of: "paid to '") {
            let rest = text[range.upperBound...]
            return rest.split(separator: "'").first.map { String($0).trimmingCharacters(in: .whitespaces) }
        }
        for prefix in ["transfer to ", "transfer from ", "payment from ", "payment to ", "to ", "from "] where lower.hasPrefix(prefix) {
            let name = String(text.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
            return name.isEmpty ? nil : name
        }
        if let range = lower.range(of: " by ") , lower.contains("top") {
            let name = String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
        return nil
    }

    /// How names are compared: case and spacing don't matter.
    public static func nameKey(_ name: String) -> String {
        name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public enum Kind: String, Sendable, CaseIterable {
        case expense, income, transfer, exchange, skip
    }

    /// One transaction to create (or a row that's skipped).
    public struct Item: Hashable, Sendable, Identifiable {
        /// The Revolut rows it came from (two for a matched transfer).
        public var rowIDs: [String]
        public var kind: Kind
        public var date: Date
        /// Positive, fees included.
        public var amount: Decimal
        public var currency: CurrencyCode
        public var description: String
        /// Who was paid or paid you (for places).
        public var payee: String
        /// The account the money left (expense, transfer) or arrived in (income).
        public var account: String?
        /// For transfers: where the money went.
        public var toAccount: String?
        public var isInterest: Bool
        /// Why a row is skipped, or a note for the preview.
        public var note: String?
        /// Exchanges: what came in (amount and currency). `amount`/`currency`
        /// are what went out. A zero amount on either side means "work it
        /// out from the exchange rate" (only one side was in the file).
        public var toAmount: Decimal = 0
        public var toCurrency: CurrencyCode? = nil
        /// Exchanges: Revolut's fee, booked separately as an expense.
        public var fee: Decimal = 0
        /// A card payment (these can collect RevPoints).
        public var isCardPayment = false
        /// A bank fee (booked under Fees & charges).
        public var isFee = false
        /// Direct debits: the mandate reference (tells subscriptions at one company apart).
        public var mandate: String? = nil
        /// Pockets (0.5.10): the pocket inside `account` the money left
        /// (or arrived in), and for transfers the one inside `toAccount`.
        /// A transfer inside one account is a move between pockets.
        public var pocket: String? = nil
        public var toPocket: String? = nil
        /// Paid by someone outside the household (a transfer into `toAccount`).
        public var paidBy: String? = nil

        public var id: String { rowIDs.joined(separator: " & ") }
    }

    /// Turns rows into transactions.
    /// - Parameters:
    ///   - accountForProduct: product name ("Current", "Deposit"…) → account key.
    ///   - accountForName: `nameKey` of a name used in descriptions → account key
    ///     (your own accounts, labeled in Tide).
    ///   - mainProduct: the product that funds pockets when a row names only itself.
    ///   - pocketForProduct: product → pocket key, for products that are a pocket
    ///     inside the account `accountForProduct` gives (0.5.10).
    ///   - pocketForName: `nameKey` → pocket key, for names that are a pocket.
    public static func plan(_ rows: [Row], accountForProduct: [String: String], accountForName: [String: String],
                            mainProduct: String = "Current", homeCurrency: CurrencyCode = .eur,
                            pairWindow: TimeInterval = 600,
                            pocketForProduct: [String: String] = [:], pocketForName: [String: String] = [:]) -> [Item] {
        var items: [Item] = []
        var used = Set<String>()

        // 1. Both sides of one move between two products → one transfer.
        let transfers = rows.filter { $0.isCompleted && $0.typeKey == "transfer" && !isExchange($0) }
        for out in transfers where out.amount < 0 && !used.contains(out.id) {
            guard let partner = transfers.first(where: { candidate in
                !used.contains(candidate.id) && candidate.product != out.product && candidate.amount == -out.amount
                    && abs(candidate.date.timeIntervalSince(out.date)) <= pairWindow
            }) else { continue }
            used.insert(out.id)
            used.insert(partner.id)
            items.append(Item(rowIDs: [out.id, partner.id], kind: .transfer, date: out.date,
                              amount: abs(out.amount) + out.fee, currency: out.currency, description: out.description,
                              payee: counterparty(out.description) ?? out.description,
                              account: accountForProduct[out.product], toAccount: accountForProduct[partner.product],
                              isInterest: false, note: nil))
            items[items.count - 1].pocket = pocketForProduct[out.product]
            items[items.count - 1].toPocket = pocketForProduct[partner.product]
            let missing = [out.product, partner.product].filter { accountForProduct[$0] == nil }
            if !missing.isEmpty {
                items[items.count - 1].note = "Choose an account for “\(missing.joined(separator: "”, “"))”"
            }
        }

        // 1b. Both sides of a currency exchange (out in one currency, in in
        // another) → one exchange.
        let exchanges = rows.filter { $0.isCompleted && isExchange($0) }
        for out in exchanges where out.amount < 0 && !used.contains(out.id) {
            guard let partner = exchanges.first(where: { candidate in
                !used.contains(candidate.id) && candidate.amount > 0 && candidate.currency != out.currency
                    && abs(candidate.date.timeIntervalSince(out.date)) <= pairWindow
            }) else { continue }
            used.insert(out.id)
            used.insert(partner.id)
            var item = Item(rowIDs: [out.id, partner.id], kind: .exchange, date: out.date,
                            amount: abs(out.amount), currency: out.currency, description: out.description,
                            payee: "\(out.currency.rawValue) → \(partner.currency.rawValue)",
                            account: accountForProduct[out.product], toAccount: accountForProduct[out.product],
                            isInterest: false, note: nil)
            item.toAmount = partner.amount
            item.toCurrency = partner.currency
            item.fee = out.fee + partner.fee
            item.pocket = pocketForProduct[out.product]
            item.toPocket = item.pocket
            if accountForProduct[out.product] == nil { item.note = "Choose an account for “\(out.product)”" }
            items.append(item)
        }

        // 2. Everything else, one row at a time.
        for row in rows where !used.contains(row.id) {
            let own = accountForProduct[row.product]
            let ownPocket = pocketForProduct[row.product]
            let name = counterparty(row.description)
            var item = Item(rowIDs: [row.id], kind: row.amount < 0 ? .expense : .income, date: row.date,
                            amount: row.amount < 0 ? abs(row.amount) + row.fee : max(0, row.amount - row.fee),
                            currency: row.currency, description: row.description, payee: name ?? row.description,
                            account: own, toAccount: nil, isInterest: false, note: nil)
            item.isCardPayment = row.typeKey == "cardpayment"
            item.pocket = ownPocket
            if !row.isCompleted {
                item.kind = .skip
                item.note = "Not completed (\(row.state.lowercased()))"
            } else if row.amount == 0 && row.fee == 0 {
                item.kind = .skip
                item.note = "Zero amount"
            } else if isExchange(row) {
                // Only one side is in the file: the other comes from the rate.
                // The other currency: named in the description, else your home
                // currency (a pocket in USD was filled from euros).
                var other = exchangeCurrency(in: row.description)
                if other == nil || other == row.currency {
                    other = row.currency == homeCurrency ? nil : homeCurrency
                }
                item.kind = .exchange
                item.toAccount = own
                item.toPocket = ownPocket
                item.fee = row.fee
                if row.amount < 0 {
                    item.amount = abs(row.amount)
                    item.currency = row.currency
                    item.toCurrency = other
                    item.toAmount = 0
                } else {
                    item.amount = 0
                    item.currency = other ?? row.currency
                    item.toAmount = row.amount
                    item.toCurrency = row.currency
                }
                item.payee = "\(item.currency.rawValue) → \(item.toCurrency?.rawValue ?? "?")"
                if other == nil || other == row.currency {
                    item.note = "Other currency unknown; change it in Tides after importing"
                }
            } else if row.typeKey == "interest" {
                item.kind = row.amount < 0 ? .expense : .income
                item.isInterest = true
                item.payee = "Revolut"
            } else if row.typeKey != "cardpayment", var other = name.flatMap({ accountForName[nameKey($0)] }) {
                // A move to or from one of your own accounts (or pockets).
                var otherPocket = name.flatMap { pocketForName[nameKey($0)] }
                if other == own, otherPocket == ownPocket, let main = accountForProduct[mainProduct],
                   main != own || pocketForProduct[mainProduct] != ownPocket {
                    // A pocket naming itself: the money came from (or went to) the main account.
                    other = main
                    otherPocket = pocketForProduct[mainProduct]
                }
                if other != own || otherPocket != ownPocket {
                    item.kind = .transfer
                    if row.amount < 0 {
                        item.account = own
                        item.pocket = ownPocket
                        item.toAccount = other
                        item.toPocket = otherPocket
                    } else {
                        item.account = other
                        item.pocket = otherPocket
                        item.toAccount = own
                        item.toPocket = ownPocket
                    }
                }
            }
            if own == nil, item.kind != .skip {
                item.note = "Choose an account for “\(row.product)”"
            }
            items.append(item)
        }

        // 3. The same move listed in two files or twice: keep one.
        var result: [Item] = []
        for item in items.sorted(by: { $0.date < $1.date }) {
            if item.kind == .transfer, let index = result.firstIndex(where: { existing in
                existing.kind == .transfer && existing.account == item.account && existing.toAccount == item.toAccount
                    && existing.pocket == item.pocket && existing.toPocket == item.toPocket && existing.amount == item.amount && abs(existing.date.timeIntervalSince(item.date)) <= pairWindow
                    && existing.rowIDs.count == 1
            }) {
                result[index].rowIDs += item.rowIDs
                continue
            }
            result.append(item)
        }
        return result
    }

    /// Names in descriptions that might be your own accounts (for labeling),
    /// most frequent first.
    public static func names(in rows: [Row]) -> [String] {
        var counts: [String: (name: String, count: Int)] = [:]
        for row in rows where row.typeKey != "interest" && row.typeKey != "cardpayment" && !isExchange(row) {
            guard let name = counterparty(row.description) else { continue }
            let key = nameKey(name)
            counts[key] = (counts[key]?.name ?? name, (counts[key]?.count ?? 0) + 1)
        }
        return counts.values.sorted { ($0.count, $1.name) > ($1.count, $0.name) }.map(\.name)
    }

    public static func products(in rows: [Row]) -> [String] {
        var seen: [String] = []
        for row in rows where !seen.contains(row.product) { seen.append(row.product) }
        return seen
    }
}
