import Foundation
import TideKit

extension Notification.Name {
    /// The day budget months start on was changed in Settings.
    static let tideMonthStartChanged = Notification.Name("tideMonthStartChanged")
}

/// "Budget month starts on day …" (0.7.17). 1 is the calendar month.
enum MonthStart {
    static let key = SettingsKey.monthStartDay

    /// The saved day (1 in demo mode, so the demo data lines up).
    static var stored: Int {
        if LaunchOptions.isDemo { return 1 }
        return MonthKey.clampedStartDay(UserDefaults.standard.object(forKey: key) as? Int ?? 1)
    }

    /// Reads the saved day into `MonthKey`; the app does this before
    /// anything works out a month.
    static func install() {
        MonthKey.startDay = stored
    }

    /// Saves a new day and tells every window to rebuild.
    @MainActor
    static func set(_ day: Int) {
        let day = MonthKey.clampedStartDay(day)
        guard day != MonthKey.startDay else { return }
        UserDefaults.standard.set(day, forKey: key)
        MonthKey.startDay = day
        DataStamp.bump()
        MonthTotalsCache.shared.clear()
        NotificationCenter.default.post(name: .tideMonthStartChanged, object: nil)
    }

    /// "25 Oct – 24 Nov" for the current month, to show what a choice means.
    static func example(day: Int, now: Date = .now) -> String {
        let range = MonthKey(date: now, startDay: day).interval(startDay: day)
        let last = range.end.addingTimeInterval(-1)
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return "\(range.start.formatted(style)) – \(last.formatted(style))"
    }
}
