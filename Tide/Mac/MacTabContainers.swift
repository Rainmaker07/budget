#if os(macOS)
import SwiftUI
import TideKit

/// How the Mac keeps its tabs alive between switches. 0.7.9 measured three
/// ways on CI (three interleaved runs each); SwiftUI's TabView was clearly
/// fastest: about 100 ms on average per switch, against about 180 ms for
/// the 0.7.8 ZStack and 120 ms for one AppKit hosting view per tab.
/// `-macTabs kept` brings back the 0.7.8 way for comparison.
enum MacTabStyle: String {
    /// SwiftUI's TabView (the default).
    case native
    /// Every opened tab in a ZStack, the hidden ones transparent (0.7.8).
    case kept

    static var current: MacTabStyle {
        UserDefaults.standard.string(forKey: "macTabs").flatMap(MacTabStyle.init(rawValue:)) ?? .native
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

/// SwiftUI's TabView, which keeps its tabs and their toolbars itself. Its
/// own tab bar replaces the segmented control. A tab that isn't shown has its
/// keyboard shortcuts off (`tideTabActive`), like every hidden tab.
struct MacNativeTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Tab(tab.title, systemImage: tab.symbol, value: tab) {
                    MacTabScreen(tab: tab)
                        .environment(\.tideTabActive, model.selectedTab == tab)
                }
            }
        }
    }
}
#endif
