import Charts
import CoreData
import SwiftUI
import TideKit
import UniformTypeIdentifiers

/// Creates or edits an account or card.
struct AccountEditorView: View {
    enum Target: Identifiable {
        case new
        /// A cash account, set up with its name and type filled in (0.7.13).
        case newCash
        case edit(Account)

        var id: String {
            switch self {
            case .new: "new"
            case .newCash: "newCash"
            case .edit(let account): account.objectID.uriRepresentation().absoluteString
            }
        }
    }

    let target: Target
    /// Called with the saved account (the transaction editor picks it).
    var onSave: ((Account) -> Void)? = nil

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var kind: AccountKind = .current
    @State private var institution = ""
    @State private var last4 = ""
    @State private var currency: CurrencyCode = .eur
    @State private var opening: Decimal = 0
    @State private var loadedOpening: Decimal?
    @State private var loadedKind: AccountKind?
    @State private var rate: Decimal = 0
    @State private var minimum: Decimal = 0
    @State private var parent: Account?
    @State private var colorName = "blue"
    @State private var defaultFor = Set<NSManagedObjectID>()
    /// Whose account it is; nil = joint.
    @State private var owner: Member?
    @State private var importNames = ""
    @State private var collectsPoints = false
    /// Cash: whether transactions change the balance.
    @State private var cashFollowsTransactions = true
    @State private var pointsRate: Decimal = 0
    @State private var pointsRules: [PointsRuleDraft] = []
    /// The rate being edited. Presented from the whole screen, not from the
    /// RevPoints section, so the keyboard scrolling it away can't close it.
    @State private var editingRate: AccountPointsSection.Editing?
    @State private var showsCurrencyPicker = false
    @State private var confirmingArchive = false
    @State private var loaded = false

    private var existing: Account? {
        if case .edit(let account) = target { return account }
        return nil
    }

