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
                if !LaunchOptions.keepsTabs {
                    MacTabScreen(tab: model.selectedTab)
                } else {
                    switch MacTabStyle.current {
                    case .kept: keptTabs
                    case .hosted: MacHostedTabs(selected: model.selectedTab, model: model)
                    case .native: MacNativeTabs()
                    }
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
                if MacTabStyle.current != .native || !LaunchOptions.keepsTabs {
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
            .alert(noticeParts.title, isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                if let message = noticeParts.message { Text(message) }
            }
    }

    /// A notice with a blank line splits into a title and a message (the
    /// tab-switching measurement); a single line is the title alone.
    private var noticeParts: (title: String, message: String?) {
        let notice = model.notice ?? ""
        guard let range = notice.range(of: "\n\n") else { return (notice, nil) }
        return (String(notice[..<range.lowerBound]), String(notice[range.upperBound...]))
    }

    /// Every tab opened so far stays built, hidden, so switching back only
    /// shows it. A hidden tab gives the window no toolbar items or search
    /// field (`tideTabActive`), and its keyboard shortcuts switch off.
    private var keptTabs: some View {
        ZStack {
            ForEach(AppTab.allCases, id: \.self) { tab in
                if visited.contains(tab) || tab == model.selectedTab {
                    let active = tab == model.selectedTab
                    MacTabScreen(tab: tab)
                        .environment(\.tideTabActive, active)
                        .opacity(active ? 1 : 0)
                        .allowsHitTesting(active)
                        .accessibilityHidden(!active)
                }
            }
        }
    }
}
#endif
