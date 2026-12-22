#if os(macOS)
import CoreSpotlight
import SwiftUI
import TideKit

/// Tide on the Mac: the same data model and screens as the iPhone, in Mac
/// windows (as many as you like, each with its own screen, month and
/// filters) with the sections in the toolbar, a transaction table with an
/// inspector, menu commands and a Settings window. Data moves between the
/// iPhone and the Mac with backups or a sync folder until iCloud sync.
@main
struct TideMacApp: App {
    /// Nil while a new Mac still looks for its budget in iCloud.
    @State private var model: AppModel?
    @State private var lock = AppLock()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openWindow) private var openWindow
    @NSApplicationDelegateAdaptor(TideMacDelegate.self) private var appDelegate

    init() {
        let persistence = PersistenceController.shared
        if LaunchOptions.isDemo {
            DemoData.populate(persistence.viewContext, mode: LaunchOptions.budgetMode ?? .limits)
        }
        let waits = ICloudSync.needsWait(persistence.viewContext)
        _model = State(initialValue: waits ? nil : AppModel(context: persistence.viewContext))
        // iCloud tells the Mac about changes with silent pushes.
        if ICloudSync.activeThisLaunch { NSApplication.shared.registerForRemoteNotifications() }
    }

    var body: some Scene {
        WindowGroup("Tides", id: "main") {
            if let model {
                MacWindowRoot(primary: model, lock: lock)
            } else {
                CloudWaitView(context: PersistenceController.shared.viewContext) {
                    // Another window may have finished first.
                    if model == nil { model = AppModel(context: PersistenceController.shared.viewContext) }
                    model?.becameActive()
                }
            }
        }
        .defaultSize(width: 1320, height: 860)
        .windowToolbarStyle(.unified)
        .commands { MacCommands() }
        .onChange(of: scenePhase) {
            switch scenePhase {
            case .active:
                lock.willBecomeActive()
                model?.becameActive()
            case .background:
                lock.didEnterBackground()
            default:
                break
            }
        }

        MenuBarExtra("Tides", systemImage: "drop.fill") {
            Button("Add Transaction…") {
                NSApp.activate(ignoringOtherApps: true)
                if NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
                    (MacWindows.active ?? model)?.showsQuickAdd = true
                } else {
                    openWindow(id: "main")
                    model?.showsQuickAdd = true
                }
            }
            Button("New Window") {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
            Button("Open Tides") { NSApp.activate(ignoringOtherApps: true) }
            Divider()
            Button("Quit Tides") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }

        Settings {
            if let model {
                SettingsView()
                    .tideLiquidGlassSetting()
                    .environment(model)
                    .environment(\.managedObjectContext, model.context)
                    .frame(minWidth: 560, minHeight: 640)
            }
        }
    }
}

/// Which window's model is which.
@MainActor
enum MacWindows {
    private static var primaryClaimed = false
    /// The model of the window that was used last.
    static weak var active: AppModel?

    /// The first window uses the app's own model (launch upkeep, price and
    /// sync checks); every other window gets a model of its own on the same data.
    static func claim(_ primary: AppModel) -> AppModel {
        if !primaryClaimed {
            primaryClaimed = true
            return primary
        }
        return AppModel(context: primary.context, isPrimary: false)
    }

    static func release(_ model: AppModel) {
        if model.isPrimary { primaryClaimed = false }
    }
}

struct FocusedModelKey: FocusedValueKey {
    typealias Value = AppModel
}

extension FocusedValues {
    var tideModel: AppModel? {
        get { self[FocusedModelKey.self] }
        set { self[FocusedModelKey.self] = newValue }
    }
}

/// One window: waits until it has its model, then shows the screens.
struct MacWindowRoot: View {
    let primary: AppModel
    let lock: AppLock
    @State private var model: AppModel?

    var body: some View {
        Group {
            if let model {
                MacWindowContent(model: model, lock: lock)
            } else {
                Color.clear
            }
        }
        .onAppear { if model == nil { model = MacWindows.claim(primary) } }
    }
}

