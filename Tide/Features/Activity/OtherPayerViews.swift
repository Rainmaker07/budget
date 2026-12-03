import CoreData
import SwiftUI
import TideKit

/// "Someone else" choices for a Paid by / From picker: each name on the list
/// and "Add name…".
@MainActor
enum OtherPayerOptions {
    static func options(household: Household, selected: String?, onAdd: @escaping () -> Void,
                        onPick: @escaping (String) -> Void) -> [PickerOption] {
        var options = OtherPayerStore.names(household).map { name in
            PickerOption(id: "other-\(name)", title: name, subtitle: "Someone else", systemImage: "gift.fill",
                         isSelected: selected == name) { onPick(name) }
        }
        options.append(PickerOption(id: "other-add", title: "Someone else…", subtitle: "Add a name", systemImage: "person.badge.plus",
                                    action: onAdd))
        return options
    }
}

private struct AddOtherPayer: ViewModifier {
    @Binding var isPresented: Bool
    var household: Household
    var onAdded: (String) -> Void
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert("Paid by someone else", isPresented: $isPresented) {
            TextField("Name, e.g. Mum", text: $name)
                .textInputAutocapitalization(.words)
            Button("Cancel", role: .cancel) { name = "" }
            Button("Add") {
                if let stored = OtherPayerStore.add(name, to: household) { onAdded(stored) }
                name = ""
            }
        } message: {
            Text("Their payments change the account they went to, but aren't your spending or cash flow.")
        }
    }
}

extension View {
    /// Asks for a new name of someone who pays for things and adds it to the list.
    func addOtherPayer(isPresented: Binding<Bool>, household: Household, onAdded: @escaping (String) -> Void) -> some View {
        modifier(AddOtherPayer(isPresented: isPresented, household: household, onAdded: onAdded))
    }
}

/// Settings → People who pay for you: add, rename and remove names; each
/// shows what they paid and opens their payments.
struct OtherPeopleView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var people: [OtherPayerStore.Total] = []
    @State private var adding = false
    @State private var renaming: OtherPayerStore.Total?
    @State private var newName = ""
    @State private var drill: ReportDrill?

    var body: some View {
        TideForm {
            Section {
                if people.isEmpty {
                    Text("No one yet.").foregroundStyle(TidePalette.secondaryText)
                }
                ForEach(people) { person in
                    Button {
                        drill = ReportDrill(title: person.name, subtitle: "Paid by \(person.name)",
                                            entries: OtherPayerStore.entries(paidBy: person.name, household: model.household, context: context))
                    } label: {
                        HStack {
                            Label(person.name, systemImage: "gift.fill")
                                .foregroundStyle(.primary)
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(model.money(person.amount).formatted()).monospacedDigit().foregroundStyle(.primary)
                                Text("\(person.count) \(person.count == 1 ? "payment" : "payments")")
                                    .font(.caption)
                                    .foregroundStyle(TidePalette.secondaryText)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            OtherPayerStore.remove(person.name, from: model.household)
                            try? context.save()
                            reload()
                        }
                        Button("Rename", systemImage: "pencil") {
                            newName = person.name
                            renaming = person
                        }
                    }
                }
                Button("Add name", systemImage: "person.badge.plus") { adding = true }
            } footer: {
                Text("People outside your household who pay for things: a parent paying the car loan, a gift into savings. Pick them under Paid by on a transaction. Their payments lower debts and raise balances and net worth, but aren't your spending, income or cash flow. Swipe to rename or remove.")
            }
        }
        .navigationTitle("Paid by others")
        .navigationBarTitleDisplayMode(.inline)
        .addOtherPayer(isPresented: $adding, household: model.household) { _ in
            try? context.save()
            reload()
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
                .textInputAutocapitalization(.words)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let renaming {
                    OtherPayerStore.rename(renaming.name, to: newName, household: model.household, context: context)
                    try? context.save()
                }
                reload()
            }
        } message: {
            Text("Also changes the name on their payments.")
        }
        .reportDrill($drill)
        .onAppear(perform: reload)
    }

    private func reload() {
        people = OtherPayerStore.people(model.household, context: context)
    }
}

/// "Paid by others" on an account or debt page: what each person paid in,
/// tappable to their payments.
struct PaidByOthersCard: View {
    var account: Account
    @Environment(AppModel.self) private var model
    @State private var drill: ReportDrill?

    var body: some View {
        let totals = OtherPayerStore.totals(for: account)
        if !totals.isEmpty {
            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Paid by others", systemImage: "gift.fill").font(.headline)
                    ForEach(totals) { total in
                        Button {
                            let entries = AccountStore.entries(for: account).filter { $0.paidByName == total.name }
                            drill = ReportDrill(title: total.name, subtitle: "Paid by \(total.name) · \(account.displayName)", entries: entries)
                        } label: {
                            HStack {
                                Text(total.name)
                                Spacer()
                                Text(model.money(total.amount).formatted()).monospacedDigit()
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    Text(account.kind.isLiability
                         ? "Lowers what's owed, but isn't part of your transfers or cash flow."
                         : "Raises the balance, but isn't your income or cash flow.")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .reportDrill($drill)
        }
    }
}
