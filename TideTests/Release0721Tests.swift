import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.7.21: net worth in detail and month-end balances you enter.
@Suite("0.7.21")
@MainActor
struct Release0721Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household

        init() {
            household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
        }

        func account(_ name: String, opening: Decimal = 0, archived: Bool = false) -> Account {
            let account = Account(context: context)
            account.name = name
            account.kind = .current
            account.openingBalance = opening.number
            account.currencyCode = "EUR"
            account.isArchived = archived
            account.household = household
            try? context.save()
            return account
        }
    }

    private func months(ago: Int) -> MonthKey { MonthKey(date: .now).adding(months: -ago) }

    @Test func anEnteredBalanceIsUsedAtThatMonthEnd() {
        let s = Setup()
        let old = s.account("Old savings", opening: 100)
        AccountStore.confirm(500, for: old, month: months(ago: 3), context: s.context)
        AccountStore.confirm(650, for: old, month: months(ago: 2), context: s.context)
        let history = AccountStore.balanceHistory(old, months: 5)
        #expect(history.first { $0.month == months(ago: 3) }?.balance == 500)
        #expect(history.first { $0.month == months(ago: 2) }?.balance == 650)
        #expect(history.first { $0.month == months(ago: 1) }?.balance == 650)
    }

    @Test func breakdownTotalsMatchTheNetWorthHistory() {
        let s = Setup()
        let a = s.account("A", opening: 1000)
        _ = s.account("B", opening: 250)
        AccountStore.confirm(1200, for: a, month: months(ago: 2), context: s.context)
        let breakdown = AccountStore.netWorthBreakdown(s.household, months: 6)
        let history = AccountStore.netWorthHistory(s.household, months: 6)
        #expect(breakdown.months == history.map(\.month))
        #expect(breakdown.totals == history.map(\.worth.total))
        #expect(breakdown.series.count == AccountStore.ownBalanceAccounts(s.household).count)
    }

    @Test func monthsWithoutDataAreGapsAndEnteringFillsThem() {
        let s = Setup()
        let closed = s.account("Closed", opening: 0)
        AccountStore.confirm(300, for: closed, month: months(ago: 5), context: s.context)
        AccountStore.confirm(400, for: closed, month: months(ago: 2), context: s.context)
        #expect(AccountStore.gaps(for: closed, through: months(ago: 1)) == [months(ago: 4), months(ago: 3), months(ago: 1)])
        AccountStore.confirm(350, for: closed, month: months(ago: 4), context: s.context)
        #expect(AccountStore.gaps(for: closed, through: months(ago: 1)) == [months(ago: 3), months(ago: 1)])
    }

    @Test func aClosedAccountHasNoGapsAfterItsLastValue() {
        let s = Setup()
        let closed = s.account("Closed", archived: true)
        AccountStore.confirm(300, for: closed, month: months(ago: 5), context: s.context)
        AccountStore.confirm(0, for: closed, month: months(ago: 3), context: s.context)
        #expect(AccountStore.gaps(for: closed, through: months(ago: 1)) == [months(ago: 4)])
    }

    @Test func firstDataMonthIsTheEarliestEnteredOrBooked() {
        let s = Setup()
        let a = s.account("A")
        #expect(AccountStore.firstDataMonth(s.household) == nil)
        AccountStore.confirm(10, for: a, month: months(ago: 8), context: s.context)
        #expect(AccountStore.firstDataMonth(s.household) == months(ago: 8))
    }
}
