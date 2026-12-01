import SwiftUI
import TideKit

/// Settings → RevPoints → Fill in missing points: older purchases get points
/// at their account's (person's, place's) rate, from a date you choose.
struct FillPointsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var start = Calendar.current.date(byAdding: .year, value: -1, to: .now) ?? .now
    @State private var preview: PointsStore.Recalculation?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    DatePicker("From", selection: $start, in: ...Date.now, displayedComponents: .date)
                } footer: {
                    Text("For example when you got your Revolut card or plan. Purchases before this date stay as they are.")
                }
                Section {
                    if let preview {
                        LabeledContent("Transactions", value: "\(preview.changes.count)")
                        LabeledContent("Points added", value: "+" + RevPoints.format(preview.after))
                    } else {
                        ProgressView()
                    }
                } footer: {
                    Text("Only purchases on accounts that collect RevPoints, without points yet. Points you typed in (also a 0) stay as they are; fees don't earn points. Rates come from Wealth → account → Edit.")
                }
            }
            .navigationTitle("Fill in missing points")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fill in") {
                        if let preview { PointsStore.apply(preview, context: context) }
                        dismiss()
                    }
                    .disabled((preview?.changes.isEmpty ?? true))
                }
            }
            .task {
                guard !loaded else { return }
                loaded = true
                if let earliest = PointsStore.earliestMissing(model.household, context: context) { start = earliest }
                reload()
            }
            .onChange(of: start) { reload() }
        }
    }

    private func reload() {
        preview = PointsStore.missingPoints(model.household, context: context, from: Calendar.current.startOfDay(for: start))
    }
}
