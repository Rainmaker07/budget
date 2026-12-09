import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.6.5: balance after each transaction.
@Suite("0.6.5")
@MainActor
struct Release0605Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household

        init() { household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext) }

        func account(_ name: String, _ kind: AccountKind, opening: Decimal = 0) -> Account {
            let account = Account(context: context)
            account.name = name
            account.kind = kind
            account.currencyCode = "EUR"
            account.openingBalance = opening.number
            account.household = household
            try? context.save()
            return account
        }

        func entry(_ kind: EntryKind, _ amount: Decimal, daysAgo: Int, on account: Account, to other: Account? = nil) {
            let entry = LedgerEntry(context: context)
            entry.kind = kind
            entry.date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now)
            entry.baseAmount = amount.number
            entry.originalAmount = amount.number
            entry.originalCurrency = "EUR"
            entry.household = household
            entry.account = account
            entry.toAccount = other
            try? context.save()
        }
    }

    @Test func trailEndsAtTheBalanceAndStepsByEachTransaction() {
        let s = Setup()
        let current = s.account("Current", .current, opening: 100)
        let savings = s.account("Savings", .savings)
        s.entry(.income, 500, daysAgo: 20, on: current)
        s.entry(.expense, 80, daysAgo: 10, on: current)
        s.entry(.transfer, 200, daysAgo: 5, on: current, to: savings)

        let trail = AccountStore.balanceTrail(of: current)
        #expect(trail.count == 3)
        #expect(trail.map(\.change) == [500, -80, -200])
        #expect(trail.map(\.balance) == [600, 520, 320])
        #expect(trail.last?.balance == AccountStore.balance(of: current))

        let other = AccountStore.balanceTrail(of: savings)
        #expect(other.map(\.balance) == [200])
    }

    @Test func accountTransactionLimitDefaultsToFifteen() {
        UserDefaults.standard.removeObject(forKey: "settings.accountTransactions")
        #expect(AppSettings.accountTransactionLimit == 15)
        AppSettings.accountTransactionLimit = 25
        #expect(AppSettings.accountTransactionLimit == 25)
        UserDefaults.standard.removeObject(forKey: "settings.accountTransactions")
    }
}
