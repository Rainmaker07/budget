import CoreData
import Foundation
import Testing
import TideKit
import UIKit
@testable import Tide

/// 0.5.3: the caches give the same answers as working everything out, and
/// notice changes.
@Suite("0.5.3: caches stay correct")
@MainActor
struct CacheCorrectnessTests {
    private func setup() -> (PersistenceController, Household) {
        let controller = PersistenceController(inMemory: true)
        return (controller, HouseholdBootstrap.ensureHousehold(in: controller.viewContext))
    }

    @discardableResult
    private func spend(_ amount: Decimal, at name: String, country: String? = nil, date: Date = .now,
                       household: Household, context: NSManagedObjectContext) -> LedgerEntry {
        let entry = LedgerEntry(context: context)
        entry.kind = .expense
        entry.date = date
        entry.baseAmount = amount.number
        entry.originalAmount = amount.number
        entry.category = household.pickableCategories([.expense]).first
        entry.place = PlaceStore.findOrCreate(named: name, in: household, context: context)
        entry.countryCode = country
        entry.household = household
        try? context.save()
        return entry
    }

    @Test func cachedTripsAndPlacesFollowChanges() {
        let (controller, household) = setup()
        let context = controller.viewContext
        spend(20, at: "Trattoria", country: "IT", household: household, context: context)
        #expect(TripStore.plan(household, context: context).visible.count == 1)
        // A new trip far away: the cached plan must notice.
        spend(30, at: "Pub", country: "GB", date: .now.addingTimeInterval(-86_400 * 60), household: household, context: context)
        #expect(TripStore.plan(household, context: context).visible.count == 2)
        #expect(ReportsStore.visitedCountries(household, context: context) == ["IT", "GB", household.home])

        spend(5, at: "Bakery", household: household, context: context)
        spend(6, at: "Bakery", household: household, context: context)
        #expect(PlaceStore.ranked(in: household, context: context).first?.displayName == "Bakery")
        spend(7, at: "Kiosk", household: household, context: context)
        spend(7, at: "Kiosk", household: household, context: context)
        spend(7, at: "Kiosk", household: household, context: context)
        #expect(PlaceStore.ranked(in: household, context: context).first?.displayName == "Kiosk")
        let kiosk = PlaceStore.find(named: "Kiosk", in: household, context: context)!
        #expect(PlaceStore.entries(of: kiosk).count == 3)
        spend(7, at: "Kiosk", household: household, context: context)
        #expect(PlaceStore.entries(of: kiosk).count == 4)
    }

    @Test func tripRowOnlyWorksOutTripsWhenItCanBeOnOne() {
        let (controller, household) = setup()
        let context = controller.viewContext
        let abroad = spend(20, at: "Trattoria", country: "IT", household: household, context: context)
        let home = spend(9, at: "Bakery", household: household, context: context)
        #expect(TripStore.trip(for: abroad, household: household, context: context) != nil)
        #expect(TripStore.trip(for: home, household: household, context: context) == nil)
        // Home spending counts once the trip includes it.
        let plan = TripStore.plan(household, context: context)
        let trip = plan.visible[0]
        _ = TripStore.update(trip, name: nil, start: trip.start, end: trip.end, countries: trip.countries, includesHome: true,
                             plan: plan, household: household, context: context)
        #expect(TripStore.trip(for: home, household: household, context: context) != nil)
        // A booking made at home is found through the trip it was added to.
        let flight = spend(150, at: "Airline", date: .now.addingTimeInterval(-86_400 * 30), household: household, context: context)
        let current = TripStore.plan(household, context: context)
        TripStore.addBookings([flight], to: current.visible[0], plan: current, household: household, context: context)
        #expect(TripStore.trip(for: flight, household: household, context: context) != nil)
    }

    @Test func historyKeepsMonthsBeforeAChange() {
        let history = MonthSnapshot.HistoryCache()
        let now = MonthKey(date: .now)
        for offset in 0..<6 {
            history.carryovers[now.adding(months: -offset)] = [:]
            history.unassigned[now.adding(months: -offset)] = 0
        }
        history.invalidate(from: now.adding(months: -2))
        #expect(history.carryovers.keys.sorted() == [now.adding(months: -5), now.adding(months: -4), now.adding(months: -3)])
        #expect(history.unassigned.count == 3)
    }

    @Test func changeScopeSeesMonthsAndInserts() throws {
        let (controller, household) = setup()
        let context = controller.viewContext
        var captured = ChangeScope()
        let observer = NotificationCenter.default.addObserver(forName: .NSManagedObjectContextObjectsDidChange, object: context, queue: nil) { note in
            captured.merge(ChangeScope(note))
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let date = Calendar.current.date(byAdding: .month, value: -3, to: .now)!
        spend(10, at: "Shop", date: date, household: household, context: context)
        #expect(captured.insertedEntries)
        #expect(captured.entryMonths.contains(MonthKey(date: date)))
        #expect(!captured.everything)
    }

    @Test func logosAreDecodedSmallAndChartsThinned() throws {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1200)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1200))
        }
        let data = try #require(big.pngData())
        let small = try #require(ImageCache.downsampled(data, maxPixels: ImageCache.maxPixels))
        #expect(max(small.size.width * small.scale, small.size.height * small.scale) <= CGFloat(ImageCache.maxPixels))

        let points = (0..<1095).map { InvestmentHistory.Point(date: Date(timeIntervalSince1970: Double($0) * 86_400), value: Decimal($0), putIn: 0) }
        let thinned = InvestmentHistory.thinned(points, to: 400)
        #expect(thinned.count == 400)
        #expect(thinned.first?.value == 0 && thinned.last?.value == 1094)
        #expect(InvestmentHistory.thinned(Array(points.prefix(100)), to: 400).count == 100)
    }
}
