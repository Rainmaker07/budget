#if os(macOS)
import AppKit
import SwiftUI
import TideKit

/// Ways of keeping the Mac's tabs alive between switches (0.7.9, compared on
/// CI with `-macTabs kept|hosted|native`).
///
/// SwiftUI drops a fully transparent view's scroll views and tables from the
/// window and adds them back when it shows again; the profile shows that
/// re-attaching as the largest cost left in a tab switch. The AppKit host
/// below keeps every opened tab in the window, merely hidden, the way
/// AppKit's own tab views do.
enum MacTabStyle: String {
    /// Every opened tab in a ZStack, the hidden ones transparent (0.7.8).
    case kept
    /// Every opened tab in its own hosting view, hidden by AppKit.
    case hosted
    /// SwiftUI's TabView.
    case native

    static var current: MacTabStyle {
        UserDefaults.standard.string(forKey: "macTabs").flatMap(MacTabStyle.init(rawValue:)) ?? .kept
    }
}

/// One tab's screen, with what a separate hosting view doesn't inherit from
/// the window's SwiftUI hierarchy.
private struct HostedTabRoot: View {
    let tab: AppTab
    let active: Bool
    let model: AppModel

    var body: some View {
        MacTabScreen(tab: tab)
            .environment(\.tideTabActive, active)
            .environment(\.tideBackdropProvided, true)
            .tideLiquidGlassSetting()
            .tint(TidePalette.accent(for: model.snapshot.summary.health))
            .environment(model)
            .environment(\.managedObjectContext, model.context)
    }
}

/// A tab's screen.
struct MacTabScreen: View {
    let tab: AppTab

    var body: some View {
        switch tab {
        case .home: HomeView()
        case .activity: MacActivityView()
        case .plan: PlanView()
        case .wealth: WealthView()
        case .reports: ReportsView()
        }
    }
}

/// `-macTabs hosted`: each opened tab lives in its own NSHostingView, all of
/// them in the window; switching hides one and shows another. Only the shown
/// tab hands its toolbar items and title to the window.
struct MacHostedTabs: NSViewRepresentable {
    let selected: AppTab
    let model: AppModel

    func makeNSView(context: Context) -> TabStackView { TabStackView() }

    func updateNSView(_ view: TabStackView, context: Context) {
        view.show(selected, model: model)
    }

    final class TabStackView: NSView {
        private var hosts: [AppTab: NSHostingView<HostedTabRoot>] = [:]
        private var activeState: [AppTab: Bool] = [:]
        private var shown: AppTab?

        override var isFlipped: Bool { true }

        func show(_ tab: AppTab, model: AppModel) {
            guard tab != shown else { return }
            if hosts[tab] == nil {
                let host = NSHostingView(rootView: HostedTabRoot(tab: tab, active: true, model: model))
                host.frame = bounds
                host.autoresizingMask = [.width, .height]
                host.sizingOptions = []
                addSubview(host)
                hosts[tab] = host
            }
            for (other, host) in hosts where activeState[other] != (other == tab) {
                let active = other == tab
                host.sceneBridgingOptions = active ? [.toolbars, .title] : []
                host.rootView = HostedTabRoot(tab: other, active: active, model: model)
                host.isHidden = !active
                activeState[other] = active
            }
            shown = tab
        }
    }
}

/// `-macTabs native`: SwiftUI's TabView, which keeps its tabs and their
/// toolbars itself. Its own tab bar replaces the segmented control.
struct MacNativeTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Tab(tab.title, systemImage: tab.symbol, value: tab) {
                    MacTabScreen(tab: tab)
                }
            }
        }
    }
}
#endif
