import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.9.3: the bugs found going through all of the code.
@Suite("0.9.3")
@MainActor
struct Release093Tests {
    private func household() -> (PersistenceController, NSManagedObjectContext, Household) {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        return (controller, context, HouseholdBootstrap.ensureHousehold(in: context))
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    private func expense(_ amount: Int, on date: Date = .now, in household: Household, _ context: NSManagedObjectContext) -> LedgerEntry {
        let entry = LedgerEntry(context: context)
        entry.kind = .expense
        entry.date = date
        entry.baseAmount = NSDecimalNumber(value: amount)
        entry.originalAmount = NSDecimalNumber(value: amount)
        entry.originalCurrency = household.currency.rawValue
        entry.household = household
        return entry
    }

    private func entries(_ context: NSManagedObjectContext) -> [LedgerEntry] {
        (try? context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))) ?? []
    }

    @Test func anEndedRecurringItemAddsNothingTwice() {
        let (controller, context, household) = household()
        defer { _ = controller }
        let rule = RecurringRule(context: context)
        rule.kind = .expense
        rule.name = "Gym"
        rule.amount = 20
        rule.cadence = .monthly
        rule.interval = 1
        rule.startDate = day(2026, 1, 10)
        rule.nextDate = rule.startDate
        rule.endDate = day(2026, 3, 31)
        rule.autoPost = true
        rule.household = household

        #expect(RecurringStore.postDue(in: household, context: context, now: day(2026, 6, 1)) == 3)
        #expect(RecurringStore.postDue(in: household, context: context, now: day(2026, 6, 2)) == 0)
        #expect(RecurringStore.postDue(in: household, context: context, now: day(2026, 9, 1)) == 0)
        #expect(entries(context).count == 3)
        #expect(rule.upcomingDate == nil)

        // Ended before 0.9.3: the next date was emptied.
        rule.nextDate = nil
        #expect(RecurringStore.postDue(in: household, context: context, now: day(2026, 9, 2)) == 0)
        #expect(entries(context).count == 3)
    }

    @Test func aDeleteIsUndoneOnce() {
        let (controller, context, household) = household()
        defer { _ = controller }
        let entry = expense(12, in: household, context)
        context.saveReporting()

        let center = UndoCenter()
        let manager = UndoManager()
        center.undoManager = manager
        center.delete([entry], named: "Delete Transaction", context: context)
        #expect(entries(context).isEmpty)
        manager.undo() // ⌘Z …
        #expect(entries(context).count == 1)
        center.undoFromToast() // … and then the bar.
        #expect(entries(context).count == 1)
        #expect(center.toast == nil)
    }

    @Test func undoingADeletedRefundSettlesItAgain() {
        let (controller, context, household) = household()
        defer { _ = controller }
        let lunch = expense(30, in: household, context)
        ReimbursementStore.set(.reimbursed, for: lunch)
        let refund = expense(30, in: household, context)
        refund.kind = .income
        ReimbursementStore.settle([lunch], with: refund)
        context.saveReporting()
        #expect(ReimbursementStore.open(household, context: context).isEmpty)

        let center = UndoCenter()
        center.delete([refund], named: "Delete Transaction", context: context)
        #expect(ReimbursementStore.open(household, context: context) == [lunch])
        center.undoFromToast()
        #expect(ReimbursementStore.open(household, context: context).isEmpty)
    }

    @Test func mergingPlacesKeepsWhatPointsToThem() {
        let (controller, context, household) = household()
        defer { _ = controller }
        var places = PlaceStore.Lookup()
        guard let old = places.findOrCreate(named: "Corner Bakery Berlin", in: household, context: context),
              let kept = places.findOrCreate(named: "Corner Bakery", in: household, context: context) else {
            Issue.record("no places")
            return
        }
        let rule = RecurringRule(context: context)
        rule.household = household
        rule.place = old
        let rate = PointsRate(context: context)
        rate.pointsPerEuro = 3
        rate.place = old
        context.saveReporting()
        PlaceStore.merge(old, into: kept, context: context)
        #expect(rule.place == kept)
        #expect(rate.place == kept)
        #expect(!rate.isDeleted)
    }

    @Test func aDebtTypedAsOwedIsKeptBelowZero() {
        let (controller, context, household) = household()
        defer { _ = controller }
        let loan = Account(context: context)
        loan.kind = .loan
        loan.household = household
        let savings = Account(context: context)
        savings.kind = .savings
        savings.household = household
        #expect(AccountStore.signed(1500, for: loan) == -1500)
        #expect(AccountStore.signed(1500, for: savings) == 1500)
    }

    @Test func twoWindowsNeverShareADataVersion() {
        let (controller, context, _) = household()
        defer { _ = controller }
        let first = AppModel(context: context)
        let second = AppModel(context: context, isPrimary: false)
        #expect(first.dataVersion != second.dataVersion)
        let before = first.dataVersion
        second.monthStartChanged()
        first.monthStartChanged()
        #expect(first.dataVersion > before)
        #expect(first.dataVersion != second.dataVersion)
    }
}