    private var isNewCash: Bool {
        if case .newCash = target { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    HStack(spacing: 14) {
                        IconBadge(systemName: kind.defaultIcon, color: TidePalette.color(named: colorName), size: 44)
                        TextField(kind == .debitCard || kind == .creditCard ? "Card name (e.g. Visa)" : "Account name", text: $name)
                            .font(.title3.weight(.semibold))
                    }
                    Picker("Type", selection: $kind) {
                        ForEach(AccountKind.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Belongs to", selection: $owner) {
                        ForEach(model.household.memberList, id: \.objectID) { member in
                            Text(member.displayName).tag(Optional(member))
                        }
                        Text("Joint").tag(Member?.none)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: owner) {
                        // Only a choice made here, not the value being loaded.
                        if let owner, owner != existing?.owner { defaultFor.insert(owner.objectID) }
                    }
                    TextField("Bank or issuer (optional)", text: $institution)
                    if kind == .debitCard || kind == .creditCard {
                        TextField("Last 4 digits (optional)", text: $last4)
                            .tideKeyboard(.number)
                            .onChange(of: last4) { last4 = String(last4.filter(\.isNumber).prefix(4)) }
                    }
                }

                if kind == .debitCard {
                    Section {
                        Picker("Spends from", selection: $parent) {
                            Text("Choose").tag(Account?.none)
                            ForEach(model.household.accountList.filter { $0.kind == .current }, id: \.objectID) {
                                Text($0.displayName).tag(Optional($0))
                            }
                        }
                    } footer: {
                        Text("Card payments lower this account's balance.")
                    }
                } else {
                    Section {
                        Button {
                            showsCurrencyPicker = true
                        } label: {
                            LabeledContent("Currency", value: "\(currency.rawValue) – \(currency.localizedName())")
                        }
                        .buttonStyle(.plain)
                        if kind != .metals {
                            AmountTextField(title: kind.isLiability ? "Owed when added" : "Balance when added",
                                            value: $opening, currency: currency, allowsNegative: true)
                        }
                    } footer: {
                        Text(kind == .cash && !cashFollowsTransactions
                             ? "The cash you have. It stays at this until you change it with Set balance… or a month-end check-in."
                             : "Tides adds and subtracts transactions from this. Correct it any time with a month-end check-in.")
                    }
                }

                if kind == .cash {
                    Section {
                        Toggle("Transactions change the balance", isOn: $cashFollowsTransactions)
                    } footer: {
                        Text(cashFollowsTransactions
                             ? "Paying with cash lowers this balance, and money you put in raises it."
                             : "Cash transactions still count in your budgets and reports, but the balance stays what you set. Handy if you don't count your cash to the cent.")
                    }
                }

                if kind.isLiability {
                    Section("Debt details") {
                        HStack {
                            Text("Interest rate (APR)")
                            Spacer()
                            TextField("0", value: $rate, format: .number.precision(.fractionLength(0...2)))
                                .tideKeyboard(.decimal)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 80)
                            Text("%").foregroundStyle(TidePalette.secondaryText)
                        }
                        AmountTextField(title: "Minimum payment / month", value: $minimum, currency: currency)
                    }
                }

                if kind != .loan, kind != .investment, kind != .metals {
                    Section {
                        ForEach(model.household.memberList, id: \.objectID) { member in
                            Toggle(isOn: Binding(
                                get: { defaultFor.contains(member.objectID) },
                                set: { on in if on { defaultFor.insert(member.objectID) } else { defaultFor.remove(member.objectID) } }
                            )) {
                                HStack { MemberAvatar(member: member, size: 22); Text(member.displayName) }
                            }
                        }
                    } header: {
                        Text("Default for")
                    } footer: {
                        Text("New transactions by this person start on this account.")
                    }
                }

                if kind == .current || kind == .debitCard || kind == .creditCard {
                    AccountPointsSection(collects: $collectsPoints, rate: $pointsRate, rules: $pointsRules, owner: owner, editing: $editingRate)
                }

                Section {
                    TextField("e.g. F, Instant Access Savings", text: $importNames, axis: .vertical)
                        .lineLimit(1...3)
                        .autocorrectionDisabled()
                } header: {
                    Text("Names in bank exports")
                } footer: {
                    Text("How this account appears in your bank's CSV, separated by commas, e.g. the name on transfers to yourself or a savings pocket's name. Imports turn money to or from these names into transfers.")
                }

                Section("Color") {
                    ColorSwatchPicker(selection: $colorName).padding(.vertical, 4)
                }

                if existing != nil {
                    Section {
                        Button("Archive account", systemImage: "archivebox", role: .destructive) { confirmingArchive = true }
                    } footer: {
                        Text("Archived accounts are hidden but keep their transactions and stay in past net worth.")
                    }
                }
            }
            .navigationTitle(existing == nil ? (isNewCash ? "Add cash" : "New account") : "Edit account")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save)
                        .disabled(PlaceName.clean(name).isEmpty || (kind == .debitCard && parent == nil))
                }
            }
            .sheet(isPresented: $showsCurrencyPicker) { CurrencyPicker(selection: $currency) }
            .sheet(item: $editingRate) { item in
                AccountPointsSection.sheet(for: item, rate: $pointsRate, rules: $pointsRules)
            }
            .confirmationDialog("Archive this account?", isPresented: $confirmingArchive, titleVisibility: .visible) {
                Button("Archive", role: .destructive) {
                    existing?.isArchived = true
                    existing?.closedAt = .now
                    context.saveReporting()
                    dismiss()
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        currency = model.currency
        pointsRate = PointsStore.defaultRate
        if isNewCash {
            name = "Cash"
            kind = .cash
            colorName = "green"
        }
        guard let account = existing else { return }
        name = account.displayName
        kind = account.kind
        institution = account.institution ?? ""
        last4 = account.last4 ?? ""
        currency = account.currency
        opening = account.kind.isLiability ? -account.opening : account.opening
        loadedOpening = opening
        loadedKind = kind
        rate = account.rate
        minimum = account.minimum
        parent = account.parentAccount
        colorName = account.colorName ?? "blue"
        defaultFor = Set(account.defaultForMembersList.map(\.objectID))
        owner = account.owner
        importNames = account.importNames ?? ""
        collectsPoints = account.collectsPoints
        cashFollowsTransactions = !account.balanceIgnoresTransactions
        pointsRate = PointsStore.accountRate(account)
        pointsRules = account.pointsRateList.map { PointsRuleDraft(member: $0.member, place: $0.place, rate: $0.rate) }
    }

    private func save() {
        let account = existing ?? Account(context: context)
        if existing == nil {
            account.household = model.household
            account.sortOrder = Int16((model.household.accounts as? Set<Account>)?.count ?? 0)
        }
        account.name = PlaceName.clean(name)
        account.kind = kind
        account.icon = kind.defaultIcon
        account.institution = institution.isEmpty ? nil : institution
        account.last4 = last4.isEmpty ? nil : last4
        account.currencyCode = (kind == .debitCard ? (parent?.currency ?? currency) : currency).rawValue
        // An overpaid card stays in credit; a debt you type is owed either way.
        if existing == nil || kind != loadedKind || opening != loadedOpening {
            account.openingBalance = (kind.isLiability ? -abs(opening) : opening).number
        }
        account.interestRate = rate.number
        account.minimumPayment = minimum.number
        account.parentAccount = kind == .debitCard ? parent : nil
        account.colorName = colorName
        account.owner = owner
        account.collectsPoints = collectsPoints
        account.balanceIgnoresTransactions = kind == .cash && !cashFollowsTransactions
        account.pointsPerEuro = NSDecimalNumber(decimal: pointsRate)
        for old in account.pointsRateList where !pointsRules.contains(where: { $0.member == old.member && $0.place == old.place }) {
            context.delete(old)
        }
        for rule in pointsRules {
            PointsStore.setRate(rule.rate, on: account, member: rule.member, place: rule.place, context: context)
        }
        account.importNameList = importNames.split(whereSeparator: { $0 == "," || $0 == "\n" }).map(String.init)
        for member in model.household.memberList {
            if defaultFor.contains(member.objectID) {
                member.defaultAccount = account
            } else if member.defaultAccount == account {
                member.defaultAccount = nil
            }
        }
        context.saveReporting()
        AccountStore.invalidateCache()
        onSave?(account)
        dismiss()
    }
}

