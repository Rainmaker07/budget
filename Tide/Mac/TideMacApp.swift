#if os(macOS)
import SwiftUI
import TideKit

/// Tide on the Mac (0.6): the same data model and screens as the iPhone, in
/// a Mac window with the sections in the toolbar, a transaction table with an
/// inspector, menu commands and a Settings window. Data moves between the
/// iPhone and the Mac with backups (Settings → Data) until iCloud sync.
@main
struct TideMacApp: App {
    @State private var model: AppModel
    @State private var lock = AppLock()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let persistence = PersistenceController.shared
        if LaunchOptions.isDemo {
            DemoData.populate(persistence.viewContext, mode: LaunchOptions.budgetMode ?? .limits)
        }
        _model = State(initialValue: AppModel(context: persistence.viewContext))
    }

    var body: some Scene {
        WindowGroup("Tide") {
            MacRootView()
                .environment(model)
                .environment(\.managedObjectContext, model.context)
                .overlay {
                    if lock.isLocked { LockScreen(lock: lock) }
                }
                .onOpenURL { url in model.open(url) }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.syncWriteOnExit()
                }
                .frame(minWidth: 1000, minHeight: 640)
        }
        .defaultSize(width: 1320, height: 860)
        .windowToolbarStyle(.unified)
        .commands { MacCommands(model: model) }
        .onChange(of: scenePhase) {
            switch scenePhase {
            case .active:
                lock.willBecomeActive()
                model.becameActive()
            case .background:
                lock.didEnterBackground()
            default:
                break
            }
        }

        MenuBarExtra("Tide", systemImage: "drop.fill") {
            Button("Add Transaction…") {
                NSApp.activate(ignoringOtherApps: true)
                model.showsQuickAdd = true
            }
            Button("Open Tide") { NSApp.activate(ignoringOtherApps: true) }
            Divider()
            Button("Quit Tide") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }

        Settings {
            SettingsView()
                .environment(model)
                .environment(\.managedObjectContext, model.context)
                .frame(minWidth: 560, minHeight: 640)
        }
    }
}

/// The menu bar: New Transaction (⌘N), import and export (⇧⌘I), and the
/// sections in a Go menu (⌘1 – ⌘5).
struct MacCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Transaction") { model.showsQuickAdd = true }
                .keyboardShortcut("n")
            Button("Import & Export…") { model.showsDataSheet = true }
                .keyboardShortcut("i", modifiers: [.command, .shift])
        }
        CommandGroup(after: .sidebar) {
            Button("Accounts Sidebar") { MacSidebarSetting.toggle(model.selectedTab) }
                .keyboardShortcut("s", modifiers: [.command, .control])
        }
        CommandMenu("Go") {
            Button("Previous Month") { model.month = model.month.adding(months: -1) }
                .keyboardShortcut("[")
            Button("Next Month") {
                let next = model.month.adding(months: 1)
                if next <= MonthKey(date: .now) { model.month = next }
            }
            .keyboardShortcut("]")
            Divider()
            ForEach(Array(AppTab.allCases.enumerated()), id: \.element) { index, tab in
                Button(tab.title) { model.selectedTab = tab }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
            Divider()
            ForEach(Array(MacTable.allCases.enumerated()), id: \.element) { index, table in
                Button("\(table.title) Table") { model.macTableName = table.rawValue }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 6))))
            }
            Divider()
            Button("Sync Folder Now") { model.syncWithFolder(force: true) }
                .disabled(!SyncFolder.isOn)
        }
    }
}

extension AppTab {
    var title: String {
        switch self {
        case .home: "Home"
        case .activity: "Activity"
        case .plan: "Plan"
        case .wealth: "Wealth"
        case .reports: "Reports"
        }
    }

    var symbol: String {
        switch self {
        case .home: "drop.fill"
        case .activity: "list.bullet.rectangle.fill"
        case .plan: "chart.pie.fill"
        case .wealth: "building.columns.fill"
        case .reports: "chart.xyaxis.line"
        }
    }
}
#endif
