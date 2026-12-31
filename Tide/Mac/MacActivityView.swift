#if os(macOS)
import AppKit
import CoreData
import PDFKit
import QuickLook
import SwiftUI
import TideKit

/// Activity on the Mac: the transactions in a sortable list, 50 to a page,
/// quick filters and search above it, and the selected transaction in the
/// inspector on the right. Double-click edits, ⌫ deletes, ↑/↓ move the
/// selection, Space marks it verified (or, with verifying off, opens the
/// receipt in Quick Look).
///
/// The list is `MacTransactionList`, shared with the account pages.
struct MacActivityView: View {
    typealias Filter = ActivityView.Filter
    typealias Row = MacTransactionRow

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @AppStorage(SettingsKey.verifyEnabled) private var verifyEnabled = false

    @FetchRequest(fetchRequest: MacActivityView.entriesRequest)
    private var entries: FetchedResults<LedgerEntry>

    private static var entriesRequest: NSFetchRequest<LedgerEntry> {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        request.predicate = LedgerEntry.notInvestmentInternal
        request.relationshipKeyPathsForPrefetching = ["place", "category", "payer", "account", "toAccount"]
        return request
    }

    @State private var filter: Filter = .all
    @State private var search = ""
    /// What the list is filtered by: `search` after a short pause in typing.
    @State private var query = ""
    @State private var memo = Memo()
    @State private var searchTexts = SearchTexts()
    @State private var builtKey = ""
    @Environment(\.tideTabActive) private var tabActive
    @State private var selection: NSManagedObjectID?
    @State private var showsInspector = false
    @State private var sort = MacTransactionSort()
    /// The page shown (0-based); back to the first when search, a filter or
    /// the sorting changes, kept while switching tabs.
    @State private var page = 0
    @State private var editorMode: EntryEditorView.Mode?
    @State private var editingExchange: ExchangeTarget?
    @State private var deleting: NSManagedObjectID?
    @State private var quickLookURL: URL?
    @State private var timeFrame: TimeFrame = .any
    @State private var advanced = AdvancedFilter()
    @State private var ignoredChips: Set<String> = []
    @State private var showsFilterSheet = false
    @State private var choosingCustomFrame = false
    /// The table's rows, built when the data or a filter changes (not on
    /// every redraw, such as selecting a row).
    @State private var cachedRows: [Row] = []
    /// Totals of those rows.
    @State private var totals = ActivityTotals()
    /// Bumped on every change in the store, so the rows follow edits at once.
    @State private var revision = 0
    @State private var printError: String?

