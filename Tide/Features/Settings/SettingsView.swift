import CoreData
import SwiftUI
import TideKit

/// Settings. On the iPhone one list grouped by topic; on the Mac the same
/// topics in a sidebar. Every row shows what it's set to, and a search finds
/// any setting by name.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var opened = LaunchOptions.settingsPage
    #if os(macOS)
    @State private var topic = LaunchOptions.settingsTopic ?? .budget
    #endif

    var body: some View {
        content
            .onDisappear { context.saveReporting() }
    }

    private func done() {
        context.saveReporting()
        dismiss()
    }

    #if os(macOS)
    private var content: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            NavigationStack {
                TideForm {
                    if search.isEmpty {
                        if topic == .budget { HouseholdCard(household: model.household) }
                        TopicSections(group: topic)
                        if topic == .data { AboutLink() }
                    } else {
                        SearchResults(search: search)
                    }
                }
                .navigationTitle(search.isEmpty ? topic.title : "Search")
                .navigationDestination(item: $opened) { $0.view }
            }
            // A new topic starts at its own first page.
            .id(topic)
        }
        .frame(minWidth: 780, idealWidth: 820, minHeight: 620, idealHeight: 680)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Search settings", text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(.bottom, 8)
            ForEach(SettingsGroup.allCases) { group in
                let selected = search.isEmpty && group == topic
                Button {
                    search = ""
                    topic = group
                } label: {
                    HStack(spacing: 9) {
                        SettingsIcon(symbol: group.symbol, color: group.color, size: 24)
                            .background(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
                        Text(group.title).foregroundStyle(selected ? Color.white : Color.primary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 9))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer()
            Button("Done") { done() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(12)
        .frame(width: 220)
        .background(.ultraThinMaterial)
    }
    #else
    private var content: some View {
        NavigationStack {
            TideForm {
                if search.isEmpty {
                    HouseholdCard(household: model.household)
                    ForEach(SettingsGroup.allCases) { group in
                        TopicSections(group: group)
                    }
                    AboutLink()
                } else {
                    SearchResults(search: search)
                }
            }
            .tideSearchable(text: $search, prompt: "Search settings")
            .navigationDestination(item: $opened) { $0.view }
            .navigationTitle("Settings")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { done() }
                }
            }
        }
    }
    #endif
}

private struct SearchResults: View {
    var search: String

    var body: some View {
        let found = SettingsItem.search(search)
        Section {
            if found.isEmpty {
                Text("No setting called “\(search)”.").foregroundStyle(TidePalette.secondaryText)
            }
            ForEach(found) { item in
                NavigationLink {
                    if let page = item.page { page.view } else { TopicPage(group: item.group) }
                } label: {
                    SettingsRow(item.title, item.group.symbol, item.group.color, detail: item.group.title)
                }
            }
        }
    }
}

/// One topic on its own page, for a search result that lives in the list.
struct TopicPage: View {
    var group: SettingsGroup
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        TideForm { TopicSections(group: group) }
            .navigationTitle(group.title)
            .inlineTitle()
            .onDisappear { context.saveReporting() }
    }
}

/// The topics of Settings, in the order they're shown.
enum SettingsGroup: String, CaseIterable, Identifiable {
    case budget, entry, alerts, privacy, appearance, data
    var id: String { rawValue }

    var title: String {
        switch self {
        case .budget: "Budget"
        case .entry: "Adding transactions"
        case .alerts: "Alerts"
        case .privacy: "Privacy & security"
        case .appearance: "Appearance"
        case .data: "Data"
        }
    }

    var symbol: String {
        switch self {
        case .budget: "wallet.bifold.fill"
        case .entry: "circle.grid.3x3.fill"
        case .alerts: "bell.fill"
        case .privacy: "lock.fill"
        case .appearance: "paintpalette.fill"
        case .data: "icloud.fill"
        }
    }

    var color: Color {
        switch self {
        case .budget: .blue
        case .entry: .teal
        case .alerts: .orange
        case .privacy: .indigo
        case .appearance: .pink
        case .data: .green
        }
    }
}

/// The pages behind the rows.
enum SettingsDestination: String, Identifiable, Hashable {
    case people, categories, entry, places, tags, rules, cards, points, notifications, subscriptions
    case lock, visibility, appIcon, icloud, activity, backups, connections, check, about
    var id: String { rawValue }

