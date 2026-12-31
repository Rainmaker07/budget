import CoreData
import Foundation
import TideKit
import UserNotifications

/// Local notifications (0.7.16), each switchable in Settings. Everything is
/// worked out on the device from your own data; nothing is sent anywhere.
/// A condition is announced once (a category over its limit, a charge, a
/// price rise …), and the very first check only records what is already true
/// so an update doesn't start with a pile of old news.
@MainActor
enum NotificationService {
    enum Kind: String, CaseIterable {
        case budget, large, bills, price, goals, recap

        var key: String { "settings.notify.\(rawValue)" }
        var title: String {
            switch self {
            case .budget: "Budget limits"
            case .large: "Unusually large charges"
            case .bills: "Bills due soon"
            case .price: "Subscription price rises"
            case .goals: "Goals falling behind"
            case .recap: "Recaps"
            }
        }
        var detail: String {
            switch self {
            case .budget: "When a category reaches 85 % of its limit, and when it goes over."
            case .large: "A charge at least 3 times what you usually spend in that category."
            case .bills: "The day before a recurring bill is due."
            case .price: "When a subscription's latest charge is higher than the one before."
            case .goals: "Once a month, if a goal with a date is behind a steady pace."
            case .recap: "On a new month's first morning, when last month's recap is ready, and in January the year's."
            }
        }
    }

    static func isOn(_ kind: Kind) -> Bool {
        UserDefaults.standard.object(forKey: kind.key) as? Bool ?? true
    }

    private static let sentKey = SettingsKey.notificationsSent
    private static let seededKey = SettingsKey.notificationsSeeded
    private static var checkTask: Task<Void, Never>?

    /// Checks soon after the data stops changing.
    static func scheduleCheck(_ model: AppModel) {
        guard !LaunchOptions.isDemo else { return }
        checkTask?.cancel()
        checkTask = Task { [weak model] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let model else { return }
            await check(model)
        }
    }

    struct Item {
        var id: String
        var title: String
        var body: String
    }

    static func check(_ model: AppModel) async {
        guard Kind.allCases.contains(where: isOn) else {
            // Bills already scheduled don't come either.
            await scheduleAhead(model)
            return
        }
        let items = pending(model)
        let sent = UserDefaults.standard.stringArray(forKey: sentKey) ?? []
        let known = Set(sent)
        let fresh = items.filter { !known.contains($0.id) }
        let seeded = UserDefaults.standard.bool(forKey: seededKey)
        // Three at a time; the rest aren't marked, so they follow later.
        // One that couldn't be handed over isn't marked either.
        let visible = seeded ? Array(fresh.filter { !$0.title.isEmpty }.prefix(3)) : []
        let handedOver = visible.isEmpty ? [] : await deliver(visible)
        let marked = seeded ? handedOver + fresh.filter { $0.title.isEmpty }.map(\.id) : fresh.map(\.id)
        UserDefaults.standard.set(remember(marked, in: sent), forKey: sentKey)
        UserDefaults.standard.set(true, forKey: seededKey)
        await scheduleAhead(model)
    }

    /// The announced things, oldest first, so the oldest are forgotten first.
    static func remember(_ new: [String], in sent: [String]) -> [String] {
        let all = sent + new
        return all.count > 600 ? Array(all.suffix(400)) : all
    }

    // MARK: What is worth a notification

    private static func pending(_ model: AppModel) -> [Item] {
        var items: [Item] = []
        let context = model.context
        let household = model.household
        let now = Date.now

        if isOn(.budget) {
            // This month's budgets, whichever month is on screen.
            let current = MonthKey(date: now)
            let snapshot = model.month == current ? model.snapshot
                : MonthSnapshot.build(for: current, household: household, context: context, history: model.history)
            for (id, line) in snapshot.lines where line.kind == .expense && line.isBudgeted {
                guard let category = try? context.existingObject(with: id) as? BudgetCategory else { continue }
                let level = BudgetAlert.level(budgeted: line.available, spent: line.actual)
                let base = "budget.\(current.id).\(id.uriRepresentation().absoluteString)"
                switch level {
                case .over:
                    items.append(Item(id: base + ".over", title: "\(category.displayName) is over budget",
                                      body: "\(model.money(line.actual).formatted()) spent of \(model.money(line.available).formatted()) this month."))
                    // Going over also settles "nearing" so it isn't announced later.
                    items.append(Item(id: base + ".nearing", title: "", body: ""))
                case .nearing:
                    items.append(Item(id: base + ".nearing", title: "\(category.displayName) is almost used up",
                                      body: "\(model.money(line.actual).formatted()) of \(model.money(line.available).formatted()) spent."))
                case .fine:
                    break
                }
            }
        }

        if isOn(.large) {
            let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
            request.predicate = LedgerEntry.visible(NSPredicate(format: "household == %@ AND isPending == NO AND date >= %@ AND date <= %@",
                                                                household, now.addingTimeInterval(-2 * 86_400) as NSDate, now as NSDate))
            for entry in context.readAll(request) where entry.kind == .expense {
                guard let category = entry.category, let date = entry.date, let id = entry.id else { continue }
                let history = ((category.entries as? Set<LedgerEntry>) ?? [])
                    .filter { $0.kind == .expense && !$0.isPending && ($0.date ?? .distantFuture) < date && $0 != entry }
                    .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
                    .prefix(50).map(\.base)
                if UnusualCharge.isUnusual(entry.base, history: Array(history)) {
                    items.append(Item(id: "large.\(id.uuidString)", title: "A large charge at \(entry.placeName ?? category.displayName)",
                                      body: "\(model.money(entry.base).formatted()) in \(category.displayName), well above what you usually spend there."))
                }
            }
        }

        if isOn(.price) {
            for item in SubscriptionStore.rises(SubscriptionStore.all(household, context: context), now: now)
            where now.timeIntervalSince(item.rise.date) < 45 * 86_400 {
                items.append(Item(id: "price.\(item.subscription.id?.uuidString ?? "").\(item.rise.new)",
                                  title: "\(item.subscription.displayName) got more expensive",
                                  body: "\(model.money(item.rise.old).formatted()) → \(model.money(item.rise.new).formatted()), about \(model.money(item.yearly).formatted()) more a year."))
            }
        }

        if isOn(.goals) {
            for goal in household.goalList {
                let progress = GoalStore.progress(for: goal, now: now)
                if GoalPaceCheck.isBehind(target: progress.target, saved: progress.saved, start: progress.start,
                                          deadline: progress.deadline, now: now) {
                    items.append(Item(id: "goal.\(goal.id?.uuidString ?? "").\(MonthKey(date: now).id)",
                                      title: "\(goal.displayName) is behind",
                                      body: "\(model.money(progress.saved).formatted()) of \(model.money(progress.target).formatted()) saved; it needs a little more each month to finish on time."))
                }
            }
        }
        return items
    }

