import CoreData
import SwiftUI
import TideKit

/// Settings: a short list of groups, each with its own page, and a search
/// that finds any setting by name.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var opensIcons = LaunchOptions.opensIcons

    var body: some View {
        NavigationStack {
            TideForm {
                if search.isEmpty {
                    Section {
                        ForEach(SettingsGroup.allCases) { group in
                            NavigationLink { group.page } label: { GroupRow(group: group) }
                        }
                    }
                    AboutSection()
                } else {
                    results
                }
            }
            .tideSearchable(text: $search, prompt: "Search settings")
            #if os(iOS)
            .navigationDestination(isPresented: $opensIcons) { AppIconView() }
            #endif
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
    }

    @ViewBuilder
    private var results: some View {
        let found = SettingsItem.search(search)
        Section {
            if found.isEmpty {
                Text("No setting called “\(search)”.").foregroundStyle(TidePalette.secondaryText)
            }
            ForEach(found) { item in
                NavigationLink { item.group.page } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                        Text(item.group.title).font(.caption).foregroundStyle(TidePalette.secondaryText)
                    }
                }
            }
        }
    }
}

/// The pages of Settings.
enum SettingsGroup: String, CaseIterable, Identifiable {
    case household, entry, notifications, privacy, data, appearance
    var id: String { rawValue }

    var title: String {
        switch self {
        case .household: "Household & budget"
        case .entry: "Adding transactions"
        case .notifications: "Notifications"
        case .privacy: "Privacy"
        case .data: "Data & iCloud"
        case .appearance: "Appearance"
        }
    }

    var detail: String {
        switch self {
        case .household: "People, budgeting style, categories, month start"
        case .entry: "Number pad, date, places, tags, rules, RevPoints"
        case .notifications: "Budgets, bills, subscriptions, recaps"
        case .privacy: "\(AppLock.biometryName), hide amounts, system search"
        case .data: "Sync, sharing, backups, import, checks"
        #if os(macOS)
        case .appearance: "Background, cards, sidebar, lists"
        #else
        case .appearance: "Background, app icon, lists"
        #endif
        }
    }

    var symbol: String {
        switch self {
        case .household: "person.2.fill"
        case .entry: "plus.circle.fill"
        case .notifications: "bell.fill"
        case .privacy: "lock.fill"
        case .data: "externaldrive.fill"
        case .appearance: "paintpalette.fill"
        }
    }

    var color: Color {
        switch self {
        case .household: .blue
        case .entry: .teal
        case .notifications: .orange
        case .privacy: .indigo
        case .data: .green
        case .appearance: .pink
        }
    }

    @MainActor @ViewBuilder
    var page: some View {
        switch self {
        case .household: HouseholdSettings()
        case .entry: EntrySettings()
        case .notifications: NotificationSettings()
        case .privacy: PrivacySettings()
        case .data: DataSettings()
        case .appearance: AppearanceSettings()
        }
    }
}

/// One setting the search finds.
struct SettingsItem: Identifiable {
    var title: String
    /// Other words people may look for.
    var words = ""
    var group: SettingsGroup
    var id: String { title }

    static let all: [SettingsItem] = {
        var items: [SettingsItem] = [
            .init(title: "Budget name", words: "household", group: .household),
            .init(title: "People", words: "members partner names add person colour", group: .household),
            .init(title: "Paid by others", words: "gift someone else", group: .household),
            .init(title: "Budgeting style", words: "limits every euro zero-based", group: .household),
            .init(title: "Month starts on day", words: "salary payday budget month", group: .household),
            .init(title: "Categories", words: "icons colours subcategories hide", group: .household),
            .init(title: "Main currency", words: "euro", group: .household),
            .init(title: "Home country", words: "abroad travel trips", group: .household),
            .init(title: "Enter amounts in cents", words: "card terminal", group: .entry),
            .init(title: "Open the number pad straight away", words: "keyboard keypad amount", group: .entry),
            .init(title: "Remember last date", words: "receipts earlier day", group: .entry),
            .init(title: "Data entry phase", words: "verify verified checkmark", group: .entry),
            .init(title: "Places", words: "shops logos", group: .entry),
            .init(title: "Tags", group: .entry),
            .init(title: "Rules", words: "automatic category", group: .entry),
            .init(title: "Loyalty cards", words: "wallet barcode points", group: .entry),
            .init(title: "RevPoints", words: "revolut suggest recalculate missing points", group: .entry),
            .init(title: "Subscription reminders", words: "renews cancel", group: .notifications),
            .init(title: "Subscription check-in", words: "still using", group: .notifications),
            .init(title: "Lock with \(AppLock.biometryName)", words: "passcode face id touch id security lock again", group: .privacy),
            .init(title: "Hide amounts", words: "privacy dots", group: .privacy),
            .init(title: "Find in system search", words: "spotlight", group: .privacy),
            .init(title: "iCloud sync", words: "partner share invite devices", group: .data),
            .init(title: "Who changed what", words: "partner activity history added", group: .data),
            .init(title: "Export, import & backups", words: "csv restore bank revolut sparkasse file", group: .data),
            .init(title: "Check my data", words: "duplicates errors", group: .data),
            .init(title: "Connections", words: "prices stocks api key logos", group: .data),
            .init(title: "Storage", words: "size cache space", group: .data),
            .init(title: "Background follows budget", words: "colour mood", group: .appearance),
        ]
        items += NotificationService.Kind.allCases.map { .init(title: $0.title, words: "notification alert", group: .notifications) }
        #if os(macOS)
        items += [
            .init(title: "Liquid Glass cards", words: "flat frosted", group: .appearance),
            .init(title: "Accounts sidebar", words: "hide show", group: .appearance),
            .init(title: "Transactions per page", words: "list rows", group: .appearance),
        ]
        #else
        items += [
            .init(title: "Amounts in widgets", words: "home screen lock screen hide", group: .privacy),
            .init(title: "App icon", words: "home screen", group: .appearance),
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

private struct GroupRow: View {
    let group: SettingsGroup

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemName: group.symbol, color: group.color, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title).font(.body.weight(.medium))
                Text(group.detail).font(.caption).foregroundStyle(TidePalette.secondaryText)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct AboutSection: View {
    var body: some View {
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
}

/// A settings page in Tide's look, saving when it's left.
struct SettingsPage<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        TideForm { content }
            .navigationTitle(title)
            .inlineTitle()
            .onDisappear { context.saveReporting() }
    }
}
