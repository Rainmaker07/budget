import CoreData
import SwiftUI
import TideKit
import UniformTypeIdentifiers

/// Imports a Revolut statement or a Sparkasse export: choose the Tide account
/// for each Revolut product (or Sparkasse IBAN), say which names are your own
/// accounts, check the preview, import.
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
        case create
        case notMine
    }

    /// Override for one preview row.
    enum Override: Hashable {
        case kind(Revolut.Kind)
        case transfer(String)
    }

    @State private var rows: [Revolut.Row] = []
    @State private var sparkasseRows: [Sparkasse.Row] = []
    @State private var isSparkasse = false
    @State private var parseSkipped: [Revolut.Skipped] = []
    @State private var productChoice: [String: Choice] = [:]
    @State private var nameChoice: [String: Choice] = [:]
    @State private var overrides: [String: Override] = [:]
    @State private var loaded = false
    @State private var result: String?

    var body: some View {
        let household = model.household
        let products = isSparkasse ? Sparkasse.accounts(in: sparkasseRows) : Revolut.products(in: rows)
        let names = isSparkasse ? Sparkasse.names(in: sparkasseRows) : Revolut.names(in: rows)
        let bank = isSparkasse ? "Sparkasse" : "Revolut"
        let undecided = products.filter { productChoice[$0] == nil } + names.filter { nameChoice[$0] == nil }
        let items = planned()
        let imported = RevolutImport.importedRowIDs(household, context: context)
        let isDuplicate: (Revolut.Item) -> Bool = { item in
            item.rowIDs.contains(where: imported.contains) || RevolutImport.hasMatchingTransfer(item, household: household, context: context)
                || RevolutImport.matchesManualEntry(item, household: household, context: context)
        }
        let toImport = items.filter { $0.kind != .skip && $0.account != nil && ($0.kind != .transfer || $0.toAccount != nil) && !isDuplicate($0) }
        let duplicates = items.filter { $0.kind != .skip && isDuplicate($0) }.count
        let skipped = items.filter { $0.kind == .skip }

        NavigationStack {
            TideForm {
                Section {
                    ForEach(products, id: \.self) { product in
                        picker(isSparkasse ? masked(product) : product, choice: binding(product, in: $productChoice), allowsNotMine: false,
                               createTitle: isSparkasse ? "New account “Sparkasse”" : "New account “Revolut \(product)”")
                    }
                } header: {
                    Text("\(bank) accounts in this file")
                } footer: {
                    Text(isSparkasse
                         ? "Choose the Tide account for your Sparkasse account (by its IBAN). Tide remembers it."
                         : "Revolut lists each of its accounts (\"products\") separately. Choose the Tide account for each one.")
                }

                if !names.isEmpty {
                    Section {
                        ForEach(names, id: \.self) { name in
                            picker("“\(name)”", choice: binding(name, in: $nameChoice), allowsNotMine: true,
                                   createTitle: "New account “\(name)”")
                        }
                    } header: {
                        Text("Names in transfers")
                    } footer: {
                        Text("Is this one of your accounts (e.g. your name for transfers to your other bank, or a savings pocket)? Money to or from it becomes a transfer. The name is saved on the account under Names in bank exports.")
                    }
                }

                if undecided.isEmpty {
                    Section {
                        ForEach(items.prefix(150)) { item in
                            row(item, duplicate: isDuplicate(item))
                        }
                    } header: {
                        Text("Preview")
                    } footer: {
                        Text("\(toImport.count) to import · \(duplicates) already imported · \(skipped.count + parseSkipped.count) skipped\(items.count > 150 ? " · showing the first 150" : ""). Tap a row to change what it becomes.")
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
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import \(toImport.count)") { runImport(toImport) }
                        .disabled(!undecided.isEmpty || toImport.isEmpty)
                }
            }
            .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil; dismiss() } })) {
                Button("OK", role: .cancel) {}
            }
            .onAppear(perform: load)
        }
    }

    // MARK: Choices

    private func binding(_ key: String, in dictionary: Binding<[String: Choice]>) -> Binding<Choice?> {
        Binding(get: { dictionary.wrappedValue[key] }, set: { dictionary.wrappedValue[key] = $0 })
    }

    private func picker(_ title: String, choice: Binding<Choice?>, allowsNotMine: Bool, createTitle: String) -> some View {
        Picker(selection: choice) {
            Text("Choose…").tag(Choice?.none)
            ForEach(model.household.accountList, id: \.objectID) { account in
                Text(account.shortLabel).tag(Optional(Choice.account(RevolutImport.key(account))))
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
        isSparkasse = Sparkasse.isExport(request.table)
        if isSparkasse {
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
                if let key = RevolutImport.savedAccount(forProduct: product, in: household) {
                    productChoice[product] = .account(key)
                }
            }
        }
        let notMine = RevolutImport.notMine
        for name in (isSparkasse ? Sparkasse.names(in: sparkasseRows) : Revolut.names(in: rows)) {
            let key = Revolut.nameKey(name)
            if let account = labeled[key] {
                nameChoice[name] = .account(account)
            } else if notMine.contains(key) {
                nameChoice[name] = .notMine
            }
        }
    }

    // MARK: Plan

    /// Placeholder keys for accounts that will be created on import.
    private func newKey(_ title: String) -> String { "new|\(title)" }

    /// Where a product's (or IBAN's) account is remembered.
    private func productKey(_ product: String) -> String { isSparkasse ? "sparkasse:\(product)" : product }

    /// "DE89 •••• 3000" for an IBAN.
    private func masked(_ iban: String) -> String {
        let clean = iban.replacingOccurrences(of: " ", with: "")
        guard clean.count > 8 else { return clean.isEmpty ? "Sparkasse" : clean }
        return "\(clean.prefix(4)) •••• \(clean.suffix(4))"
    }

    private func newProductTitle(_ product: String) -> String { isSparkasse ? "Sparkasse" : "Revolut \(product)" }

    private func planned() -> [Revolut.Item] {
        var byProduct: [String: String] = [:]
        for (product, choice) in productChoice {
            switch choice {
            case .account(let key): byProduct[product] = key
            case .create: byProduct[product] = newKey(newProductTitle(product))
            case .notMine: break
            }
        }
        var byName = RevolutImport.labeledNames(model.household)
        for (name, choice) in nameChoice {
            let key = Revolut.nameKey(name)
            switch choice {
            case .account(let account): byName[key] = account
            case .create: byName[key] = newKey(name)
            case .notMine: byName[key] = nil
            }
        }
        let main = Revolut.products(in: rows).first { $0.lowercased() == "current" } ?? "Current"
        let base = isSparkasse
            ? Sparkasse.plan(sparkasseRows, accountForIBAN: byProduct, accountForName: byName)
            : Revolut.plan(rows, accountForProduct: byProduct, accountForName: byName, mainProduct: main)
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
        if duplicate { return "\(date) · already in Tide" }
        switch item.kind {
        case .skip: return "\(date) · skipped: \(item.note ?? "")"
        case .transfer: return "\(date) · \(name(of: item.account)) → \(name(of: item.toAccount))"
        case .exchange:
            let from = item.amount > 0 ? Money(item.amount, item.currency).formatted() : item.currency.rawValue
            let to = item.toAmount > 0 ? Money(item.toAmount, item.toCurrency ?? item.currency).formatted() : (item.toCurrency?.rawValue ?? "?")
            return "\(date) · Exchange \(from) → \(to)" + (item.note.map { " · " + $0 } ?? "")
        case .expense, .income:
            return "\(date) · \(item.kind == .expense ? "Expense" : "Income") · \(item.note ?? name(of: item.account))"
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
            account.institution = isSparkasse ? "Sparkasse" : "Revolut"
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
            return lower.contains("saving") || lower.contains("deposit") || lower.contains("pocket") ? .savings : .current
        }

        // Products.
        for (product, choice) in productChoice {
            switch choice {
            case .account(let key): RevolutImport.remember(product: productKey(product), account: key)
            case .create:
                if let key = ensure(newKey(newProductTitle(product)), kind: kindFor(product: product)) {
                    RevolutImport.remember(product: productKey(product), account: key)
                }
            case .notMine: break
            }
        }
        // Names: save them on the accounts so the next import knows them.
        var notMine = RevolutImport.notMine
        for (name, choice) in nameChoice {
            let key = Revolut.nameKey(name)
            switch choice {
            case .account(let accountKey):
                if let account = RevolutImport.account(forKey: accountKey, in: household) {
                    account.importNameList = account.importNameList + [name]
                }
                notMine.remove(key)
            case .create:
                if let accountKey = ensure(newKey(name), kind: .current),
                   let account = RevolutImport.account(forKey: accountKey, in: household) {
                    account.importNameList = account.importNameList + [name]
                }
                notMine.remove(key)
            case .notMine:
                notMine.insert(key)
            }
        }
        RevolutImport.notMine = notMine

        let resolved = items.map { item -> Revolut.Item in
            var item = item
            item.account = ensure(item.account, kind: .current)
            item.toAccount = ensure(item.toAccount, kind: .current)
            return item
        }
        let count = RevolutImport.importItems(resolved, household: household, context: context)
        model.refresh()
        result = count == 1 ? "1 transaction imported." : "\(count) transactions imported."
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
                        error = "This file has no rows Tide can read."
                        return
                    }
                    let request = CSVImportRequest(name: url.lastPathComponent, table: table)
                    if Revolut.isExport(table) || Sparkasse.isExport(table) { revolut = request } else { generic = request }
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