/// An account's balance over time and its transactions.
struct AccountDetailView: View {
    @ObservedObject var account: Account
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var editing: AccountEditorView.Target?
    @State private var addingHolding = false
    @State private var addingMetal = false
    @State private var correctingCash = false
    @State private var settingBalance = false
    @State private var balanceText = ""
    @State private var cashText = ""
    @State private var settingMetalPrice = false
    @State private var importingT212 = false
    @State private var t212Table: T212Request?
    @State private var importError: String?
    @State private var merging = false
    @State private var convertingToPocket = false
    @State private var otherPayment: EntryEditorView.Mode?
    @State private var selectedEntry: NSManagedObjectID?
    @State private var showsAllTransactions = false
    #if os(macOS)
    // The Mac's transaction list (shared with Activity): sorting, page, the
    // transaction opened by double-click, and one waiting to be deleted.
    @State private var listSort = MacTransactionSort()
    @State private var listPage = 0
    @State private var openedEntry: LedgerEntry?
    @State private var deletingEntry: NSManagedObjectID?
    @AppStorage(SettingsKey.verifyEnabled) private var verifyEnabled = false
    #endif

    /// The transactions, the balance after each and the graph's points:
    /// worked out once per data change, not on every redraw (picking a point
    /// on the graph or scrolling must not go through every transaction again).
    private struct DetailData {
        let key: String
        let entries: [LedgerEntry]
        let trail: [AccountStore.TrailPoint]
        let balances: [NSManagedObjectID: Decimal]
    }

    private static var lastData: DetailData?

    private var detailData: DetailData {
        let key = "\(account.objectID.uriRepresentation().absoluteString)|\(model.dataVersion)|\(account.opening)"
        if let cached = Self.lastData, cached.key == key { return cached }
        let entries = AccountStore.entries(for: account)
        let showsTrail = account.kind.hasOwnBalance && (account.kind != .investment || account.holdingList.isEmpty)
        let trail = showsTrail ? AccountStore.balanceTrail(of: account) : []
        let balances = Dictionary(trail.map { ($0.id, $0.balance) }, uniquingKeysWith: { first, _ in first })
        let data = DetailData(key: key, entries: entries, trail: trail, balances: balances)
        Self.lastData = data
        return data
    }