    /// Returns the ones dealt with: handed to the system, or not wanted
    /// (notifications are off for Tides).
    private static func deliver(_ items: [Item]) async -> [String] {
        let all = items.map(\.id)
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return all }
        } else if settings.authorizationStatus == .denied {
            return all
        }
        var done: [String] = []
        for item in items {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = .default
            let request = UNNotificationRequest(identifier: "tide.n.\(item.id)", content: content,
                                                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false))
            if (try? await center.add(request)) != nil { done.append(item.id) }
        }
        return done
    }

    private static func signature(_ title: String, _ body: String, _ fire: DateComponents?) -> String {
        "\(title)|\(body)|\(fire?.year ?? 0)-\(fire?.month ?? 0)-\(fire?.day ?? 0) \(fire?.hour ?? 0):\(fire?.minute ?? 0)"
    }

    // MARK: Known ahead: bills due soon, and recaps

    typealias Planned = (id: String, date: Date, title: String, body: String)

    /// The morning a recap is ready: 10:00 on the first day of the next month,
    /// and for the year on the first day of the next one.
    static func recapsAhead(now: Date, calendar: Calendar = .current) -> [Planned] {
        let month = MonthKey(date: now, calendar: calendar)
        let periods: [RecapPeriod] = [.month(month), .year(month.year)]
        return periods.compactMap { period in
            guard let fire = calendar.date(bySettingHour: 10, minute: period.id.count == 4 ? 5 : 0, second: 0, of: period.interval.end),
                  fire > now, fire < now.addingTimeInterval(45 * 86_400) else { return nil }
            return ("tide.recap.\(period.id)", fire, "Your \(RecapStore.title(period)) recap is ready",
                    "Where the money went and how it compares, in plain words.")
        }
    }

    /// A notification at 9:00 the day before each recurring bill that comes
    /// up in the next two weeks, and one for the next recap. Replaced on
    /// every check.
    private static func scheduleAhead(_ model: AppModel) async {
        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix("tide.bill.") || $0.identifier.hasPrefix("tide.recap.") }
        let now = Date.now
        let calendar = Calendar.current
        var wanted: [Planned] = isOn(.recap) ? recapsAhead(now: now) : []
        for rule in isOn(.bills) ? RecurringStore.all(in: model.household, context: model.context) : []
        where !rule.isPaused && rule.kind == .expense {
            guard let due = rule.upcomingDate, due > now, due < now.addingTimeInterval(14 * 86_400),
                  let day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: due)),
                  let fire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day), fire > now else { continue }
            wanted.append(("tide.bill.\(rule.id?.uuidString ?? "")", fire, "\(rule.displayName) is due tomorrow",
                           "\(model.money((rule.amount?.decimalValue ?? 0)).formatted()) on \(due.formatted(date: .abbreviated, time: .omitted))."))
        }
        // Only what differs from what's already scheduled is touched.
        let planned = Array(wanted.prefix(30))
        let ids = Set(planned.map(\.id))
        center.removePendingNotificationRequests(withIdentifiers: old.map(\.identifier).filter { !ids.contains($0) })
        let scheduled = Dictionary(old.map { request in
            let fire = (request.trigger as? UNCalendarNotificationTrigger)?.dateComponents
            return (request.identifier, signature(request.content.title, request.content.body, fire))
        }, uniquingKeysWith: { first, _ in first })
        let changed = planned.filter { item in
            let fire = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: item.date)
            return scheduled[item.id] != signature(item.title, item.body, fire)
        }
        guard !changed.isEmpty else { return }
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        } else if settings.authorizationStatus == .denied {
            return
        }
        for item in changed {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = .default
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: item.date)
            try? await center.add(UNNotificationRequest(identifier: item.id, content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
        }
    }
}

/// Shows Tides' notifications while it's open, too (iOS keeps them silent
/// otherwise, and most are found out right after you add something), and
/// opens what a tapped one is about.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()
    /// A tapped notification, until a budget is open to show it in.
    @MainActor static var tapped: String?

    static func install() {
        UNUserNotificationCenter.current().delegate = shared
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.identifier
        await MainActor.run {
            Self.tapped = id
            NotificationCenter.default.post(name: .tideNotificationTapped, object: nil)
        }
    }
}

extension Notification.Name {
    static let tideNotificationTapped = Notification.Name("tide.notificationTapped")
}
