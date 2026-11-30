import Foundation

/// When the Face ID lock asks again.
public enum AppLockTiming {
    /// Lock when the app comes back after being away longer than `after`
    /// seconds (0 = every time), or on a fresh launch.
    public static func shouldLock(enabled: Bool, leftAt: Date?, now: Date = .now, after seconds: Int) -> Bool {
        guard enabled else { return false }
        guard let leftAt else { return true }
        return now.timeIntervalSince(leftAt) >= Double(max(0, seconds))
    }

    /// The choices offered in Settings, in seconds.
    public static let choices: [Int] = [0, 60, 300, 900]

    public static func title(_ seconds: Int) -> String {
        switch seconds {
        case 0: "Immediately"
        case ..<120: "After 1 minute"
        default: "After \(seconds / 60) minutes"
        }
    }
}
