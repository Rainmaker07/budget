import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.20.0: totals that add up.
@Suite("0.20.0")
@MainActor
struct Release0200Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household

        init() {
            household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
        }

        func account(_ name: String, opening: Decimal = 0) -> Account {
            let account = Account(context: context)
            account.name = name
            account.kind = .current
            account.currencyCode = "EUR"
            account.openingBalance = opening.number
            account.household = household
            try? context.save()
            return account
        }

        func category(_ name: String) -> BudgetCategory {
            CategoryStore.create(name: name, kind: .expense, icon: "tag.fill", colorName: "teal",
                                 parent: nil, household: household, context: context)
        }

        @discardableResult
        func entry(_ amount: Decimal, _ kind: EntryKind = .expense, on date: Date = .now.addingTimeInterval(-3600),
                   in account: Account) -> LedgerEntry {
            let entry = LedgerEntry(context: context)
            entry.kind = kind
            entry.date = date
            entry.baseAmount = amount.number
            entry.originalAmount = amount.number
            entry.originalCurrency = "EUR"
            entry.account = account
            entry.household = household
            try? context.save()
            return entry
        }
    }

    @Test func aClosedAccountStaysInPastNetWorth() {
        let s = Setup()
        let account = s.account("Old", opening: 500)
        let lastMonth = Date.now.addingTimeInterval(-40 * 86_400)
        account.isArchived = true
        account.closedAt = .now
        try? s.context.save()
        #expect(AccountStore.netWorth(s.household, at: lastMonth).total == 500)
        #expect(AccountStore.netWorth(s.household).total == 0)
    }

    @Test func somethingDatedLaterTodayIsInTheBalance() throws {
        let s = Setup()
        let account = s.account("Current", opening: 100)
        let later = try #require(Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: .now))
        s.entry(30, on: later, in: account)
        #expect(AccountStore.balance(of: account) == 70)
    }

    @Test func aSettlementFollowsAChangedExpense() {
        let s = Setup()
        let account = s.account("Current")
        let expense = s.entry(50, in: account)
        let refund = s.entry(50, .income, in: account)
        ReimbursementStore.settle([expense], with: refund)
        expense.baseAmount = Decimal(80).number
        ReimbursementStore.resettle(expense)
        #expect(expense.counted == 30)
        #expect(refund.counted == 0)
    }

    @Test func mergingCategoriesAddsUpTheirBudgets() {
        let s = Setup()
        let from = s.category("Copy"), into = s.category("Food")
        let month = MonthKey(date: .now)
        BudgetStore.setBudget(20, rollsOver: false, for: from, month: month, context: s.context)
        BudgetStore.setBudget(100, rollsOver: false, for: into, month: month, context: s.context)
        CategoryStore.delete(from, movingTransactionsTo: into, mergingBudgets: true, context: s.context)
        #expect(BudgetStore.budget(for: into, month: month, context: s.context)?.value == 120)
    }
}
