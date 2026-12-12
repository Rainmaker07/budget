import Foundation

/// Hide amounts (0.7.14). The app installs `isHidden` at launch; while it
/// returns true, `Money.formatted` shows dots instead of the figure, so
/// every amount drawn from a `Money` is covered at once.
public enum PrivacyMask {
    /// Set once by the app. It may read an observable value, which makes
    /// the views that show amounts redraw when that value changes.
    nonisolated(unsafe) public static var isHidden: @Sendable () -> Bool = { false }

    /// What stands in for an amount.
    public static let text = "•••"
}
