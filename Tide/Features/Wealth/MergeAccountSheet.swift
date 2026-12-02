import SwiftUI
import TideKit

/// Wealth → account → ⋯ → Merge with…: pick the account to keep, see what
/// moves, then merge (a backup is saved first).
struct MergeAccountSheet: View {
    @ObservedObject var source: Account
    var onMerged: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var target: Account?
    @State private var failed: String?

    var body: some View {
        NavigationStack {
            TideForm {
                let targets = AccountMerge.targets(for: source, in: model.household)
                Section {
                    if targets.isEmpty {
                        Text("No other \(source.currency.rawValue) account to merge with.")
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    ForEach(targets, id: \.objectID) { account in
                        Button {
                            target = account
                        } label: {
                            HStack(spacing: 12) {
                                IconBadge(systemName: account.symbol, color: account.color, size: 30)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.displayName).foregroundStyle(.primary)
                                    Text("\(account.kind.title) · \(account.ownerLabel)")
                                        .font(.caption)
                                        .foregroundStyle(TidePalette.secondaryText)
                                }
                                Spacer()
                                if account == target { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Merge \(source.displayName) into")
                } footer: {
                    Text("\(source.displayName) is removed; everything on it moves to the account you pick.")
                }

                if let target {
                    let preview = AccountMerge.preview(source, into: target)
                    Section("What happens") {
                        row("Transactions move", preview.transactions)
                        row("Transfers between the two are removed", preview.transfersRemoved)
                        if preview.cards > 0 { row("Cards move", preview.cards) }
                        if preview.recurring > 0 { row("Recurring items move", preview.recurring) }
                        if preview.subscriptions > 0 { row("Subscriptions move", preview.subscriptions) }
                        if preview.goals > 0 { row("Goals move", preview.goals) }
                        if preview.snapshots > 0 { row("Month-end balances added together", preview.snapshots) }
                        Text("Opening balances and RevPoints rates are combined, and \(source.displayName) is kept as a name in bank exports so imports still match.")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    Section {
                        Button("Merge into \(target.displayName)", role: .destructive) { merge(into: target) }
                    } footer: {
                        Text("Tide saves a backup first (Settings → Backups).")
                    }
                }
            }
            .navigationTitle("Merge account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
            .alert(failed ?? "", isPresented: Binding(get: { failed != nil }, set: { if !$0 { failed = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private func row(_ title: String, _ count: Int) -> some View {
        LabeledContent(title, value: "\(count)")
    }

    private func merge(into target: Account) {
        do {
            try AutoBackup.save(context: context, reason: "before merging accounts")
        } catch {
            failed = "Couldn't save a backup first, so nothing was merged."
            return
        }
        AccountMerge.merge(source, into: target, context: context)
        dismiss()
        onMerged()
    }
}
