import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// A big household: 3 years, about 6,000 transactions at 300 places, with
/// trips abroad and monthly subscriptions. Used to time the slow paths.
@MainActor
struct BigHousehold {
    let controller = PersistenceController(inMemory: true)
    var context: NSManagedObjectContext { controller.viewContext }
    let household: Household

    init(months: Int = 36, perMonth: Int = 165) {
        household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
        let context = controller.viewContext
        let expenses = household.pickableCategories([.expense])
        let account = household.accountList.first
        var places: [Place] = []
        for index in 0..<300 {
            let place = Place(context: context)
            place.name = "Place \(index)"
            place.household = household
            places.append(place)
        }
        let calendar = Calendar.current
        let start = MonthKey(date: .now).adding(months: -(months - 1))
        var seed: UInt64 = 42
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(bound))
        }
        for offset in 0..<months {
            let month = start.adding(months: offset)
            let days = month.numberOfDays()
            let tripMonth = offset % 5 == 2
            for index in 0..<perMonth {
                let entry = LedgerEntry(context: context)
                entry.kind = index % 40 == 0 ? .income : .expense
                let day = 1 + next(days)
                entry.date = calendar.date(from: DateComponents(year: month.year, month: month.month, day: day, hour: 8 + next(12)))
                let amount = Decimal(5 + next(120)) + Decimal(next(100)) / 100
                entry.baseAmount = amount.number
                entry.originalAmount = amount.number
                entry.category = expenses[next(expenses.count)]
                entry.place = places[next(places.count)]
                entry.payee = entry.place?.name
                entry.account = account
                entry.household = household
                if tripMonth, day >= 10, day <= 16 { entry.countryCode = ["IT", "ES", "FR", "GB"][offset % 4] }
            }
            // Two monthly subscriptions at one place.
            for (amount, day) in [(Decimal(string: "2.99")!, 3), (Decimal(string: "10.99")!, 19)] {
                let entry = LedgerEntry(context: context)
                entry.kind = .expense
                entry.date = calendar.date(from: DateComponents(year: month.year, month: month.month, day: day, hour: 6))
                entry.baseAmount = amount.number
                entry.originalAmount = amount.number
                entry.category = expenses.first
                entry.place = places[0]
                entry.household = household
            }
        }
        try? context.save()
    }

    /// Runs `work` and returns how long it took, in milliseconds. The time is
    /// printed for the CI log ("TIMING …").
    @discardableResult
    static func time(_ name: String, _ work: () -> Void) -> Double {
        let clock = ContinuousClock()
        let duration = clock.measure(work)
        let ms = Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
        print("TIMING \(name): \(Int(ms.rounded())) ms")
        return ms
    }
}

@Suite("Performance", .serialized)
@MainActor
struct PerformanceTests {
    @Test func timesTheSlowPaths() {
        var big: BigHousehold!
        BigHousehold.time("build 6,000 transactions") { big = BigHousehold() }
        let household = big.household
        let context = big.context
        let history = MonthSnapshot.HistoryCache()
        let month = MonthKey(date: .now)

        BigHousehold.time("month snapshot (first)") {
            _ = MonthSnapshot.build(for: month, household: household, context: context, history: history)
        }
        let snapshotAgain = BigHousehold.time("month snapshot (again)") {
            _ = MonthSnapshot.build(for: month, household: household, context: context, history: history)
        }
        BigHousehold.time("switch to last month") {
            _ = MonthSnapshot.build(for: month.previous, household: household, context: context, history: history)
        }
        BigHousehold.time("trips (first)") { _ = TripStore.plan(household, context: context) }
        let tripsAgain = BigHousehold.time("trips (again)") { _ = TripStore.plan(household, context: context) }
        let suggestionsFirst = BigHousehold.time("subscription suggestions (first)") { _ = SubscriptionStore.suggestions(household, context: context) }
        let suggestionsAgain = BigHousehold.time("subscription suggestions (again)") { _ = SubscriptionStore.suggestions(household, context: context) }
        BigHousehold.time("places ranked (first)") { _ = PlaceStore.ranked(in: household, context: context) }
        let rankedAgain = BigHousehold.time("places ranked (again)") { _ = PlaceStore.ranked(in: household, context: context) }
        BigHousehold.time("recent countries") { _ = TripStore.recentCountries(household, context: context) }
        BigHousehold.time("all-time breakdown") {
            _ = ReportsStore.breakdown(household, context: context, in: ReportPeriod.allTime.interval(), by: .category)
        }
        BigHousehold.time("visited countries") { _ = ReportsStore.visitedCountries(household, context: context) }

        // One edit on the transaction page, then what that page and Home ask for again.
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "countryCode == nil")
        request.fetchLimit = 1
        let entry = (try? context.fetch(request))?.first
        let other = household.pickableCategories([.expense]).last
        let edit = BigHousehold.time("edit one transaction and refresh") {
            entry?.category = other
            try? context.save()
            history.invalidate(from: month)
            _ = MonthSnapshot.build(for: month, household: household, context: context, history: history)
            if let entry { _ = TripStore.trip(for: entry, household: household, context: context) }
        }

        // Generous limits (CI machines vary); the point is catching big slowdowns.
        #expect(snapshotAgain < 100)
        #expect(tripsAgain < 20)
        #expect(suggestionsFirst < 300)
        #expect(suggestionsAgain < 20)
        #expect(rankedAgain < 20)
        #expect(edit < 80)
    }
}