    var body: some View {
        let rows = cachedRows
        VStack(alignment: .leading, spacing: 14) {
            header(rows)
            filterBar(rows)
            list(rows)
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .onChange(of: selection) { if selection != nil { showsInspector = true } }
        // A hidden tab rebuilds when it's shown again, not on every change.
        .onChange(of: rowsKey, initial: true) { rebuildIfNeeded() }
        .onChange(of: tabActive) { rebuildIfNeeded() }
        .task(id: search) {
            if !search.isEmpty {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            }
            query = search
        }
        .onChange(of: filterKey) { page = 0 }
        .onChange(of: search) { if search.isEmpty { ignoredChips = [] } }
        .onChange(of: model.activityRequest, initial: true) {
            // A card elsewhere (or a Spotlight result) asked for something.
            guard let request = model.activityRequest else { return }
            model.activityRequest = nil
            search = ""
            switch request {
            case .month(let month):
                timeFrame = .month(month)
                filter = .all
            case .reimbursements:
                timeFrame = .any
                filter = .reimbursements
            case .monthIncome(let month):
                timeFrame = .month(month)
                filter = .kind(.income)
            case .search(let text):
                timeFrame = .any
                filter = .all
                search = text
            case .entry(let id):
                timeFrame = .any
                filter = .all
                advanced = AdvancedFilter()
                model.accountFilter = nil
                model.pocketFilter = nil
                selection = id
                showsInspector = true
            }
        }
        .onChange(of: sort) {
            cachedRows.sort(using: sort.comparators)
            page = 0
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextObjectsDidChange, object: context)) { _ in
            revision += 1
        }
        .sheet(isPresented: $showsFilterSheet) {
            ActivityFilterSheet(filter: $advanced)
                .frame(minWidth: 460, minHeight: 440)
        }
        .sheet(isPresented: $choosingCustomFrame) {
            TimeFrameSheet(frame: $timeFrame)
                .frame(minWidth: 420, minHeight: 360)
        }
        .inspector(isPresented: $showsInspector) {
            inspector
                .inspectorColumnWidth(min: 300, ideal: 350, max: 460)
        }
        .quickLookPreview($quickLookURL)
        // The receipt's copy goes once Quick Look is closed.
        .onChange(of: quickLookURL) { old, _ in if let old { try? FileManager.default.removeItem(at: old) } }
        .alert("Couldn't print", isPresented: Binding(get: { printError != nil }, set: { if !$0 { printError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(printError ?? "")
        }
        .sheet(item: $editorMode) { mode in
            EntryEditorSheet(mode: mode)
                .frame(minWidth: 520, minHeight: 680)
        }
        .sheet(item: $editingExchange) { target in
            ExchangeEditorView(entry: target.entry)
                .frame(minWidth: 480, minHeight: 520)
        }
        .confirmationDialog("Delete this transaction?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let id = deleting, let entry = entry(id) {
                    if selection == id { selection = nil }
                    UndoCenter.shared.delete([entry], named: "Delete Transaction", context: context)
                }
                deleting = nil
            }
        }
    }

    // MARK: - Parts

    private func header(_ rows: [Row]) -> some View {
        return HStack(alignment: .lastTextBaseline, spacing: 14) {
            Text("Activity")
                .font(.system(size: 30, weight: .bold))
            Text("\(rows.count) transactions")
                .font(.callout)
                .foregroundStyle(TidePalette.secondaryText)
            if let title = scopeTitle {
                Button {
                    model.accountFilter = nil
                    model.pocketFilter = nil
                } label: {
                    Label(title, systemImage: "xmark.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(TidePalette.accent(for: .calm).opacity(0.18), in: .capsule)
                }
                .buttonStyle(.plain)
                .help("Show all accounts again")
            }
            Spacer()
            Text(totalsText)
                .font(.callout.weight(.medium))
                .foregroundStyle(TidePalette.secondaryText)
        }
    }

    private var totalsText: String {
        var parts = ["Spent \(model.money(totals.spent).formatted())", "Received \(model.money(totals.received).formatted())"]
        if totals.byOthers != 0 { parts.append("Paid by others \(model.money(totals.byOthers).formatted())") }
        return parts.joined(separator: " · ")
    }

    private func title(of filter: Filter) -> String {
        switch filter {
        case .all: "All"
        case .kind(.expense): "Expenses"
        case .kind(.income): "Income"
        case .kind(.transfer): "Transfers"
        case .reimbursements: "Reimbursements"
        case .paidByOthers: "Paid by others"
        case .unverified: "Unverified"
        case .verified: "Verified"
        case .member(let id): model.household.memberList.first { $0.objectID == id }?.displayName ?? "Person"
        }
    }

    private func filterBar(_ rows: [Row]) -> some View {
        HStack(spacing: 6) {
            filterButtons
            timeFrameMenu
            advancedButton
            if isFiltered {
                Button("Clear") {
                    filter = .all
                    timeFrame = .any
                    advanced = AdvancedFilter()
                    search = ""
                }
                .buttonStyle(MacIconButtonStyle())
                .labelStyle(.titleOnly)
                .help("Show every transaction again")
            }
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(TidePalette.secondaryText)
                TextField("Search transactions", text: $search)
                    .textFieldStyle(.plain)
                    .frame(width: 200)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Color.primary.opacity(0.07), in: .capsule)
            if !asked.chips.isEmpty {
                AskedSearchChips(chips: asked.chips) { ignoredChips.insert($0.id) }
                    .frame(maxWidth: 360)
            }
            Button("Print", systemImage: "printer") { printTransactions(rows) }
                .help("Print the transactions shown (⌘P)")
                .tideShortcut("p")
            Button("Receipt", systemImage: "eye") { quickLookReceipt() }
                .disabled(selection.flatMap(entry)?.receiptData == nil)
                .help("Quick Look at the receipt of the selected transaction (⌘Y)")
                .tideShortcut("y")
            Button("Inspector", systemImage: "sidebar.right") { showsInspector.toggle() }
                .help("Show or hide the inspector (⌥⌘I)")
                .tideShortcut("i", modifiers: [.command, .option])
        }
        .labelStyle(.iconOnly)
        .buttonStyle(MacIconButtonStyle())
    }

    /// Whether anything narrows the list (account scope aside).
    private var isFiltered: Bool {
        filter != .all || !timeFrame.isAny || advanced.count > 0 || !search.isEmpty
    }

    private var timeFrameMenu: some View {
        Menu {
            ForEach(TimeFrame.presets, id: \.self) { frame in
                Button {
                    timeFrame = frame
                } label: {
                    if frame == timeFrame { Label(frame.title(), systemImage: "checkmark") } else { Text(frame.title()) }
                }
            }
            Menu("Month") {
                ForEach(0..<24, id: \.self) { offset in
                    let month = MonthKey(date: .now).adding(months: -offset)
                    Button(month.labelDate().formatted(.dateTime.month(.wide).year())) { timeFrame = .month(month) }
                }
            }
            Divider()
            Button("Custom Range…", systemImage: "calendar") { choosingCustomFrame = true }
        } label: {
            Label(timeFrame.isAny ? "Any time" : timeFrame.title(), systemImage: "calendar")
                .labelStyle(.titleAndIcon)
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 12)
                .frame(height: 28)
                .foregroundStyle(timeFrame.isAny ? Color.primary : Color.white)
                .background(timeFrame.isAny ? Color.primary.opacity(0.07) : TidePalette.accent(for: .calm), in: .capsule)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Show one time frame")
    }

    private var advancedButton: some View {
        Button {
            showsFilterSheet = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease")
                Text(advanced.count > 0 ? "Filters · \(advanced.count)" : "Filters")
            }
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .foregroundStyle(advanced.count > 0 ? Color.white : Color.primary)
            .background(advanced.count > 0 ? TidePalette.accent(for: .calm) : Color.primary.opacity(0.07), in: .capsule)
        }
        .buttonStyle(.plain)
        .help("Filter by category, account or amount")
    }

