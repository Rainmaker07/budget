import CoreData
import Foundation
import TideKit

/// Turns a Revolut statement into transactions: which Tide account each
/// Revolut product is, which names in descriptions are your own accounts,
/// duplicates, and creating the entries.
@MainActor
enum RevolutImport {
    static func key(_ account: Account) -> String { account.objectID.uriRepresentation().absoluteString }

    static func account(forKey key: String?, in household: Household) -> Account? {
        guard let key else { return nil }
        return household.accountList.first { self.key($0) == key }
    }

    // MARK: Pockets (0.5.10)

    static func key(_ pocket: Pocket) -> String { pocket.objectID.uriRepresentation().absoluteString }

    static func pocket(forKey key: String?, in household: Household) -> Pocket? {
        guard let key else { return nil }
        return household.accountList.lazy.flatMap { $0.pocketList }.first { self.key($0) == key }
    }

    /// The pocket a product was imported into last time, if it is one.
    static func savedPocket(forProduct product: String, in household: Household) -> String? {
        guard let key = defaults.string(forKey: "revolut.pocket.\(product)"), pocket(forKey: key, in: household) != nil else { return nil }
        return key
    }

    static func rememberPocket(product: String, pocket key: String?) {
        if let key { defaults.set(key, forKey: "revolut.pocket.\(product)") } else { defaults.removeObject(forKey: "revolut.pocket.\(product)") }
    }

    /// `Revolut.nameKey` of every label on every pocket → pocket key.
    static func labeledPocketNames(_ household: Household) -> [String: String] {
        var result: [String: String] = [:]
        for account in household.accountList {
            for pocket in account.pocketList {
                for name in pocket.importNameList { result[Revolut.nameKey(name)] = key(pocket) }
            }
        }
        return result
    }

    /// An account that became a pocket: products that went to it go to the
    /// pocket now (Revolut products only).
    static func moveMemory(fromAccount accountKey: String, toPocket pocket: Pocket) {
        guard let target = pocket.account else { return }
        for (name, value) in defaults.dictionaryRepresentation() where name.hasPrefix("revolut.product.") {
            let product = String(name.dropFirst("revolut.product.".count))
            guard !product.contains(":"), value as? String == accountKey else { continue }
            defaults.set(key(target), forKey: name)
            defaults.set(key(pocket), forKey: "revolut.pocket.\(product)")
        }
    }

    // MARK: Remembered choices

    private static var defaults: UserDefaults { .standard }

    /// The account a Revolut product was imported into last time.
    static func savedAccount(forProduct product: String, in household: Household) -> String? {
        guard let key = defaults.string(forKey: "revolut.product.\(product)"),
              account(forKey: key, in: household) != nil else { return nil }
        return key
    }

    static func remember(product: String, account key: String) {
        defaults.set(key, forKey: "revolut.product.\(product)")
    }

    /// Names you said aren't your accounts (people, shops…).
    static var notMine: Set<String> {
        get { Set(defaults.stringArray(forKey: SettingsKey.revolutNotMine) ?? []) }
        set { defaults.set(Array(newValue), forKey: SettingsKey.revolutNotMine) }
    }

    /// `Revolut.nameKey` of every label on every account → account key.
    static func labeledNames(_ household: Household) -> [String: String] {
        var result: [String: String] = [:]
        for account in household.accountList {
            for name in account.importNameList { result[Revolut.nameKey(name)] = key(account) }
        }
        return result
    }

    // MARK: Duplicates

    /// Revolut row IDs already imported.
    static func importedRowIDs(_ household: Household, context: NSManagedObjectContext) -> Set<String> {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        // A joined transfer keeps both IDs, so look inside.
        request.predicate = NSPredicate(format: "household == %@ AND (externalID CONTAINS %@ OR externalID CONTAINS %@ OR externalID CONTAINS %@)",
                                        household, "revolut|", "sparkasse|", "comdirect|")
        var ids = Set<String>()
        for entry in context.readAll(request) {
            for part in (entry.externalID ?? "").components(separatedBy: " & ") { ids.insert(part) }
        }
        return ids
    }