private struct MacWindowContent: View {
    let model: AppModel
    let lock: AppLock
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        MacRootView()
            .undoToast()
            .alert(model.notice ?? "", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .tideLiquidGlassSetting()
            .environment(model)
            .environment(\.managedObjectContext, model.context)
            .overlay {
                if lock.isLocked { LockScreen(lock: lock) }
            }
            .onChange(of: lock.isLocked, initial: true) { LockCover.update(lock) }
            .onOpenURL { url in model.open(url) }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String { model.openSpotlight(identifier: id) }
                }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                if model.isPrimary { model.syncWriteOnExit() }
            }
            .focusedSceneValue(\.tideModel, model)
            .onChange(of: activeState) { if activeState == .key { MacWindows.active = model } }
            .onAppear { MacWindows.active = model }
            .task { if LaunchOptions.benchmark, model.isPrimary { await MacBenchmark.runOnCI(model) } }
            .onDisappear { MacWindows.release(model) }
            .frame(minWidth: 1000, minHeight: 640)
    }
}

/// The menu bar: New Transaction (⌘N), New Window (⌥⌘N), import and export
/// (⇧⌘I), and the sections in a Go menu (⌘1 – ⌘5). Every command acts on
/// the window in front.
struct MacCommands: Commands {
    @FocusedValue(\.tideModel) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Transaction") { model?.showsQuickAdd = true }
                .keyboardShortcut("n")
                .disabled(model == nil)
            Button("New Window") { openWindow(id: "main") }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Button("Import & Export…") { model?.showsDataSheet = true }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(model == nil)
        }
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { NSWorkspace.shared.open(UpdateCheck.releasesURL) }
        }
        CommandGroup(after: .help) {
            // Switches through the tabs for about 25 seconds, then shows how
            // long each switch froze the window on this Mac.
            Button("Measure Tab Switching") {
                if let model { Task { await MacBenchmark.runInteractively(model) } }
            }
            .disabled(model == nil)
            // The same after a 20-second pause before each switch (about
            // 4 minutes): leave the Mac alone while it runs.
            Button("Measure Tab Switching After Pauses") {
                if let model { Task { await MacBenchmark.runInteractively(model, pause: 20) } }
            }
            .disabled(model == nil)
        }
        CommandGroup(after: .sidebar) {
            Button(PrivacyMode.shared.isOn ? "Show Amounts" : "Hide Amounts") { PrivacyMode.shared.toggle() }
                .keyboardShortcut("h", modifiers: [.command, .control])
            Button("Accounts Sidebar") { if let model { MacSidebarSetting.toggle(model.selectedTab) } }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .disabled(model == nil)
        }
        CommandMenu("Go") {
            Button("Previous Month") { if let model { model.month = model.month.adding(months: -1) } }
                .keyboardShortcut("[")
                .disabled(model == nil)
            Button("Next Month") {
                if let model {
                    let next = model.month.adding(months: 1)
                    if next <= MonthKey(date: .now) { model.month = next }
                }
            }
            .keyboardShortcut("]")
            .disabled(model == nil)
            Divider()
            ForEach(Array(AppTab.allCases.enumerated()), id: \.element) { index, tab in
                Button(tab.title) { model?.selectedTab = tab }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                    .disabled(model == nil)
            }
            Divider()
            ForEach(Array(MacTable.allCases.enumerated()), id: \.element) { index, table in
                Button("\(table.title) Table") { model?.macTableName = table.rawValue }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 6))))
                    .disabled(model == nil)
            }
            Divider()
            Button("Sync Folder Now") { model?.syncWithFolder(force: true) }
                .disabled(model == nil || !SyncFolder.isOn)
        }
    }
}

/// "Check for updates": Tide is built in Xcode, so this opens the project's
/// Releases page to compare with the version in Settings → About.
enum UpdateCheck {
    static let releasesURL = URL(string: "https://github.com/Rainmaker07/budget/releases")!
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
