import Foundation
import UserNotifications

/// When this install stops opening. Apps installed from Xcode with a free
/// Apple ID expire 7 days after installing (a paid account: one year). The
/// exact time is in the provisioning profile Xcode puts inside the app, so
/// Tide reads it instead of counting.
enum AppExpiry {
    /// From the app's provisioning profile, else install time + 7 days.
    static let date: Date? = profileExpiration() ?? installDate().map { $0.addingTimeInterval(7 * 86_400) }

    /// True when the date came from the profile (exact), not estimated.
    static let isExact: Bool = profileExpiration() != nil

    /// Reads ExpirationDate from embedded.mobileprovision (a signed plist).
    static func profileExpiration(bundle: Bundle = .main) -> Date? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        return expiration(inProfile: data)
    }

    static func expiration(inProfile data: Data) -> Date? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return nil }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        return plist?["ExpirationDate"] as? Date
    }

    /// When the app was installed (or last reinstalled).
    static func installDate() -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: Bundle.main.bundlePath)
        return attributes?[.creationDate] as? Date
    }

    /// Days until expiry (0 on the last day), or nil.
    static func daysLeft(now: Date = .now) -> Int? {
        guard let date else { return nil }
        return max(0, Int((date.timeIntervalSince(now) / 86_400).rounded(.down)))
    }

    /// "3 days left. Reinstall from Xcode before then; …"
    static func note(now: Date = .now) -> String {
        let days = daysLeft(now: now) ?? 0
        let left = days == 0 ? "Less than a day left." : (days == 1 ? "1 day left." : "\(days) days left.")
        let source = isExact ? "" : " (estimated from the install date)"
        return "\(left) Reinstall from Xcode before then\(source); your data stays. Tide reminds you a day and 3 hours before."
    }

    /// Show a warning in the last two days.
    static func isSoon(now: Date = .now) -> Bool {
        guard let date else { return false }
        return date.timeIntervalSince(now) < 2 * 86_400
    }

    /// The reminders to schedule: a day before and three hours before.
    static func reminderTimes(for expiry: Date, now: Date = .now) -> [(id: String, date: Date, text: String)] {
        let time = expiry.formatted(date: .omitted, time: .shortened)
        return [
            ("tide.expiry.day", expiry.addingTimeInterval(-86_400),
             "Tide expires tomorrow at \(time). Reinstall it from Xcode to keep using it; your data stays."),
            ("tide.expiry.hours", expiry.addingTimeInterval(-3 * 3_600),
             "Tide expires today at \(time). Reinstall it from Xcode now; your data stays."),
        ].filter { $0.1 > now }
    }

    /// Asks once for permission, then (re)schedules both reminders.
    @MainActor
    static func scheduleReminders() async {
        guard let date, !LaunchOptions.isDemo else { return }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let reminders = reminderTimes(for: date)
        center.removePendingNotificationRequests(withIdentifiers: ["tide.expiry.day", "tide.expiry.hours"])
        for reminder in reminders {
            let content = UNMutableNotificationContent()
            content.title = "Reinstall Tide"
            content.body = reminder.text
            content.sound = .default
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
        }
    }
}
