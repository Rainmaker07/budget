import CoreData
import SwiftUI
import TideKit

/// The rows of one topic: the iPhone lists all topics, the Mac shows one.
struct TopicSections: View {
    var group: SettingsGroup

    var body: some View {
        switch group {
        case .budget: BudgetSection()
        case .entry: EntrySection()
        case .alerts: AlertsSection()
        case .privacy: PrivacySection()
        case .appearance: AppearanceSection()
        case .data: DataSection()
        }
    }
}

/// Who the budget is for and whether it's shared; opens People.
struct HouseholdCard: View {
    @ObservedObject var household: Household
    @FetchRequest(sortDescriptors: [SortDescriptor(\Member.sortOrder)])
    private var members: FetchedResults<Member>

    private var names: String {
        let list = members.compactMap(\.name).filter { !$0.isEmpty }
        return list.isEmpty ? household.name ?? "Your budget" : ListFormatter.localizedString(byJoining: list)
    }

    private var status: String {
        guard ICloudSync.activeThisLaunch else { return "Only on this device" }
        let kind = ICloudSync.isParticipant ? "Shared with you" : "Synced through iCloud"
        guard let last = ICloudStatus.shared.lastSuccess else { return kind }
        return "\(kind) · \(last.formatted(.relative(presentation: .named)))"
    }