    #if os(macOS)
    /// The rows of the Mac's transaction list, sorted: worked out once per
    /// data change or sorting, not on every redraw (picking on the graph).
    private static var lastRows: (key: String, rows: [MacTransactionRow])?

    private func listRows(_ data: DetailData) -> [MacTransactionRow] {
        let key = "\(data.key)|\(PrivacyMode.shared.isOn)|\(listSort.column.rawValue)|\(listSort.ascending)"
        if let cached = Self.lastRows, cached.key == key { return cached.rows }
        let base = account.balanceAccount
        let currency = account.currency
        let rows = data.entries.map { entry -> MacTransactionRow in
            let flow = AccountStore.flow(of: entry, for: base)
            let category: String
            if entry.kind == .transfer, let to = entry.toAccount, let from = entry.account {
                category = from.balanceAccount == base ? "→ \(to.shortLabel)" : "From \(from.shortLabel)"
            } else {
                category = entry.category?.path ?? entry.typeTitle
            }
            let after = data.balances[entry.objectID]
            return MacTransactionRow(
                id: entry.objectID, date: entry.date ?? .distantPast, payee: entry.title, category: category,
                amount: flow,
                amountText: flow == 0 ? Money(entry.base, model.currency).formatted() : Money(flow, currency).formatted(signed: true),
                verified: entry.verified,
                balance: after ?? 0,
                balanceText: after.map { Money($0, currency).formatted() } ?? "")
        }
        .sorted(using: listSort.comparators)
        Self.lastRows = (key, rows)
        return rows
    }

    private func toggleVerified(_ id: NSManagedObjectID) {
        guard let entry = try? context.existingObject(with: id) as? LedgerEntry else { return }
        entry.setVerified(!entry.verified)
        context.saveReporting()
    }

    private func ledgerEntry(_ id: NSManagedObjectID) -> LedgerEntry? {
        guard let entry = try? context.existingObject(with: id) as? LedgerEntry, !entry.isDeleted else { return nil }
        return entry
    }

    /// The transactions on the Mac: the list shared with Activity, 50 to a
    /// page, inside this page's scroll view.
    private func macTransactions(_ data: DetailData) -> some View {
        let rows = listRows(data)
        // Cash whose balance doesn't follow transactions: no "Balance after".
        let columns: [MacTransactionSort.Column] = data.balances.isEmpty || !account.transactionsChangeBalance
            ? [.date, .payee, .category, .amount]
            : [.date, .payee, .category, .amount, .balance]
        return MacTransactionList(rows: rows, columns: columns, sort: $listSort, selection: $selectedEntry, page: $listPage,
                                  scrolls: false, tint: account.color, emptyText: "No transactions yet") { id in
            openedEntry = ledgerEntry(id)
        } onToggleVerified: { id in
            toggleVerified(id)
        } onDelete: { id in
            deletingEntry = id
        } onSpace: { id in
            guard verifyEnabled else { return .ignored }
            toggleVerified(id)
            return .handled
        } menu: { id in
            if let entry = ledgerEntry(id) {
                Button("Open") { openedEntry = entry }
                Button("Edit…") { otherPayment = .edit(entry) }
                Button("Duplicate…") { otherPayment = .duplicate(entry) }
                Button(entry.verified ? "Mark as Not Verified" : "Mark as Verified") { toggleVerified(id) }
                if !data.balances.isEmpty {
                    Button("Show on graph", systemImage: "chart.xyaxis.line") { pickedFromList(id) }
                }
                Divider()
                Button("Delete…", role: .destructive) { deletingEntry = id }
            }
        }
        .onChange(of: selectedEntry) {
            // Picked on the graph: show the page that holds it.
            if let id = selectedEntry, let page = MacTransactionList<EmptyView>.page(of: id, in: rows), page != listPage {
                listPage = page
            }
        }
    }
    #endif

    private func pickedFromList(_ id: NSManagedObjectID) {
        guard selectedEntry != id else { return }
        selectedEntry = id
    }
    @Environment(\.dismiss) private var dismiss

    private struct T212Request: Identifiable {
        let id = UUID()
        let table: CSVTable
    }

