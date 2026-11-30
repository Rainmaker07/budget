import CoreData
import SwiftUI
import TideKit

/// Settings: household, budgeting style, categories, places, about.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    @FetchRequest(sortDescriptors: [SortDescriptor(\Member.sortOrder)])
    private var members: FetchedResults<Member>
    @AppStorage("settings.centsFirst") private var centsFirst = false
    @AppStorage("settings.rememberDateMinutes") private var rememberMinutes = 5
    @State private var pickingCountry = false
    @AppStorage("settings.points.suggest") private var suggestsPoints = false
    @AppStorage("settings.points.eurosPerPoint") private var eurosPerPointText = "10"

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            TideForm {
                Section("Household") {
                    HouseholdNameField(household: model.household)
                    ForEach(members, id: \.objectID) { member in
                        MemberRow(member: member)
                    }
                    .onDelete(perform: deleteMembers)
                    Button("Add person", systemImage: "person.badge.plus", action: addMember)
                }

                Section {
                    Picker("Budgeting style", selection: $model.budgetMode) {
                        ForEach(BudgetMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                } footer: {
                    Text(model.budgetMode.summary)
                }

                Section {
                    NavigationLink {
                        CategoriesView()
                    } label: {
                        Label("Categories", systemImage: "square.grid.2x2.fill")
                    }
                    NavigationLink {
                        PlacesScreen()
                    } label: {
                        Label("Places", systemImage: "storefront.fill")
                    }
                    LabeledContent {
                        Text(model.currency.rawValue)
                    } label: {
                        Label("Main currency", systemImage: "eurosign.circle.fill")
                    }
                }

                Section {
                    Toggle(isOn: $centsFirst) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Enter amounts in cents")
                            Text("Typing 8 gives 0,08 €, 850 gives 8,50 €.")
                                .font(.caption)
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                    }
                    Picker("Remember last date", selection: $rememberMinutes) {
                        Text("Off").tag(0)
                        Text("5 minutes").tag(5)
                        Text("15 minutes").tag(15)
                        Text("1 hour").tag(60)
                    }
                    Button {
                        pickingCountry = true
                    } label: {
                        LabeledContent("Home country", value: "\(Country.flag(model.household.home)) \(Country.name(model.household.home))")
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text("Entering transactions")
                } footer: {
                    Text("After you add a transaction for an earlier day, the next one starts on that day for a while, so entering old receipts is quick.")
                }

                Section {
                    Toggle("Suggest points", isOn: $suggestsPoints)
                    if suggestsPoints {
                        HStack {
                            Text("1 point per")
                            Spacer()
                            TextField("10", text: $eurosPerPointText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 80)
                            Text(model.currency.symbol())
                        }
                    }
                } header: {
                    Text("RevPoints")
                } footer: {
                    Text(suggestsPoints
                         ? "Card payments on accounts that collect RevPoints get this many points filled in; you can change them on each transaction."
                         : "Turn on to fill in RevPoints from your plan's rate. Choose which accounts collect points in Wealth → account → Edit.")
                }

                Section {
                    NavigationLink {
                        DataView()
                    } label: {
                        Label("Export, import & backups", systemImage: "externaldrive.fill")
                    }
                    NavigationLink {
                        ConnectionsView()
                    } label: {
                        Label("Connections", systemImage: "link")
                    }
                    NavigationLink {
                        StorageView()
                    } label: {
                        Label("Storage", systemImage: "internaldrive")
                    }
                } footer: {
                    Text("Your data is encrypted on this iPhone whenever it's locked.")
                }

                Section("About") {
                    LabeledContent("Version", value: AppInfo.version)
                    LabeledContent("Build", value: AppInfo.build)
                    if let expiry = AppExpiry.date {
                        VStack(alignment: .leading, spacing: 3) {
                            LabeledContent("Expires", value: expiry.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                                .foregroundStyle(AppExpiry.isSoon() ? TidePalette.accent(for: .watch) : Color.primary)
                            Text(AppExpiry.note())
                                .font(.caption)
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") {
                        try? context.save()
                        dismiss()
                    }
                }
            }
        }
        .onDisappear { try? context.save() }
        .sheet(isPresented: $pickingCountry) {
            CountryPicker(selection: Binding(
                get: { model.household.home },
                set: { model.household.homeCountry = $0; try? context.save() }
            ), home: model.household.home)
        }
    }

    private func addMember() {
        let member = Member(context: context)
        member.name = "Partner"
        member.colorName = TidePalette.names[(members.count * 3 + 3) % TidePalette.names.count]
        member.sortOrder = Int16(members.count)
        member.household = model.household
        try? context.save()
    }

    private func deleteMembers(at offsets: IndexSet) {
        // Always keep at least one person.
        guard members.count - offsets.count >= 1 else { return }
        for index in offsets { context.delete(members[index]) }
        try? context.save()
    }
}

private struct HouseholdNameField: View {
    @ObservedObject var household: Household

    var body: some View {
        TextField("Budget name", text: Binding(
            get: { household.name ?? "" },
            set: { household.name = $0 }
        ))
        .font(.headline)
    }
}

private struct MemberRow: View {
    @ObservedObject var member: Member
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        HStack(spacing: 12) {
            Menu {
                ForEach(TidePalette.names, id: \.self) { name in
                    Button(name.capitalized) {
                        member.colorName = name
                        try? context.save()
                    }
                }
            } label: {
                MemberAvatar(member: member, size: 30)
            }
            TextField("Name", text: Binding(
                get: { member.name ?? "" },
                set: { member.name = $0 }
            ))
            .submitLabel(.done)
            .onSubmit { try? context.save() }
        }
    }
}