    @MainActor @ViewBuilder
    var view: some View {
        switch self {
        case .people: PeoplePage()
        case .categories: CategoriesView()
        case .entry: EntryPage()
        case .places: PlacesScreen()
        case .tags: TagsScreen()
        case .rules: RulesScreen()
        case .cards: CardsScreen()
        case .points: PointsPage()
        case .notifications: NotificationsPage()
        case .subscriptions: SubscriptionsPage()
        case .lock: LockPage()
        case .visibility: VisibilityPage()
        case .appIcon: AppIconView()
        case .icloud: ICloudSyncView()
        case .activity: PartnerActivityView()
        case .backups: DataView()
        case .connections: ConnectionsView()
        case .check: CheckStoragePage()
        case .about: AboutPage()
        }
    }
}

/// One setting the search finds.
struct SettingsItem: Identifiable {
    var title: String
    /// Other words people may look for.
    var words = ""
    var group: SettingsGroup
    /// The page it's on; nil for a row of the topic itself.
    var page: SettingsDestination?
    var id: String { title }

    static let all: [SettingsItem] = {
        var items: [SettingsItem] = [
            .init(title: "Budget name", words: "household", group: .budget, page: .people),
            .init(title: "People", words: "members partner names add person colour", group: .budget, page: .people),
            .init(title: "Paid by others", words: "gift someone else", group: .budget, page: .people),
            .init(title: "Budgeting style", words: "limits every euro zero-based", group: .budget),
            .init(title: "Month starts on day", words: "salary payday budget month", group: .budget),
            .init(title: "Categories", words: "icons colours subcategories hide", group: .budget, page: .categories),
            .init(title: "Main currency", words: "euro", group: .budget),
            .init(title: "Home country", words: "abroad travel trips", group: .budget),
            .init(title: "Enter amounts in cents", words: "card terminal", group: .entry, page: .entry),
            .init(title: "Open the number pad straight away", words: "keyboard keypad amount", group: .entry, page: .entry),
            .init(title: "Remember last date", words: "receipts earlier day", group: .entry, page: .entry),
            .init(title: "Data entry phase", words: "verify verified checkmark", group: .entry, page: .entry),
            .init(title: "Places", words: "shops logos", group: .entry, page: .places),
            .init(title: "Tags", group: .entry, page: .tags),
            .init(title: "Rules", words: "automatic category", group: .entry, page: .rules),
            .init(title: "Loyalty cards", words: "wallet barcode points", group: .entry, page: .cards),
            .init(title: "RevPoints", words: "revolut suggest recalculate missing points", group: .entry, page: .points),
            .init(title: "Subscription reminders", words: "renews cancel", group: .alerts, page: .subscriptions),
            .init(title: "Subscription check-in", words: "still using", group: .alerts, page: .subscriptions),
            .init(title: "Lock with \(AppLock.biometryName)", words: "passcode face id touch id security lock again", group: .privacy, page: .lock),
            .init(title: "Hide amounts", words: "privacy dots", group: .privacy),
            .init(title: "Find in system search", words: "spotlight", group: .privacy, page: .visibility),
            .init(title: "iCloud sync", words: "partner share invite devices", group: .data, page: .icloud),
            .init(title: "Who changed what", words: "partner activity history added", group: .data, page: .activity),
            .init(title: "Export, import & backups", words: "csv restore bank revolut sparkasse file", group: .data, page: .backups),
            .init(title: "Check my data", words: "duplicates errors", group: .data, page: .check),
            .init(title: "Connections", words: "prices stocks api key logos", group: .data, page: .connections),
            .init(title: "Storage", words: "size cache space", group: .data, page: .check),
            .init(title: "Background follows budget", words: "colour mood", group: .appearance),
        ]
        items += NotificationService.Kind.allCases.map {
            .init(title: $0.title, words: "notification alert", group: .alerts, page: .notifications)
        }
        #if os(macOS)
        items += [
            .init(title: "Liquid Glass cards", words: "flat frosted", group: .appearance),
            .init(title: "Accounts sidebar", words: "hide show", group: .appearance),
            .init(title: "Transactions per page", words: "list rows", group: .appearance),
        ]
        #else
        items += [
            .init(title: "Amounts in widgets", words: "home screen lock screen hide", group: .privacy, page: .visibility),
            .init(title: "App icon", words: "home screen", group: .appearance, page: .appIcon),
            .init(title: "Transactions on account screens", words: "list rows", group: .appearance),
        ]
        #endif
        return items
    }()

    /// Every typed word has to be in the name, the other words or the group.
    static func search(_ text: String) -> [SettingsItem] {
        let words = PlaceName.key(text).split(separator: " ")
        guard !words.isEmpty else { return [] }
        return all.filter { item in
            let hay = PlaceName.key("\(item.title) \(item.words) \(item.group.title)")
            return words.allSatisfy { hay.contains($0) }
        }
    }
}
