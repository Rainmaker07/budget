import CoreData
import SwiftUI
import TideKit
import UniformTypeIdentifiers

/// Imports a Revolut statement, a Sparkasse export or a comdirect export:
/// choose the Tide account (or pocket) for each Revolut product, Sparkasse
/// IBAN or comdirect account, say which names are your own accounts, check
/// the preview, import.
/// Nothing is matched by guessing: every product and name needs your choice
/// once (Tide remembers it).
struct RevolutImportView: View {
    let request: CSVImportRequest

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    /// Choice for a product or a name.
    enum Choice: Hashable {
        case account(String)
        /// A pocket inside an account (0.5.10), by its key.
        case pocket(String)
        /// A new pocket inside the account with this key.
        case newPocket(String)
        case create
        case notMine
    }

    /// What money from someone who isn't one of your accounts becomes (comdirect).
    enum IncomingChoice: Hashable {
        case income
        case paidBy(String)
        case skip
    }

    /// Override for one preview row.
    enum Override: Hashable {
        case kind(Revolut.Kind)
        case transfer(String)
    }

    @State private var rows: [Revolut.Row] = []
    @State private var sparkasseRows: [Sparkasse.Row] = []
    @State private var isSparkasse = false
    @State private var comdirectRows: [Comdirect.Row] = []
    @State private var isComdirect = false
    @State private var incomingChoice: [String: IncomingChoice] = [:]
    @State private var parseSkipped: [Revolut.Skipped] = []
    @State private var productChoice: [String: Choice] = [:]
    @State private var nameChoice: [String: Choice] = [:]
    @State private var overrides: [String: Override] = [:]
    /// Rows that look like ones already in Tide, imported anyway by choice.
    @State private var keptDuplicates = Set<String>()
    /// Rows that look like ones already in Tide that you confirmed to leave out.
    @State private var leftOutDuplicates = Set<String>()
    /// Exchange rates typed for dates Tide has no rate for.
    @State private var rates: [CurrencyCode: Decimal] = [:]
    @State private var memo = Memo()
    @State private var loaded = false
    @State private var result: String?

