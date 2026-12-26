import CoreData
import SwiftUI
import TideKit

/// "Added twice?": a recurring item that two devices both added before they
/// synced. Nothing is removed until you choose which one stays.
struct DoubledCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var memo = Memo()
    @State private var answered = 0

    var body: some View {
        let found = memo("doubled", "\(model.dataVersion)|\(answered)") { RecurringStore.doubled(in: model.household, context: context) }
            .filter { pair in pair.entries.allSatisfy { !$0.isDeleted && $0.managedObjectContext != nil } }
        if !found.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Added twice?", detail: found.count > 1 ? "\(found.count)" : nil)
                ForEach(found) { pair in
                    GlassCard(padding: 12, tint: TidePalette.watch) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Two of your devices may both have added this recurring item. Which one should stay?")
                                .font(.subheadline)
                                .foregroundStyle(TidePalette.secondaryText)
                            ForEach(pair.entries, id: \.objectID) { entry in
                                HStack(spacing: 10) {
                                    NavigationLink { EntryDetailView(entry: entry) } label: { EntryRow(entry: entry, showsDate: true) }
                                        .buttonStyle(.plain)
                                    Button("Keep only this") { keep(entry, of: pair) }
                                        .font(.footnote.weight(.semibold))
                                        .buttonStyle(.glass)
                                }
                                Divider()
                            }
                            Button("Keep \(pair.entries.count == 2 ? "both" : "all \(pair.entries.count)")") {
                                withTideAnimation(.snappy) {
                                    DataCheck.ignored.insert(pair.id)
                                    answered += 1
                                }
                            }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.glass)
                        }
                    }
                }
            }
        }
    }

    private func keep(_ entry: LedgerEntry, of pair: RecurringStore.Doubled) {
        withTideAnimation(.snappy) {
            UndoCenter.shared.delete(pair.entries.filter { $0 != entry }, named: "Delete Duplicate", context: context)
            answered += 1
        }
    }
}
