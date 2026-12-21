import CoreData
import SwiftUI
import TideKit

/// How much of a transaction counts in budgets and reports, and settling
/// reimbursements.
struct CountingSheet: View {
    @ObservedObject var entry: LedgerEntry
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    enum Choice: String, CaseIterable, Identifiable {
        case fully, partly, notAtAll, reimbursed
        var id: String { rawValue }
        var title: String {
            switch self {
            case .fully: "Fully"
            case .partly: "Partly"
            case .notAtAll: "Not at all"
            case .reimbursed: "To be reimbursed"
            }
        }
    }

    @State private var choice: Choice = .fully
    @State private var partText = ""
    @State private var selected = Set<NSManagedObjectID>()
    @State private var loaded = false

    var body: some View {
        let open = ReimbursementStore.open(model.household, context: context)
        NavigationStack {
            TideForm {
                Section {
                    Picker("Counts", selection: $choice) {
                        ForEach(Choice.allCases.filter { $0 != .reimbursed || entry.kind == .expense }) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if choice == .partly {
                        TextField("Part that counts, e.g. 40 or 30 %", text: $partText)
                            .tideKeyboard(.numbersAndPunctuation)
                    }
                } header: {
                    Text("Counts in budgets")
                } footer: {
                    Text(footer)
                }

                if let refund = entry.settledBy {
                    Section("Settled") {
                        LabeledContent("By", value: "\(refund.title) · \(model.money(refund.base).formatted())")
                        Button("Undo settlement", role: .destructive) {
                            ReimbursementStore.unsettle(refund)
                            context.saveReporting()
                            dismiss()
                        }
                    }
                }

                if entry.kind == .income {
                    let settled = (entry.settles as? Set<LedgerEntry>) ?? []
                    if !settled.isEmpty {
                        Section("This refund settles") {
                            ForEach(Array(settled), id: \.objectID) { expense in
                                LabeledContent(expense.title, value: model.money(expense.base).formatted())
                            }
                            Button("Undo settlement", role: .destructive) {
                                ReimbursementStore.unsettle(entry)
                                context.saveReporting()
                                dismiss()
                            }
                        }
                    } else if !open.isEmpty {
                        Section {
                            ForEach(open, id: \.objectID) { expense in
                                Button {
                                    if selected.contains(expense.objectID) { selected.remove(expense.objectID) } else { selected.insert(expense.objectID) }
                                } label: {
                                    HStack {
                                        Image(systemName: selected.contains(expense.objectID) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(TidePalette.accent(for: .calm))
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(expense.title)
                                            Text(expense.date?.formatted(date: .abbreviated, time: .omitted) ?? "")
                                                .font(.caption).foregroundStyle(TidePalette.secondaryText)
                                        }
                                        Spacer()
                                        Text(model.money(expense.base).formatted()).monospacedDigit()
                                    }
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                            Button("Settle \(selected.count) with this payment") {
                                let expenses = open.filter { selected.contains($0.objectID) }
                                ReimbursementStore.settle(expenses, with: entry)
                                context.saveReporting()
                                dismiss()
                            }
                            .disabled(selected.isEmpty)
                        } header: {
                            Text("Is this a refund?")
                        } footer: {
                            Text("Pick the expenses it pays back. They and this payment stop counting; if it's less, the difference counts as your spending.")
                        }
                    }
                }
            }
            .navigationTitle("Counts in budgets")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // An unreadable part mustn't turn into "all of it".
                    Button("Save", systemImage: "checkmark", action: save)
                        .disabled(choice == .partly && ReimbursementStore.parsePart(partText, of: entry.base) == nil)
                }
            }
            .onAppear(perform: load)
        }
    }

    private var footer: String {
        switch choice {
        case .fully: "The whole amount counts in budgets and reports."
        case .partly: "Only this part counts, e.g. your share of a shared bill. The account still shows the full amount."
        case .notAtAll: "Stays in Activity but doesn't count in budgets, reports or the savings rate."
        case .reimbursed: "Doesn't count while you wait for the money back. Settle it when the refund arrives; it shows on Home as owed to you."
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        switch ReimbursementStore.counting(of: entry) {
        case .fully: choice = .fully
        case .partly(let amount):
            choice = .partly
            partText = NSDecimalNumber(decimal: amount).stringValue
        case .notAtAll: choice = .notAtAll
        case .reimbursed: choice = .reimbursed
        }
    }

    private func save() {
        // A settled transaction keeps its settlement unless you undo it.
        if entry.reimbursement != .settled {
            switch choice {
            case .fully: ReimbursementStore.set(.fully, for: entry)
            case .partly:
                let part = ReimbursementStore.parsePart(partText, of: entry.base) ?? entry.base
                ReimbursementStore.set(.partly(part), for: entry)
            case .notAtAll: ReimbursementStore.set(.notAtAll, for: entry)
            case .reimbursed: ReimbursementStore.set(.reimbursed, for: entry)
            }
        }
        context.saveReporting()
        dismiss()
    }
}

/// Home: money owed to you, and refunds that look like they settle it.
struct OwedCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var data: (owed: Decimal, count: Int, suggestions: [ReimbursementStore.Suggestion]) = (0, 0, [])
    /// The data version last loaded: showing the tab again doesn't reload.
    @State private var loadedVersion: Int?

    var body: some View {
        // A VStack (not a Group) so the loader runs even while it's empty.
        VStack(spacing: 0) {
            if data.count > 0 || !data.suggestions.isEmpty {
                GlassCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        if data.count > 0 {
                            Button {
                                model.activityRequest = .reimbursements
                                model.selectedTab = .activity
                            } label: {
                                HStack {
                                    Label("Owed to you", systemImage: "arrow.uturn.backward.circle")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text("\(model.money(data.owed).formatted(cents: false)) · \(data.count) open")
                                        .font(.subheadline)
                                        .monospacedDigit()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(data.suggestions) { suggestion in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(suggestion.expenses.count == 1
                                     ? "Settle the \(model.money(suggestion.expenses[0].base).formatted()) \(suggestion.expenses[0].title)?"
                                     : "Settle \(suggestion.expenses.count) reimbursements?")
                                    .font(.subheadline.weight(.semibold))
                                Text("\(suggestion.refund.title) paid \(model.money(suggestion.refund.base).formatted()) on \(suggestion.refund.date?.formatted(date: .abbreviated, time: .omitted) ?? "").")
                                    .font(.caption)
                                    .foregroundStyle(TidePalette.secondaryText)
                                HStack {
                                    Button("Not this") {
                                        ReimbursementStore.dismiss(suggestion)
                                        reload()
                                    }
                                    .buttonStyle(.glass)
                                    Button("Settle") {
                                        ReimbursementStore.settle(suggestion.expenses, with: suggestion.refund)
                                        context.saveReporting()
                                    }
                                    .buttonStyle(.glassProminent)
                                }
                                .font(.subheadline.weight(.semibold))
                            }
                        }
                    }
                }
            }
        }
        .task(id: model.dataVersion) {
            guard loadedVersion != model.dataVersion else { return }
            reload()
        }
    }

    private func reload() {
        loadedVersion = model.dataVersion
        let open = ReimbursementStore.open(model.household, context: context)
        data = (open.reduce(Decimal(0)) { $0 + $1.base }, open.count,
                ReimbursementStore.suggestions(model.household, context: context))
    }
}

/// A short label for transactions that don't count fully.
enum EntryCountingLabel {
    static func text(for entry: LedgerEntry, currency: CurrencyCode) -> String? {
        switch entry.reimbursement {
        case .open?: return "To be reimbursed"
        case .settled?: return entry.kind == .income ? "Refund" : "Reimbursed"
        case nil: break
        }
        guard let part = entry.countedAmount?.decimalValue else { return nil }
        return part == 0 ? "Not counted" : "\(Money(part, currency).formatted()) counted"
    }
}
