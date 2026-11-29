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
        get { Set(defaults.stringArray(forKey: "revolut.notMine") ?? []) }
        set { defaults.set(Array(newValue), forKey: "revolut.notMine") }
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
        request.predicate = NSPredicate(format: "household == %@ AND externalID BEGINSWITH %@", household, "revolut|")
        var ids = Set<String>()
        for entry in (try? context.fetch(request)) ?? [] {
            for part in (entry.externalID ?? "").components(separatedBy: " & ") { ids.insert(part) }
        }
        return ids
    }

    /// A transfer between the same accounts for the same amount within 10
    /// minutes already exists (e.g. imported from the other bank's file).
    static func hasMatchingTransfer(_ item: Revolut.Item, household: Household, context: NSManagedObjectContext) -> Bool {
        guard item.kind == .transfer, let from = account(forKey: item.account, in: household),
              let to = account(forKey: item.toAccount, in: household) else { return false }
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND kindRaw == %@ AND account == %@ AND toAccount == %@ AND date >= %@ AND date <= %@",
                                        household, EntryKind.transfer.rawValue, from, to,
                                        item.date.addingTimeInterval(-600) as NSDate, item.date.addingTimeInterval(600) as NSDate)
        return ((try? context.fetch(request)) ?? []).contains { $0.original.amount == item.amount }
    }

    // MARK: Import

    @discardableResult
    static func importItems(_ items: [Revolut.Item], household: Household, context: NSManagedObjectContext) -> Int {
        var count = 0
        let interestCategory = household.categoryList.first { $0.displayName == "Interest & dividends" && $0.kind == .income }
        for item in items where item.kind != .skip {
            guard let account = account(forKey: item.account, in: household) else { continue }
            let entry = LedgerEntry(context: context)
            entry.date = item.date
            entry.originalAmount = item.amount.number
            entry.originalCurrency = item.currency.rawValue
            entry.baseAmount = base(item, household: household).number
            entry.account = account
            entry.payer = account.owner ?? account.defaultForMembersList.first ?? household.memberList.first
            entry.household = household
            entry.sourceRaw = EntrySource.bankImport.rawValue
            entry.externalID = item.id
            if item.currency != household.currency {
                entry.countryCode = Country.forCurrency(item.currency)
            }
            switch item.kind {
            case .transfer:
                entry.kind = .transfer
                entry.toAccount = self.account(forKey: item.toAccount, in: household)
                entry.category = entry.toAccount?.category
                entry.payee = item.payee
                entry.note = item.description
                if let to = entry.toAccount, to.kind.isLiability { AccountStore.splitDebtPayment(entry) }
            case .expense, .income:
                entry.kind = item.kind == .expense ? .expense : .income
                if item.isInterest {
                    entry.category = interestCategory
                    entry.payee = "Revolut"
                    entry.note = item.description
                } else {
                    entry.place = PlaceStore.findOrCreate(named: item.payee, in: household, context: context)
                    entry.payee = entry.place?.name
                    if let code = entry.place?.countryCode { entry.countryCode = code }
                    entry.category = category(for: entry, household: household)
                }
            case .skip:
                break
            }
            count += 1
        }
        try? context.save()
        return count
    }

    private static func base(_ item: Revolut.Item, household: Household) -> Decimal {
        guard item.currency != household.currency,
              let rate = ExchangeRateService.shared.rates?.rate(from: item.currency, to: household.currency, on: item.date)
        else { return item.amount }
        return rate.convert(Money(item.amount, item.currency)).amount
    }

    private static func category(for entry: LedgerEntry, household: Household) -> BudgetCategory? {
        if let place = entry.place, let usual = PlaceStore.usualCategory(for: place, kind: entry.kind) { return usual }
        let fallbackName = entry.kind == .income ? "Refunds" : "Miscellaneous"
        return household.categoryList.first { $0.displayName == fallbackName && entry.kind.categoryKinds.contains($0.kind) }
            ?? household.pickableCategories(entry.kind.categoryKinds).first
    }
}
