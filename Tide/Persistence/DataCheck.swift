import CoreData
import Foundation
import TideKit

/// Finds values the bugs fixed in 0.8.7 may have damaged, and possible
/// duplicates. It only looks: each change is made when you tap it.
@MainActor
enum DataCheck {
    struct Fix: Identifiable {
        var title: String
        var isDestructive = false
        var apply: @MainActor () -> Void
        var id: String { title }
    }

    struct Issue: Identifiable {
        /// Stable across launches, so "It's right" is remembered.
        var id: String
        var section: Section
        var title: String
        var detail: String
        var fixes: [Fix] = []
        /// A transaction to open and look at.
        var entry: LedgerEntry?
    }

    enum Section: String, CaseIterable {
        case signs = "Debts saved as money you have"
        case prices = "Prices and quantities"
        case rates = "Foreign money counted one to one"
        case transfers = "Transfer destinations"
        case defaults = "Default accounts"
        case transactions = "Possible duplicate transactions"
        case lists = "Possible duplicates"

        var explanation: String {
            switch self {
            case .signs: "A debt's balance should be below zero."
            case .prices: "Far from the other prices of the same holding, as if a decimal point was lost."
            case .rates: "The amount in your main currency equals the foreign amount."
            case .transfers: "These don't go to the account linked to their category."
            case .defaults: "Saving an account could make it its owner's default without asking."
            case .transactions: "Same day, amount, place and account."
            case .lists: "The same name twice, for example after syncing two devices."
            }
        }
    }

    // MARK: Ignored

    private static let ignoredKey = SettingsKey.dataCheckIgnored

