import CoreData
import SwiftUI
import TideKit

/// Settings ▸ Household & budget.
struct HouseholdSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(sortDescriptors: [SortDescriptor(\Member.sortOrder)])
    private var members: FetchedResults<Member>
    @AppStorage(MonthStart.key) private var monthStartDay = 1
    @State private var pickingCountry = false

    var body: some View {
        @Bindable var model = model
        SettingsPage(title: SettingsGroup.household.title) {
            Section("Household") {
                HouseholdNameField(household: model.household)
                ForEach(members, id: \.objectID) { member in
                    MemberRow(member: member)
                }
                .onDelete(perform: deleteMembers)
                Button("Add person", systemImage: "person.badge.plus", action: addMember)
                NavigationLink { OtherPeopleView() } label: { Label("Paid by others", systemImage: "gift.fill") }
            }
            Section {
                Picker("Budgeting style", selection: $model.budgetMode) {
                    ForEach(BudgetMode.allCases) { Text($0.title).tag($0) }
                }
                NavigationLink { CategoriesView() } label: { Label("Categories", systemImage: "square.grid.2x2.fill") }
            } footer: {
                Text(model.budgetMode.summary)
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
            Section("Money and home") {
                LabeledContent("Main currency", value: model.currency.rawValue)
                Button {
                    pickingCountry = true
                } label: {
                    LabeledContent("Home country", value: "\(Country.flag(model.household.home)) \(Country.name(model.household.home))")
                }
                .buttonStyle(.plain)
            }
        }
        .sheet(isPresented: $pickingCountry) {
            CountryPicker(selection: Binding(
                get: { model.household.home },
                set: { model.household.homeCountry = $0; context.saveReporting() }
            ), home: model.household.home)
        }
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

/// Settings ▸ Adding transactions.
struct EntrySettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @AppStorage(SettingsKey.centsFirst) private var centsFirst = false
    @AppStorage(SettingsKey.opensPad) private var opensPad = false
    @AppStorage(SettingsKey.verifyEnabled) private var verifyEnabled = false
    @AppStorage(SettingsKey.rememberDateMinutes) private var rememberMinutes = 5
    @AppStorage(SettingsKey.suggestsPoints) private var suggestsPoints = false
    @AppStorage(SettingsKey.eurosPerPoint) private var eurosPerPointText = "10"
    @State private var recalculation: PointsStore.Recalculation?
    @State private var fillingPoints = false

    var body: some View {
        SettingsPage(title: SettingsGroup.entry.title) {
            Section {
                #if os(iOS)
                Toggle(isOn: $opensPad) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open the number pad straight away")
                        Text("The amount is the first thing you type after tapping +.")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
                #endif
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
                Toggle(isOn: $verifyEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Data entry phase")
                        Text("Adds a checkmark to every transaction to mark it as checked against the real one.")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
            } footer: {
                Text("After you add a transaction for an earlier day, the next one starts on that day for a while, so entering old receipts is quick. Changing the amount, date, account or place of a verified transaction clears its checkmark.")
            }
            Section {
                NavigationLink { PlacesScreen() } label: { Label("Places", systemImage: "storefront.fill") }
                NavigationLink { TagsScreen() } label: { Label("Tags", systemImage: "tag.fill") }
                NavigationLink { RulesScreen() } label: { RulesRowLabel() }
                NavigationLink { CardsScreen() } label: { Label("Loyalty cards", systemImage: "creditcard.fill") }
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
        .sheet(isPresented: $fillingPoints) { FillPointsView() }
    }

    private var recalculationTitle: String {
        guard let count = recalculation?.changes.count, count > 0 else { return "Points are up to date" }
        return "Recalculate \(count) \(count == 1 ? "transaction" : "transactions")?"
    }
}

/// Settings ▸ Notifications.
struct NotificationSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @AppStorage(SettingsKey.subscriptionReminders) private var remindsSubscriptions = true
    @AppStorage(SubscriptionStore.checkInMonthsKey) private var checkInMonths = 3

    var body: some View {
        SettingsPage(title: SettingsGroup.notifications.title) {
            Section {
                ForEach(NotificationService.Kind.allCases, id: \.self) { kind in
                    NotificationToggle(kind: kind)
                }
            } footer: {
                Text("All worked out on this device from your own data. Each is announced once.")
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
        }
    }
}

/// Settings ▸ Privacy.
struct PrivacySettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsKey.lockEnabled) private var lockEnabled = false
    @AppStorage(SettingsKey.lockAfter) private var lockAfter = 60
    @State private var spotlightOn = SpotlightIndexer.shared.isOn
    @State private var widgetAmounts = WidgetFeed.showsAmounts

    var body: some View {
        SettingsPage(title: SettingsGroup.privacy.title) {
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
            } footer: {
                Text(lockEnabled
                     ? "Tides asks for \(AppLock.biometryName) when it opens and after being away. Your passcode works too. Balances are hidden in the app switcher."
                     : "Ask for \(AppLock.biometryName) when Tides opens.")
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
                #if os(iOS)
                Toggle(isOn: $widgetAmounts) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Amounts in widgets")
                        Text("Widgets can be seen without unlocking Tides. Off: they show ••• and only the bar and the names.")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
                .onChange(of: widgetAmounts) {
                    UserDefaults.standard.set(widgetAmounts, forKey: SettingsKey.widgetAmounts)
                    WidgetFeed.scheduleUpdate(model)
                }
                #endif
            } footer: {
                Text("Your data is encrypted on this device whenever it's locked.")
            }
        }
    }
}

/// Settings ▸ Data & iCloud.
struct DataSettings: View {
    var body: some View {
        SettingsPage(title: SettingsGroup.data.title) {
            Section {
                NavigationLink { ICloudSyncView() } label: { Label("iCloud sync & partner", systemImage: "icloud.fill") }
                NavigationLink { PartnerActivityView() } label: { Label("Who changed what", systemImage: "person.2.fill") }
            }
            Section {
                NavigationLink { DataView() } label: { Label("Export, import & backups", systemImage: "externaldrive.fill") }
                NavigationLink { DataCheckView() } label: { Label("Check my data", systemImage: "checklist") }
            }
            Section {
                NavigationLink { ConnectionsView() } label: { Label("Connections", systemImage: "link") }
                NavigationLink { StorageView() } label: { Label("Storage", systemImage: "internaldrive") }
            }
        }
    }
}

/// Settings ▸ Appearance.
struct AppearanceSettings: View {
    #if os(macOS)
    @AppStorage(MacSidebarSetting.key) private var hiddenSidebars = ""
    @AppStorage(tideLiquidGlassKey) private var liquidGlass = true
    @AppStorage(SettingsKey.macPageSize) private var transactionsPerPage = 50
    #else
    @AppStorage(SettingsKey.accountTransactions) private var accountTransactions = 15
    #endif
    @AppStorage(TideBackground.moodKey) private var backgroundFollowsBudget = false

    var body: some View {
        SettingsPage(title: SettingsGroup.appearance.title) {
            Section {
                #if os(iOS)
                NavigationLink { AppIconView() } label: { Label("App icon", systemImage: "app.badge") }
                #endif
                Toggle(isOn: $backgroundFollowsBudget) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Background follows budget")
                        Text("Off: always the calm blue-green. On: it shifts gently toward amber or coral when spending runs ahead or you are over budget.")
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
        }
    }
}

struct HouseholdNameField: View {
    @ObservedObject var household: Household

    var body: some View {
        TextField("Budget name", text: Binding(
            get: { household.name ?? "" },
            set: { household.name = $0 }
        ))
        .font(.headline)
    }
}

struct MemberRow: View {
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
struct NotificationToggle: View {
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