    /// A transfer between the same accounts for the same amount already
    /// exists (e.g. imported from the other bank's file): within 10 minutes,
    /// or within 3 days when one side came from Sparkasse (booking dates
    /// have no time).
    static func hasMatchingTransfer(_ item: Revolut.Item, household: Household, context: NSManagedObjectContext) -> Bool {
        guard item.kind == .transfer, item.paidBy == nil, let from = account(forKey: item.account, in: household),
              let to = account(forKey: item.toAccount, in: household) else { return false }
        let window: TimeInterval = 3 * 86_400
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND kindRaw == %@ AND account == %@ AND toAccount == %@ AND date >= %@ AND date <= %@",
                                        household, EntryKind.transfer.rawValue, from, to,
                                        item.date.addingTimeInterval(-window) as NSDate, item.date.addingTimeInterval(window) as NSDate)
        // German banks list booking days without a time.
        func dateOnly(_ id: String?) -> Bool { (id ?? "").hasPrefix("sparkasse|") || (id ?? "").hasPrefix("comdirect|") }
        let itemIsDateOnly = dateOnly(item.id)
        return oneSidedTransfer(item, household: household, context: context) != nil || context.readAll(request).contains { entry in
            guard entry.original.amount == item.amount, let date = entry.date,
                  entry.pocket.map({ key($0) }) == item.pocket, entry.toPocket.map({ key($0) }) == item.toPocket else { return false }
            let close = abs(date.timeIntervalSince(item.date)) <= 600
            return close || itemIsDateOnly || dateOnly(entry.externalID)
        }
    }

    /// A broker's deposit or withdrawal (only the investment side is known)
    /// that looks like the other half of this bank transfer: same amount,
    /// within 4 days.
    static func oneSidedTransfer(_ item: Revolut.Item, household: Household, context: NSManagedObjectContext) -> LedgerEntry? {
        guard item.kind == .transfer, item.paidBy == nil, let from = account(forKey: item.account, in: household),
              let to = account(forKey: item.toAccount, in: household) else { return nil }
        let window: TimeInterval = 4 * 86_400
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND kindRaw == %@ AND ((account == nil AND toAccount == %@) OR (account == %@ AND toAccount == nil)) AND date >= %@ AND date <= %@",
                                        household, EntryKind.transfer.rawValue, to, from,
                                        item.date.addingTimeInterval(-window) as NSDate, item.date.addingTimeInterval(window) as NSDate)
        return context.readAll(request).first {
            $0.original.amount == item.amount && $0.original.currency == item.currency && !$0.paidByOther
        }
    }

    /// You said the bank row and the broker's entry are one transfer: the
    /// entry gets its other side, and the row counts as imported.
    static func join(_ items: [Revolut.Item], household: Household, context: NSManagedObjectContext) {
        for item in items {
            guard let entry = oneSidedTransfer(item, household: household, context: context) else { continue }
            if entry.account == nil {
                entry.account = account(forKey: item.account, in: household)
            } else {
                entry.toAccount = account(forKey: item.toAccount, in: household)
            }
            entry.externalID = [entry.externalID, item.id].compactMap { $0 }.joined(separator: " & ")
        }
        context.saveReporting()
    }

    /// A transaction you entered by hand matches (same account, type and
    /// amount, within a day), so importing it would count it twice.
    static func matchesManualEntry(_ item: Revolut.Item, household: Household, context: NSManagedObjectContext) -> Bool {
        guard item.kind == .expense || item.kind == .income, let account = account(forKey: item.account, in: household) else { return false }
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND kindRaw == %@ AND account == %@ AND sourceRaw == %@ AND date >= %@ AND date <= %@",
                                        household, (item.kind == .expense ? EntryKind.expense : .income).rawValue, account,
                                        EntrySource.manual.rawValue,
                                        item.date.addingTimeInterval(-86_400 * 1.5) as NSDate, item.date.addingTimeInterval(86_400 * 1.5) as NSDate)
        return context.readAll(request).contains { $0.original.amount == item.amount && $0.original.currency == item.currency }
    }

    // MARK: Started dates (0.4.5)

    /// Imports before 0.4.5 dated Revolut transactions by Completed Date.
    /// The Started Date is in each import ID, so they're corrected in place.
    /// Dates changed by hand (not between the start and up to 14 days later)
    /// are left alone. Returns how many changed.
    @discardableResult
    static func fixStartedDates(_ household: Household, context: NSManagedObjectContext) -> Int {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND externalID BEGINSWITH %@", household, "revolut|")
        var count = 0
        for entry in context.readAll(request) {
            guard let id = entry.externalID, !id.hasSuffix("#fee"), let current = entry.date,
                  let started = Revolut.startedDate(fromImportID: id) else { continue }
            let delay = current.timeIntervalSince(started)
            guard delay > 0, delay <= 14 * 86_400 else { continue }
            entry.date = started
            count += 1
        }
        if count > 0 { context.saveReporting() }
        return count
    }

    // MARK: Import

    @discardableResult
    static func importItems(_ items: [Revolut.Item], household: Household, context: NSManagedObjectContext,
                            rates: [CurrencyCode: Decimal] = [:]) -> Int {
        var count = 0
        let interestCategory = household.categoryList.first { $0.displayName == "Interest & dividends" && $0.kind == .income }
        var places = PlaceStore.Lookup()
        for item in items where item.kind != .skip {
            // Paid by someone else: the money went into `toAccount`, from none of yours.
            guard let account = account(forKey: item.account ?? (item.paidBy != nil ? item.toAccount : nil), in: household) else { continue }
            // Without a rate it isn't imported (the preview asks for one first).
            guard let amounts = amounts(item, household: household, rates: rates) else { continue }
            let entry = LedgerEntry(context: context)
            entry.pocket = self.pocket(forKey: item.pocket, in: household)
            entry.toPocket = self.pocket(forKey: item.toPocket, in: household)
            entry.date = item.date
            entry.originalAmount = item.amount.number
            entry.originalCurrency = item.currency.rawValue
            entry.baseAmount = amounts.value.number
            entry.account = account
            entry.payer = account.owner ?? account.defaultForMembersList.first ?? household.memberList.first
            // A transfer from a joint account wasn't paid by either person.
            if item.kind == .transfer, account.owner == nil { entry.payer = nil }
            entry.household = household
            entry.sourceRaw = EntrySource.bankImport.rawValue
            entry.externalID = item.id
            if item.currency != household.currency {
                entry.countryCode = Country.forCurrency(item.currency)
            }
            switch item.kind {
            case .exchange:
                guard let received = amounts.received else { break }
                ExchangeStore.makeExchange(entry, from: amounts.from, to: received, value: amounts.value)
                entry.countryCode = nil
                entry.note = item.description
                if item.fee > 0 {
                    let fee = LedgerEntry(context: context)
                    fee.kind = .expense
                    fee.date = item.date
                    fee.baseAmount = (ExchangeRateService.shared.convert(item.fee, from: item.currency, to: household.currency,
                                                                         on: item.date, typed: rates, home: household.currency) ?? 0).number
                    fee.originalAmount = item.fee.number
                    fee.originalCurrency = item.currency.rawValue
                    fee.account = account
                    fee.payer = entry.payer
                    fee.household = household
                    fee.sourceRaw = EntrySource.bankImport.rawValue
                    fee.externalID = item.id + "#fee"
                    fee.payee = "Revolut"
                    fee.note = "Exchange fee"
                    fee.category = household.categoryList.first { $0.displayName == "Bank fees" && $0.kind == .expense }
                        ?? category(for: fee, household: household)
                }
            case .transfer:
                entry.kind = .transfer
                entry.toAccount = self.account(forKey: item.toAccount, in: household)
                // Between pockets of one account it's neither saving nor spending.
                entry.category = entry.account == entry.toAccount ? nil : entry.toAccount?.category
                entry.payee = item.payee
                entry.note = item.description
                if let to = entry.toAccount, to.kind.isLiability { AccountStore.splitDebtPayment(entry) }
                if let person = item.paidBy {
                    OtherPayerStore.add(person, to: household)
                    OtherPayerStore.mark(entry, paidBy: person)
                }
            case .expense, .income:
                entry.kind = item.kind == .expense ? .expense : .income
                let bank = bankName(for: item.id)
                if item.isInterest {
                    entry.category = interestCategory
                    entry.payee = bank
                    entry.note = item.description
                } else if item.isFee {
                    entry.place = places.findOrCreate(named: bank, in: household, context: context)
                    entry.payee = bank
                    entry.note = item.description
                    entry.category = household.categoryList.first { ["Fees & charges", "Bank fees"].contains($0.displayName) && $0.kind == .expense }
                        ?? category(for: entry, household: household)
                } else {
                    entry.place = places.findOrCreate(named: item.payee, in: household, context: context)
                    entry.payee = entry.place?.name
                    if let code = entry.place?.countryCode { entry.countryCode = code }
                    entry.category = category(for: entry, household: household)
                    if !item.description.isEmpty, bank != "Revolut" { entry.note = item.description }
                    if let mandate = item.mandate {
                        entry.note = [entry.note, "Mandate \(mandate)"].compactMap { $0 }.joined(separator: " · ")
                    }
                }
                if item.kind == .expense, item.isCardPayment, account.balanceAccount.collectsPoints {
                    entry.points = PointsStore.suggested(for: entry)
                }
            case .skip:
                break
            }
            count += 1
        }
        context.saveReporting()
        return count
    }

    /// The bank an imported row came from, by its ID.
    static func bankName(for id: String) -> String {
        if id.hasPrefix("sparkasse|") { return "Sparkasse" }
        if id.hasPrefix("comdirect|") { return "comdirect" }
        return "Revolut"
    }

    /// What an item comes to: both sides of an exchange and its value in
    /// the household currency. Nil while a rate is missing.
    static func amounts(_ item: Revolut.Item, household: Household, rates: [CurrencyCode: Decimal] = [:])
        -> (from: Money, received: Money?, value: Decimal)? {
        let home = household.currency
        func convert(_ money: Money, to currency: CurrencyCode) -> Money? {
            ExchangeRateService.shared.convert(money.amount, from: money.currency, to: currency, on: item.date,
                                               typed: rates, home: home).map { Money($0, currency) }
        }
        var from = Money(item.amount, item.currency)
        var received: Money?
        if item.kind == .exchange, let to = item.toCurrency {
            var other = Money(item.toAmount, to)
            // Only one side was in the file: the other from the ECB rate.
            if from.amount == 0 {
                guard let converted = convert(other, to: from.currency) else { return nil }
                from = converted
            }
            if other.amount == 0 {
                guard let converted = convert(from, to: to) else { return nil }
                other = converted
            }
            received = other
        }
        if from.currency == home { return (from, received, from.amount) }
        if let received, received.currency == home { return (from, received, received.amount) }
        guard let value = convert(from, to: home) else { return nil }
        return (from, received, value.amount)
    }

    /// The currency a rate has to be typed for before this can be imported.
    static func missingRate(_ item: Revolut.Item, household: Household) -> CurrencyCode? {
        guard amounts(item, household: household) == nil else { return nil }
        if item.currency != household.currency { return item.currency }
        return item.toCurrency
    }

    private static func category(for entry: LedgerEntry, household: Household) -> BudgetCategory? {
        if let place = entry.place, let usual = PlaceStore.usualCategory(for: place, kind: entry.kind) { return usual }
        let fallbackName = entry.kind == .income ? "Refunds" : "Miscellaneous"
        return household.categoryList.first { $0.displayName == fallbackName && entry.kind.categoryKinds.contains($0.kind) }
            ?? household.pickableCategories(entry.kind.categoryKinds).first
    }
}