    static var ignored: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: ignoredKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: ignoredKey) }
    }

    // MARK: Looking

    static func issues(_ household: Household, context: NSManagedObjectContext) -> [Issue] {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@", household)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        let entries = context.readAll(request)
        let accounts = Array((household.accounts as? Set<Account>) ?? []).sorted { $0.shortLabel < $1.shortLabel }

        var found = signs(accounts, context: context)
        found += prices(household, context: context)
        found += rates(entries, household: household, context: context)
        found += transfers(entries, context: context)
        found += defaults(household, context: context)
        found += duplicateEntries(entries, context: context)
        found += duplicateLists(household, accounts: accounts, context: context)
        let skip = ignored
        return found.filter { !skip.contains($0.id) }
    }

    private static func key(_ object: NSManagedObject) -> String {
        (object.value(forKey: "id") as? UUID)?.uuidString ?? object.objectID.uriRepresentation().absoluteString
    }

    private static func day(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .omitted) ?? "no date"
    }

    private static func signs(_ accounts: [Account], context: NSManagedObjectContext) -> [Issue] {
        var found: [Issue] = []
        for account in accounts where account.kind.isLiability {
            if let opening = account.openingBalance?.decimalValue, opening > 0 {
                found.append(Issue(
                    id: "sign.open.\(key(account))", section: .signs, title: account.shortLabel,
                    detail: "Opening balance is +\(Money(opening, account.currency).formatted()).",
                    fixes: [Fix(title: "Make it a debt") {
                        account.openingBalance = NSDecimalNumber(decimal: -opening)
                        context.saveReporting()
                    }]))
            }
            for snapshot in AccountStore.snapshots(for: account) {
                guard let balance = snapshot.balance?.decimalValue, balance > 0 else { continue }
                found.append(Issue(
                    id: "sign.snapshot.\(key(snapshot))", section: .signs,
                    title: "\(account.shortLabel) · \(snapshot.monthID ?? "")",
                    detail: "Month-end balance is +\(Money(balance, account.currency).formatted()).",
                    fixes: [Fix(title: "Make it a debt") {
                        snapshot.balance = NSDecimalNumber(decimal: -balance)
                        context.saveReporting()
                    }]))
            }
        }
        return found
    }

    private static func prices(_ household: Household, context: NSManagedObjectContext) -> [Issue] {
        var found: [Issue] = []
        for holding in InvestmentStore.holdings(household) where !holding.isMetal {
            let trades = holding.tradeList
            func others(than trade: Trade?) -> Decimal? {
                var values = trades.filter { $0 != trade && ($0.priceCurrency ?? holding.currencyCode) == holding.currencyCode }
                    .compactMap { $0.price?.decimalValue }
                if let last = holding.price { values.append(last) }
                return DataCheckMath.median(values)
            }
            let tradePrices = trades.compactMap { $0.price?.decimalValue }
            if let last = holding.price, let reference = DataCheckMath.median(tradePrices),
               let factor = DataCheckMath.misreadFactor(last, reference: reference) {
                let fixed = last / factor
                found.append(Issue(
                    id: "price.last.\(key(holding))", section: .prices, title: holding.displayName,
                    detail: "Current price \(Money(last, holding.currency).formatted()), trades are around \(Money(reference, holding.currency).formatted()).",
                    fixes: [Fix(title: "Change to \(fixed.formatted())") {
                        holding.lastPrice = NSDecimalNumber(decimal: fixed)
                        context.saveReporting()
                    }]))
            }
            for trade in trades {
                guard let price = trade.price?.decimalValue, let quantity = trade.quantity?.decimalValue,
                      price > 0, quantity > 0 else { continue }
                let amount = trade.amount?.decimalValue ?? 0
                let tradeCurrency = trade.priceCurrency ?? holding.currencyCode ?? "EUR"
                let sameCurrency = tradeCurrency == (holding.account?.currency.rawValue ?? "")
                let title = "\(holding.displayName) · \(day(trade.date))"
                let line = "\(quantity.formatted()) × \(price.formatted()) \(tradeCurrency)"
                if tradeCurrency == (holding.currencyCode ?? "EUR"), let reference = others(than: trade),
                   let factor = DataCheckMath.misreadFactor(price, reference: reference) {
                    let fixed = price / factor
                    found.append(Issue(
                        id: "price.trade.\(key(trade))", section: .prices, title: title,
                        detail: "\(line): other prices are around \(reference.formatted()).",
                        fixes: [Fix(title: "Change price to \(fixed.formatted())") {
                            // A total worked out from the wrong price follows it.
                            let gross = quantity * price
                            if sameCurrency, amount > gross / 2, amount < gross * 2 {
                                trade.amount = NSDecimalNumber(decimal: (amount - gross + quantity * fixed).rounded(scale: 2))
                            }
                            trade.price = NSDecimalNumber(decimal: fixed)
                            context.saveReporting()
                        }]))
                } else if sameCurrency, amount > 0,
                          let factor = DataCheckMath.misreadFactor(quantity * price, reference: amount) {
                    let fixed = quantity / factor
                    found.append(Issue(
                        id: "price.quantity.\(key(trade))", section: .prices, title: title,
                        detail: "\(line) doesn't fit the total of \(amount.formatted()) \(tradeCurrency).",
                        fixes: [Fix(title: "Change quantity to \(fixed.formatted())") {
                            trade.quantity = NSDecimalNumber(decimal: fixed)
                            context.saveReporting()
                        }]))
                }
            }
        }
        return found
    }

    private static func rates(_ entries: [LedgerEntry], household: Household, context: NSManagedObjectContext) -> [Issue] {
        let home = household.currency
        return entries.compactMap { entry -> Issue? in
            guard let code = entry.originalCurrency, code != home.rawValue,
                  let original = entry.originalAmount?.decimalValue, original != 0, original == entry.base,
                  entry.exchangeReceived?.currency != home else { return nil }
            var issue = Issue(
                id: "rate.\(key(entry))", section: .rates, title: "\(entry.title) · \(day(entry.date))",
                detail: "\(entry.original.formatted()) counts as \(Money(entry.base, home).formatted()).",
                entry: entry)
            if let date = entry.date, let rate = ExchangeRateService.shared.exactRate(from: CurrencyCode(code), to: home, on: date) {
                let value = rate.convert(entry.original).amount.rounded(scale: 2)
                issue.fixes = [Fix(title: "Count as \(Money(value, home).formatted())") {
                    setValue(value, of: entry)
                    context.saveReporting()
                }]
            }
            return issue
        }
    }

    /// Changes what a transaction is worth; split parts keep their shares.
    static func setValue(_ value: Decimal, of entry: LedgerEntry) {
        let old = entry.base
        let splits = entry.splitList
        entry.baseAmount = value.number
        defer { ReimbursementStore.resettle(entry) }
        guard old != 0, !splits.isEmpty else { return }
        var left = value
        for (index, split) in splits.enumerated() {
            let part = index == splits.count - 1 ? left
                : ((split.amount?.decimalValue ?? 0) * value / old).rounded(scale: 2)
            split.amount = part.number
            left -= part
        }
    }

    private static func transfers(_ entries: [LedgerEntry], context: NSManagedObjectContext) -> [Issue] {
        entries.compactMap { entry -> Issue? in
            guard entry.kind == .transfer, !entry.isExchange, !PocketStore.isPocketMove(entry),
                  let category = entry.category, let destination = entry.toAccount else { return nil }
            var linked = (category.accounts as? Set<Account>) ?? []
            if linked.isEmpty { linked = (category.parent?.accounts as? Set<Account>) ?? [] }
            linked = linked.filter { !$0.isArchived }
            guard !linked.isEmpty, !linked.contains(destination), !linked.contains(destination.balanceAccount) else { return nil }
            let first = linked.sorted { $0.shortLabel < $1.shortLabel }[0]
            return Issue(
                id: "transfer.\(key(entry)).\(key(destination))", section: .transfers,
                title: "\(entry.title) · \(day(entry.date))",
                detail: "Goes to \(destination.shortLabel); \(category.displayName) is linked to \(first.shortLabel).",
                fixes: [Fix(title: "Send to \(first.shortLabel)") {
                    entry.toAccount = first
                    entry.toPocket = nil
                    AccountStore.splitDebtPayment(entry)
                    context.saveReporting()
                }],
                entry: entry)
        }
    }

    private static func defaults(_ household: Household, context: NSManagedObjectContext) -> [Issue] {
        household.memberList.compactMap { member -> Issue? in
            guard let account = member.defaultAccount else { return nil }
            return Issue(
                id: "default.\(key(member)).\(key(account))", section: .defaults, title: member.displayName,
                detail: "New transactions start on \(account.shortLabel).",
                fixes: [Fix(title: "Remove default") {
                    member.defaultAccount = nil
                    context.saveReporting()
                }])
        }
    }

    private static func duplicateEntries(_ entries: [LedgerEntry], context: NSManagedObjectContext) -> [Issue] {
        let groups = Dictionary(grouping: entries.filter { $0.date != nil }) { entry in
            [String(DuplicateCandidate.day(of: entry.date ?? .now)), entry.kind.rawValue, "\(entry.base)",
             PlaceName.key(entry.placeName ?? ""), entry.account.map(key) ?? "", entry.toAccount.map(key) ?? ""]
                .joined(separator: "|")
        }
        return groups.values.filter { $0.count > 1 }
            .sorted { ($0[0].date ?? .distantPast) > ($1[0].date ?? .distantPast) }
            .flatMap { group -> [Issue] in
                let ordered = group.sorted { key($0) < key($1) }
                return ordered.dropFirst().map { copy in
                    Issue(
                        id: "duplicate.\(key(copy))", section: .transactions,
                        title: "\(copy.title) · \(day(copy.date))",
                        detail: "\(Money(copy.base, copy.household?.currency ?? .eur).formatted()), \(ordered.count) times on \(copy.account?.shortLabel ?? "no account").",
                        fixes: [Fix(title: "Delete one", isDestructive: true) {
                            UndoCenter.shared.delete([copy], named: "Delete Transaction", context: context)
                        }],
                        entry: copy)
                }
            }
    }

    private static func duplicateLists(_ household: Household, accounts: [Account], context: NSManagedObjectContext) -> [Issue] {
        var found: [Issue] = []
        func groups<Item: NSManagedObject>(_ items: [Item], by name: (Item) -> String) -> [[Item]] {
            Dictionary(grouping: items, by: name).values
                .filter { $0.count > 1 }
                .map { $0.sorted { key($0) < key($1) } }
        }

        for group in groups(PlaceStore.all(in: household, context: context), by: { PlaceName.key($0.name ?? "") }) {
            // Keep the one used most.
            let ordered = group.sorted { $0.entryList.count > $1.entryList.count }
            for copy in ordered.dropFirst() {
                found.append(Issue(
                    id: "place.\(key(copy))", section: .lists, title: "Place: \(copy.name ?? "")",
                    detail: "\(copy.entryList.count) and \(ordered[0].entryList.count) transactions.",
                    fixes: [Fix(title: "Merge into one") { PlaceStore.merge(copy, into: ordered[0], context: context) }]))
            }
        }

        let active = accounts.filter { !$0.isArchived }
        for group in groups(active, by: { "\(PlaceName.key($0.shortLabel))|\($0.kind.rawValue)|\($0.currency.rawValue)|\($0.owner.map(key) ?? "")" }) {
            let ordered = group.sorted { AccountStore.entries(for: $0).count > AccountStore.entries(for: $1).count }
            for copy in ordered.dropFirst() where AccountMerge.problem(copy, ordered[0]) == nil {
                found.append(Issue(
                    id: "account.\(key(copy))", section: .lists, title: "Account: \(copy.shortLabel)",
                    detail: "\(AccountStore.entries(for: copy).count) and \(AccountStore.entries(for: ordered[0]).count) transactions.",
                    fixes: [Fix(title: "Merge into one") { AccountMerge.merge(copy, into: ordered[0], context: context) }]))
            }
        }

        let categories = (household.categories as? Set<BudgetCategory>) ?? []
        for group in groups(Array(categories), by: { "\(PlaceName.key($0.displayName))|\($0.kind.rawValue)|\($0.parent.map(key) ?? "")" }) {
            let ordered = group.sorted { ($0.entries?.count ?? 0) > ($1.entries?.count ?? 0) }
            // Categories with their own subcategories are left to you.
            for copy in ordered.dropFirst() where (copy.children?.count ?? 0) == 0 {
                found.append(Issue(
                    id: "category.\(key(copy))", section: .lists, title: "Category: \(copy.displayName)",
                    detail: "\(copy.entries?.count ?? 0) and \(ordered[0].entries?.count ?? 0) transactions.",
                    fixes: [Fix(title: "Merge into one") {
                        CategoryStore.delete(copy, movingTransactionsTo: ordered[0], mergingBudgets: true, context: context)
                        context.saveReporting()
                    }]))
            }
            for budgeted in ordered {
                found += monthDuplicates(Array((budgeted.budgets as? Set<MonthlyBudget>) ?? []), month: \.monthID,
                                         value: \.amount, name: "Budget: \(budgeted.displayName)",
                                         currency: household.currency, context: context)
            }
        }
        for category in categories where !found.contains(where: { $0.title == "Budget: \(category.displayName)" }) {
            found += monthDuplicates(Array((category.budgets as? Set<MonthlyBudget>) ?? []), month: \.monthID,
                                     value: \.amount, name: "Budget: \(category.displayName)",
                                     currency: household.currency, context: context)
        }
        for account in accounts {
            found += monthDuplicates(AccountStore.snapshots(for: account), month: \.monthID, value: \.balance,
                                     name: "Balance: \(account.shortLabel)", currency: account.currency, context: context)
        }
        return found
    }

    /// Two budgets (or month-end balances) for one month: you pick which stays.
    private static func monthDuplicates<Item: NSManagedObject>(
        _ items: [Item], month: KeyPath<Item, String?>, value: KeyPath<Item, NSDecimalNumber?>,
        name: String, currency: CurrencyCode, context: NSManagedObjectContext
    ) -> [Issue] {
        Dictionary(grouping: items) { $0[keyPath: month] ?? "" }
            .filter { $0.value.count > 1 }
            .sorted { $0.key > $1.key }
            .map { monthID, group in
                let ordered = group.sorted { key($0) < key($1) }
                var titles = Set<String>()
                let fixes = ordered.compactMap { kept -> Fix? in
                    let amount = Money(kept[keyPath: value]?.decimalValue ?? 0, currency).formatted()
                    guard titles.insert(amount).inserted else { return nil }
                    return Fix(title: "Keep \(amount)") {
                        for other in ordered where other != kept { context.delete(other) }
                        context.saveReporting()
                    }
                }
                return Issue(id: "month.\(key(ordered[0])).\(monthID)", section: .lists, title: name,
                             detail: "\(ordered.count) values for \(monthID).", fixes: fixes)
            }
    }
}
