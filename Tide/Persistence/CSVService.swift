import CoreData
import Foundation
import TideKit

/// Transactions as CSV: export for spreadsheets, import from Tide or any bank.
@MainActor
enum CSVService {
    static let tideHeader = ["Date", "Type", "Amount", "Currency", "Original amount", "Original currency", "Place",
                             "Category", "Account", "Paid by", "Country", "Note", "Transaction ID", "Part",
                             "To account", "Received amount", "Received currency"]

    // MARK: - Export

    /// One row per transaction, or per part for split transactions.
    static func export(_ household: Household, from start: Date? = nil, to end: Date? = nil, tag: Tag? = nil,
                       context: NSManagedObjectContext) -> String {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        var predicates = [NSPredicate(format: "household == %@", household)]
        if let start { predicates.append(NSPredicate(format: "date >= %@", start as NSDate)) }
        if let end { predicates.append(NSPredicate(format: "date < %@", end as NSDate)) }
        if let tag { predicates.append(NSPredicate(format: "ANY tags == %@", tag)) }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"

        var rows: [[String]] = []
        for entry in (try? context.fetch(request)) ?? [] {
            // The real amounts, whether or not they count in budgets.
            let parts = entry.splitList.isEmpty ? [(category: entry.category, amount: entry.base)] : entry.splitList.map { (category: $0.category, amount: $0.value) }
            for (index, part) in parts.enumerated() {
                let share = entry.base == 0 ? 1 : (part.amount / entry.base)
                let original = parts.count > 1 ? (entry.original.amount * share).rounded(scale: entry.original.currency.fractionDigits) : entry.original.amount
                let signed = entry.kind == .expense ? -part.amount : part.amount
                rows.append([
                    entry.date.map(formatter.string(from:)) ?? "",
                    entry.kind.title,
                    plain(signed),
                    household.currency.rawValue,
                    plain(entry.kind == .expense ? -original : original),
                    entry.original.currency.rawValue,
                    entry.placeName ?? "",
                    part.category?.path ?? "",
                    entry.account?.shortLabel ?? "",
                    entry.payer?.displayName ?? "",
                    entry.country,
                    parts.count > 1 ? (entry.splitList[index].note ?? entry.note ?? "") : (entry.note ?? ""),
                    entry.id?.uuidString ?? "",
                    parts.count > 1 ? "\(index + 1)/\(parts.count)" : "",
                    entry.toAccount?.shortLabel ?? "",
                    entry.exchangeReceived.map { plain($0.amount) } ?? "",
                    entry.exchangeReceived?.currency.rawValue ?? "",
                ])
            }
        }
        return CSVTable.write(header: tideHeader, rows: rows)
    }