    var body: some View {
        Section {
            NavigationLink {
                PeoplePage()
            } label: {
                HStack(spacing: 14) {
                    HStack(spacing: -10) {
                        ForEach(members.prefix(3), id: \.objectID) { MemberAvatar(member: $0, size: 40) }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(names).font(.headline)
                        Text(status).font(.caption).foregroundStyle(TidePalette.secondaryText)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

private struct BudgetSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @AppStorage(MonthStart.key) private var monthStartDay = 1
    @State private var pickingCountry = false
    @State private var categories = 0
    private let color = SettingsGroup.budget.color

    var body: some View {
        @Bindable var model = model
        Section {
            Picker(selection: $model.budgetMode) {
                ForEach(BudgetMode.allCases) { Text($0.title).tag($0) }
            } label: {
                SettingsRow("Budgeting style", "wallet.bifold.fill", color)
            }
            NavigationLink { CategoriesView() } label: {
                SettingsRow("Categories", "square.grid.2x2.fill", color, value: "\(categories)")
            }
            .onAppear { categories = context.countAll(NSFetchRequest<NSManagedObject>(entityName: "BudgetCategory")) }
            Picker(selection: $monthStartDay) {
                Text("1st").tag(1)
                ForEach(2...28, id: \.self) { Text("Day \($0)").tag($0) }
            } label: {
                SettingsRow("Month starts", "calendar", color)
            }
            .onChange(of: monthStartDay) { MonthStart.set(monthStartDay) }
            Button {
                pickingCountry = true
            } label: {
                SettingsRow("Currency & country", "globe", color,
                            value: "\(model.currency.rawValue) \(Country.flag(model.household.home))")
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $pickingCountry) {
                CountryPicker(selection: Binding(
                    get: { model.household.home },
                    set: { model.household.homeCountry = $0; context.saveReporting() }
                ), home: model.household.home)
            }
        } header: {
            TopicHeader(group: .budget, info: """
            \(model.budgetMode.summary)

            Month starts: for when your pay arrives mid-month. This month would be \(MonthStart.example(day: monthStartDay)). A month is named after the calendar month holding most of its days, and Plan, Reports, Home, goals and recurring items all follow it.
            """)
        }
    }
}

private struct EntrySection: View {
    @Environment(\.managedObjectContext) private var context
    @AppStorage(SettingsKey.suggestsPoints) private var suggestsPoints = false
    @State private var counts: [String: Int] = [:]
    private let color = SettingsGroup.entry.color

    var body: some View {
        Section {
            NavigationLink { EntryPage() } label: { SettingsRow("Entry", "circle.grid.3x3.fill", color) }
                .onAppear {
                    for name in ["Place", "Tag", "OrganiseRule", "LoyaltyCard"] {
                        counts[name] = context.countAll(NSFetchRequest<NSManagedObject>(entityName: name))
                    }
                }
            NavigationLink { PlacesScreen() } label: { row("Places", "storefront.fill", "Place") }
            NavigationLink { TagsScreen() } label: { row("Tags", "tag.fill", "Tag") }
            NavigationLink { RulesScreen() } label: { row("Rules", "wand.and.stars", "OrganiseRule") }
            NavigationLink { CardsScreen() } label: { row("Loyalty cards", "creditcard.fill", "LoyaltyCard") }
            NavigationLink { PointsPage() } label: {
                SettingsRow("RevPoints", "star.fill", color, value: suggestsPoints ? "On" : "Off")
            }
        } header: {
            TopicHeader(group: .entry)
        }
    }

    private func row(_ title: String, _ symbol: String, _ entity: String) -> SettingsRow {
        SettingsRow(title, symbol, color, value: counts[entity].map(String.init))
    }
}

private struct AlertsSection: View {
    @AppStorage(SettingsKey.subscriptionReminders) private var remindsSubscriptions = true
    @State private var on = 0
    private let color = SettingsGroup.alerts.color

    var body: some View {
        Section {
            NavigationLink { NotificationsPage() } label: {
                SettingsRow("Notifications", "bell.fill", color, value: "\(on) on")
            }
            .onAppear {
                on = NotificationService.Kind.allCases
                    .filter { UserDefaults.standard.object(forKey: $0.key) as? Bool ?? true }.count
            }
            NavigationLink { SubscriptionsPage() } label: {
                SettingsRow("Subscriptions", "repeat", color, value: remindsSubscriptions ? "Reminders on" : "Reminders off")
            }
        } header: {
            TopicHeader(group: .alerts)
        }
    }
}

private struct PrivacySection: View {
    @AppStorage(SettingsKey.lockEnabled) private var lockEnabled = false
    @AppStorage(SettingsKey.lockAfter) private var lockAfter = 60
    private let color = SettingsGroup.privacy.color

    var body: some View {
        Section {
            #if os(macOS)
            LockRows()
            HideAmountsToggle()
            SpotlightToggle()
            #else
            NavigationLink { LockPage() } label: {
                SettingsRow("\(AppLock.biometryName) lock", "lock.fill", color,
                            value: lockEnabled ? AppLockTiming.title(lockAfter) : "Off")
            }
            HideAmountsToggle()
            NavigationLink { VisibilityPage() } label: {
                SettingsRow("Widgets & search", "square.grid.2x2", color)
            }
            #endif
        } header: {
            TopicHeader(group: .privacy,
                        info: "Your data is encrypted on this device whenever it's locked. Hide amounts shows ••• instead of every figure, for showing the screen to others; charts keep their axis labels, and exports are paused while it is on.")
        }
    }
}

/// Lock with Face ID or Touch ID, and how soon.
private struct LockRows: View {
    @AppStorage(SettingsKey.lockEnabled) private var lockEnabled = false
    @AppStorage(SettingsKey.lockAfter) private var lockAfter = 60
    private let color = SettingsGroup.privacy.color

    var body: some View {
        Toggle(isOn: Binding(get: { lockEnabled }, set: { on in
            if on {
                Task { if await AppLock.enable() { lockEnabled = true } }
            } else {
                lockEnabled = false
            }
        })) {
            SettingsRow("Lock with \(AppLock.biometryName)", "lock.fill", color, detail: "When Tides opens and after being away")
        }
        .disabled(!AppLock.isAvailable && !lockEnabled)
        if lockEnabled {
            Picker(selection: $lockAfter) {
                ForEach(AppLockTiming.choices, id: \.self) { Text(AppLockTiming.title($0)).tag($0) }
            } label: {
                SettingsRow("Lock again", "timer", color)
            }
        }
    }
}

private struct HideAmountsToggle: View {
    var body: some View {
        Toggle(isOn: Binding(get: { PrivacyMode.shared.isOn }, set: { PrivacyMode.shared.set($0) })) {
            SettingsRow("Hide amounts", "eye.slash.fill", SettingsGroup.privacy.color, detail: "••• instead of every figure")
        }
    }
}

private struct SpotlightToggle: View {
    @Environment(AppModel.self) private var model
    @State private var isOn = SpotlightIndexer.shared.isOn

    var body: some View {
        Toggle(isOn: $isOn) {
            SettingsRow("Find in system search", "magnifyingglass", SettingsGroup.privacy.color,
                        detail: "Spotlight finds recent transactions, places and accounts")
        }
        .onChange(of: isOn) { SpotlightIndexer.shared.set(isOn, context: model.context) }
    }
}

private struct AppearanceSection: View {
    @AppStorage(TideBackground.moodKey) private var backgroundFollowsBudget = false
    #if os(macOS)
    @AppStorage(MacSidebarSetting.key) private var hiddenSidebars = ""
    @AppStorage(tideLiquidGlassKey) private var liquidGlass = true
    @AppStorage(SettingsKey.macPageSize) private var transactionsPerPage = 50
    #else
    @AppStorage(SettingsKey.accountTransactions) private var accountTransactions = 15
    #endif
    private let color = SettingsGroup.appearance.color

    var body: some View {
        Section {
            #if os(iOS)
            NavigationLink { AppIconView() } label: {
                SettingsRow("App icon", "app.fill", color, value: AppIconChoice.current.title)
            }
            #endif
            Toggle(isOn: $backgroundFollowsBudget) {
                SettingsRow("Background follows budget", "circle.lefthalf.filled", color, detail: "Turns amber or coral when spending runs ahead")
            }
            #if os(macOS)
            Toggle(isOn: $liquidGlass) {
                SettingsRow("Liquid Glass cards", "square.on.square", color, detail: "Off: flat frosted cards, a little faster")
            }
            Picker(selection: $transactionsPerPage) {
                ForEach([25, 50, 100], id: \.self) { Text("\($0)").tag($0) }
            } label: {
                SettingsRow("Transactions per page", "list.bullet", color)
            }
            #else
            Picker(selection: $accountTransactions) {
                ForEach([5, 10, 15, 25, 50, 100], id: \.self) { Text("\($0)").tag($0) }
                Text("All").tag(0)
            } label: {
                SettingsRow("Account list length", "list.bullet", color)
            }
            #endif
        } header: {
            TopicHeader(group: .appearance)
        }
        #if os(macOS)
        Section {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Toggle(isOn: Binding(
                    get: { MacSidebarSetting.isVisible(tab, in: hiddenSidebars) },
                    set: { hiddenSidebars = MacSidebarSetting.setting(tab, visible: $0, in: hiddenSidebars) }
                )) {
                    SettingsRow(tab.title, tab.symbol, color)
                }
            }
        } header: {
            SettingsSectionHeader(title: "Accounts sidebar", info: "Show the accounts and net worth on the left of these screens.")
        }
        #endif
    }
}

private struct DataSection: View {
    @State private var lastBackup: Date?
    @State private var keys = 0
    private let color = SettingsGroup.data.color

    var body: some View {
        Section {
            NavigationLink { ICloudSyncView() } label: {
                SettingsRow("iCloud & partner", "icloud.fill", color, value: ICloudSync.isOn ? "On" : "Off")
            }
            .onAppear {
                lastBackup = AutoBackup.files().first.map(AutoBackup.modified)
                keys = [Keychain.get(.eodhd), Keychain.get(.logoDev)].filter { !($0 ?? "").isEmpty }.count
            }
            NavigationLink { PartnerActivityView() } label: {
                SettingsRow("Who changed what", "person.2.fill", color)
            }
            NavigationLink { DataView() } label: {
                SettingsRow("Backups & import", "externaldrive.fill", color,
                            value: lastBackup?.formatted(.relative(presentation: .named)))
            }
            NavigationLink { ConnectionsView() } label: {
                SettingsRow("Connections", "link", color, value: keys == 0 ? "None" : "\(keys) \(keys == 1 ? "key" : "keys")")
            }
            NavigationLink { CheckStoragePage() } label: {
                SettingsRow("Check & storage", "checklist", color)
            }
        } header: {
            TopicHeader(group: .data)
        }
    }
}

struct AboutLink: View {
    var body: some View {
        Section {
            NavigationLink { AboutPage() } label: {
                SettingsRow("About", "info.circle.fill", .gray, value: "Tides \(AppInfo.version)")
            }
            if AppExpiry.date != nil, AppExpiry.isSoon() {
                Text(AppExpiry.note()).font(.footnote).foregroundStyle(TidePalette.accent(for: .watch))
            }
        }
    }
}

struct AboutPage: View {
    var body: some View {
        TideForm {
            SettingsPageHeader(title: "Tides", symbol: "drop.fill", color: .teal, subtitle: "One budget for the two of you.")
            Section {
                LabeledContent("Version", value: AppInfo.version)
                LabeledContent("Build", value: AppInfo.build)
                if let expiry = AppExpiry.date {
                    VStack(alignment: .leading, spacing: 3) {
                        LabeledContent("Expires", value: expiry.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                            .foregroundStyle(AppExpiry.isSoon() ? TidePalette.accent(for: .watch) : Color.primary)
                        Text(AppExpiry.note()).font(.caption).foregroundStyle(TidePalette.secondaryText)
                    }
                }
            }
        }
        .settingsPageTitle("About")
    }
}

/// The budget's name, its people and others who sometimes pay.
struct PeoplePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(sortDescriptors: [SortDescriptor(\Member.sortOrder)])
    private var members: FetchedResults<Member>

    var body: some View {
        SettingsPage("People", "person.2.fill", SettingsGroup.budget.color, "Who this budget is for.") {
            Section("Budget name") {
                HouseholdNameField(household: model.household)
            }
            Section("People") {
                ForEach(members, id: \.objectID) { member in
                    MemberRow(member: member)
                        .contextMenu {
                            if members.count > 1 {
                                Button("Delete", systemImage: "trash", role: .destructive) { delete([member]) }
                            }
                        }
                }
                .onDelete { offsets in delete(offsets.map { members[$0] }) }
                Button("Add person", systemImage: "person.badge.plus", action: addMember)
            }
            Section {
                NavigationLink { OtherPeopleView() } label: {
                    SettingsRow("Paid by others", "gift.fill", SettingsGroup.budget.color, detail: "Gifts and treats from outside the household")
                }
            }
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

    private func delete(_ people: [Member]) {
        // Always keep at least one person.
        guard members.count - people.count >= 1 else { return }
        UndoCenter.shared.delete(people, named: "Delete Person", context: context)
    }
}

/// How adding a transaction behaves.
struct EntryPage: View {
    @AppStorage(SettingsKey.centsFirst) private var centsFirst = false
    @AppStorage(SettingsKey.opensPad) private var opensPad = false
    @AppStorage(SettingsKey.verifyEnabled) private var verifyEnabled = false
    @AppStorage(SettingsKey.rememberDateMinutes) private var rememberMinutes = 5
    private let color = SettingsGroup.entry.color

    var body: some View {
        SettingsPage("Entry", "circle.grid.3x3.fill", color, "How adding a transaction behaves.") {
            Section("Typing the amount") {
                #if os(iOS)
                Toggle(isOn: $opensPad) {
                    SettingsRow("Number pad straight away", "circle.grid.3x3.fill", color, detail: "Amount first after +")
                }
                #endif
                Toggle(isOn: $centsFirst) {
                    SettingsRow("Amounts in cents", "plus.circle.fill", color, detail: "850 becomes 8,50 €")
                }
            }
            Section {
                Picker(selection: $rememberMinutes) {
                    Text("Off").tag(0)
                    Text("5 minutes").tag(5)
                    Text("15 minutes").tag(15)
                    Text("1 hour").tag(60)
                } label: {
                    SettingsRow("Keep the last date", "calendar", color, detail: "For a stack of old receipts")
                }
            } header: {
                SettingsSectionHeader(title: "Dates", info: "After you add a transaction for an earlier day, the next one starts on that day for a while.")
            }
            Section {
                Toggle(isOn: $verifyEnabled) {
                    SettingsRow("Verify transactions", "checkmark.circle.fill", color, detail: "A checkmark per transaction")
                }
            } header: {
                SettingsSectionHeader(title: "Checking", info: "For a data entry phase: mark each transaction as checked against the real one. Changing its amount, date, account or place clears the checkmark.")
            }
        }
    }
}

/// RevPoints: suggesting and recalculating.
struct PointsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @AppStorage(SettingsKey.suggestsPoints) private var suggestsPoints = false
    @AppStorage(SettingsKey.eurosPerPoint) private var eurosPerPointText = "10"
    @State private var recalculation: PointsStore.Recalculation?
    @State private var fillingPoints = false

    var body: some View {
        SettingsPage("RevPoints", "star.fill", SettingsGroup.entry.color, "Points filled in for card payments.") {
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

/// Which alerts Tides sends.
struct NotificationsPage: View {
    var body: some View {
        SettingsPage("Notifications", "bell.fill", SettingsGroup.alerts.color, "All worked out on this device. Each is announced once.") {
            Section {
                ForEach(NotificationService.Kind.allCases, id: \.self) { kind in
                    NotificationToggle(kind: kind)
                }
            }
        }
    }
}

struct SubscriptionsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @AppStorage(SettingsKey.subscriptionReminders) private var remindsSubscriptions = true
    @AppStorage(SubscriptionStore.checkInMonthsKey) private var checkInMonths = 3
    private let color = SettingsGroup.alerts.color

    var body: some View {
        SettingsPage("Subscriptions", "repeat", color, "Reminders and check-ins.") {
            Section {
                Toggle(isOn: $remindsSubscriptions) {
                    SettingsRow("Reminders", "bell.badge.fill", color, detail: "3 days before one renews or ends")
                }
                .onChange(of: remindsSubscriptions) {
                    Task { await SubscriptionStore.scheduleReminders(model.household, context: context) }
                }
            }
            Section {
                Picker(selection: $checkInMonths) {
                    Text("Off").tag(0)
                    Text("Every month").tag(1)
                    Text("Every 3 months").tag(3)
                    Text("Every 6 months").tag(6)
                    Text("Every year").tag(12)
                } label: {
                    SettingsRow("Still using this?", "questionmark.circle.fill", color)
                }
            } header: {
                SettingsSectionHeader(title: "Check-in", info: "Tides can't tell whether you use a subscription, so now and then it asks in Plan → Subscriptions: Yes, Not sure or Cancel.")
            }
        }
    }
}

struct LockPage: View {
    var body: some View {
        SettingsPage("Lock", "lock.fill", SettingsGroup.privacy.color, "Your passcode works too. Balances are hidden in the app switcher.") {
            Section { LockRows() }
        }
    }
}

/// What can be seen outside the app.
struct VisibilityPage: View {
    @Environment(AppModel.self) private var model
    @State private var widgetAmounts = WidgetFeed.showsAmounts

    var body: some View {
        SettingsPage("Widgets & search", "square.grid.2x2", SettingsGroup.privacy.color, "What shows outside Tides.") {
            Section {
                SpotlightToggle()
                #if os(iOS)
                Toggle(isOn: $widgetAmounts) {
                    SettingsRow("Amounts in widgets", "square.text.square.fill", SettingsGroup.privacy.color,
                                detail: "Widgets show without unlocking Tides")
                }
                .onChange(of: widgetAmounts) {
                    UserDefaults.standard.set(widgetAmounts, forKey: SettingsKey.widgetAmounts)
                    WidgetFeed.scheduleUpdate(model)
                }
                #endif
            } header: {
                SettingsSectionHeader(title: "Visibility", info: "System search is off by default; switching it off removes your data from search again. With Hide amounts on, amounts stay out. Widgets with amounts off show ••• and only the bar and the names.")
            }
        }
    }
}

struct CheckStoragePage: View {
    var body: some View {
        SettingsPage("Check & storage", "checklist", SettingsGroup.data.color, "Look for problems and see what takes space.") {
            Section {
                NavigationLink { DataCheckView() } label: {
                    SettingsRow("Check my data", "checklist", SettingsGroup.data.color, detail: "Duplicates and errors")
                }
                NavigationLink { StorageView() } label: {
                    SettingsRow("Storage", "internaldrive", SettingsGroup.data.color, detail: "Size and cache")
                }
            }
        }
    }
}

/// A settings page: the header, then its groups; saves when it's left.
struct SettingsPage<Content: View>: View {
    var title: String
    var symbol: String
    var color: Color
    var subtitle: String
    @ViewBuilder var content: Content
    @Environment(\.managedObjectContext) private var context

    init(_ title: String, _ symbol: String, _ color: Color, _ subtitle: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.color = color
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        TideForm {
            SettingsPageHeader(title: title, symbol: symbol, color: color, subtitle: subtitle)
            content
        }
        .settingsPageTitle(title)
        .onDisappear { context.saveReporting() }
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
            SettingsRow(kind.title, "bell.fill", SettingsGroup.alerts.color, detail: kind.detail)
        }
        // Bills already scheduled follow the switch.
        .onChange(of: isOn) { NotificationService.scheduleCheck(model) }
    }
}
