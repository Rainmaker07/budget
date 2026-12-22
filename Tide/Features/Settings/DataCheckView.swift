import CoreData
import SwiftUI
import TideKit

/// Lists values that may be wrong. Nothing changes until you tap a fix.
struct DataCheckView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    @State private var issues: [DataCheck.Issue]?
    @State private var backedUp = false
    @State private var editorMode: EntryEditorView.Mode?
    @State private var exchange: ExchangeTarget?
    @State private var backupError: String?

    var body: some View {
        TideForm {
            Section {} footer: {
                Text("Tides looks for values that older versions may have saved wrongly, and for duplicates. Nothing changes until you choose it. A backup is saved before the first change.")
            }
            if let issues {
                if issues.isEmpty {
                    Section {
                        Label("Nothing to check", systemImage: "checkmark.circle")
                    }
                }
                ForEach(DataCheck.Section.allCases, id: \.self) { section in
                    let found = issues.filter { $0.section == section }
                    if !found.isEmpty {
                        SwiftUI.Section {
                            ForEach(found) { row($0) }
                        } header: {
                            Text("\(section.rawValue) (\(found.count))")
                        } footer: {
                            Text(section.explanation)
                        }
                    }
                }
            } else {
                Section { ProgressView() }
            }
        }
        .navigationTitle("Check my data")
        .inlineTitle()
        .task(id: model.dataVersion) { reload() }
        .sheet(item: $editorMode, onDismiss: reload) { mode in
            EntryEditorView(mode: mode)
        }
        .sheet(item: $exchange, onDismiss: reload) { target in
            ExchangeEditorView(entry: target.entry)
        }
        .alert(backupError ?? "", isPresented: Binding(get: { backupError != nil }, set: { if !$0 { backupError = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func row(_ issue: DataCheck.Issue) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.title)
                Text(issue.detail)
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
            }
            ViewThatFits(in: .horizontal) {
                HStack { buttons(issue) }
                VStack(alignment: .leading) { buttons(issue) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func buttons(_ issue: DataCheck.Issue) -> some View {
        ForEach(issue.fixes) { fix in
            Button(fix.title, role: fix.isDestructive ? .destructive : nil) { apply(fix) }
        }
        if let entry = issue.entry {
            Button("Open") {
                if entry.isExchange { exchange = ExchangeTarget(entry: entry) } else { editorMode = .edit(entry) }
            }
        }
        Button("It's right") {
            DataCheck.ignored.insert(issue.id)
            reload()
        }
    }

    private func apply(_ fix: DataCheck.Fix) {
        if !backedUp {
            do {
                try AutoBackup.save(context: context, reason: "before data check")
                backedUp = true
            } catch {
                backupError = "Nothing was changed: the backup failed (\(error.localizedDescription))."
                return
            }
        }
        fix.apply()
        model.refresh()
        reload()
    }

    private func reload() {
        issues = DataCheck.issues(model.household, context: context)
    }
}