    static func writeExport(_ household: Household, from start: Date? = nil, to end: Date? = nil, tag: Tag? = nil,
                            context: NSManagedObjectContext) throws -> URL {
        let label = tag.map { " \(($0.name ?? "tag").replacingOccurrences(of: "/", with: "-"))" } ?? ""
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Tides Transactions\(label) \(Date.now.formatted(.iso8601.year().month().day())).csv")
        try export(household, from: start, to: end, tag: tag, context: context).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func plain(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    // MARK: - Import

    /// Which columns hold what. Saved per bank (by header) so it's set once.
    struct Mapping: Codable, Hashable {
        var date: Int?
        var amount: Int?
        /// Banks that split money out and in into two columns.
        var debit: Int?
        var credit: Int?
        var description: Int?
        var category: Int?
        var note: Int?
        var currency: Int?
        var id: Int?
        var dateFormat: String?
        /// Some banks write spending as positive numbers.
        var expensesArePositive = false

        var isComplete: Bool { date != nil && description != nil && (amount != nil || debit != nil || credit != nil) }
    }

    struct Row: Identifiable, Hashable {
        let id: Int
        var date: Date
        var amount: Decimal
        var kind: EntryKind
        var description: String
        var categoryPath: String?
        var note: String?
        var currency: CurrencyCode
        /// The amount in your main currency; nil when no exchange rate is
        /// known, so you're asked for one.
        var home: Decimal?
        /// Tide's own export: where it was, and what an exchange got.
        var accountName: String?
        var toAccountName: String?
        var payerName: String?
        var received: Money?
        var externalID: String?
        var isDuplicate = false
        /// A duplicate because it looks like a transaction you entered by hand
        /// (a day either side, a similar place), not an exact repeat.
        var looksLikeManualEntry = false
        /// A duplicate you chose to import anyway.
        var keepDuplicate = false
        var include = true
    }

    static func isTideExport(_ table: CSVTable) -> Bool {
        table.column("Transaction ID") != nil && table.column("Original currency") != nil
    }

    /// A best guess at the mapping from common header names (English/German).
    static func guessMapping(_ table: CSVTable) -> Mapping {
        var mapping = Mapping()
        mapping.date = table.column(anyOf: ["Date", "Datum", "Buchungstag", "Buchungsdatum", "Booking date", "Valuta", "Wertstellung", "Time (UTC)"])
        mapping.amount = table.column(anyOf: ["Amount", "Betrag", "Betrag (EUR)", "Umsatz", "Value", "Net Total"])
        mapping.debit = mapping.amount == nil ? table.column(anyOf: ["Debit", "Soll", "Ausgang", "Money out"]) : nil
        mapping.credit = mapping.amount == nil ? table.column(anyOf: ["Credit", "Haben", "Eingang", "Money in"]) : nil
        mapping.description = table.column(anyOf: ["Place", "Payee", "Description", "Beschreibung", "Empfänger", "Auftraggeber / Begünstigter",
                                                   "Zahlungsempfänger*in", "Name", "Verwendungszweck", "Merchant", "Counterparty"])
        mapping.category = table.column(anyOf: ["Category", "Kategorie"])
        mapping.note = table.column(anyOf: ["Note", "Notes", "Verwendungszweck", "Reference", "Buchungstext"])
        if mapping.note == mapping.description { mapping.note = nil }
        mapping.currency = table.column(anyOf: ["Currency", "Währung"])
        mapping.id = table.column(anyOf: ["Transaction ID", "ID"])
        if let date = mapping.date {
            mapping.dateFormat = CSVValue.detectDateFormat(table.rows.compactMap { table.value($0, date) })
        }
        if isTideExport(table) { mapping.expensesArePositive = false }
        return mapping
    }

    static func savedMapping(for table: CSVTable) -> Mapping? {
        AppSettings.csvMappings[signature(table)]
    }

    static func remember(_ mapping: Mapping, for table: CSVTable) {
        var all = AppSettings.csvMappings
        all[signature(table)] = mapping
        AppSettings.csvMappings = all
    }

    static func signature(_ table: CSVTable) -> String {
        table.header.map { $0.lowercased() }.joined(separator: "|")
    }

    /// Turns CSV rows into import rows, flagging likely duplicates.
    static func rows(_ table: CSVTable, mapping: Mapping, household: Household, context: NSManagedObjectContext) -> [Row] {
        let existing = existingEntries(household, context: context)
        var result: [Row] = []
        // Rows with no ID of their own are matched on day, amount and place.
        var undecided: [Int] = []
        var candidates: [DuplicateCandidate] = []
        var tideParts: [String: Int] = [:]
        for (index, row) in table.rows.enumerated() {
            guard let dateText = table.value(row, mapping.date),
                  let date = CSVValue.date(dateText, format: mapping.dateFormat) else { continue }
            var signed: Decimal?
            if let amount = table.value(row, mapping.amount).flatMap(CSVValue.amount) {
                signed = mapping.expensesArePositive ? -amount : amount
            } else {
                let out = table.value(row, mapping.debit).flatMap(CSVValue.amount).map { -abs($0) } ?? 0
                let inflow = table.value(row, mapping.credit).flatMap(CSVValue.amount).map { abs($0) } ?? 0
                if out != 0 || inflow != 0 { signed = out + inflow }
            }
            guard var signed, signed != 0 else { continue }
            let description = table.value(row, mapping.description) ?? ""
            let categoryPath = table.value(row, mapping.category)
            let isTransferCategory = categoryPath.map { path in
                household.categoryList.contains { $0.path == path && $0.kind.isBalanceBacked }
            } ?? false
            var kind: EntryKind = isTransferCategory ? .transfer : (signed < 0 ? .expense : .income)
            var currency = table.value(row, mapping.currency).map(currencyCode) ?? household.currency
            var home: Decimal?
            var accountName: String?, toAccountName: String?, payerName: String?
            var received: Money?
            if isTideExport(table) {
                func text(_ name: String) -> String? { table.value(row, table.column(name)) }
                if let type = text("Type"), let named = EntryKind.allCases.first(where: { $0.title == type }) { kind = named }
                accountName = text("Account")
                toAccountName = text("To account")
                payerName = text("Paid by")
                if let amount = text("Received amount").flatMap(CSVValue.plainDecimal), let code = text("Received currency") {
                    received = Money(amount, CurrencyCode(code))
                }
                // "Amount" is in the main currency, the original is beside it.
                home = abs(signed)
                if let original = text("Original amount").flatMap(CSVValue.plainDecimal), let code = text("Original currency") {
                    currency = CurrencyCode(code)
                    signed = signed < 0 ? -abs(original) : abs(original)
                }
            } else if currency == household.currency {
                home = abs(signed)
            } else if let rate = ExchangeService.rate(from: currency, to: household.currency, on: date) {
                home = rate.convert(Money(abs(signed), currency)).amount
            }
            var externalID = table.value(row, mapping.id)
            if let id = externalID, isTideExport(table) {
                tideParts[id, default: 0] += 1
                externalID = "\(id)#part\(tideParts[id]!)"
            }
            let key = externalID ?? dedupeKey(date: date, amount: abs(signed), description: description)
            let compared = home ?? abs(signed)
            if externalID == nil {
                undecided.append(result.count)
                candidates.append(DuplicateCandidate(day: DuplicateCandidate.day(of: date), amount: compared,
                                                     place: PlaceName.key(description)))
            }
            result.append(Row(id: index, date: date, amount: abs(signed), kind: kind, description: description,
                              categoryPath: categoryPath, note: table.value(row, mapping.note),
                              currency: currency, home: home, accountName: accountName, toAccountName: toAccountName,
                              payerName: payerName, received: received,
                              externalID: externalID ?? key, isDuplicate: externalID.map(existing.ids.contains) ?? false))
        }
        // Each transaction already in Tide matches one row, so two real
        // purchases on one day aren't both taken for the one you have.
        let verdicts = DuplicateFinder.verdicts(for: candidates, existing: existing.candidates)
        for (position, verdict) in zip(undecided, verdicts) where verdict != .new {
            result[position].isDuplicate = true
            result[position].looksLikeManualEntry = verdict == .possible
        }
        // Parts of one split transaction stand or fall together.
        // (Only rows with an ID of their own: rows matched on day, amount and
        // place were already paired one to one above.)
        let matched = Set(undecided)
        let duplicateBases = Set(result.indices.filter { !matched.contains($0) && result[$0].isDuplicate }
            .compactMap { result[$0].externalID.map(baseID) })
        for index in result.indices where !result[index].isDuplicate && !matched.contains(index) {
            if let id = result[index].externalID, duplicateBases.contains(baseID(id)) { result[index].isDuplicate = true }
        }
        return result
    }

    static func baseID(_ externalID: String) -> String {
        externalID.range(of: "#part").map { String(externalID[..<$0.lowerBound]) } ?? externalID
    }

    static func dedupeKey(date: Date, amount: Decimal, description: String) -> String {
        "\(date.formatted(.iso8601.year().month().day()))|\(plain(amount))|\(PlaceName.key(description))"
    }

    /// What Tide already has: the IDs of rows imported before (and of its
    /// own exports), and every transaction as a day, amount and place.
    private static func existingEntries(_ household: Household, context: NSManagedObjectContext)
        -> (ids: Set<String>, candidates: [DuplicateCandidate]) {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@", household)
        var ids = Set<String>()
        var candidates: [DuplicateCandidate] = []
        for entry in (try? context.fetch(request)) ?? [] {
            if let external = entry.externalID { ids.insert(external) }
            if let id = entry.id { ids.insert("\(id.uuidString)#part1") }
            if let date = entry.date {
                candidates.append(DuplicateCandidate(day: DuplicateCandidate.day(of: date), amount: entry.base,
                                                     place: PlaceName.key(entry.placeName ?? ""),
                                                     isManual: entry.sourceRaw == EntrySource.manual.rawValue))
            }
        }
        return (ids, candidates)
    }

    static func currencyCode(_ text: String) -> CurrencyCode {
        switch text.trimmingCharacters(in: .whitespaces) {
        case "€": .eur
        case "$": .usd
        case "£": .gbp
        case let code: CurrencyCode(code.uppercased())
        }
    }

    /// Creates transactions for the included rows. Categories come from the
    /// file (Tide exports), else the place's usual category, else "Other".
    @discardableResult
    static func importRows(_ rows: [Row], into account: Account?, household: Household, context: NSManagedObjectContext,
                           rates: [CurrencyCode: Decimal] = [:]) -> Int {
        var count = 0
        var merged: [String: LedgerEntry] = [:]
        var places = PlaceStore.Lookup()
        let accounts = Dictionary(household.accountList.map { ($0.shortLabel, $0) }, uniquingKeysWith: { first, _ in first })
        let members = household.memberList
        for row in rows where row.include && (!row.isDuplicate || row.keepDuplicate) {
            // Tide exports write split transactions as several rows; join them.
            if let external = row.externalID, external.contains("#part"), let entry = merged[baseID(external)] {
                if let value = homeValue(row, rates: rates) {
                    addSplit(row, value: value, to: entry, household: household, context: context)
                }
                continue
            }
            // Without a rate it isn't imported (the preview asks for one first).
            guard let value = homeValue(row, rates: rates) else { continue }
            let entry = LedgerEntry(context: context)
            entry.kind = row.kind
            entry.date = row.date
            entry.baseAmount = value.number
            entry.originalAmount = row.amount.number
            entry.originalCurrency = row.currency.rawValue
            func named(_ name: String?) -> Account? {
                name.flatMap { accounts[$0] }
            }
            // A transfer with an empty side (a deposit) keeps it empty.
            entry.account = named(row.accountName) ?? (row.kind == .transfer && row.accountName == nil && row.toAccountName != nil ? nil : account)
            if row.kind == .transfer { entry.toAccount = named(row.toAccountName) }
            if let received = row.received {
                entry.toAccount = entry.account
                entry.exchangeAmount = received.amount.number
                entry.exchangeCurrency = received.currency.rawValue
            }
            entry.payer = members.first { $0.displayName == row.payerName }
                ?? entry.account?.defaultForMembersList.first ?? members.first
            entry.household = household
            entry.sourceRaw = EntrySource.bankImport.rawValue
            entry.externalID = row.externalID
            entry.note = row.note
            entry.place = places.findOrCreate(named: row.description, in: household, context: context)
            entry.payee = entry.place?.name
            entry.category = row.kind == .transfer && row.categoryPath == nil ? nil
                : category(for: row, place: entry.place, household: household)
            entry.countryCode = entry.place?.countryCode ?? Country.forCurrency(row.currency).flatMap { row.currency == household.currency ? nil : $0 }
            if let external = row.externalID, external.contains("#part") {
                merged[baseID(external)] = entry
            }
            count += 1
        }
        context.saveReporting()
        return count
    }

    private static func homeValue(_ row: Row, rates: [CurrencyCode: Decimal]) -> Decimal? {
        row.home ?? rates[row.currency].flatMap { $0 > 0 ? (row.amount * $0).rounded(scale: 2) : nil }
    }

    private static func addSplit(_ row: Row, value: Decimal, to entry: LedgerEntry, household: Household,
                                 context: NSManagedObjectContext) {
        if entry.splitList.isEmpty {
            let first = EntrySplit(context: context)
            first.amount = entry.baseAmount
            first.category = entry.category
            first.sortOrder = 0
            first.entry = entry
        }
        let split = EntrySplit(context: context)
        split.amount = value.number
        split.category = category(for: row, place: entry.place, household: household)
        split.note = row.note
        split.sortOrder = Int16(entry.splitList.count)
        split.entry = entry
        entry.baseAmount = (entry.base + value).number
        entry.originalAmount = NSDecimalNumber(decimal: (entry.originalAmount?.decimalValue ?? 0) + row.amount)
    }

    private static func category(for row: Row, place: Place?, household: Household) -> BudgetCategory? {
        if let path = row.categoryPath, let match = household.categoryList.first(where: { $0.path == path || $0.displayName == path }) {
            return match
        }
        if let place, let usual = PlaceStore.usualCategory(for: place, kind: row.kind) { return usual }
        let fallbackName = row.kind == .income ? "Refunds" : "Miscellaneous"
        return household.categoryList.first { $0.displayName == fallbackName && row.kind.categoryKinds.contains($0.kind) }
            ?? household.pickableCategories(row.kind.categoryKinds).first
    }
}

extension Account {
    var defaultForMembersList: [Member] {
        ((value(forKey: "defaultForMembers") as? Set<Member>) ?? []).inStableOrder(\.sortOrder)
    }
}

/// App settings stored on this device.
enum AppSettings {
    private static var defaults: UserDefaults { .standard }

    /// Card-terminal entry: 8 → 0,08 €.
    static var centsFirst: Bool {
        get { defaults.bool(forKey: "settings.centsFirst") }
        set { defaults.set(newValue, forKey: "settings.centsFirst") }
    }

    /// Minutes to remember the last transaction date (0 = off). Default 5.
    static var rememberDateMinutes: Int {
        get { defaults.object(forKey: "settings.rememberDateMinutes") as? Int ?? 5 }
        set { defaults.set(newValue, forKey: "settings.rememberDateMinutes") }
    }

    /// How many transactions an account screen lists before "Show all" (0 = all). Default 15.
    static var accountTransactionLimit: Int {
        get { defaults.object(forKey: "settings.accountTransactions") as? Int ?? 15 }
        set { defaults.set(newValue, forKey: "settings.accountTransactions") }
    }

    /// Pre-fill RevPoints on card payments from a rate.
    static var suggestsPoints: Bool {
        get { defaults.bool(forKey: "settings.points.suggest") }
        set { defaults.set(newValue, forKey: "settings.points.suggest") }
    }

    /// Euros spent per point (e.g. 10 = one point per 10 €): the rate new
    /// accounts that collect points start with.
    static var eurosPerPoint: Decimal {
        get {
            defaults.string(forKey: "settings.points.eurosPerPoint")
                .flatMap { Decimal(string: $0.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX")) } ?? 10
        }
        set { defaults.set(NSDecimalNumber(decimal: newValue).stringValue, forKey: "settings.points.eurosPerPoint") }
    }


    static var weeklyBackup: Bool {
        get { defaults.object(forKey: "settings.weeklyBackup") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "settings.weeklyBackup") }
    }

    static var recentCurrencies: [String] {
        get { defaults.stringArray(forKey: "settings.recentCurrencies") ?? [] }
        set { defaults.set(Array(newValue.prefix(5)), forKey: "settings.recentCurrencies") }
    }

    static func noteCurrencyUsed(_ code: CurrencyCode) {
        recentCurrencies = [code.rawValue] + recentCurrencies.filter { $0 != code.rawValue }
    }

    static var csvMappings: [String: CSVService.Mapping] {
        get {
            guard let data = defaults.data(forKey: "settings.csvMappings") else { return [:] }
            return (try? JSONDecoder().decode([String: CSVService.Mapping].self, from: data)) ?? [:]
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "settings.csvMappings") }
    }

    // MARK: Remembered date

    /// The date to start a new transaction on: the last one entered if it was
    /// saved within the last few minutes, else now.
    static func startDate(now: Date = .now) -> (date: Date, remembered: Bool) {
        let minutes = rememberDateMinutes
        guard minutes > 0,
              let saved = defaults.object(forKey: "editor.lastSavedAt") as? Date,
              let date = defaults.object(forKey: "editor.lastDate") as? Date,
              now.timeIntervalSince(saved) < TimeInterval(minutes * 60),
              !Calendar.current.isDate(date, inSameDayAs: now)
        else { return (now, false) }
        return (date, true)
    }

    static func rememberDate(_ date: Date, now: Date = .now) {
        defaults.set(date, forKey: "editor.lastDate")
        defaults.set(now, forKey: "editor.lastSavedAt")
    }
}