    @ViewBuilder
    private var accountMenu: some View {
        switch account.kind {
        case .metals:
            Button("Add item", systemImage: "plus") { addingMetal = true }
            Button("Update prices", systemImage: "arrow.clockwise") {
                for holding in account.holdingList where holding.isMetal { holding.manualPrice = false }
                Task { await MarketData.shared.refreshMetals(model.household, context: context) }
            }
            Button("Set price…", systemImage: "eurosign") { settingMetalPrice = true }
            Divider()
            Button("Edit account", systemImage: "pencil") { editing = .edit(account) }
        case .investment:
            Button("Add holding", systemImage: "plus") { addingHolding = true }
            Button("Import from Trading 212…", systemImage: "square.and.arrow.down") { importingT212 = true }
            Button("Paid in by someone else…", systemImage: "gift") { otherPayment = .paymentByOther(account) }
            Button("Correct cash…", systemImage: "eurosign.circle") {
                cashText = ""
                correctingCash = true
            }
            Button("Update prices", systemImage: "arrow.clockwise") {
                Task { await MarketData.shared.refresh(model.household, context: context) }
            }
            Divider()
            Button("Edit account", systemImage: "pencil") { editing = .edit(account) }
        default:
            if account.kind.hasOwnBalance {
                Button(account.kind.isLiability ? "Payment by someone else…" : "Paid in by someone else…", systemImage: "gift") {
                    otherPayment = .paymentByOther(account)
                }
            }
            Button("Edit account", systemImage: "pencil") { editing = .edit(account) }
            if account.kind.hasOwnBalance {
                Button("Set balance…", systemImage: "eurosign.circle") {
                    balanceText = ""
                    settingBalance = true
                }
            }
            if account.kind != .debitCard {
                Button("Merge with…", systemImage: "arrow.triangle.merge") { merging = true }
            }
            if PocketStore.canHavePockets(account) {
                Button("Make it a pocket of…", systemImage: "tray.and.arrow.down") { convertingToPocket = true }
            }
        }
    }

    var body: some View {
        let balance = AccountStore.balance(of: account)
        let data = detailData
        let entries = data.entries
        let trail = data.trail
        let balances = data.balances
        let limit = AppSettings.accountTransactionLimit
        let shown = (showsAllTransactions || limit == 0) ? entries : Array(entries.prefix(limit))
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 8) {
                    IconBadge(systemName: account.symbol, color: account.color, size: 64)
                    Text(account.shortLabel).font(.title2.weight(.semibold))
                    if account.kind.hasOwnBalance {
                        Text(account.kind.isLiability ? "\(Money(-balance, account.currency).formatted()) owed" : Money(balance, account.currency).formatted())
                            .font(.tideNumber(40, weight: .bold))
                            .monospacedDigit()
                    } else if let parent = account.parentAccount {
                        Text("Spends from \(parent.displayName)").foregroundStyle(TidePalette.secondaryText)
                    }
                    if account.kind.isLiability, account.rate > 0 {
                        Text("\(account.rate.formatted()) % APR · \(Money(account.minimum, account.currency).formatted(cents: false))/mo minimum")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity)

                if account.kind.hasOwnBalance, account.kind != .investment || account.holdingList.isEmpty {
                    GlassCard {
                        if trail.count >= 2 {
                            AccountTrailChart(trail: trail, color: account.color, currency: account.currency, selected: $selectedEntry)
                                .frame(height: 190)
                        } else {
                        Chart {
                            ForEach(AccountStore.balanceHistory(account), id: \.month) { point in
                                LineMark(x: .value("Month", point.month.labelDate(), unit: .month),
                                         y: .value("Balance", point.balance.doubleValue))
                                    .foregroundStyle(account.color)
                                    .interpolationMethod(.monotone)
                                PointMark(x: .value("Month", point.month.labelDate(), unit: .month),
                                          y: .value("Balance", point.balance.doubleValue))
                                    .foregroundStyle(account.color)
                                    .symbolSize(20)
                            }
                        }
                        .chartXAxis {
                            AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                                AxisValueLabel(format: .dateTime.month(.abbreviated))
                            }
                        }
                        .frame(height: 150)
                        }
                    }
                }

