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
/// The list is drawn by SwiftUI rather than the Mac table component (0.7.10):
/// the table keeps an AppKit view per cell, and putting those back into the
/// window made showing the tab again take about 170 ms on a real Mac.
struct MacActivityView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", expenses = "Expenses", income = "Income", transfers = "Transfers", unverified = "Unverified", verified = "Verified"
        var id: String { rawValue }
    }

    /// The list's columns, each sortable by clicking its title.
    enum Column: String, CaseIterable {
        case date = "Date", payee = "Payee", category = "Category", account = "Account", amount = "Amount"

        func comparator(ascending: Bool) -> KeyPathComparator<Row> {
            let order: SortOrder = ascending ? .forward : .reverse
            switch self {
            case .date: return KeyPathComparator(\Row.date, order: order)
            case .payee: return KeyPathComparator(\Row.payee, order: order)
            case .category: return KeyPathComparator(\Row.category, order: order)
            case .account: return KeyPathComparator(\Row.account, order: order)
            case .amount: return KeyPathComparator(\Row.amount, order: order)
            }
        }
    }

    static let pageSize = 50
    private static let dateWidth: CGFloat = 110
    private static let amountWidth: CGFloat = 120
    private static let checkWidth: CGFloat = 24
    private static let columnSpacing: CGFloat = 12
    private static let rowHeight: CGFloat = 28

    struct Row: Identifiable {
        let id: NSManagedObjectID
        let date: Date
        let payee: String
        let category: String
        let account: String
        let amount: Decimal
        let amountText: String
        let verified: Bool
    }

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @AppStorage("settings.verify.enabled") private var verifyEnabled = false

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
    @State private var selection: NSManagedObjectID?
    @State private var showsInspector = false
    @State private var sortColumn: Column = .date
    @State private var sortAscending = false
    /// The page shown (0-based); back to the first when search, a filter or
    /// the sorting changes, kept while switching tabs.
    @State private var page = 0
    @FocusState private var listFocused: Bool
    @State private var editorMode: EntryEditorView.Mode?
    @State private var deleting: NSManagedObjectID?
    @State private var quickLookURL: URL?
    @State private var timeFrame: TimeFrame = .any
    @State private var advanced = AdvancedFilter()
    @State private var showsFilterSheet = false
    @State private var choosingCustomFrame = false
    /// The table's rows, built when the data or a filter changes (not on
    /// every redraw, such as selecting a row).
    @State private var cachedRows: [Row] = []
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
        .onChange(of: rowsKey, initial: true) { cachedRows = buildRows() }
        .onChange(of: filterKey) { page = 0 }
        .onChange(of: "\(sortColumn.rawValue)|\(sortAscending)") {
            cachedRows.sort(using: sortOrder)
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
        .alert("Couldn't print", isPresented: Binding(get: { printError != nil }, set: { if !$0 { printError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(printError ?? "")
        }
        .sheet(item: $editorMode) { mode in
            EntryEditorView(mode: mode)
                .frame(minWidth: 520, minHeight: 680)
        }
        .confirmationDialog("Delete this transaction?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let id = deleting, let entry = entry(id) {
                    if selection == id { selection = nil }
                    context.delete(entry)
                    try? context.save()
                }
                deleting = nil
            }
        }
    }

    // MARK: - Parts

    private func header(_ rows: [Row]) -> some View {
        let spent = rows.filter { $0.amount < 0 }.reduce(Decimal(0)) { $0 - $1.amount }
        let received = rows.filter { $0.amount > 0 }.reduce(Decimal(0)) { $0 + $1.amount }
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
            Text("Spent \(model.money(spent).formatted()) · Received \(model.money(received).formatted())")
                .font(.callout.weight(.medium))
                .foregroundStyle(TidePalette.secondaryText)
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
                    Button(month.firstDay().formatted(.dateTime.month(.wide).year())) { timeFrame = .month(month) }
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

    private var filterButtons: some View {
        HStack(spacing: 6) {
            ForEach(Filter.allCases) { option in
                if (option != .unverified && option != .verified) || verifyEnabled {
                    let isOn = filter == option
                    Button(option.rawValue) { filter = option }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                        .background(isOn ? TidePalette.accent(for: .calm) : Color.primary.opacity(0.07), in: .capsule)
                }
            }
        }
    }

    private var sortOrder: [KeyPathComparator<Row>] {
        var order = [sortColumn.comparator(ascending: sortAscending)]
        if sortColumn != .date { order.append(Column.date.comparator(ascending: false)) }
        return order
    }

    private func sort(by column: Column) {
        if sortColumn == column {
            sortAscending.toggle()
        } else {
            sortColumn = column
            // Newest and largest first; names from A.
            sortAscending = !(column == .date || column == .amount)
        }
    }

    private func list(_ rows: [Row]) -> some View {
        let paging = Paging(total: rows.count, pageSize: Self.pageSize)
        let current = paging.clamped(page)
        let shown = Array(rows[paging.range(of: current)])
        return VStack(spacing: 0) {
            columnHeader
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        Color.clear.frame(height: 0).id(ListAnchor.top)
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                            rowView(row, striped: !index.isMultiple(of: 2))
                                .id(row.id)
                        }
                    }
                }
                .overlay {
                    if shown.isEmpty {
                        Text(isFiltered || scopeTitle != nil ? "No transactions match" : "No transactions yet")
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
                .onChange(of: current) { proxy.scrollTo(ListAnchor.top, anchor: .top) }
                .onChange(of: selection) {
                    if let selection { proxy.scrollTo(selection) }
                }
            }
            if paging.isPaged {
                Divider()
                pageBar(paging, current: current)
            }
        }
        .background(.regularMaterial, in: .rect(cornerRadius: 14))
        .clipShape(.rect(cornerRadius: 14))
        .padding(.bottom, 16)
        .focusable()
        .focusEffectDisabled()
        .focused($listFocused)
        .modifier(OnlyWhileShown(delete: {
            if let selection { deleting = selection }
        }, space: {
            guard let selection else { return .ignored }
            if verifyEnabled {
                toggleVerified(selection)
            } else if entry(selection)?.receiptData != nil {
                quickLookReceipt()
            } else {
                return .ignored
            }
            return .handled
        }, move: { step in
            moveSelection(step, in: rows)
        }))
    }

    private enum ListAnchor: Hashable { case top }

    private var columnHeader: some View {
        HStack(spacing: Self.columnSpacing) {
            headerButton(.date)
                .frame(width: Self.dateWidth, alignment: .leading)
            headerButton(.payee).flexibleColumn()
            headerButton(.category).flexibleColumn()
            headerButton(.account).flexibleColumn()
            headerButton(.amount)
                .frame(width: Self.amountWidth, alignment: .trailing)
            Image(systemName: "checkmark")
                .frame(width: Self.checkWidth)
                .accessibilityLabel("Verified")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(TidePalette.secondaryText)
        .padding(.horizontal, 12)
        .frame(height: 28)
    }

    private func headerButton(_ column: Column) -> some View {
        let isSorted = sortColumn == column
        return Button {
            sort(by: column)
        } label: {
            HStack(spacing: 3) {
                Text(column.rawValue)
                    .foregroundStyle(isSorted ? Color.primary : TidePalette.secondaryText)
                if isSorted {
                    Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .lineLimit(1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Sort by \(column.rawValue.lowercased())")
        .accessibilityValue(isSorted ? (sortAscending ? "Sorted ascending" : "Sorted descending") : "")
    }

    private func rowView(_ row: Row, striped: Bool) -> some View {
        let selected = selection == row.id
        let secondary: Color = selected ? .white.opacity(0.85) : TidePalette.secondaryText
        let date = row.date.formatted(.dateTime.day().month(.abbreviated).year())
        return HStack(spacing: Self.columnSpacing) {
            Text(date)
                .foregroundStyle(secondary)
                .frame(width: Self.dateWidth, alignment: .leading)
            Text(row.payee)
                .fontWeight(.medium)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .flexibleColumn()
            Text(row.category)
                .foregroundStyle(secondary)
                .flexibleColumn()
            Text(row.account)
                .foregroundStyle(secondary)
                .flexibleColumn()
            Text(row.amountText)
                .monospacedDigit()
                .fontWeight(.semibold)
                .foregroundStyle(selected ? Color.white : (row.amount > 0 ? TidePalette.income : Color.primary))
                .frame(width: Self.amountWidth, alignment: .trailing)
            Button {
                toggleVerified(row.id)
            } label: {
                Image(systemName: row.verified ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.white : (row.verified ? TidePalette.income : TidePalette.secondaryText))
                    .contentShape(.rect)
            }
            // Plain, not borderless: a borderless button is an AppKit button
            // on the Mac, and fifty of them going back into the window made
            // showing Activity slow.
            .buttonStyle(.plain)
            .frame(width: Self.checkWidth)
            .help(row.verified ? "Verified" : "Not verified")
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: Self.rowHeight)
        .background(selected ? TidePalette.accent(for: .calm) : (striped ? Color.primary.opacity(0.04) : Color.clear))
        .contentShape(.rect)
        .onTapGesture { click(row.id) }
        .contextMenu { rowMenu(row.id) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.payee), \(row.category), \(row.amountText), \(date), \(row.account)")
        .accessibilityValue(row.verified ? "Verified" : "")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selection = row.id }
        .accessibilityAction(named: "Edit") { edit(row.id) }
        .accessibilityAction(named: row.verified ? "Mark as Not Verified" : "Mark as Verified") { toggleVerified(row.id) }
        .accessibilityAction(named: "Delete") { deleting = row.id }
    }

    @ViewBuilder
    private func rowMenu(_ id: NSManagedObjectID) -> some View {
        if let entry = entry(id) {
            Button("Edit…") { editorMode = .edit(entry) }
            Button("Duplicate…") { editorMode = .duplicate(entry) }
            Button(entry.verified ? "Mark as Not Verified" : "Mark as Verified") { toggleVerified(id) }
            Divider()
            Button("Delete…", role: .destructive) { deleting = id }
        }
    }

    private func pageBar(_ paging: Paging, current: Int) -> some View {
        HStack(spacing: 4) {
            Text(paging.label(for: current))
                .monospacedDigit()
                .foregroundStyle(TidePalette.secondaryText)
            Spacer(minLength: 12)
            pageStep("chevron.left", "Previous page", to: current - 1, enabled: current > 0)
            ForEach(Array(paging.buttons(current: current).enumerated()), id: \.offset) { _, item in
                if let item {
                    let isOn = item == current
                    Button("\(item + 1)") { page = item }
                        .buttonStyle(.plain)
                        .monospacedDigit()
                        .fontWeight(isOn ? .semibold : .regular)
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                        .frame(minWidth: 28, minHeight: 26)
                        .background(isOn ? TidePalette.accent(for: .calm) : Color.primary.opacity(0.06), in: .rect(cornerRadius: 7))
                        .accessibilityLabel("Page \(item + 1)")
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                } else {
                    Text("…")
                        .foregroundStyle(TidePalette.secondaryText)
                        .frame(minWidth: 20)
                        .accessibilityHidden(true)
                }
            }
            pageStep("chevron.right", "Next page", to: current + 1, enabled: current < paging.pageCount - 1)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private func pageStep(_ symbol: String, _ title: String, to target: Int, enabled: Bool) -> some View {
        Button {
            page = target
        } label: {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .frame(width: 28, height: 26)
                .background(Color.primary.opacity(enabled ? 0.06 : 0.03), in: .rect(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(title)
        .accessibilityLabel(title)
    }

    private func click(_ id: NSManagedObjectID) {
        selection = id
        listFocused = true
        if NSApp.currentEvent?.clickCount == 2 { edit(id) }
    }

    private func edit(_ id: NSManagedObjectID) {
        if let entry = entry(id) { editorMode = .edit(entry) }
    }

    /// ↑/↓: the previous or next transaction, onto the next page when the
    /// selection leaves this one.
    private func moveSelection(_ step: Int, in rows: [Row]) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let target: Int
        if let id = selection, let index = rows.firstIndex(where: { $0.id == id }) {
            target = min(max(0, index + step), rows.count - 1)
        } else {
            target = Paging(total: rows.count, pageSize: Self.pageSize).range(of: page).lowerBound
        }
        selection = rows[target].id
        page = target / Self.pageSize
        return .handled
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
        let subtitle = [scopeTitle, filter == .all ? nil : filter.rawValue, search.isEmpty ? nil : "“\(search)”"]
            .compactMap { $0 }.joined(separator: " · ")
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

    // MARK: - Data

    /// Everything the rows depend on, as one value to watch.
    private var rowsKey: String {
        ["\(model.dataVersion)", "\(revision)", "\(entries.count)", filterKey].joined(separator: "|")
    }

    /// What narrows the list: a change goes back to the first page (an edit
    /// to a transaction doesn't).
    private var filterKey: String {
        let interval = timeFrame.interval().map { "\($0.start.timeIntervalSince1970)-\($0.end.timeIntervalSince1970)" } ?? "any"
        return [
            filter.rawValue, search, interval,
            model.accountFilter?.uriRepresentation().absoluteString ?? "",
            model.pocketFilter?.uriRepresentation().absoluteString ?? "",
            advanced.categoryID?.uriRepresentation().absoluteString ?? "",
            advanced.accountID?.uriRepresentation().absoluteString ?? "",
            "\(advanced.minimum)", "\(advanced.maximum)",
        ].joined(separator: "|")
    }

    private func buildRows() -> [Row] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let currency = model.currency
        let scope = scopeIDs
        let interval = timeFrame.interval()
        let advanced = self.advanced
        return entries.compactMap { entry -> Row? in
            if let scope, !scope.contains(entry.objectID) { return nil }
            if let interval, let date = entry.date, date < interval.start || date >= interval.end { return nil }
            if !advanced.matches(entry) { return nil }
            if let pocketID = model.pocketFilter, entry.pocket?.objectID != pocketID, entry.toPocket?.objectID != pocketID { return nil }
            switch filter {
            case .all: break
            case .expenses: guard entry.kind == .expense else { return nil }
            case .income: guard entry.kind == .income else { return nil }
            case .transfers: guard entry.kind == .transfer else { return nil }
            case .unverified: guard !entry.verified else { return nil }
            case .verified: guard entry.verified else { return nil }
            }
            let category = entry.category?.path ?? entry.typeTitle
            let account = accountText(entry)
            if !query.isEmpty {
                let haystack = [entry.title, category, account, entry.note ?? "", entry.otherPayer ?? ""]
                    .joined(separator: " ").lowercased()
                guard haystack.contains(query) else { return nil }
            }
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
            return Row(id: entry.objectID, date: entry.date ?? .distantPast, payee: entry.title, category: category,
                       account: account, amount: signed, amountText: text, verified: entry.verified)
        }
        .sorted(using: sortOrder)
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

    private func entry(_ id: NSManagedObjectID) -> LedgerEntry? {
        guard let entry = try? context.existingObject(with: id) as? LedgerEntry, !entry.isDeleted else { return nil }
        return entry
    }

    private func toggleVerified(_ id: NSManagedObjectID) {
        guard let entry = entry(id) else { return }
        entry.setVerified(!entry.verified)
        try? context.save()
    }
}
/// Delete, Space and ↑/↓ for the list, switched off while Activity is a
/// hidden tab (it can keep keyboard focus when another tab is shown).
private struct OnlyWhileShown: ViewModifier {
    @Environment(\.tideTabActive) private var active
    let delete: () -> Void
    let space: () -> KeyPress.Result
    let move: (Int) -> KeyPress.Result

    func body(content: Content) -> some View {
        content
            .onDeleteCommand(perform: active ? delete : nil)
            .onKeyPress(.space) { active ? space() : .ignored }
            .onKeyPress(.upArrow) { active ? move(-1) : .ignored }
            .onKeyPress(.downArrow) { active ? move(1) : .ignored }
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

private extension View {
    /// A column that shares the width left over with the other such columns.
    func flexibleColumn() -> some View {
        frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}
#endif
