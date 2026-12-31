import CoreData
import SwiftUI
import TideKit
import UniformTypeIdentifiers

/// Settings → Data: export, import, and automatic backups.
struct DataView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @AppStorage(SettingsKey.weeklyBackup) private var weeklyBackup = true

    @State private var shared: SharedFile?
    @State private var importing: ImportKind?
    @State private var showsImporter = false
    @State private var syncName = SyncFolder.folderName
    /// Bumped when a write finishes, so "Last saved" updates.
    @State private var syncs = 0

    private enum ImportKind { case backup, csv, folder }
    @State private var restore: RestoreRequest?
    @State private var csvTable: CSVImportRequest?
    @State private var revolutTable: CSVImportRequest?
    @State private var error: String?
    @State private var unusedPlaces = 0
    @State private var confirmingCleanup = false
    @State private var cleanupResult: String?

    private func syncAndRedraw() {
        syncName = SyncFolder.folderName
        let task = model.syncWithFolder(force: true)
        Task {
            await task?.value
            syncs += 1
        }
    }

    var body: some View {
        TideForm {
            SettingsPageHeader(title: "Backups & import", symbol: "externaldrive.fill", color: SettingsGroup.data.color,
                               subtitle: "Keep copies, restore them and bring in bank exports.")
            Section {
                Button("Full backup", systemImage: "externaldrive.fill.badge.timemachine") {
                    run { try BackupService.writeBackup(context: context) }
                }
                Menu {
                    Button("All time") { exportCSV(from: nil, to: nil) }
                    Button("This year") {
                        let year = Calendar.current.dateInterval(of: .year, for: .now)
                        exportCSV(from: year?.start, to: year?.end)
                    }
                    Button("Last year") {
                        let lastYear = Calendar.current.date(byAdding: .year, value: -1, to: .now) ?? .now
                        let year = Calendar.current.dateInterval(of: .year, for: lastYear)
                        exportCSV(from: year?.start, to: year?.end)
                    }
                } label: {
                    Label("Transactions (CSV)", systemImage: "tablecells")
                }
            } header: {
                Text("Export")
            } footer: {
                Text("A full backup (.tide) holds everything and can be restored later or on another iPhone. The CSV opens in Numbers or Excel.")
            }

            Section {
                Toggle(isOn: $weeklyBackup) {
                    Label("Weekly automatic backup", systemImage: "clock.arrow.circlepath")
                }
                NavigationLink {
                    BackupListView { url in openBackup(url) }
                } label: {
                    LabeledContent {
                        Text("\(AutoBackup.files().count)")
                    } label: {
                        Label("Saved backups", systemImage: "folder.fill")
                    }
                }
            } header: {
                Text("Backups")
            } footer: {
                #if os(macOS)
                Text("Kept in the app's own folder on this Mac. The last \(AutoBackup.keep) weekly backups are kept, and the last \(AutoBackup.keep) made before a big change.")
                #else
                Text("Kept in Files → On My iPhone → Tides → Backups. The last \(AutoBackup.keep) weekly backups are kept, and the last \(AutoBackup.keep) made before a big change.")
                #endif
            }

            Section {
                if let name = syncName {
                    LabeledContent("Folder", value: name)
                    if syncs >= 0, let last = SyncFolder.lastWrite {
                        LabeledContent("Last saved", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("Sync now", systemImage: "arrow.triangle.2.circlepath") {
                        syncAndRedraw()
                    }
                    Button("Stop syncing", systemImage: "xmark.circle", role: .destructive) {
                        SyncFolder.stop()
                        syncName = nil
                    }
                } else {
                    Button("Choose sync folder…", systemImage: "folder.badge.gearshape") {
                        importing = .folder
                        showsImporter = true
                    }
                }
            } header: {
                Text("Sync folder")
            } footer: {
                Text("Pick a folder your cloud app keeps in step (Proton Drive, Dropbox, …) on this device and the others. Each device saves its own backup there and Tides asks before restoring or merging a newer one from another device. Use one device at a time and let the cloud app finish uploading before switching.")
            }

            Section {
                Button("Restore from backup…", systemImage: "arrow.counterclockwise") {
                    importing = .backup
                    showsImporter = true
                }
                Button("Import transactions (CSV)…", systemImage: "square.and.arrow.down") {
                    importing = .csv
                    showsImporter = true
                }
            } header: {
                Text("Import")
            } footer: {
                Text("Works with Tides' own CSV, Revolut, Sparkasse and comdirect exports (recognized automatically) and exports from any bank. Possible duplicates are shown first and you decide each one.")
            }

            Section {
                Button("Remove unused places", systemImage: "storefront", role: .destructive) { confirmingCleanup = true }
                    .disabled(unusedPlaces == 0)
            } header: {
                Text("Clean up")
            } footer: {
                Text(unusedPlaces == 0 ? "Every place has transactions."
                     : "\(unusedPlaces) \(unusedPlaces == 1 ? "place has" : "places have") no transactions or recurring items left, e.g. after deleting test data.")
            }
        }
        .settingsPageTitle("Backups & import")
        .onAppear { unusedPlaces = PlaceStore.unused(in: model.household, context: context).count }
        .confirmationDialog("Remove \(unusedPlaces) unused places?", isPresented: $confirmingCleanup, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                let count = PlaceStore.removeUnused(in: model.household, context: context)
                unusedPlaces = 0
                cleanupResult = "\(count) places removed."
            }
        } message: {
            Text("Their logos and settings are removed too. Places you use later are created again automatically.")
        }
        .alert(cleanupResult ?? "", isPresented: Binding(get: { cleanupResult != nil }, set: { if !$0 { cleanupResult = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .sheet(item: $shared) { file in ShareSheet(items: [file.url]) }
        .sheet(item: $restore) { request in RestoreView(request: request) }
        .sheet(item: $csvTable) { request in CSVImportView(request: request) }
        .sheet(item: $revolutTable) { request in RevolutImportView(request: request) }
        .fileImporter(isPresented: $showsImporter,
                      allowedContentTypes: importing == .folder ? [.folder] : importing == .csv ? [.commaSeparatedText, .plainText, .text, .data] : [.data, .json, .item]) { result in
            guard case .success(let url) = result else { return }
            if importing == .folder {
                do {
                    try SyncFolder.choose(url)
                    syncAndRedraw()
                } catch {
                    self.error = error.localizedDescription
                }
                return
            }
            if importing == .backup {
                openBackup(url)
                return
            }
            openCSV(url)
        }
        .onAppear { consumeDroppedFile() }
        .onChange(of: model.droppedFile) { consumeDroppedFile() }
        .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func exportCSV(from start: Date?, to end: Date?) {
        run { try CSVService.writeExport(model.household, from: start, to: end, context: context) }
    }

    private func run(_ make: () throws -> URL) {
        do { shared = SharedFile(url: try make()) } catch { self.error = error.localizedDescription }
    }

    private func openCSV(_ url: URL) {
        do {
            let text = try readText(url)
            guard let table = CSVTable.parse(text), !table.rows.isEmpty else {
                error = "This file has no rows Tides can read."
                return
            }
            let request = CSVImportRequest(name: url.lastPathComponent, table: table)
            if Revolut.isExport(table) || Sparkasse.isExport(table) || Comdirect.isExport(table) { revolutTable = request } else { csvTable = request }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// A file dropped on the Mac window: backups and CSV exports open their import screens.
    private func consumeDroppedFile() {
        guard let url = model.droppedFile else { return }
        model.droppedFile = nil
        if url.pathExtension.lowercased() == "csv" { openCSV(url) } else { openBackup(url) }
    }

    private func openBackup(_ url: URL) {
        do {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let root = try BackupService.read(try Data(contentsOf: url))
            restore = RestoreRequest(name: url.lastPathComponent, root: root)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func readText(_ url: URL) throws -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }
}

struct RestoreRequest: Identifiable {
    let id = UUID()
    let name: String
    let root: [String: Any]
    /// Set for another device's file in the sync folder.
    var syncDate: Date?
}

struct CSVImportRequest: Identifiable {
    let id = UUID()
    let name: String
    let table: CSVTable
}

/// Lists automatic backups; share or restore one.
struct BackupListView: View {
    var onRestore: (URL) -> Void
    @Environment(\.managedObjectContext) private var context
    @State private var files = AutoBackup.files()
    @State private var shared: SharedFile?
    @State private var failure: String?

    var body: some View {
        TideList {
            ForEach(files, id: \.self) { url in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AutoBackup.modified(url).formatted(date: .abbreviated, time: .shortened))
                        Text(url.lastPathComponent).font(.caption).foregroundStyle(TidePalette.secondaryText).lineLimit(1)
                    }
                    Spacer()
                    Menu {
                        Button("Restore…", systemImage: "arrow.counterclockwise") { onRestore(url) }
                        Button("Share", systemImage: "square.and.arrow.up") { shared = SharedFile(url: url) }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .overlay {
            if files.isEmpty {
                ContentUnavailableView("No backups yet", systemImage: "externaldrive",
                                       description: Text("Tap Back up now, or Tides makes one each week."))
            }
        }
        .navigationTitle("Saved backups")
        .tideToolbar {
            ToolbarItem(placement: .tideTrailing) {
                Button("Back up now") {
                    do {
                        try AutoBackup.save(context: context)
                    } catch {
                        failure = "The backup couldn't be saved: \(error.localizedDescription)"
                    }
                    files = AutoBackup.files()
                }
            }
        }
        .sheet(item: $shared) { ShareSheet(items: [$0.url]) }
        .alert(failure ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }
}

/// Shows what's in a backup and restores it (replace or merge).
struct RestoreView: View {
    let request: RestoreRequest
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingReplace = false
    @State private var result: String?

    var body: some View {
        let summary = BackupService.summary(of: request.root)
        NavigationStack {
            TideForm {
                Section(request.name) {
                    LabeledContent("Transactions", value: "\(summary.transactions)")
                    LabeledContent("Categories", value: "\(summary.categories)")
                    LabeledContent("Accounts", value: "\(summary.accounts)")
                    LabeledContent("Places", value: "\(summary.places)")
                    if let date = summary.exportedAt {
                        LabeledContent("Made", value: date.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let version = summary.appVersion {
                        LabeledContent("Tides version", value: version)
                    }
                }
                Section {
                    if BackupService.replaceAllowed {
                        Button("Replace all my data", systemImage: "arrow.triangle.2.circlepath", role: .destructive) {
                            confirmingReplace = true
                        }
                    }
                    Button("Merge into my data", systemImage: "arrow.triangle.merge") { run(.merge) }
                } footer: {
                    Text(BackupService.replaceAllowed
                         ? "Replace makes Tides exactly like the backup. Merge adds what's missing and keeps everything you have; people, categories, accounts and places with the same name are combined. Your current data is backed up first either way."
                         : "Merge adds what's missing and keeps everything there is. Replace isn't offered here: this budget is shared with you, and replacing would delete it for both of you. Your current data is backed up first.")
                }
            }
            .navigationTitle("Restore backup")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") {
                        SyncFolder.markAnswered(request)
                        dismiss()
                    }
                }
            }
            .confirmationDialog("Replace all data with this backup?", isPresented: $confirmingReplace, titleVisibility: .visible) {
                Button("Replace", role: .destructive) { run(.replace) }
            } message: {
                Text(SharingService.isShared(model.household)
                     ? "A backup of your current data is saved first. This budget is shared: replacing also removes it for your partner, and you'd have to invite them again."
                     : "A backup of your current data is saved first.")
            }
            .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil; dismiss() } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private func run(_ mode: BackupService.RestoreMode) {
        do {
            let count = try BackupService.restore(request.root, mode: mode, context: context)
            model.reload()
            SyncFolder.markAnswered(request)
            result = mode == .replace ? "Restored." : "Merged: \(count) new records added."
        } catch {
            result = error.localizedDescription
        }
    }
}

/// Matches CSV columns, previews and imports transactions.
struct CSVImportView: View {
    let request: CSVImportRequest
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var mapping = CSVService.Mapping()
    @State private var account: Account?
    @State private var excluded = Set<Int>()
    /// Duplicates the owner chose to import anyway.
    @State private var kept = Set<Int>()
    /// Duplicates the owner confirmed to leave out (nothing is left out unasked).
    @State private var leftOut = Set<Int>()
    @State private var loaded = false
    @State private var result: String?
    /// Exchange rates typed for currencies Tide has no rate for.
    @State private var rates: [CurrencyCode: Decimal] = [:]
    @State private var memo = Memo()

    private var table: CSVTable { request.table }
    private var isTide: Bool { CSVService.isTideExport(table) }

    var body: some View {
        // Worked out when the columns or the data change, not on every tap.
        // Older rates arriving works the amounts out again.
        let ratesOnHand = ExchangeRateService.shared.rates?.days.count ?? 0
        let rows = memo("rows", "\(String(describing: mapping))|\(DataStamp.value)|\(ratesOnHand)") {
            mapping.isComplete ? CSVService.rows(table, mapping: mapping, household: model.household, context: context) : []
        }
        let importable = rows.filter { (!$0.isDuplicate || kept.contains($0.id)) && !excluded.contains($0.id) }
        let awaiting = rows.filter { $0.isDuplicate && !kept.contains($0.id) && !leftOut.contains($0.id) }
        let unrated = Set(importable.filter { $0.home == nil }.map(\.currency)).sorted { $0.rawValue < $1.rawValue }
        let missingRate = unrated.contains { (rates[$0] ?? 0) <= 0 }
        // Every possible duplicate is shown: each needs your answer.
        let shown = rows.enumerated().filter { $0.offset < 100 || $0.element.isDuplicate }.map(\.element)
        NavigationStack {
            TideForm {
                Section {
                    LabeledContent("File", value: request.name)
                    LabeledContent("Rows", value: "\(table.rows.count)")
                    if isTide { Label("Tides export recognised", systemImage: "checkmark.seal.fill").foregroundStyle(TidePalette.income) }
                }

                if !isTide {
                    Section {
                        columnPicker("Date", $mapping.date)
                        columnPicker("Amount", $mapping.amount)
                        if mapping.amount == nil {
                            columnPicker("Money out", $mapping.debit)
                            columnPicker("Money in", $mapping.credit)
                        }
                        columnPicker("Place / description", $mapping.description)
                        columnPicker("Category (optional)", $mapping.category)
                        columnPicker("Note (optional)", $mapping.note)
                        Picker("Date format", selection: Binding(get: { mapping.dateFormat ?? "" }, set: { mapping.dateFormat = $0.isEmpty ? nil : $0 })) {
                            Text("Automatic").tag("")
                            ForEach(CSVValue.dateFormats, id: \.self) { Text($0).tag($0) }
                        }
                        Toggle("Spending shown as positive numbers", isOn: $mapping.expensesArePositive)
                    } header: {
                        Text("Columns")
                    } footer: {
                        Text("Tides remembers this for files with the same columns.")
                    }
                }

                Section("Into account") {
                    Picker("Account", selection: $account) {
                        Text("None").tag(Account?.none)
                        ForEach(model.household.accountList, id: \.objectID) { Text($0.shortLabel).tag(Optional($0)) }
                    }
                }

                if !unrated.isEmpty {
                    Section {
                        ForEach(unrated, id: \.self) { code in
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

                if mapping.isComplete {
                    Section {
                        if !awaiting.isEmpty {
                            HStack {
                                Text("\(awaiting.count) look like ones you already have")
                                    .font(.subheadline)
                                Spacer()
                                Button("Leave out all") { for row in awaiting { leftOut.insert(row.id) } }
                                Button("Import all") { for row in awaiting { kept.insert(row.id) } }
                            }
                            .buttonStyle(.borderless)
                        }
                        ForEach(shown) { row in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.description.isEmpty ? "—" : row.description).lineLimit(1)
                                    Text("\(row.date.formatted(date: .abbreviated, time: .omitted)) · \(row.kind.title)\(row.transferMatch != nil ? " · same as a broker deposit? Leaving it out joins the two" : row.isDuplicate ? (row.looksLikeManualEntry ? " · looks like one you entered" : " · already in Tides") : "")")
                                        .font(.caption)
                                        .foregroundStyle(TidePalette.secondaryText)
                                }
                                Spacer()
                                Text(Money(row.kind == .expense ? -row.amount : row.amount, row.currency).formatted(signed: true))
                                    .monospacedDigit()
                                if row.isDuplicate {
                                    Menu {
                                        Button("Leave out", systemImage: "minus.circle") { kept.remove(row.id); leftOut.insert(row.id) }
                                        Button("Import anyway", systemImage: "plus.circle") { leftOut.remove(row.id); kept.insert(row.id) }
                                    } label: {
                                        Text(kept.contains(row.id) ? "Import" : leftOut.contains(row.id) ? "Left out" : "Decide")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(kept.contains(row.id) || leftOut.contains(row.id) ? TidePalette.secondaryText : TidePalette.accent(for: .watch))
                                            .contentShape(.rect)
                                    }
                                } else {
                                    Toggle("", isOn: Binding(get: { !excluded.contains(row.id) },
                                                             set: { on in if on { excluded.remove(row.id) } else { excluded.insert(row.id) } }))
                                        .labelsHidden()
                                }
                            }
                            .opacity(row.isDuplicate && !kept.contains(row.id) && leftOut.contains(row.id) ? 0.45 : 1)
                        }
                    } header: {
                        Text("Preview")
                    } footer: {
                        Text("\(importable.count) to import · \(rows.filter { $0.isDuplicate }.count) look like ones you have\(awaiting.isEmpty ? "" : " · \(awaiting.count) need your answer (tap Decide)")\(rows.count > shown.count ? " · showing the first 100 and every possible duplicate" : "")")
                    }
                } else {
                    Section {
                        Text("Choose at least the date, amount and description columns.").foregroundStyle(TidePalette.secondaryText)
                    }
                }
            }
            .navigationTitle("Import CSV")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import \(importable.count)") {
                        let selected = rows.map { row -> CSVService.Row in
                            var row = row
                            row.include = !excluded.contains(row.id)
                            row.keepDuplicate = kept.contains(row.id)
                            return row
                        }
                        let count = CSVService.importRows(selected, into: account, household: model.household, context: context,
                                                          rates: rates)
                        if !isTide { CSVService.remember(mapping, for: table) }
                        result = "Imported \(count) transactions."
                    }
                    .disabled(importable.isEmpty || !awaiting.isEmpty || missingRate)
                }
            }
            .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil; dismiss() } })) {
                Button("OK", role: .cancel) {}
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                mapping = CSVService.savedMapping(for: table) ?? CSVService.guessMapping(table)
                account = model.household.spendingAccounts.first
            }
        }
    }

    private func columnPicker(_ title: String, _ selection: Binding<Int?>) -> some View {
        Picker(title, selection: selection) {
            Text("—").tag(Int?.none)
            ForEach(Array(table.header.enumerated()), id: \.offset) { index, name in
                Text(name.isEmpty ? "Column \(index + 1)" : name).tag(Optional(index))
            }
        }
    }
}
