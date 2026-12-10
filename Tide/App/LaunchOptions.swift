import Foundation
import TideKit

/// Launch arguments used for demos and CI screenshots, e.g.
/// `-demo YES -tab activity -quickadd YES -mode everyDollar -activity places
/// -detail YES -sheet settings`.
/// Launch arguments land in UserDefaults' argument domain automatically.
enum LaunchOptions {
    private static var defaults: UserDefaults { .standard }

    /// Use an in-memory store filled with demo data.
    static var isDemo: Bool { defaults.bool(forKey: "demo") }

    static var initialTab: AppTab {
        defaults.string(forKey: "tab").flatMap(AppTab.init(rawValue:)) ?? .home
    }

    /// `-benchmark YES` times switching between the Mac tabs (CI).
    static var benchmark: Bool { defaults.bool(forKey: "benchmark") }

    /// The Mac keeps each opened tab built, so switching back only shows it.
    /// `-keepTabs NO` rebuilds the tab on every switch (CI compares both).
    static var keepsTabs: Bool { defaults.object(forKey: "keepTabs") == nil || defaults.bool(forKey: "keepTabs") }

    /// `-benchToolbar minimal` (CI timing): the tabs add no toolbar items and
    /// the window shows no title, to measure what the toolbar costs.
    static var minimalToolbar: Bool { defaults.string(forKey: "benchToolbar") == "minimal" }

    /// `-benchHide offset|faint` (CI timing): how a kept Mac tab is hidden.
    static var hideStyle: String { defaults.string(forKey: "benchHide") ?? "" }

    /// `-benchCards container` (CI timing): each page's cards share one
    /// glass container.
    static var glassContainer: Bool { defaults.string(forKey: "benchCards") == "container" }

    /// `-benchCards solid` (CI timing): cards without blur, to measure what
    /// the glass costs to draw.
    static var solidCards: Bool { defaults.string(forKey: "benchCards") == "solid" }

    static var opensQuickAdd: Bool { defaults.bool(forKey: "quickadd") }

    /// `-activity places` opens Activity on the Places view.
    static var activityMode: ActivityView.Mode {
        defaults.string(forKey: "activity") == "places" ? .places : .transactions
    }

    /// `-detail YES` opens the newest transaction's detail page in Activity.
    static var opensLatestEntry: Bool { defaults.bool(forKey: "detail") }

    /// `-sheet settings` or `-sheet categories` opens that screen on launch.
    static var sheet: String? { defaults.string(forKey: "sheet") }

    /// `-metals YES` opens the precious metals account in Wealth.
    static var opensMetals: Bool { defaults.bool(forKey: "metals") }

    /// `-trip YES` opens the most recent trip in Reports → Trips.
    static var opensTrip: Bool { defaults.bool(forKey: "trip") }

    /// `-monthly YES` opens Wealth → investments month by month.
    static var opensMonthly: Bool { defaults.bool(forKey: "monthly") }

    /// `-icons YES` opens Settings → App icon (with `-sheet settings`).
    static var opensIcons: Bool { defaults.bool(forKey: "icons") }

    /// `-subscriptions YES` opens Plan → Subscriptions.
    static var opensSubscriptions: Bool { defaults.bool(forKey: "subscriptions") }

    /// `-portfolio YES` opens the investment account in Wealth.
    static var opensPortfolio: Bool { defaults.bool(forKey: "portfolio") }

    /// `-report calendar|breakdown|cashFlow|flow|trends|insights|budgets|year|trips|savings|points|income|projection`
    /// opens that report in the Reports tab.
    static var reportPage: String? { defaults.string(forKey: "report") }

    /// `-select YES` opens Activity selecting a few transactions (screenshots).
    static var selectsEntries: Bool { defaults.bool(forKey: "select") }

    /// `-scrollBottom YES` starts scrolling screens at the bottom (screenshots).
    static var scrollsToBottom: Bool { defaults.bool(forKey: "scrollBottom") }

    static var budgetMode: BudgetMode? {
        defaults.string(forKey: "mode").flatMap(BudgetMode.init(rawValue:))
    }
}
