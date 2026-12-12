import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.7.17: budget months that start on another day. These tests change the
/// app-wide start day, so they run one after another and restore it.
@Suite("0.7.17", .serialized)
@MainActor
struct Release0717Tests {
    private func withStartDay(_ day: Int, _ body: () -> Void) {
        let before = MonthKey.startDay
        MonthKey.startDay = day
        defer { MonthKey.startDay = before }
        body()
    }

    private func entry(in household: Household, context: NSManagedObjectContext, amount: Decimal, date: Date) {
        let entry = LedgerEntry(context: context)
        entry.kind = .expense
        entry.date = date
        entry.baseAmount = amount.number
        entry.originalAmount = amount.number
        entry.originalCurrency = "EUR"
        entry.household = household
        try? context.save()
    }

    @Test func monthTotalsFollowTheStartDay() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        let calendar = Calendar.current
        func day(_ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: 12))! }
        entry(in: household, context: context, amount: 10, date: day(10, 24))
        entry(in: household, context: context, amount: 20, date: day(10, 26))
        entry(in: household, context: context, amount: 40, date: day(11, 20))
        withStartDay(25) {
            MonthTotalsCache.shared.clear()
            let november = MonthTotalsCache.shared.totals(for: MonthKey(year: 2026, month: 11), household: household, context: context)
            #expect(november.spending == 60) // 26 Oct and 20 Nov
            let october = MonthTotalsCache.shared.totals(for: MonthKey(year: 2026, month: 10), household: household, context: context)
            #expect(october.spending == 10) // 24 Oct
        }
        withStartDay(1) {
            MonthTotalsCache.shared.clear()
            let november = MonthTotalsCache.shared.totals(for: MonthKey(year: 2026, month: 11), household: household, context: context)
            #expect(november.spending == 40)
        }
        MonthTotalsCache.shared.clear()
    }

    @Test func theSettingIsKeptInRangeAndShownWithAnExample() {
        #expect(MonthStart.example(day: 25).contains("–"))
        let before = UserDefaults.standard.object(forKey: MonthStart.key)
        defer {
            if let before { UserDefaults.standard.set(before, forKey: MonthStart.key) } else { UserDefaults.standard.removeObject(forKey: MonthStart.key) }
            MonthStart.install()
        }
        UserDefaults.standard.set(99, forKey: MonthStart.key)
        #expect(MonthStart.stored == 28)
        UserDefaults.standard.set(-4, forKey: MonthStart.key)
        #expect(MonthStart.stored == 1)
    }

    @Test func reportsSpreadSpendingOverTheDaysOfTheMonth() {
        let calendar = Calendar.current
        let october26 = calendar.date(from: DateComponents(year: 2026, month: 10, day: 26, hour: 12))!
        withStartDay(25) {
            let november = MonthKey(year: 2026, month: 11)
            let daily = ReportMath.daily([(october26, 5)], month: november)
            #expect(daily.count == 31)
            #expect(daily[1] == 5) // the 26th is the month's second day
        }
    }
}