    private static let chipFilters: [Filter] = [.all, .kind(.expense), .kind(.income), .kind(.transfer)]

    /// The common ones as buttons, the rest in a menu, so the bar fits a
    /// narrow window.
    private var filterButtons: some View {
        HStack(spacing: 6) {
            ForEach(Self.chipFilters, id: \.self) { option in
                let isOn = filter == option
                Button(title(of: option)) { filter = option }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .foregroundStyle(isOn ? Color.white : Color.primary)
                    .background(isOn ? TidePalette.accent(for: .calm) : Color.primary.opacity(0.07), in: .capsule)
                    .contentShape(.capsule)
            }
            moreFilterMenu
        }
    }

    private var moreFilterMenu: some View {
        let isOn = !Self.chipFilters.contains(filter)
        return Menu {
            option(.reimbursements)
            if !OtherPayerStore.names(model.household).isEmpty || filter == .paidByOthers { option(.paidByOthers) }
            if verifyEnabled {
                option(.unverified)
                option(.verified)
            }
            if model.household.memberList.count > 1 {
                Divider()
                ForEach(model.household.memberList, id: \.objectID) { option(.member($0.objectID)) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(isOn ? title(of: filter) : "More")
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .background(isOn ? TidePalette.accent(for: .calm) : Color.primary.opacity(0.07), in: .capsule)
            .contentShape(.capsule)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Reimbursements, who paid and more")
    }

    private func option(_ value: Filter) -> some View {
        Button {
            filter = value
        } label: {
            if filter == value { Label(title(of: value), systemImage: "checkmark") } else { Text(title(of: value)) }
        }
    }

    private func list(_ rows: [Row]) -> some View {
        MacTransactionList(rows: rows, columns: [.date, .payee, .category, .account, .amount], sort: $sort,
                           selection: $selection, page: $page,
                           emptyText: isFiltered || scopeTitle != nil ? "No transactions match" : "No transactions yet") { id in
            if let entry = entry(id) { edit(entry) }
        } onToggleVerified: { id in
            toggleVerified(id)
        } onDelete: { id in
            deleting = id
        } onSpace: { id in
            if verifyEnabled {
                toggleVerified(id)
            } else if entry(id)?.receiptData != nil {
                quickLookReceipt()
            } else {
                return .ignored
            }
            return .handled
        } menu: { id in
            if let entry = entry(id) {
                Button("Edit…") { edit(entry) }
                Button("Duplicate…") { editorMode = .duplicate(entry) }
                Button(entry.verified ? "Mark as Not Verified" : "Mark as Verified") { toggleVerified(id) }
                Divider()
                Button("Delete…", role: .destructive) { deleting = id }
            }
        }
        .padding(.bottom, 16)
    }

    @ViewBuilder
    private var inspector: some View {
        if let id = selection, let entry = entry(id) {
            NavigationStack {
                EntryDetailView(entry: entry)
            }
            .id(id)
        } else {
            ContentUnavailableView("No Transaction Selected", systemImage: "list.bullet.rectangle",
                                   description: Text("Select a transaction to see and change it here."))
        }
    }

    // MARK: - Quick Look

    /// The selected transaction's receipt in the system's Quick Look panel.
    private func quickLookReceipt() {
        guard let id = selection, let data = entry(id)?.receiptData else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Receipt \(UUID().uuidString.prefix(6)).jpg")
        do {
            try data.write(to: url)
            quickLookURL = url
        } catch {
            printError = error.localizedDescription
        }
    }

    // MARK: - Print

    /// Prints the table as shown (filter, search and sorting included).
    private func printTransactions(_ rows: [Row]) {
        let subtitle = narrowedBy.joined(separator: " · ")
        let table = ReportDocument.Table(
            title: "\(rows.count) transactions",
            header: ["Payee", "Date", "Category", "Account", "Amount"],
            rows: rows.map { row in
                [row.payee, row.date.formatted(date: .abbreviated, time: .omitted), row.category, row.account, row.amountText]
            })
        let document = ReportDocument(title: "Activity", subtitle: subtitle.isEmpty ? "All transactions" : subtitle, tables: [table])
        do {
            let url = try document.pdfFile()
            guard let pdf = PDFDocument(url: url),
                  let operation = pdf.printOperation(for: .shared, scalingMode: .pageScaleToFit, autoRotate: true) else {
                printError = "The print job could not be created."
                return
            }
            operation.run()
        } catch {
            printError = error.localizedDescription
        }
    }

    /// Everything narrowing the list, for the printed page.
    private var narrowedBy: [String] {
        var parts: [String] = []
        if let scopeTitle { parts.append(scopeTitle) }
        if filter != .all { parts.append(title(of: filter)) }
        if !timeFrame.isAny { parts.append(timeFrame.title()) }
        if let id = advanced.categoryID, let category = try? context.existingObject(with: id) as? BudgetCategory { parts.append(category.path) }
        if let id = advanced.accountID, let account = try? context.existingObject(with: id) as? Account { parts.append(account.displayName) }
        if let id = advanced.tagID, let tag = try? context.existingObject(with: id) as? Tag { parts.append(tag.displayName) }
        if advanced.minimum > 0 { parts.append("at least \(model.money(advanced.minimum).formatted())") }
        if advanced.maximum > 0 { parts.append("at most \(model.money(advanced.maximum).formatted())") }
        if !search.isEmpty { parts.append("“\(search)”") }
        return parts
    }

    // MARK: - Data

    /// Everything the rows depend on, as one value to watch.
    private var rowsKey: String {
        ["\(model.dataVersion)", "\(PrivacyMode.shared.isOn)", "\(revision)", "\(entries.count)", filterKey].joined(separator: "|")
    }

    private func rebuildIfNeeded() {
        guard tabActive || builtKey.isEmpty, builtKey != rowsKey else { return }
        builtKey = rowsKey
        let (rows, shown) = buildRows()
        cachedRows = rows
        totals = shown
    }

    /// What narrows the list: a change goes back to the first page (an edit
    /// to a transaction doesn't).
    private var filterKey: String {
        let interval = timeFrame.interval().map { "\($0.start.timeIntervalSince1970)-\($0.end.timeIntervalSince1970)" } ?? "any"
        return [
            "\(filter)", query, interval, asked.key,
            model.accountFilter?.uriRepresentation().absoluteString ?? "",
            model.pocketFilter?.uriRepresentation().absoluteString ?? "",
            advanced.categoryID?.uriRepresentation().absoluteString ?? "",
            advanced.accountID?.uriRepresentation().absoluteString ?? "",
            advanced.tagID?.uriRepresentation().absoluteString ?? "",
            "\(advanced.minimum)", "\(advanced.maximum)",
        ].joined(separator: "|")
    }

    private var asked: AskedSearch {
        memo("asked", "\(query)|\(ignoredChips.sorted())|\(DataStamp.value)") {
            AskedSearch.read(query, ignored: ignoredChips, context: context)
        }
    }

    private func buildRows() -> ([Row], ActivityTotals) {
        let asked = self.asked
        let words = PlaceName.key(asked.text)
        let currency = model.currency
        let scope = scopeIDs
        let interval = timeFrame.interval()
        let advanced = self.advanced
        var shown: [LedgerEntry] = []
        let rows = entries.compactMap { entry -> Row? in
            if let scope, !scope.contains(entry.objectID) { return nil }
            if let interval, let date = entry.date, date < interval.start || date >= interval.end { return nil }
            if !advanced.matches(entry) { return nil }
            if !asked.matches(entry) { return nil }
            if let pocketID = model.pocketFilter, entry.pocket?.objectID != pocketID, entry.toPocket?.objectID != pocketID { return nil }
            if !filter.matches(entry) { return nil }
            let category = entry.category?.path ?? entry.typeTitle
            let account = accountText(entry)
            if !words.isEmpty, !searchTexts.text(for: entry).contains(words) { return nil }
            let money = Money(entry.base, currency)
            let signed: Decimal
            let text: String
            switch entry.kind {
            case .income:
                signed = entry.base
                text = money.formatted(signed: true)
            case .expense:
                signed = -entry.base
                text = (-money).formatted(signed: true)
            case .transfer:
                signed = 0
                text = entry.isExchange ? entry.original.formatted() : money.formatted()
            }
            shown.append(entry)
            return Row(id: entry.objectID, date: entry.date ?? .distantPast, payee: entry.title, category: category,
                       account: account, amount: signed, amountText: text, verified: entry.verified)
        }
        .sorted(using: sort.comparators)
        return (rows, ActivityTotals(shown))
    }

    /// Transactions of the account picked in the sidebar (nil: all accounts).
    private var scopeIDs: Set<NSManagedObjectID>? {
        guard let id = model.accountFilter, let account = try? context.existingObject(with: id) as? Account else { return nil }
        return Set(AccountStore.entries(for: account).map(\.objectID))
    }

    private var scopeTitle: String? {
        if let id = model.pocketFilter, let pocket = try? context.existingObject(with: id) as? Pocket { return pocket.displayName }
        if let id = model.accountFilter, let account = try? context.existingObject(with: id) as? Account { return account.displayName }
        return nil
    }

    private func accountText(_ entry: LedgerEntry) -> String {
        let from = entry.account?.shortLabel
        if entry.kind == .transfer, let to = entry.toAccount?.shortLabel {
            if let from, from != to { return "\(from) → \(to)" }
            return from == nil ? "→ \(to)" : to
        }
        return from ?? "—"
    }

    private func edit(_ entry: LedgerEntry) {
        if entry.isExchange { editingExchange = ExchangeTarget(entry: entry) } else { editorMode = .edit(entry) }
    }

    private func entry(_ id: NSManagedObjectID) -> LedgerEntry? {
        guard let entry = try? context.existingObject(with: id) as? LedgerEntry, !entry.isDeleted else { return nil }
        return entry
    }

    private func toggleVerified(_ id: NSManagedObjectID) {
        guard let entry = entry(id) else { return }
        entry.setVerified(!entry.verified)
        context.saveReporting()
    }
}
/// Like a borderless button, drawn by SwiftUI (a borderless button is an
/// AppKit view that has to go back into the window when the tab is shown).
private struct MacIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary.opacity(0.5))
            .padding(.horizontal, 4)
            .frame(minHeight: 24)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

#endif
