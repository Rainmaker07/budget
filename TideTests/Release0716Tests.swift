import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.7.16: price-rise warnings and the "Still using this?" check-in.
@Suite("0.7.16")
@MainActor
struct Release0716Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household

        init() {
            household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
        }

        func subscription(_ prices: [Decimal], name: String = "Streaming") -> Subscription {
            let sub = SubscriptionStore.add(name: name, place: nil, amount: prices.last ?? 0, cadence: .monthly, interval: 1,
                                            renewsOn: .now.addingTimeInterval(10 * 86_400), category: nil, account: nil,
                                            payer: nil, household: household, context: context)
            for (index, price) in prices.enumerated() {
                let entry = LedgerEntry(context: context)
                entry.kind = .expense
                entry.date = .now.addingTimeInterval(-Double(prices.count - index) * 30 * 86_400)
                entry.baseAmount = price.number
                entry.originalAmount = price.number
                entry.originalCurrency = "EUR"
                entry.household = household
                SubscriptionStore.link(entry, to: sub)
            }
            try? context.save()
            return sub
        }
    }

    @Test func schemaVersion19AddsTheCheckIn() {
        #expect(TideModel.currentVersion >= 19)
        #expect(TideModel.shared.entitiesByName["Subscription"]?.attributesByName["checkedInAt"] != nil)
        let v18 = TideModel.history.first { $0.versionIdentifiers == ["18"] }
        #expect(v18?.entitiesByName["Subscription"]?.attributesByName["checkedInAt"] == nil)
        #expect(v18?.entitiesByName["Tag"] != nil)
    }

    @Test func aPriceRiseShowsWithItsYearlyCost() {
        let s = Setup()
        _ = s.subscription([10, 10, 12])
        let rises = SubscriptionStore.rises(SubscriptionStore.all(s.household, context: s.context))
        #expect(rises.count == 1)
        #expect(rises.first?.rise.old == 10)
        #expect(rises.first?.rise.new == 12)
        #expect(rises.first?.yearly == 24)
    }

    @Test func aSteadyOrFallingPriceHasNoWarning() {
        let s = Setup()
        _ = s.subscription([10, 10, 10], name: "Steady")
        _ = s.subscription([12, 10], name: "Cheaper")
        #expect(SubscriptionStore.rises(SubscriptionStore.all(s.household, context: s.context)).isEmpty)
    }

    @Test func checkInsFollowTheIntervalAndAnswers() {
        let s = Setup()
        let sub = s.subscription([10])
        sub.createdAt = .now.addingTimeInterval(-120 * 86_400)
        UserDefaults.standard.set(3, forKey: SubscriptionStore.checkInMonthsKey)
        defer { UserDefaults.standard.removeObject(forKey: SubscriptionStore.checkInMonthsKey) }
        #expect(SubscriptionStore.dueCheckIns([sub]).count == 1)
        SubscriptionStore.answer(sub, .notSure, context: s.context)
        #expect(SubscriptionStore.dueCheckIns([sub]).isEmpty)
        #expect(SubscriptionStore.notSure([sub]).count == 1)
        SubscriptionStore.answer(sub, .yes, context: s.context)
        #expect(SubscriptionStore.notSure([sub]).isEmpty)
    }

    @Test func checkInsCanBeSwitchedOff() {
        let s = Setup()
        let sub = s.subscription([10])
        sub.createdAt = .now.addingTimeInterval(-400 * 86_400)
        UserDefaults.standard.set(0, forKey: SubscriptionStore.checkInMonthsKey)
        defer { UserDefaults.standard.removeObject(forKey: SubscriptionStore.checkInMonthsKey) }
        #expect(SubscriptionStore.dueCheckIns([sub]).isEmpty)
    }
}