                if account.kind == .investment {
                    PortfolioSection(account: account)
                }
                if account.kind == .metals {
                    MetalsSection(account: account)
                }
                if PocketStore.canHavePockets(account) {
                    PocketsCard(account: account)
                }
                if account.kind != .metals {
                    PaidByOthersCard(account: account)
                }

                // Investment accounts list their deposits, dividends and trades
                // under Cash instead; metals have no transactions.
                if account.kind != .metals, account.kind != .investment || account.holdingList.isEmpty {
                    SectionHeader(title: "Transactions", detail: "\(entries.count)")
                    #if os(macOS)
                    macTransactions(data)
                    #else
                    GlassCard(padding: 4) {
                        LazyVStack(spacing: 0) {
                            ForEach(shown, id: \.objectID) { entry in
                                VStack(alignment: .trailing, spacing: 0) {
                                    NavigationLink {
                                        EntryDetailView(entry: entry)
                                    } label: {
                                        EntryRow(entry: entry, showsDate: true)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 10)
                                    }
                                    .buttonStyle(.plain)
                                    if let after = balances[entry.objectID] {
                                        Text("Balance after: \(Money(after, account.currency).formatted())")
                                            .font(.caption2)
                                            .monospacedDigit()
                                            .foregroundStyle(TidePalette.secondaryText)
                                            .padding(.horizontal, 12)
                                            .padding(.bottom, 8)
                                    }
                                }
                                .background(selectedEntry == entry.objectID ? account.color.opacity(0.15) : Color.clear,
                                            in: .rect(cornerRadius: 16))
                                .contentShape(.rect)
                                .contextMenu {
                                    Button("Show on graph", systemImage: "chart.xyaxis.line") {
                                        pickedFromList(entry.objectID)
                                    }
                                }
                            }
                        }
                    }
                    if shown.count < entries.count {
                        Button {
                            showsAllTransactions = true
                        } label: {
                            Label("Show all transactions (\(entries.count))", systemImage: "list.bullet")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                    }
                    #endif
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
            Color.clear.frame(height: 1).id("bottom")
        }
        .task {
            // Screenshots: show the end of the page (e.g. sold positions).
            guard LaunchOptions.scrollsToBottom else { return }
            try? await Task.sleep(for: .seconds(1.5))
            proxy.scrollTo("bottom", anchor: .bottom)
        }
        }
        .tideBackground(model.snapshot.summary.health)
        .inlineTitle()
        .tideToolbar {
            ToolbarItem(placement: .tideTrailing) {
                StableMenu(key: [account.kindRaw ?? "", account.displayName], accessibilityLabel: "Account options") {
                    accountMenu
                }
                .equatable()
            }
        }
        .sheet(item: $otherPayment) { EntryEditorSheet(mode: $0) }
        #if os(macOS)
        .navigationDestination(item: $openedEntry) { EntryDetailView(entry: $0) }
        .confirmationDialog("Delete this transaction?",
                            isPresented: Binding(get: { deletingEntry != nil }, set: { if !$0 { deletingEntry = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let id = deletingEntry, let entry = ledgerEntry(id) {
                    if selectedEntry == id { selectedEntry = nil }
                    UndoCenter.shared.delete([entry], named: "Delete Transaction", context: context)
                }
                deletingEntry = nil
            }
        }
        #endif
        .sheet(isPresented: $merging) {
            MergeAccountSheet(source: account) { dismiss() }
        }
        .sheet(isPresented: $convertingToPocket) {
            ConvertToPocketSheet(source: account) { dismiss() }
        }
        .refreshable {
            if account.kind == .investment { await MarketData.shared.refresh(model.household, context: context) }
        }
        .sheet(item: $editing) { AccountEditorView(target: $0) }
        .sheet(isPresented: $addingHolding) { HoldingEditorView(account: account) }
        .sheet(isPresented: $addingMetal) { MetalItemEditor(account: account) }
        .alert("Set balance", isPresented: $settingBalance) {
            TextField(Money(account.kind.isLiability ? -AccountStore.balance(of: account) : AccountStore.balance(of: account),
                            account.currency).formatted(), text: $balanceText)
                .tideKeyboard(.numbersAndPunctuation)
            Button("Cancel", role: .cancel) {}
            Button("Set") {
                if let value = AmountParser.signed(balanceText) {
                    AccountStore.setBalance(account.kind.isLiability ? -value : value, for: account, context: context)
                }
            }
        } message: {
            Text(account.kind.isLiability
                 ? "Enter what you owe right now. Tides counts on from this figure; earlier months stay as they were and no transaction is added."
                 : "Enter the balance right now. Tides counts on from this figure; earlier months stay as they were and no transaction is added.")
        }
        .alert("Correct cash", isPresented: $correctingCash) {
            TextField(Money(InvestmentStore.portfolio(account).cash, account.currency).formatted(), text: $cashText)
                .tideKeyboard(.decimal)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let actual = AmountParser.signed(cashText) {
                    let current = InvestmentStore.portfolio(account).cash
                    let previous = account.cashAdjustment?.decimalValue ?? 0
                    account.cashAdjustment = (previous + actual - current).number
                    context.saveReporting()
                }
            }
        } message: {
            Text("Enter the cash your broker shows. Tides is \(Money(InvestmentStore.portfolio(account).cash, account.currency).formatted()) now; the difference is kept out of your returns.")
        }
        .sheet(isPresented: $settingMetalPrice) { MetalPriceSheet() }
        .sheet(item: $t212Table) { request in Trading212ImportView(account: account, table: request.table) }
        .fileImporter(isPresented: $importingT212, allowedContentTypes: [.commaSeparatedText, .plainText, .text, .data]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8),
                  let table = CSVTable.parse(text), Trading212.isExport(table) else {
                importError = "This doesn't look like a Trading 212 history export."
                return
            }
            t212Table = T212Request(table: table)
        }
        .alert(importError ?? "", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }
}