    var body: some View {
        let household = model.household
        let products = sourceProducts
        let names = sourceNames
        let bank = bankTitle
        let senders = incomingNames.filter { nameChoice[$0] == .notMine }
        let undecided = products.filter { productChoice[$0] == nil } + names.filter { nameChoice[$0] == nil }
            + senders.filter { incomingChoice[$0] == nil }
        // Worked out again only when a choice or the data changes.
        let picked = "\(String(describing: productChoice))\(String(describing: nameChoice))\(String(describing: overrides))\(String(describing: incomingChoice))"
            + "\(rows.count)|\(sparkasseRows.count)|\(comdirectRows.count)|\(DataStamp.value)"
        let _ = ExchangeRateService.shared.rates?.days.count
        let items = memo("planned", picked) { planned() }
        // Looking each row up in the database happens once per choice, not
        // on every tap.
        let found: Set<String> = memo("duplicates", picked) {
            let imported = RevolutImport.importedRowIDs(household, context: context)
            return Set(items.filter { item in
                item.rowIDs.contains(where: imported.contains) || RevolutImport.hasMatchingTransfer(item, household: household, context: context)
                    || RevolutImport.matchesManualEntry(item, household: household, context: context)
            }.map(\.id))
        }
        let isDuplicate: (Revolut.Item) -> Bool = { item in
            !keptDuplicates.contains(item.id) && found.contains(item.id)
        }
        let toImport = items.filter {
            $0.kind != .skip && ($0.account != nil || ($0.paidBy != nil && $0.toAccount != nil))
                && ($0.kind != .transfer || $0.toAccount != nil) && !isDuplicate($0)
        }
        let duplicates = items.filter { $0.kind != .skip && isDuplicate($0) }.count
        // Nothing is left out on its own: each match waits for your answer.
        let awaiting = items.filter { $0.kind != .skip && isDuplicate($0) && !leftOutDuplicates.contains($0.id) }
        let skipped = items.filter { $0.kind == .skip }
        let unrated = Set(toImport.compactMap { RevolutImport.missingRate($0, household: household) })
            .sorted { $0.rawValue < $1.rawValue }
        let missingRate = unrated.contains { (rates[$0] ?? 0) <= 0 }

        NavigationStack {
            TideForm {
                Section {
                    ForEach(products, id: \.self) { product in
                        picker(isSparkasse ? masked(product) : product, choice: binding(product, in: $productChoice), allowsNotMine: false,
                               allowsPockets: !isSparkasse && !isComdirect,
                               createTitle: isSparkasse || isComdirect ? "New account “\(newProductTitle(product))”" : "New account “Revolut \(product)”")
                    }
                } header: {
                    Text("\(bank) accounts in this file")
                } footer: {
                    Text(isSparkasse
                         ? "Choose the Tides account for your Sparkasse account (by its IBAN). Tides remembers it."
                         : isComdirect
                         ? "Choose the Tides account for each comdirect account in the file. Tides asks once and remembers it."
                         : "Revolut lists each of its accounts (\"products\") separately. Choose the Tides account for each one, or a pocket inside an account.")
                }

                if !names.isEmpty {
                    Section {
                        ForEach(names, id: \.self) { name in
                            picker("“\(name)”", choice: binding(name, in: $nameChoice), allowsNotMine: true,
                                   allowsPockets: true, createTitle: "New account “\(name)”")
                        }
                    } header: {
                        Text("Names in transfers")
                    } footer: {
                        Text("Is this one of your accounts (e.g. your name for transfers to your other bank, or a savings pocket)? Money to or from it becomes a transfer; between two pockets of one account it moves money between them. The name is saved on the account or pocket under Names in bank exports.")
                    }
                }

                if !senders.isEmpty {
                    Section {
                        ForEach(senders, id: \.self) { name in
                            incomingPicker(name)
                        }
                    } header: {
                        Text("Money from people")
                    } footer: {
                        Text("What should money received from these senders be? Income counts in your budget; “Paid by” only adds to the account, like a gift. Tides asks every time.")
                    }
                }

                if undecided.isEmpty, !unrated.isEmpty {
                    MissingRatesSection(currencies: unrated, rates: $rates)
                }

                if undecided.isEmpty {
                    Section {
                        // Every possible duplicate is shown: each needs an answer.
                        ForEach(items.enumerated().filter { $0.offset < 150 || isDuplicate($0.element) }.map(\.element)) { item in
                            row(item, duplicate: isDuplicate(item))
                        }
                    } header: {
                        Text("Preview")
                    } footer: {
                        Text("\(toImport.count) to import · \(duplicates) look like ones you have\(awaiting.isEmpty ? "" : " (\(awaiting.count) need your answer: tap a row)") · \(skipped.count + parseSkipped.count) skipped\(items.count > 150 ? " · showing the first 150 and every possible duplicate" : ""). Tap a row to change what it becomes.")
                    }
                } else {
                    Section {
                        Label("Choose an option for \(undecided.count == 1 ? "the item" : "all \(undecided.count) items") above to see the preview.",
                              systemImage: "hand.point.up.left")
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
            }
            .navigationTitle("Import from \(bank)")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import \(toImport.count)") { runImport(toImport) }
                        .disabled(!undecided.isEmpty || !awaiting.isEmpty || toImport.isEmpty || missingRate)
                }
            }
            .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil; dismiss() } })) {
                Button("OK", role: .cancel) {}
            }
            .onAppear(perform: load)
        }
    }

    // MARK: Source

    private var sourceProducts: [String] {
        if isComdirect { return Comdirect.sections(in: comdirectRows) }
        return isSparkasse ? Sparkasse.accounts(in: sparkasseRows) : Revolut.products(in: rows)
    }

    private var sourceNames: [String] {
        if isComdirect { return Comdirect.names(in: comdirectRows) }
        return isSparkasse ? Sparkasse.names(in: sparkasseRows) : Revolut.names(in: rows)
    }

    private var bankTitle: String { isComdirect ? "comdirect" : isSparkasse ? "Sparkasse" : "Revolut" }

    /// comdirect: senders of incoming transfers.
    private var incomingNames: [String] {
        guard isComdirect else { return [] }
        let incoming = comdirectRows.filter { $0.amount > 0 && $0.isTransfer && !$0.counterparty.isEmpty }
        let keys = Set(incoming.map { Revolut.nameKey($0.counterparty) })
        return sourceNames.filter { keys.contains(Revolut.nameKey($0)) }
    }

    // MARK: Choices

    private func binding(_ key: String, in dictionary: Binding<[String: Choice]>) -> Binding<Choice?> {
        Binding(get: { dictionary.wrappedValue[key] }, set: { dictionary.wrappedValue[key] = $0 })
    }

    private func incomingPicker(_ name: String) -> some View {
        Picker(selection: Binding(get: { incomingChoice[name] }, set: { incomingChoice[name] = $0 })) {
            Text("Choose…").tag(IncomingChoice?.none)
            Text("Income").tag(Optional(IncomingChoice.income))
            ForEach(Array(Set(OtherPayerStore.names(model.household) + [name])).sorted(), id: \.self) { person in
                Text("Paid by \(person)").tag(Optional(IncomingChoice.paidBy(person)))
            }
            Text("Skip").tag(Optional(IncomingChoice.skip))
        } label: {
            Text("“\(name)”").lineLimit(1)
        }
    }

    private func picker(_ title: String, choice: Binding<Choice?>, allowsNotMine: Bool, allowsPockets: Bool = false,
                        createTitle: String) -> some View {
        Picker(selection: choice) {
            Text("Choose…").tag(Choice?.none)
            ForEach(model.household.accountList, id: \.objectID) { account in
                Text(account.shortLabel).tag(Optional(Choice.account(RevolutImport.key(account))))
            }
            if allowsPockets {
                ForEach(model.household.accountList.filter(PocketStore.canHavePockets), id: \.objectID) { account in
                    ForEach(account.pocketList, id: \.objectID) { pocket in
                        Text("\(account.shortLabel) › \(pocket.displayName)").tag(Optional(Choice.pocket(RevolutImport.key(pocket))))
                    }
                }
                ForEach(model.household.accountList.filter(PocketStore.canHavePockets), id: \.objectID) { account in
                    Text("New pocket in \(account.shortLabel)").tag(Optional(Choice.newPocket(RevolutImport.key(account))))
                }
            }
            Text(createTitle).tag(Optional(Choice.create))
            if allowsNotMine {
                Text("Not my account").tag(Optional(Choice.notMine))
            }
        } label: {
            Text(title).lineLimit(1)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let household = model.household
        let labeled = RevolutImport.labeledNames(household)
        let labeledPockets = RevolutImport.labeledPocketNames(household)
        isComdirect = Comdirect.isExport(request.table)
        isSparkasse = !isComdirect && Sparkasse.isExport(request.table)
        if isComdirect {
            let parsed = Comdirect.parse(request.table)
            comdirectRows = parsed.rows
            parseSkipped = parsed.skipped
            for section in Comdirect.sections(in: comdirectRows) {
                if let key = RevolutImport.savedAccount(forProduct: productKey(section), in: household) {
                    productChoice[section] = .account(key)
                }
            }
        } else if isSparkasse {
            let parsed = Sparkasse.parse(request.table)
            sparkasseRows = parsed.rows
            parseSkipped = parsed.skipped
            for iban in Sparkasse.accounts(in: sparkasseRows) {
                if let key = RevolutImport.savedAccount(forProduct: productKey(iban), in: household) ?? labeled[Revolut.nameKey(iban)] {
                    productChoice[iban] = .account(key)
                }
            }
        } else {
            let parsed = Revolut.parse(request.table)
            rows = parsed.rows
            parseSkipped = parsed.skipped
            for product in Revolut.products(in: rows) {
                if let pocket = RevolutImport.savedPocket(forProduct: product, in: household) {
                    productChoice[product] = .pocket(pocket)
                } else if let key = RevolutImport.savedAccount(forProduct: product, in: household) {
                    productChoice[product] = .account(key)
                }
            }
        }
        let notMine = RevolutImport.notMine
        for name in sourceNames {
            let key = Revolut.nameKey(name)
            if let pocket = labeledPockets[key] {
                nameChoice[name] = .pocket(pocket)
            } else if let account = labeled[key] {
                nameChoice[name] = .account(account)
            } else if notMine.contains(key) {
                nameChoice[name] = .notMine
            } else if !isSparkasse, !isComdirect, let product = sourceProducts.first(where: { Revolut.nameKey($0) == key }) {
                // "To Instant Access Savings" is the product of that name.
                nameChoice[name] = productChoice[product]
            }
        }
    }

    // MARK: Plan

    /// Placeholder keys for accounts that will be created on import.
    private func newKey(_ title: String) -> String { "new|\(title)" }

    /// Placeholder for a pocket that will be created inside the account with this key.
    private func newPocketKey(_ title: String, in account: String) -> String { "newpocket|\(title)|\(account)" }

    /// Where a product's (or IBAN's, or comdirect account's) account is remembered.
    private func productKey(_ product: String) -> String {
        isComdirect ? "comdirect:\(product)" : isSparkasse ? "sparkasse:\(product)" : product
    }

    /// "DE89 •••• 3000" for an IBAN.
    private func masked(_ iban: String) -> String {
        let clean = iban.replacingOccurrences(of: " ", with: "")
        guard clean.count > 8 else { return clean.isEmpty ? "Sparkasse" : clean }
        return "\(clean.prefix(4)) •••• \(clean.suffix(4))"
    }

    private func newProductTitle(_ product: String) -> String {
        isComdirect ? "comdirect \(product)" : isSparkasse ? "Sparkasse" : "Revolut \(product)"
    }

    private func planned() -> [Revolut.Item] {
        let household = model.household
        var byProduct: [String: String] = [:]
        var pocketByProduct: [String: String] = [:]
        for (product, choice) in productChoice {
            switch choice {
            case .account(let key): byProduct[product] = key
            case .pocket(let key):
                if let pocket = RevolutImport.pocket(forKey: key, in: household), let account = pocket.account {
                    byProduct[product] = RevolutImport.key(account)
                    pocketByProduct[product] = key
                }
            case .newPocket(let account):
                byProduct[product] = account
                pocketByProduct[product] = newPocketKey(product, in: account)
            case .create: byProduct[product] = newKey(newProductTitle(product))
            case .notMine: break
            }
        }
        var byName = RevolutImport.labeledNames(household)
        var pocketByName: [String: String] = [:]
        for (key, pocket) in RevolutImport.labeledPocketNames(household) {
            if let account = RevolutImport.pocket(forKey: pocket, in: household)?.account {
                byName[key] = RevolutImport.key(account)
                pocketByName[key] = pocket
            }
        }
        for (name, choice) in nameChoice {
            let key = Revolut.nameKey(name)
            pocketByName[key] = nil
            switch choice {
            case .account(let account): byName[key] = account
            case .pocket(let pocket):
                if let account = RevolutImport.pocket(forKey: pocket, in: household)?.account {
                    byName[key] = RevolutImport.key(account)
                    pocketByName[key] = pocket
                }
            case .newPocket(let account):
                byName[key] = account
                pocketByName[key] = newPocketKey(name, in: account)
            case .create: byName[key] = newKey(name)
            case .notMine: byName[key] = nil
            }
        }
        let main = Revolut.products(in: rows).first { $0.lowercased() == "current" } ?? "Current"
        let base: [Revolut.Item]
        if isComdirect {
            var incoming: [String: Comdirect.Incoming] = [:]
            for (name, choice) in incomingChoice {
                switch choice {
                case .income: incoming[Revolut.nameKey(name)] = .income
                case .paidBy(let person): incoming[Revolut.nameKey(name)] = .paidBy(person)
                case .skip: incoming[Revolut.nameKey(name)] = .skip
                }
            }
            base = Comdirect.plan(comdirectRows, accountForSection: byProduct, accountForName: byName, incoming: incoming)
        } else if isSparkasse {
            base = Sparkasse.plan(sparkasseRows, accountForIBAN: byProduct, accountForName: byName)
        } else {
            base = Revolut.plan(rows, accountForProduct: byProduct, accountForName: byName, mainProduct: main,
                                pocketForProduct: pocketByProduct, pocketForName: pocketByName)
        }
        return base.map { item in
            var item = item
            switch overrides[item.id] {
            case .kind(let kind)?:
                if item.kind == .transfer {
                    // Back to money in or out of this account.
                    let own = byProduct.values.contains(item.account ?? "") ? item.account : item.toAccount
                    let isOut = item.account == own
                    item.account = own
                    item.toAccount = nil
                    item.kind = kind == .transfer ? (isOut ? .expense : .income) : kind
                } else {
                    item.kind = kind
                }
            case .transfer(let other)?:
                let own = item.account
                if item.kind == .income {
                    item.account = other
                    item.toAccount = own
                } else {
                    item.toAccount = other
                }
                item.kind = .transfer
            case nil:
                break
            }
            return item
        }
    }

    // MARK: Rows

    private func name(of key: String?) -> String {
        guard let key else { return "?" }
        if key.hasPrefix("new|") { return String(key.dropFirst(4)) }
        return RevolutImport.account(forKey: key, in: model.household)?.shortLabel ?? "?"
    }

    private func pocketName(_ key: String) -> String {
        if key.hasPrefix("newpocket|") { return key.components(separatedBy: "|").dropFirst().first ?? "pocket" }
        return RevolutImport.pocket(forKey: key, in: model.household)?.displayName ?? "pocket"
    }

    /// "Revolut Current › Holiday".
    private func place(_ account: String?, _ pocket: String?) -> String {
        guard let pocket else { return name(of: account) }
        return "\(name(of: account)) › \(pocketName(pocket))"
    }

    private func row(_ item: Revolut.Item, duplicate: Bool) -> some View {
        Menu {
            Button("Expense", systemImage: "arrow.up.right") { overrides[item.id] = .kind(.expense) }
            Button("Income", systemImage: "arrow.down.left") { overrides[item.id] = .kind(.income) }
            Menu("Transfer with…") {
                ForEach(model.household.accountList.filter { RevolutImport.key($0) != item.account }, id: \.objectID) { account in
                    Button(account.shortLabel) { overrides[item.id] = .transfer(RevolutImport.key(account)) }
                }
            }
            Button("Skip", systemImage: "nosign") { overrides[item.id] = .kind(.skip) }
            if duplicate {
                Button("Leave out (it's a duplicate)", systemImage: "minus.circle") { leftOutDuplicates.insert(item.id) }
                Button("Import anyway", systemImage: "plus.circle") { keptDuplicates.insert(item.id); leftOutDuplicates.remove(item.id) }
            } else if keptDuplicates.contains(item.id) {
                Button("Leave out again", systemImage: "minus.circle") { keptDuplicates.remove(item.id); leftOutDuplicates.insert(item.id) }
            }
            if overrides[item.id] != nil {
                Button("Undo change", systemImage: "arrow.uturn.backward") { overrides[item.id] = nil }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol(item))
                    .foregroundStyle(color(item))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.isInterest ? "Interest" : item.payee).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(detail(item, duplicate: duplicate))
                        .font(.caption)
                        .foregroundStyle(item.note != nil && item.kind != .skip ? TidePalette.accent(for: .watch) : TidePalette.secondaryText)
                        .lineLimit(2)
                }
                Spacer(minLength: 6)
                Text(Money(item.kind == .expense ? -item.amount : item.amount, item.currency).formatted(signed: item.kind != .transfer && item.kind != .exchange))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .strikethrough(item.kind == .skip || duplicate)
                    .foregroundStyle(item.kind == .income ? TidePalette.income : Color.primary)
            }
            .opacity(item.kind == .skip || duplicate ? 0.5 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func symbol(_ item: Revolut.Item) -> String {
        switch item.kind {
        case .expense: "arrow.up.right.circle.fill"
        case .income: "arrow.down.left.circle.fill"
        case .transfer: "arrow.left.arrow.right.circle.fill"
        case .exchange: "dollarsign.arrow.circlepath"
        case .skip: "nosign"
        }
    }

    private func color(_ item: Revolut.Item) -> Color {
        switch item.kind {
        case .expense: TidePalette.accent(for: .over)
        case .income: TidePalette.income
        case .transfer, .exchange: TidePalette.accent(for: .calm)
        case .skip: .gray
        }
    }

    private func detail(_ item: Revolut.Item, duplicate: Bool) -> String {
        let date = item.date.formatted(date: .abbreviated, time: .shortened)
        if duplicate {
            if RevolutImport.oneSidedTransfer(item, household: model.household, context: context) != nil {
                return "\(date) · same as a broker deposit? Leaving it out joins the two"
            }
            return "\(date) · already in Tides"
        }
        switch item.kind {
        case .skip: return "\(date) · skipped: \(item.note ?? "")"
        case .transfer:
            if let person = item.paidBy { return "\(date) · From \(person) → \(name(of: item.toAccount))" }
            return "\(date) · \(place(item.account, item.pocket)) → \(place(item.toAccount, item.toPocket))"
        case .exchange:
            let from = item.amount > 0 ? Money(item.amount, item.currency).formatted() : item.currency.rawValue
            let to = item.toAmount > 0 ? Money(item.toAmount, item.toCurrency ?? item.currency).formatted() : (item.toCurrency?.rawValue ?? "?")
            return "\(date) · Exchange \(from) → \(to)" + (item.note.map { " · " + $0 } ?? "")
        case .expense, .income:
            return "\(date) · \(item.kind == .expense ? "Expense" : "Income") · \(item.note ?? place(item.account, item.pocket))"
        }
    }

    // MARK: Import

    private func runImport(_ items: [Revolut.Item]) {
        let household = model.household
        // Create the accounts chosen as "new", then swap the placeholders.
        var created: [String: String] = [:]
        func ensure(_ key: String?, kind: AccountKind) -> String? {
            guard let key, key.hasPrefix("new|") else { return key }
            if let existing = created[key] { return existing }
            let account = Account(context: context)
            account.name = String(key.dropFirst(4))
            account.kind = kind
            account.icon = kind.defaultIcon
            account.institution = bankTitle
            account.currencyCode = household.currency.rawValue
            account.household = household
            account.sortOrder = Int16(household.accountList.count)
            account.colorName = "indigo"
            try? context.obtainPermanentIDs(for: [account])
            let real = RevolutImport.key(account)
            created[key] = real
            return real
        }
        func kindFor(product: String) -> AccountKind {
            if isSparkasse { return .current }
            let lower = product.lowercased()
            return ["saving", "deposit", "pocket", "tagesgeld", "festgeld"].contains { lower.contains($0) } ? .savings : .current
        }

        // Pockets chosen as "new": created inside their account.
        var createdPockets: [String: String] = [:]
        func ensurePocket(_ key: String?) -> String? {
            guard let key, key.hasPrefix("newpocket|") else { return key }
            if let existing = createdPockets[key] { return existing }
            let parts = key.components(separatedBy: "|")
            guard parts.count >= 3, let account = RevolutImport.account(forKey: parts.dropFirst(2).joined(separator: "|"), in: household)
            else { return nil }
            let pocket = PocketStore.create(name: parts[1], in: account, context: context)
            let real = RevolutImport.key(pocket)
            createdPockets[key] = real
            return real
        }

        // Products.
        for (product, choice) in productChoice {
            switch choice {
            case .account(let key):
                RevolutImport.remember(product: productKey(product), account: key)
                RevolutImport.rememberPocket(product: product, pocket: nil)
            case .pocket(let key):
                if let pocket = RevolutImport.pocket(forKey: key, in: household), let account = pocket.account {
                    RevolutImport.remember(product: productKey(product), account: RevolutImport.key(account))
                    RevolutImport.rememberPocket(product: product, pocket: key)
                }
            case .newPocket(let account):
                if let key = ensurePocket(newPocketKey(product, in: account)),
                   let pocket = RevolutImport.pocket(forKey: key, in: household), let owner = pocket.account {
                    RevolutImport.remember(product: productKey(product), account: RevolutImport.key(owner))
                    RevolutImport.rememberPocket(product: product, pocket: key)
                }
            case .create:
                if let key = ensure(newKey(newProductTitle(product)), kind: kindFor(product: product)) {
                    RevolutImport.remember(product: productKey(product), account: key)
                    RevolutImport.rememberPocket(product: product, pocket: nil)
                }
            case .notMine: break
            }
        }
        // Names: save them on the accounts or pockets so the next import knows them.
        func forget(_ name: String) {
            let key = Revolut.nameKey(name)
            for account in household.accountList {
                if account.importNameList.contains(where: { Revolut.nameKey($0) == key }) {
                    account.importNameList = account.importNameList.filter { Revolut.nameKey($0) != key }
                }
                for pocket in account.pocketList where pocket.importNameList.contains(where: { Revolut.nameKey($0) == key }) {
                    pocket.importNameList = pocket.importNameList.filter { Revolut.nameKey($0) != key }
                }
            }
        }
        var notMine = RevolutImport.notMine
        for (name, choice) in nameChoice {
            let key = Revolut.nameKey(name)
            switch choice {
            case .account(let accountKey):
                forget(name)
                if let account = RevolutImport.account(forKey: accountKey, in: household) {
                    account.importNameList = account.importNameList + [name]
                }
                notMine.remove(key)
            case .pocket(let pocketKey):
                if let pocket = RevolutImport.pocket(forKey: pocketKey, in: household) {
                    forget(name)
                    pocket.importNameList = pocket.importNameList + [name]
                }
                notMine.remove(key)
            case .newPocket(let account):
                if let pocketKey = ensurePocket(newPocketKey(name, in: account)),
                   let pocket = RevolutImport.pocket(forKey: pocketKey, in: household) {
                    forget(name)
                    pocket.importNameList = pocket.importNameList + [name]
                }
                notMine.remove(key)
            case .create:
                forget(name)
                if let accountKey = ensure(newKey(name), kind: .current),
                   let account = RevolutImport.account(forKey: accountKey, in: household) {
                    account.importNameList = account.importNameList + [name]
                }
                notMine.remove(key)
            case .notMine:
                forget(name)
                notMine.insert(key)
            }
        }
        RevolutImport.notMine = notMine

        let resolved = items.map { item -> Revolut.Item in
            var item = item
            item.account = ensure(item.account, kind: .current)
            item.toAccount = ensure(item.toAccount, kind: .current)
            item.pocket = ensurePocket(item.pocket)
            item.toPocket = ensurePocket(item.toPocket)
            return item
        }
        // Left out because it's the other half of a broker's entry: join them.
        RevolutImport.join(planned().filter { leftOutDuplicates.contains($0.id) && !keptDuplicates.contains($0.id) },
                           household: household, context: context)
        let count = RevolutImport.importItems(resolved, household: household, context: context, rates: rates)
        model.refresh()
        result = count == 1 ? "1 transaction imported." : "\(count) transactions imported."
    }
}

