import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.5.12: transfers back out of savings need no category and lower "saved".
@Suite("0.5.12")
@MainActor
struct Release0512Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household

        init() { household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext) }

        func savingsCategory() -> BudgetCategory {
            household.categoryList.first { $0.kind == .savings && $0.parent != nil }
                ?? household.categoryList.first { $0.kind == .savings }!
        }

        func account(_ name: String, _ kind: AccountKind, category: BudgetCategory? = nil) -> Account {
            let account = Account(context: context)
            account.name = name
            account.kind = kind
            account.currencyCode = "EUR"
            account.household = household
            account.category = category
            try? context.save()
            return account
        }

        func transfer(_ amount: Decimal, from: Account, to: Account, category: BudgetCategory? = nil) -> LedgerEntry {
            let entry = LedgerEntry(context: context)
            entry.kind = .transfer
            entry.date = .now
            entry.baseAmount = amount.number
            entry.originalAmount = amount.number
            entry.originalCurrency = "EUR"
            entry.household = household
            entry.account = from
            entry.toAccount = to
            entry.category = category
            try? context.save()
            return entry
        }
    }

    @Test func withdrawalFromSavingsLowersTheCategory() {
        let s = Setup()
        let saved = s.savingsCategory()
        let savings = s.account("Savings", .savings, category: saved)
        let current = s.account("Current", .current)

        let into = s.transfer(300, from: current, to: savings, category: saved)
        let out = s.transfer(120, from: savings, to: current)

        #expect(into.withdrawalCategory == nil)
        #expect(into.allocations.first?.amount == 300)
        #expect(out.withdrawalCategory == saved)
        #expect(out.allocations.count == 1)
        #expect(out.allocations.first?.category == saved)
        #expect(out.allocations.first?.amount == -120)

        let snapshot = MonthSnapshot.build(for: MonthKey(date: .now), household: s.household, context: s.context)
        #expect(snapshot.summary.totalTransferred == 180)  // 300 − 120
    }

    @Test func movesThatAreNotWithdrawalsStayNeutral() {
        let s = Setup()
        let saved = s.savingsCategory()
        let savings = s.account("Savings", .savings, category: saved)
        let other = s.account("More savings", .savings, category: saved)
        let current = s.account("Current", .current)
        let unlinked = s.account("Cash", .cash)

        #expect(s.transfer(50, from: current, to: unlinked).withdrawalCategory == nil)   // source has no category
        #expect(s.transfer(50, from: savings, to: other).withdrawalCategory == nil)     // same category
        #expect(s.transfer(50, from: savings, to: savings).withdrawalCategory == nil)   // inside one account
    }

    @Test func aTransferCanBeSavedWithoutACategory() {
        let s = Setup()
        let savings = s.account("Savings", .savings, category: s.savingsCategory())
        let current = s.account("Current", .current)
        let entry = s.transfer(40, from: savings, to: current)
        #expect(entry.category == nil)
        #expect(entry.title == "Transfer")
        #expect(AccountStore.flow(of: entry, for: current) == 40)
        #expect(AccountStore.flow(of: entry, for: savings) == -40)
    }
}
