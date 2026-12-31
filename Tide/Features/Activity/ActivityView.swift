import CoreData
import SwiftUI
import TideKit

/// Transactions grouped into one card per day, with search and quick
/// filters — or the places money goes, ranked by total spent.
struct ActivityView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case transactions = "Transactions"
        case places = "Places"
        var id: String { rawValue }
    }

    enum Filter: Hashable {
        case all
        case kind(EntryKind)
        case member(NSManagedObjectID)
        case reimbursements
        case paidByOthers
        case unverified
        case verified
    }

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @AppStorage(SettingsKey.verifyEnabled) private var verifyEnabled = false

    @FetchRequest(fetchRequest: ActivityView.entriesRequest)
    private var entries: FetchedResults<LedgerEntry>

    /// Newest first, with each row's place and category loaded in the same
    /// trip to the database.
    private static var entriesRequest: NSFetchRequest<LedgerEntry> {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        request.predicate = LedgerEntry.notInvestmentInternal
        request.relationshipKeyPathsForPrefetching = ["place", "category", "payer", "account"]
        return request
    }

    /// Filtered and grouped days, kept until the data or a filter changes.
    private final class DayCache {
        var key = ""
        var groups: [DayGroup] = []
    }
    @State private var dayCache = DayCache()
    @FetchRequest(sortDescriptors: []) private var places: FetchedResults<Place>

    @State private var mode: Mode = LaunchOptions.activityMode
    @State private var filter: Filter = .all
    /// Only these dates (a preset, a custom range, or the month tapped on Home).
    @State private var timeFrame: TimeFrame = .any
    @State private var choosingCustomFrame = false
    @State private var search = ""
    /// What the list is filtered by: `search` after a short pause in typing.
    @State private var query = ""
    @State private var memo = Memo()
    @State private var period: StatsPeriod = .month
    @State private var editing: ObjectRef<LedgerEntry>?
    @State private var duplicating: ObjectRef<LedgerEntry>?
    @State private var recategorizing: ObjectRef<LedgerEntry>?
    @State private var deleting: ObjectRef<LedgerEntry>?
    @State private var path = NavigationPath()
    @State private var advanced = AdvancedFilter()
    /// Chips of a typed question that were switched off.
    @State private var ignoredChips: Set<String> = []
    @State private var searchTexts = SearchTexts()
    @State private var showsFilterSheet = false
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<NSManagedObjectID>()
    @State private var confirmingBulkDelete = false
    @State private var bulkEditing = false
    @State private var importingCSV = false
    @State private var showsPartner = LaunchOptions.opensPartner

    var body: some View {
        // Filtered and grouped once per update (it's the expensive part).
        let groups = mode == .transactions ? days : []
        NavigationStack(path: $path) {
            withRowSheets(withPageSheets(withChrome(list(groups))))
            .task {
                if LaunchOptions.opensLatestEntry, let latest = entries.first, path.isEmpty {
                    path.append(latest.objectID)
                }
                if LaunchOptions.selectsEntries, !isSelecting {
                    editMode = .active
                    selection = Set(shownEntries.prefix(3).map(\.objectID))
                }
            }
        }
    }

    // The modifiers are split into steps: as one chain they take the
    // compiler too long to type-check.

    private func withChrome(_ view: some View) -> some View {
        view
            .navigationTitle(isSelecting ? (selection.isEmpty ? "Select" : "\(selection.count) selected") : "Activity")
            .tideToolbar { toolbarContent }
            .onAppear(perform: applyRequest)
            .onChange(of: model.activityRequest) { applyRequest() }
            .safeAreaInset(edge: .bottom) {
                if isSelecting { selectionBar }
            }
            .onChange(of: editMode) {
                if !isSelecting { selection.removeAll() }
            }
            .onChange(of: mode) {
                if mode == .places { editMode = .inactive }
            }
            .onDisappear {
                editMode = .inactive
            }
    }

    private func withPageSheets(_ view: some View) -> some View {
        view
            .navigationDestination(isPresented: $showsPartner) { PartnerActivityView() }
            .bankCSVImporter(isPresented: $importingCSV)
            .sheet(isPresented: $bulkEditing) {
                BulkEditView(entries: selectedEntries) {
                    editMode = .inactive
                }
            }
            .confirmationDialog(selection.count == 1 ? "Delete 1 transaction?" : "Delete \(selection.count) transactions?",
                                isPresented: $confirmingBulkDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { deleteSelection() }
            } message: {
                Text(selection.count >= 10
                     ? "A backup is saved first (Settings → Data → Backups & import), so this can be undone with Restore."
                     : "Recurring items, accounts, places and categories stay.")
            }
            .navigationDestination(for: NSManagedObjectID.self) { id in
                if let entry = try? context.existingObject(with: id) as? LedgerEntry {
                    EntryDetailView(entry: entry)
                } else if let place = try? context.existingObject(with: id) as? Place {
                    PlaceDetailView(place: place)
                }
            }
    }

    private func withRowSheets(_ view: some View) -> some View {
        view
            .sheet(isPresented: $showsFilterSheet) {
                ActivityFilterSheet(filter: $advanced)
            }
            .sheet(isPresented: $choosingCustomFrame) {
                TimeFrameSheet(frame: $timeFrame)
            }
            .sheet(item: $editing) { ref in
                EntryEditorSheet(mode: .edit(ref.object))
            }
            .sheet(item: $duplicating) { ref in
                EntryEditorSheet(mode: .duplicate(ref.object))
            }
            .sheet(item: $recategorizing) { ref in
                QuickCategoryPicker(entry: ref.object).tideSheetSize()
            }
            .confirmationDialog("Delete this transaction?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { ref in
                Button("Delete", role: .destructive) {
                    UndoCenter.shared.delete([ref.object], named: "Delete Transaction", context: context)
                }
            }
    }

    // MARK: - Selecting

    private var isSelecting: Bool { editMode.isEditing }

    private var selectedEntries: [LedgerEntry] {
        shownEntries.filter { selection.contains($0.objectID) }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .tideLeading) {
                let all = Set(shownEntries.map(\.objectID))
                Button(!all.isEmpty && all.isSubset(of: selection) ? "Deselect all" : "Select all") {
                    if all.isSubset(of: selection) { selection.removeAll() } else { selection = all }
                }
            }
            ToolbarItem(placement: .tideTrailing) {
                Button("Done") { withTideAnimation { editMode = .inactive } }
                    .fontWeight(.semibold)
            }
        } else {
            ToolbarItem(placement: .tideLeading) {
                AddButton()
            }
        }
        if !isSelecting, mode == .transactions {
            ToolbarItem(placement: .tideTrailing) {
                StableMenu(key: entries.isEmpty, accessibilityLabel: "Activity options") {
                    Button("Select", systemImage: "checkmark.circle") { withTideAnimation { editMode = .active } }
                        .disabled(entries.isEmpty)
                    Button("Import from bank (CSV)…", systemImage: "square.and.arrow.down") { importingCSV = true }
                    Button("Who changed what", systemImage: "person.2") { showsPartner = true }
                }
                .equatable()
            }
        }
    }

    private var selectionBar: some View {
        let chosen = selectedEntries
        let total = chosen.reduce(Decimal(0)) { $0 + $1.spendingAmount }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(chosen.count == 1 ? "1 transaction" : "\(chosen.count) transactions")
                    .font(.subheadline.weight(.semibold))
                if !chosen.isEmpty {
                    Text(model.money(-total).formatted(signed: true))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(TidePalette.secondaryText)
                }
            }
            Spacer()
            if verifyEnabled {
                let allVerified = !chosen.isEmpty && chosen.allSatisfy(\.verified)
                Button(allVerified ? "Unverify" : "Verify", systemImage: "checkmark.circle") {
                    for entry in chosen { entry.setVerified(!allVerified) }
                    context.saveReporting()
                }
                .buttonStyle(.glass)
                .disabled(chosen.isEmpty)
            }
            Button("Edit", systemImage: "pencil") { bulkEditing = true }
                .buttonStyle(.glass)
                .disabled(chosen.isEmpty)
            Button("Delete", systemImage: "trash", role: .destructive) { confirmingBulkDelete = true }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .disabled(chosen.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func deleteSelection() {
        let chosen = selectedEntries
        // The dialog promises a backup: without one, nothing is deleted.
        if chosen.count >= 10 {
            do {
                try AutoBackup.save(context: context, reason: "before delete")
            } catch {
                model.notice = "Nothing was deleted: the backup couldn't be saved (\(error.localizedDescription))."
                return
            }
        }
        UndoCenter.shared.delete(chosen, named: chosen.count == 1 ? "Delete Transaction" : "Delete \(chosen.count) Transactions",
                                 context: context)
        model.refresh()
        selection.removeAll()
        withTideAnimation { editMode = .inactive }
    }


    /// The list itself (split out so the body type-checks quickly).
    private func list(_ groups: [DayGroup]) -> some View {
        List(selection: isSelecting ? $selection : nil) {
            Section {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))

                if mode == .transactions {
                    filterChips
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    if showsTotal {
                        shownTotal(groups)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                    }
                } else {
                    Picker("Period", selection: $period) {
                        ForEach(StatsPeriod.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            .listSectionSeparator(.hidden)

            switch mode {
            case .transactions: transactionSections(groups)
            case .places: placeSection
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        #if os(iOS)
        .environment(\.editMode, $editMode)
        #endif
        .defaultScrollAnchor(LaunchOptions.scrollsToBottom ? .bottom : .top)
        .tideListSectionSpacing(14)
        .scrollContentBackground(.hidden)
        .tideBackground(model.snapshot.summary.health)
        .tideSearchable(text: $search, prompt: mode == .transactions ? "Search transactions" : "Search places")
        .overlay { emptyState(groups) }
        .safeAreaInset(edge: .top, spacing: 0) {
            if mode == .transactions, !asked.chips.isEmpty {
                AskedSearchChips(chips: asked.chips) { ignoredChips.insert($0.id) }
                    .padding(.horizontal, 16).padding(.vertical, 6)
            }
        }
        .onChange(of: search) { if search.isEmpty { ignoredChips = [] } }
        .task(id: search) {
            if !search.isEmpty {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            }
            query = search
        }
    }

    // MARK: - Transactions

    private var filterChips: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    filterButton
                    timeFrameChip
                    chip("All", isOn: filter == .all) { filter = .all }
                    chip("Expenses", isOn: filter == .kind(.expense)) { filter = .kind(.expense) }
                    chip("Income", isOn: filter == .kind(.income)) { filter = .kind(.income) }
                    chip("Transfers", isOn: filter == .kind(.transfer)) { filter = .kind(.transfer) }
                    chip("Reimbursements", isOn: filter == .reimbursements) { filter = .reimbursements }
                    if !OtherPayerStore.names(model.household).isEmpty || filter == .paidByOthers {
                        chip("Paid by others", isOn: filter == .paidByOthers) { filter = .paidByOthers }
                    }
                    if verifyEnabled {
                        chip("Unverified", isOn: filter == .unverified) { filter = .unverified }
                        chip("Verified", isOn: filter == .verified) { filter = .verified }
                    }
                    if model.household.memberList.count > 1 {
                        ForEach(model.household.memberList, id: \.objectID) { member in
                            chip(member.displayName, isOn: filter == .member(member.objectID), member: member) {
                                filter = .member(member.objectID)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
    }

    private var timeFrameChip: some View {
        Menu {
            ForEach(TimeFrame.presets, id: \.self) { frame in
                Button {
                    withTideAnimation(.snappy) { timeFrame = frame }
                } label: {
                    if frame == timeFrame { Label(frame.title(), systemImage: "checkmark") } else { Text(frame.title()) }
                }
            }
            Divider()
            Button("Custom…", systemImage: "calendar") { choosingCustomFrame = true }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "calendar")
                Text(timeFrame.isAny ? "Any time" : timeFrame.title())
                if !timeFrame.isAny { Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(timeFrame.isAny ? Color.primary : Color.white)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .glassEffect(timeFrame.isAny ? .regular.interactive() : .regular.tint(TidePalette.accent(for: model.snapshot.summary.health)).interactive(),
                         in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Time frame, \(timeFrame.title())")
    }

    /// Whether a filter is narrowing the list (then its total is shown).
    private var showsTotal: Bool {
        !timeFrame.isAny || filter != .all || advanced.count > 0 || !search.isEmpty
    }

    private func shownTotal(_ groups: [DayGroup]) -> some View {
        let all = groups.flatMap(\.entries)
        let totals = ActivityTotals(all)
        let (out, received, moved, byOthers) = (totals.spent, totals.received, totals.moved, totals.byOthers)
        var parts = ["\(all.count) \(all.count == 1 ? "transaction" : "transactions")"]
        if out != 0 { parts.append("spent \(model.money(out).formatted())") }
        if received != 0 { parts.append("received \(model.money(received).formatted())") }
        if moved != 0, out == 0, received == 0 { parts.append("moved \(model.money(moved).formatted())") }
        if byOthers != 0 { parts.append("paid by others \(model.money(byOthers).formatted())") }
        return Text(parts.joined(separator: " · "))
            .font(.caption.weight(.semibold))
            .foregroundStyle(TidePalette.secondaryText)
            .monospacedDigit()
    }

    private var filterButton: some View {
        Button {
            showsFilterSheet = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease")
                if advanced.count > 0 {
                    Text("\(advanced.count)")
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(advanced.count > 0 ? .white : .primary)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .glassEffect(advanced.count > 0 ? .regular.tint(TidePalette.accent(for: model.snapshot.summary.health)).interactive() : .regular.interactive(),
                         in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(advanced.count > 0 ? "Filters, \(advanced.count) on" : "Filters")
    }

    private func chip(_ title: String, isOn: Bool, member: Member? = nil, action: @escaping () -> Void) -> some View {
        Button {
            withTideAnimation(.snappy) { action() }
        } label: {
            HStack(spacing: 6) {
                if let member { MemberAvatar(member: member, size: 18) }
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isOn ? .white : .primary)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .glassEffect(isOn ? .regular.tint(TidePalette.accent(for: model.snapshot.summary.health)).interactive() : .regular.interactive(),
                         in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder
    private func transactionSections(_ days: [DayGroup]) -> some View {
        ForEach(days, id: \.day) { group in
            Section {
                ForEach(group.entries, id: \.objectID) { entry in
                    NavigationLink(value: entry.objectID) {
                        EntryRow(entry: entry)
                    }
                    .listRowBackground(Rectangle().fill(.ultraThinMaterial))
                    .swipeActions(edge: .leading) {
                        Button("Duplicate", systemImage: "plus.square.on.square") {
                            duplicating = ObjectRef(object: entry)
                        }
                        .tint(.teal)
                        // Split ones and exchanges have no single category.
                        if !entry.isSplit, !entry.isExchange {
                            Button("Category", systemImage: "square.grid.2x2") {
                                recategorizing = ObjectRef(object: entry)
                            }
                            .tint(.orange)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            deleting = ObjectRef(object: entry)
                        }
                        Button("Edit", systemImage: "pencil") {
                            editing = ObjectRef(object: entry)
                        }
                        .tint(.indigo)
                    }
                }
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    Text(dayTitle(group.day))
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer()
                    if isSelecting {
                        let ids = Set(group.entries.map(\.objectID))
                        Button(ids.isSubset(of: selection) ? "Deselect" : "Select") {
                            if ids.isSubset(of: selection) { selection.subtract(ids) } else { selection.formUnion(ids) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                    }
                    if group.spent != 0 {
                        Text(model.money(-group.spent).formatted(signed: true))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
                .textCase(nil)
                .padding(.horizontal, 4)
            }
        }
    }

    private struct DayGroup {
        let day: Date
        let entries: [LedgerEntry]
        /// Net spending (expenses minus income) for the day header.
        var spent: Decimal { entries.reduce(Decimal(0)) { $0 + $1.spendingAmount } }
    }

    /// A card elsewhere asked for this month or open reimbursements.
    private func applyRequest() {
        guard let request = model.activityRequest else { return }
        model.activityRequest = nil
        mode = .transactions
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
            path = NavigationPath([id])
        }
    }

    private var filteredEntries: [LedgerEntry] {
        let criteria = ActivityCriteria(filter: filter, interval: timeFrame.interval(), advanced: advanced, asked: asked)
        let query = PlaceName.key(criteria.asked.text)
        return entries.filter { entry in
            if !criteria.matches(entry) { return false }
            guard !query.isEmpty else { return true }
            return searchTexts.text(for: entry).contains(query)
        }
    }

    /// What the list shows, from the grouped days (not filtered again).
    private var shownEntries: [LedgerEntry] { days.flatMap(\.entries) }

    /// The search read as a question (see `AskedSearch`); transactions only.
    private var asked: AskedSearch {
        guard mode == .transactions else {
            var plain = ParsedSearch(); plain.text = query
            return AskedSearch(parsed: plain)
        }
        return memo("asked", "\(query)|\(ignoredChips.sorted())|\(DataStamp.value)") {
            AskedSearch.read(query, ignored: ignoredChips, context: context)
        }
    }

    private var days: [DayGroup] {
        // A hidden tab waits until it's shown before working anything out.
        if model.selectedTab != .activity, !dayCache.key.isEmpty {
            return dayCache.groups.compactMap { group in
                let kept = group.entries.filter { !$0.isDeleted && $0.managedObjectContext != nil }
                return kept.isEmpty ? nil : DayGroup(day: group.day, entries: kept)
            }
        }
        let key = "\(DataStamp.value)|\(entries.count)|\(filter)|\(query)|\(asked.key)|\(advanced)|\(timeFrame)|\(MonthKey(date: .now).id)"
        if dayCache.key == key { return dayCache.groups }
        let groups = makeDays()
        dayCache.key = key
        dayCache.groups = groups
        return groups
    }

    private func makeDays() -> [DayGroup] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: filteredEntries) { calendar.startOfDay(for: $0.date ?? .distantPast) }
        return grouped.keys.sorted(by: >).map { DayGroup(day: $0, entries: grouped[$0] ?? []) }
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        let sameYear = calendar.isDate(day, equalTo: .now, toGranularity: .year)
        return sameYear
            ? day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
            : day.formatted(.dateTime.day().month(.abbreviated).year())
    }

    // MARK: - Places

    private var placeSummaries: [PlaceSummary] {
        memo("places", "\(period)|\(query)|\(DataStamp.value)|\(places.count)") { makePlaceSummaries() }
    }

    private func makePlaceSummaries() -> [PlaceSummary] {
        let all = PlaceSummary.list(Array(places), period: period)
        guard !query.isEmpty else { return all }
        let names = Set(PlaceName.suggestions(for: query, in: all.map(\.place.displayName), limit: all.count))
        return all.filter { names.contains($0.place.displayName) }
    }

    private var placeSection: some View {
        Section {
            ForEach(placeSummaries) { summary in
                NavigationLink(value: summary.place.objectID) {
                    PlaceSummaryRow(summary: summary, currency: model.currency)
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))
            }
        } header: {
            if !placeSummaries.isEmpty {
                HStack {
                    Text("\(placeSummaries.count) places")
                    Spacer()
                    Text(model.money(placeSummaries.reduce(Decimal(0)) { $0 + $1.stats.total }).formatted())
                        .monospacedDigit()
                }
                .font(.subheadline.weight(.semibold))
                .textCase(nil)
                .padding(.horizontal, 4)
            }
        }
    }

    @ViewBuilder
    private func emptyState(_ days: [DayGroup]) -> some View {
        switch mode {
        case .transactions where entries.isEmpty:
            ContentUnavailableView("No transactions yet", systemImage: "list.bullet.rectangle",
                                   description: Text("Everything you add shows up here."))
        case .transactions where days.isEmpty:
            ContentUnavailableView.search(text: query)
        case .places where placeSummaries.isEmpty:
            ContentUnavailableView("No places \(period == .all ? "yet" : period.title.lowercased())", systemImage: "storefront",
                                   description: Text("Add where you spent money when you log a transaction."))
        default:
            EmptyView()
        }
    }
}

extension ActivityView.Filter {
    /// The same on iPhone and Mac.
    func matches(_ entry: LedgerEntry) -> Bool {
        switch self {
        case .all: true
        case .kind(let kind): entry.kind == kind
        case .member(let id): entry.payer?.objectID == id
        case .reimbursements: entry.reimbursement != nil
        case .paidByOthers: entry.paidByOther
        case .unverified: !entry.verified
        case .verified: entry.verified
        }
    }
}

/// The totals of a filtered list (iPhone and Mac). What someone else paid
/// isn't your money, so it's counted apart.
struct ActivityTotals: Equatable {
    var spent: Decimal = 0
    var received: Decimal = 0
    var moved: Decimal = 0
    var byOthers: Decimal = 0

    init() {}

    @MainActor
    init(_ entries: [LedgerEntry]) {
        for entry in entries {
            if entry.paidByOther {
                byOthers += entry.base
                continue
            }
            switch entry.kind {
            case .expense: spent += entry.base
            case .income: received += entry.base
            case .transfer: moved += entry.base
            }
        }
    }
}

/// What each transaction can be found by (iPhone and Mac), put together once
/// until the data changes, so typing in the search field stays quick.
@MainActor
final class SearchTexts {
    private var stamp = -1
    private var texts: [NSManagedObjectID: String] = [:]

    func text(for entry: LedgerEntry) -> String {
        if stamp != DataStamp.value {
            stamp = DataStamp.value
            texts.removeAll(keepingCapacity: true)
        }
        if let held = texts[entry.objectID] { return held }
        let text = [entry.title, entry.category?.path ?? entry.typeTitle, entry.note ?? "",
                    entry.base.formatted(), entry.original.currency.rawValue, entry.otherPayer ?? "",
                    entry.account?.shortLabel ?? "", entry.toAccount?.shortLabel ?? ""]
            .map(PlaceName.key)
            .joined(separator: " ")
        texts[entry.objectID] = text
        return text
    }
}

/// What the list is narrowed by, the same on iPhone and Mac. The words of a
/// search are looked for separately.
@MainActor
struct ActivityCriteria {
    let filter: ActivityView.Filter
    let interval: DateInterval?
    let advanced: AdvancedFilter
    let asked: AskedSearch

    func matches(_ entry: LedgerEntry) -> Bool {
        if let interval, let date = entry.date, date < interval.start || date >= interval.end { return false }
        return filter.matches(entry) && advanced.matches(entry) && asked.matches(entry)
    }
}

/// Category, account and amount filters for Activity.
struct AdvancedFilter: Equatable {
    var categoryID: NSManagedObjectID?
    var accountID: NSManagedObjectID?
    var tagID: NSManagedObjectID?
    var minimum: Decimal = 0
    var maximum: Decimal = 0

    var count: Int {
        [categoryID != nil, accountID != nil, tagID != nil, minimum > 0 || maximum > 0].filter { $0 }.count
    }

    func matches(_ entry: LedgerEntry) -> Bool {
        if let categoryID {
            // A top-level category matches its subcategories too; split
            // transactions match if any part does.
            let matches = entry.allocations.contains { part in
                guard let category = part.category else { return false }
                return category.objectID == categoryID || category.parent?.objectID == categoryID
            }
            if !matches { return false }
        }
        if let accountID, entry.account?.objectID != accountID, entry.toAccount?.objectID != accountID { return false }
        if let tagID, !(entry.tags as? Set<Tag> ?? []).contains(where: { $0.objectID == tagID }) { return false }
        if minimum > 0, entry.base < minimum { return false }
        if maximum > 0, entry.base > maximum { return false }
        return true
    }
}

struct ActivityFilterSheet: View {
    @Binding var filter: AdvancedFilter
    @FetchRequest(sortDescriptors: [NSSortDescriptor(keyPath: \Tag.name, ascending: true)]) private var tags: FetchedResults<Tag>
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TideForm {
                Section("Category") {
                    Picker("Category", selection: $filter.categoryID) {
                        Text("Any").tag(NSManagedObjectID?.none)
                        ForEach(CategoryKind.allCases) { kind in
                            Section(kind.title) {
                                ForEach(model.household.topCategories(kind, includeHidden: true), id: \.objectID) { top in
                                    Text(top.displayName).tag(Optional(top.objectID))
                                    ForEach(top.allChildren, id: \.objectID) { child in
                                        Text("   \(child.displayName)").tag(Optional(child.objectID))
                                    }
                                }
                            }
                        }
                    }
                    #if os(iOS)
                    .pickerStyle(.navigationLink)
                    #endif
                }
                Section("Account") {
                    Picker("Account", selection: $filter.accountID) {
                        Text("Any").tag(NSManagedObjectID?.none)
                        ForEach(model.household.accountList, id: \.objectID) { account in
                            Text(account.displayName).tag(Optional(account.objectID))
                        }
                    }
                }
                if !tags.isEmpty {
                    Section("Tag") {
                        Picker("Tag", selection: $filter.tagID) {
                            Text("Any").tag(NSManagedObjectID?.none)
                            ForEach(tags, id: \.objectID) { tag in
                                Text(tag.displayName).tag(Optional(tag.objectID))
                            }
                        }
                    }
                }
                Section("Amount") {
                    AmountTextField(title: "At least", value: $filter.minimum, currency: model.currency)
                    AmountTextField(title: "At most", value: $filter.maximum, currency: model.currency)
                }
                if filter.count > 0 {
                    Section {
                        Button("Clear filters", role: .destructive) { filter = AdvancedFilter() }
                    }
                }
            }
            .navigationTitle("Filters")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A custom time frame: from one day to another (either can be left open).
struct TimeFrameSheet: View {
    @Binding var frame: TimeFrame
    @Environment(\.dismiss) private var dismiss
    @State private var usesFrom = true
    @State private var usesTo = true
    @State private var from = Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now
    @State private var to = Date.now
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    Toggle("From", isOn: $usesFrom.animation())
                    if usesFrom {
                        DatePicker("From", selection: $from, displayedComponents: .date)
                            .datePickerStyle(.compact)
                    }
                    Toggle("To", isOn: $usesTo.animation())
                    if usesTo {
                        DatePicker("To", selection: $to, in: (usesFrom ? from : .distantPast)..., displayedComponents: .date)
                            .datePickerStyle(.compact)
                    }
                } footer: {
                    Text("Both days are included.")
                }
            }
            .navigationTitle("Time frame")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply", systemImage: "checkmark") {
                        frame = .custom(from: usesFrom ? from : nil, to: usesTo ? to : nil)
                        dismiss()
                    }
                    .disabled(!usesFrom && !usesTo)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if case .custom(let start, let end) = frame {
                    usesFrom = start != nil
                    usesTo = end != nil
                    if let start { from = start }
                    if let end { to = end }
                } else if let interval = frame.interval() {
                    from = interval.start
                    to = Calendar.current.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
                }
            }
        }
        .presentationDetents([.medium])
    }
}
