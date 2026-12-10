#if os(macOS)
import SwiftUI
import TideKit

/// The Mac window: the five sections as a segmented control in the middle of
/// the toolbar, Add and Import & Export on the right. Activity is a table
/// with an inspector; the other sections are the iPhone screens, given the
/// whole window.
struct MacRootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(MacSidebarSetting.key) private var hiddenSidebars = ""

    /// Tabs opened so far: they stay built (hidden) so switching back is quick.
    @State private var visited: Set<AppTab> = []

    private var showsSidebar: Bool { MacSidebarSetting.isVisible(model.selectedTab, in: hiddenSidebars) }

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            if showsSidebar {
                MacSidebar()
            }
            Group {
                if LaunchOptions.keepsTabs {
                    keptTabs
                } else {
                    content
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
            .onChange(of: model.selectedTab, initial: true) { visited.insert(model.selectedTab) }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: { ["csv", "tide", "json"].contains($0.pathExtension.lowercased()) }) else { return false }
                model.droppedFile = url
                model.showsDataSheet = true
                return true
            }
            .environment(\.tideBackdropProvided, true)
            .tideBackground(model.snapshot.summary.health)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button("Accounts Sidebar", systemImage: "sidebar.left") { MacSidebarSetting.toggle(model.selectedTab) }
                        .help("Show or hide the accounts sidebar on this screen (⌃⌘S)")
                }
                ToolbarItem(placement: .principal) {
                    Picker("Section", selection: $model.selectedTab) {
                        ForEach(AppTab.allCases, id: \.self) { tab in
                            Label(tab.title, systemImage: tab.symbol).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelStyle(.titleAndIcon)
                    .frame(minWidth: 480)
                    .help("Sections (⌘1 – ⌘5)")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Import & Export", systemImage: "arrow.up.arrow.down") { model.showsDataSheet = true }
                        .help("Back up, restore and import (⇧⌘I)")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Transaction", systemImage: "plus") { model.showsQuickAdd = true }
                        .help("New transaction (⌘N)")
                }
            }
            .modifier(BenchTitle())
            .tint(TidePalette.accent(for: model.snapshot.summary.health))
            .sheet(isPresented: $model.showsQuickAdd) {
                EntryEditorView(mode: .new)
                    .frame(minWidth: 520, minHeight: 680)
            }
            .sheet(item: Binding(get: { model.macTableName.flatMap(MacTable.init(rawValue:)) },
                                 set: { model.macTableName = $0?.rawValue })) { table in
                MacTableSheet(table: table)
            }
            .sheet(item: $model.pendingSync) { request in
                RestoreView(request: request)
                    .frame(minWidth: 480, minHeight: 520)
            }
            .sheet(isPresented: $model.showsDataSheet) {
                NavigationStack {
                    DataView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { model.showsDataSheet = false }
                            }
                        }
                }
                .frame(minWidth: 560, minHeight: 640)
            }
            .alert(model.notice ?? "", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
                Button("OK", role: .cancel) {}
            }
    }

    /// Every tab opened so far stays built, hidden, so switching back only
    /// shows it. A hidden tab gives the window no toolbar items or search
    /// field (`tideTabActive`), and its keyboard shortcuts switch off.
    private var keptTabs: some View {
        ZStack {
            ForEach(AppTab.allCases, id: \.self) { tab in
                if visited.contains(tab) || tab == model.selectedTab {
                    let active = tab == model.selectedTab
                    screen(tab)
                        .environment(\.tideTabActive, active && !LaunchOptions.minimalToolbar)
                        .modifier(HiddenTab(hidden: !active))
                        .allowsHitTesting(active)
                        .accessibilityHidden(!active)
                        .zIndex(active ? 1 : 0)
                }
            }
        }
    }

    @ViewBuilder
    private func screen(_ tab: AppTab) -> some View {
        switch tab {
        case .home: HomeView()
        case .activity: MacActivityView()
        case .plan: PlanView()
        case .wealth: WealthView()
        case .reports: ReportsView()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.selectedTab {
        case .home: HomeView()
        case .activity: MacActivityView()
        case .plan: PlanView()
        case .wealth: WealthView()
        case .reports: ReportsView()
        }
    }
}
/// `-benchToolbar minimal` (CI timing only): no window title.
private struct BenchTitle: ViewModifier {
    func body(content: Content) -> some View {
        if LaunchOptions.minimalToolbar {
            content.toolbar(removing: .title)
        } else {
            content
        }
    }
}
/// Hides a kept tab. Fully transparent views are dropped from the window
/// (their scroll views and tables detached, then attached again on return),
/// so CI compares other ways of hiding.
private struct HiddenTab: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        switch LaunchOptions.hideStyle {
        case "offset":
            content.offset(x: hidden ? 100_000 : 0)
        case "faint":
            content.opacity(hidden ? 0.001 : 1)
        default:
            content.opacity(hidden ? 0 : 1)
        }
    }
}
#endif
