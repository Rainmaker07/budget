import Foundation
import Testing
@testable import Tide

/// 0.8.9: privacy and other fixes.
@Suite("0.8.9")
@MainActor
struct Release089Tests {
    @Test func oldestAnnouncementsAreForgottenFirst() {
        let sent = (0..<600).map { "budget.\($0)" }
        let kept = NotificationService.remember(["goal.new"], in: sent)
        #expect(kept.count == 400)
        #expect(kept.last == "goal.new")
        #expect(kept.first == "budget.201")
    }

    @Test func oldDaySettingsAreRemoved() {
        let suite = "Tide089.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let today = Date.now.formatted(.iso8601.year().month().day())
        defaults.set(3, forKey: "eodhd.calls.2026-01-01")
        defaults.set(4, forKey: "eodhd.calls.\(today)")
        MarketData.removeOldSettings(defaults: defaults)
        #expect(defaults.object(forKey: "eodhd.calls.2026-01-01") == nil)
        #expect(defaults.integer(forKey: "eodhd.calls.\(today)") == 4)
    }
}
