#if os(macOS)
import AppKit

/// Keeps macOS from putting Tide to nap for a few minutes after you last
/// used it, so the first tab switch after a short pause is as quick as the
/// ones after it.
///
/// When an app sits idle, macOS throttles it (App Nap: timers slowed, low
/// priority), and the next switch has to wake it first. While you click, type
/// or scroll in Tide, and for `holdFor` after, Tide tells macOS it's in use.
/// This costs no CPU of its own: an idle Tide stays idle, it just isn't
/// throttled. It ends as soon as you switch to another app, and after the
/// hold time if you leave Tide alone, so the Mac can nap Tide and sleep as
/// usual. `-keepWarm NO` turns it off (CI compares both).
@MainActor
final class MacStayResponsive {
    static let shared = MacStayResponsive()
    static let holdFor: TimeInterval = 180

    private var activity: NSObjectProtocol?
    private var lastUse = Date.distantPast
    private var expiry: Task<Void, Never>?
    private var started = false

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: "keepWarm") as? Bool ?? true
    }

    /// Once per app launch.
    func start() {
        guard Self.isEnabled, !started else { return }
        started = true
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MacStayResponsive.shared.used() }
        }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MacStayResponsive.shared.release() }
        }
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { event in
            MainActor.assumeIsolated { MacStayResponsive.shared.used() }
            return event
        }
        if NSApp.isActive { used() }
    }

    /// Tide was just used: hold off App Nap for another `holdFor`.
    func used() {
        guard Self.isEnabled else { return }
        lastUse = .now
        guard activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Keeps Tide responsive for a few minutes after it was used")
        expiry = Task { [weak self] in
            while let self, !Task.isCancelled {
                let remaining = self.lastUse.addingTimeInterval(Self.holdFor).timeIntervalSinceNow
                if remaining <= 0 { self.release(); return }
                try? await Task.sleep(for: .seconds(remaining + 1))
            }
        }
    }

    func release() {
        expiry?.cancel()
        expiry = nil
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
}
#endif
