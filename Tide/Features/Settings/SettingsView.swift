import CoreData
import SwiftUI
import TideKit

/// Settings: household, budgeting style, categories, places, about.
struct SettingsView: View {
    #if os(macOS)
    @AppStorage(MacSidebarSetting.key) private var hiddenSidebars = ""
    #endif
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    @FetchRequest(sortDescriptors: [SortDescriptor(\Member.sortOrder)])
    private var members: FetchedResults<Member>
    @AppStorage("settings.centsFirst") private var centsFirst = false
    @AppStorage("settings.verify.enabled") private var verifyEnabled = false
    @AppStorage(TideBackground.moodKey) private var backgroundFollowsBudget = false
    #if os(macOS)
    @AppStorage(tideLiquidGlassKey) private var liquidGlass = true
    #endif
    @AppStorage("settings.rememberDateMinutes") private var rememberMinutes = 5
    @State private var spotlightOn = SpotlightIndexer.shared.isOn
    @State private var pickingCountry = false
    @AppStorage("settings.points.suggest") private var suggestsPoints = false
    @AppStorage("settings.points.eurosPerPoint") private var eurosPerPointText = "10"
    @AppStorage("settings.subscriptions.remind") private var remindsSubscriptions = true
    @AppStorage(MonthStart.key) private var monthStartDay = 1
    @AppStorage(SubscriptionStore.checkInMonthsKey) private var checkInMonths = 3
    @AppStorage("settings.lock.enabled") private var lockEnabled = false
    @AppStorage("settings.lock.after") private var lockAfter = 60
    @State private var recalculation: PointsStore.Recalculation?
    @State private var opensIcons = LaunchOptions.opensIcons
    @State private var fillingPoints = false
    @AppStorage("settings.accountTransactions") private var accountTransactions = 15
    @AppStorage("settings.mac.pageSize") private var transactionsPerPage = 50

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
                    NavigationLink {
                        OtherPeopleView()
                    } label: {
                        Label("Paid by others", systemImage: "gift.fill")
                    }
                }

                #if os(macOS)
                Section {
                    Picker("Transactions per page", selection: $transactionsPerPage) {
                        ForEach([25, 50, 100], id: \.self) { Text("\($0)").tag($0) }
                    }
                } footer: {
                    Text("How many transactions Activity and account pages show on one page.")
                }
                #else
                Section {
                    Picker("Transactions on account screens", selection: $accountTransactions) {
                        ForEach([5, 10, 15, 25, 50, 100], id: \.self) { Text("\($0)").tag($0) }
                        Text("All").tag(0)
                    }
                } footer: {
                    Text("How many transactions an account lists before “Show all transactions”.")
                }
                #endif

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
                    NavigationLink {
                        ICloudSyncView()
                    } label: {
                        Label("iCloud sync", systemImage: "icloud.fill")
                    }
                    NavigationLink {
                        CardsScreen()
                    } label: {
                        Label("Loyalty cards", systemImage: "creditcard.fill")
                    }
                    NavigationLink {
                        TagsScreen()
                    } label: {
                        Label("Tags", systemImage: "tag.fill")
                    }
                    NavigationLink {
                        RulesScreen()
                    } label: {
                        RulesRowLabel()
                    }
                    LabeledContent {
                        Text(model.currency.rawValue)
                    } label: {
                        Label("Main currency", systemImage: "eurosign.circle.fill")
                    }
                }

                Section {
                    Toggle(isOn: Binding(get: { PrivacyMode.shared.isOn }, set: { PrivacyMode.shared.set($0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Hide amounts")
                            Text("Shows ••• instead of every figure, for showing the screen to others. Charts keep their axis labels, and exports are paused while this is on.")
                                .font(.caption)
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                    }
                    Toggle(isOn: $spotlightOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Find in system search")
                            Text("Lets Spotlight find your newest transactions, places and accounts. Off by default; switching it off removes them from search again. With Hide amounts on, amounts stay out.")
                                .font(.caption)
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                    }
                    .onChange(of: spotlightOn) { SpotlightIndexer.shared.set(spotlightOn, context: model.context) }
                    Toggle(isOn: $centsFirst) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Enter amounts in cents")
                            Text("Typing 8 gives 0,08 €, 850 gives 8,50 €.")
                                .font(.caption)
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                    }
                    #if os(macOS)
                    Toggle(isOn: $liquidGlass) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Liquid Glass cards")
                            Text("On: Liquid Glass cards (the original look). Off: flat frosted cards, which draw a little faster.")
                                .font(.caption)
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                    }
                    #endif
                    Toggle(isOn: $backgroundFollowsBudget) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Background follows budget")
                            Text("Off: always the calm blue-green. On: it shifts gently toward amber or coral when spending runs ahead or you are over budget.")
                                .font(.caption)
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                    }
                    Toggle(isOn: $verifyEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Data entry phase")
                            Text("Adds a checkmark to every transaction to mark it as checked against the real one.")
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
                    Text("After you add a transaction for an earlier day, the next one starts on that day for a while, so entering old receipts is quick. Changing the amount, date, account or place of a verified transaction clears its checkmark.")
                }

                Section {
                    Toggle("Suggest points", isOn: $suggestsPoints)
                    if suggestsPoints {
                        HStack {
                            Text("New accounts: 1 point per")
                            Spacer()
                            TextField("10", text: $eurosPerPointText)
                                .tideKeyboard(.decimal)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 80)
                            Text(model.currency.symbol())
                        }
                    }
                    Button("Recalculate points", systemImage: "arrow.triangle.2.circlepath") {
                        recalculation = PointsStore.recalculation(model.household, context: context)
                    }
                    Button("Fill in missing points…", systemImage: "sparkle") { fillingPoints = true }
                } header: {
                    Text("RevPoints")
                } footer: {
                    Text(suggestsPoints
                         ? "Card payments on accounts that collect RevPoints get points filled in at the account's rate (Wealth → account → Edit: rates per person and place). Recalculate applies today's rates to earlier suggested points; points you typed stay."
                         : "Turn on to fill in RevPoints from each account's rate. Choose which accounts collect points, and their rates, in Wealth → account → Edit.")
                }

                Section {
                    Toggle("Subscription reminders", isOn: $remindsSubscriptions)
                        .onChange(of: remindsSubscriptions) {
                            Task { await SubscriptionStore.scheduleReminders(model.household, context: context) }
                        }
                } footer: {
                    Text("A notification 3 days before a subscription renews, and 3 days before a cancelled one ends.")
                }

                Section {
                    Picker("Month starts on day", selection: $monthStartDay) {
                        Text("1 (calendar months)").tag(1)
                        ForEach(2...28, id: \.self) { day in Text("\(day)").tag(day) }
                    }
                    .onChange(of: monthStartDay) { MonthStart.set(monthStartDay) }
                } header: {
                    Text("Budget month")
                } footer: {
                    Text("For when your pay arrives mid-month. This month would be \(MonthStart.example(day: monthStartDay)). A month is named after the calendar month holding most of its days (starting on the 25th, “November” is 25 Oct – 24 Nov). Budgets stay with their month's name; Plan, Reports, Home, goals and recurring items all follow it.")
                }

                Section {
                    ForEach(NotificationService.Kind.allCases, id: \.self) { kind in
                        NotificationToggle(kind: kind)
                    }
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("All worked out on this device from your own data. Each is announced once.")
                }

                Section {
                    Picker("Still using this?", selection: $checkInMonths) {
                        Text("Off").tag(0)
                        Text("Every month").tag(1)
                        Text("Every 3 months").tag(3)
                        Text("Every 6 months").tag(6)
                        Text("Every year").tag(12)
                    }
                } header: {
                    Text("Subscription check-in")
                } footer: {
                    Text("Tides can't tell whether you use a subscription, so now and then it asks in Plan → Subscriptions: Yes, Not sure or Cancel.")
                }

                Section {
                    NavigationLink {
                        DataView()
                    } label: {
                        Label("Export, import & backups", systemImage: "externaldrive.fill")
                    }
                    NavigationLink {
                        DataCheckView()
                    } label: {
                        Label("Check my data", systemImage: "checklist")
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
                    #if os(iOS)
                    NavigationLink {
                        AppIconView()
                    } label: {
                        Label("App icon", systemImage: "app.badge")
                    }
                    #endif
                } footer: {
                    Text("Your data is encrypted on this iPhone whenever it's locked.")
                }

                Section {
                    Toggle("Lock with \(AppLock.biometryName)", isOn: Binding(get: { lockEnabled }, set: { on in
                        if on {
                            Task { if await AppLock.enable() { lockEnabled = true } }
                        } else {
                            lockEnabled = false
                        }
                    }))
                    .disabled(!AppLock.isAvailable && !lockEnabled)
                    if lockEnabled {
                        Picker("Lock again", selection: $lockAfter) {
                            ForEach(AppLockTiming.choices, id: \.self) { Text(AppLockTiming.title($0)).tag($0) }
                        }
                    }
                } header: {
                    Text("Privacy")
                } footer: {
                    Text(lockEnabled
                         ? "Tides asks for \(AppLock.biometryName) when it opens and after being away. Your passcode works too. Balances are hidden in the app switcher."
                         : "Ask for \(AppLock.biometryName) when Tides opens.")
                }

                #if os(macOS)
                Section("Accounts sidebar") {
                    ForEach(AppTab.allCases, id: \.self) { tab in
                        Toggle(tab.title, isOn: Binding(
                            get: { MacSidebarSetting.isVisible(tab, in: hiddenSidebars) },
                            set: { hiddenSidebars = MacSidebarSetting.setting(tab, visible: $0, in: hiddenSidebars) }
                        ))
                    }
                    Text("Show the accounts and net worth on the left of these screens.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                #endif

                Section("About") {
                    LabeledContent("Version", value: AppInfo.version)
                    LabeledContent("Build", value: AppInfo.build)
                    #if os(macOS)
                    Button("Check for updates…", systemImage: "arrow.down.circle") {
                        NSWorkspace.shared.open(UpdateCheck.releasesURL)
                    }
                    #endif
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
            .alert(recalculationTitle, isPresented: Binding(get: { recalculation != nil }, set: { if !$0 { recalculation = nil } })) {
                if let recalculation, !recalculation.changes.isEmpty {
                    Button("Cancel", role: .cancel) {}
                    Button("Recalculate") { PointsStore.apply(recalculation, context: context) }
                } else {
                    Button("OK", role: .cancel) {}
                }
            } message: {
                if let recalculation {
                    Text(recalculation.changes.isEmpty
                         ? "All suggested points already match the current rates."
                         : "Total: \(RevPoints.format(recalculation.before)) → \(RevPoints.format(recalculation.after)) points. Points you typed in stay as they are.")
                }
            }
            .navigationDestination(isPresented: $opensIcons) { AppIconView() }
            .sheet(isPresented: $fillingPoints) { FillPointsView() }
            .navigationTitle("Settings")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") {
                        context.saveReporting()
                        dismiss()
                    }
                }
            }
        }
        .onDisappear { context.saveReporting() }
        .sheet(isPresented: $pickingCountry) {
            CountryPicker(selection: Binding(
                get: { model.household.home },
                set: { model.household.homeCountry = $0; context.saveReporting() }
            ), home: model.household.home)
        }
    }

    private var recalculationTitle: String {
        guard let count = recalculation?.changes.count, count > 0 else { return "Points are up to date" }
        return "Recalculate \(count) \(count == 1 ? "transaction" : "transactions")?"
    }

    private func addMember() {
        let member = Member(context: context)
        member.name = "Partner"
        member.colorName = TidePalette.names[(members.count * 3 + 3) % TidePalette.names.count]
        member.sortOrder = Int16(members.count)
        member.household = model.household
        context.saveReporting()
    }

    private func deleteMembers(at offsets: IndexSet) {
        // Always keep at least one person.
        guard members.count - offsets.count >= 1 else { return }
        UndoCenter.shared.delete(offsets.map { members[$0] }, named: "Delete Person", context: context)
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
                        context.saveReporting()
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
            .onSubmit { context.saveReporting() }
        }
    }
}

/// One notification switch in Settings.
private struct NotificationToggle: View {
    let kind: NotificationService.Kind
    @AppStorage private var isOn: Bool
    @Environment(AppModel.self) private var model

    init(kind: NotificationService.Kind) {
        self.kind = kind
        _isOn = AppStorage(wrappedValue: true, kind.key)
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                Text(kind.detail)
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
            }
        }
        // Bills already scheduled follow the switch.
        .onChange(of: isOn) { NotificationService.scheduleCheck(model) }
    }
}