/// Confirms each account's balance at the end of a month.
struct CheckInView: View {
    let month: MonthKey

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var values: [NSManagedObjectID: Decimal] = [:]

    private var accounts: [Account] { AccountStore.ownBalanceAccounts(model.household).filter(AccountStore.usesEnteredBalances) }
    private var monthEnd: Date { month.next.firstDay().addingTimeInterval(-1) }

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    ForEach(accounts, id: \.objectID) { account in
                        let computed = AccountStore.balance(of: account, at: monthEnd)
                        let saved = AccountStore.snapshot(for: account, month: month)?.balance?.decimalValue
                        let start = saved ?? computed
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                IconBadge(systemName: account.symbol, color: account.color, size: 28)
                                AmountTextField(title: account.shortLabel,
                                                value: Binding(get: { values[account.objectID] ?? display(start, account) },
                                                               set: { values[account.objectID] = $0 }),
                                                currency: account.currency, allowsNegative: true)
                            }
                            Text((saved != nil && saved != computed
                                  ? "Confirmed before: \(Money(display(start, account), account.currency).formatted()) · "
                                  : "")
                                 + "Tides calculated \(Money(display(computed, account), account.currency).formatted())\(account.kind.isLiability ? " owed" : "")")
                                .font(.caption)
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                    }
                } footer: {
                    Text("Check each against your bank app and correct anything that's off. For debts, enter what you owe.")
                }
            }
            .navigationTitle("Balances on \(monthEnd.formatted(.dateTime.day().month(.wide)))")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Confirm", systemImage: "checkmark", action: confirm)
                }
            }
        }
    }

    /// Debts are shown as positive "owed" amounts.
    private func display(_ balance: Decimal, _ account: Account) -> Decimal {
        account.kind.isLiability ? -balance : balance
    }

    private func confirm() {
        for account in accounts {
            let computed = AccountStore.snapshot(for: account, month: month)?.balance?.decimalValue
                ?? AccountStore.balance(of: account, at: monthEnd)
            let shown = values[account.objectID] ?? display(computed, account)
            AccountStore.confirm(account.kind.isLiability ? -shown : shown, for: account, month: month, context: context)
        }
        dismiss()
    }
}