/// Asks what a currency was worth when the ECB rate isn't there.
struct MissingRatesSection: View {
    let currencies: [CurrencyCode]
    @Binding var rates: [CurrencyCode: Decimal]
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            ForEach(currencies, id: \.self) { code in
                AmountTextField(title: "1 \(code.rawValue) is worth",
                                value: Binding(get: { rates[code] ?? 0 }, set: { rates[code] = $0 }),
                                currency: model.currency, precise: true)
            }
        } header: {
            Text("Exchange rates")
        } footer: {
            Text("Tides is getting the European Central Bank's rates for these dates. If none arrives, enter one; nothing is counted 1:1.")
        }
    }
}

/// Opens a CSV file and shows the right importer: Revolut statements get
/// their own, everything else the column-matching one.
struct BankCSVImporter: ViewModifier {
    @Binding var isPresented: Bool
    @State private var generic: CSVImportRequest?
    @State private var revolut: CSVImportRequest?
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.commaSeparatedText, .plainText, .text, .data]) { result in
                guard case .success(let url) = result else { return }
                do {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
                    guard let table = CSVTable.parse(text), !table.rows.isEmpty else {
                        error = "This file has no rows Tides can read."
                        return
                    }
                    let request = CSVImportRequest(name: url.lastPathComponent, table: table)
                    if Revolut.isExport(table) || Sparkasse.isExport(table) || Comdirect.isExport(table) { revolut = request } else { generic = request }
                } catch {
                    self.error = error.localizedDescription
                }
            }
            .sheet(item: $generic) { CSVImportView(request: $0) }
            .sheet(item: $revolut) { RevolutImportView(request: $0) }
            .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            }
    }
}

extension View {
    func bankCSVImporter(isPresented: Binding<Bool>) -> some View {
        modifier(BankCSVImporter(isPresented: isPresented))
    }
}