/// Avalanche / snowball / custom payoff plan with an extra-payment slider.
struct DebtPlannerView: View {
    @Environment(AppModel.self) private var model
    @State private var strategy: DebtPlanner.Strategy = .avalanche
    @State private var extra: Double = 100
    @State private var customOrder: [String] = []

    var body: some View {
        let debts = AccountStore.debts(model.household)
        let plan = DebtPlanner.plan(debts, strategy: strategy, extra: Decimal(extra), customOrder: customOrder)
        let minimumsOnly = DebtPlanner.plan(debts, strategy: strategy, extra: 0, customOrder: customOrder)
        let start = MonthKey(date: .now)

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker("Strategy", selection: $strategy) {
                    ForEach(DebtPlanner.Strategy.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(strategy.summary).font(.caption).foregroundStyle(TidePalette.secondaryText)

                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Extra each month: \(model.money(Decimal(extra)).formatted(cents: false))")
                            .font(.subheadline.weight(.semibold))
                        Slider(value: $extra, in: 0...1000, step: 25)
                        Text("On top of the minimums (\(model.money(debts.reduce(Decimal(0)) { $0 + $1.minimumPayment }).formatted(cents: false))/mo).")
                            .font(.caption).foregroundStyle(TidePalette.secondaryText)
                    }
                }

                if plan.isPayable, let months = plan.monthsToDebtFree {
                    HStack(alignment: .top) {
                        stat("Debt-free", start.adding(months: months - 1).labelDate().formatted(.dateTime.month(.abbreviated).year()))
                        stat("Interest", model.money(plan.totalInterest).formatted(cents: false))
                        stat("Saved vs minimums", model.money(max(0, minimumsOnly.totalInterest - plan.totalInterest)).formatted(cents: false))
                    }
                } else {
                    Label("These payments don't cover the interest. Add more each month.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(TidePalette.accent(for: .over))
                }

                GlassCard {
                    Chart {
                        ForEach(debts) { debt in
                            ForEach(plan.months, id: \.index) { month in
                                AreaMark(x: .value("Month", start.adding(months: month.index).labelDate(), unit: .month),
                                         y: .value("Owed", (month.balances[debt.id] ?? 0).doubleValue))
                                    .foregroundStyle(by: .value("Debt", debt.name))
                            }
                        }
                    }
                    .chartLegend(position: .bottom)
                    .frame(height: 180)
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: strategy == .custom ? "Order (drag to change)" : "Payoff order")
                    GlassCard(padding: 4) {
                        VStack(spacing: 0) {
                            ForEach(ordered(debts, plan: plan)) { debt in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(debt.name).font(.subheadline.weight(.semibold))
                                        Text("\(model.money(debt.balance).formatted(cents: false)) · \(debt.interestRate.formatted()) %")
                                            .font(.caption).foregroundStyle(TidePalette.secondaryText)
                                    }
                                    Spacer()
                                    if let month = plan.payoffMonth[debt.id] {
                                        Text("Paid off \(start.adding(months: max(0, month - 1)).labelDate().formatted(.dateTime.month(.abbreviated).year()))")
                                            .font(.caption.weight(.semibold))
                                    }
                                    if strategy == .custom {
                                        Button { move(debt.id, in: debts) } label: { Image(systemName: "arrow.up") }
                                            .buttonStyle(.glass)
                                            .accessibilityLabel("Move \(debt.name) up")
                                    }
                                }
                                .padding(12)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .tideBackground(model.snapshot.summary.health)
        .navigationTitle("Debt payoff")
        .inlineTitle()
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
            Text(value).font(.tideNumber(18, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    private func ordered(_ debts: [DebtPlanner.Debt], plan: DebtPlanner.Plan) -> [DebtPlanner.Debt] {
        debts.sorted { (plan.payoffMonth[$0.id] ?? .max) < (plan.payoffMonth[$1.id] ?? .max) }
    }

    private func move(_ id: String, in debts: [DebtPlanner.Debt]) {
        var order = customOrder.isEmpty ? debts.map(\.id) : customOrder
        for debt in debts where !order.contains(debt.id) { order.append(debt.id) }
        guard let index = order.firstIndex(of: id), index > 0 else { return }
        order.swapAt(index, index - 1)
        customOrder = order
    }
}
