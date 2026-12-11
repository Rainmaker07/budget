import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.7.13: cash accounts whose balance transactions don't change.
@Suite("0.7.13")
@MainActor
struct Release0713Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household

        init() {
            household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
        }

        func account(_ name: String, _ kind: AccountKind, opening: Decimal, ignores: Bool = false) -> Account {
            let account = Account(context: context)
            account.name = name
            account.kind = kind
            account.currencyCode = "EUR"
            account.openingBalance = opening.number
            account.balanceIgnoresTransactions = ignores
            account.household = household
            try? context.save()
            return account
        }

        func entry(_ amount: Decimal, _ kind: EntryKind, from: Account, to: Account? = nil) {
            let entry = LedgerEntry(context: context)
            entry.kind = kind
            entry.date = Date.now.addingTimeInterval(-60)
            entry.baseAmount = amount.number
            entry.originalAmount = amount.number
            entry.originalCurrency = "EUR"
            entry.household = household
            entry.account = from
            entry.toAccount = to
            try? context.save()
            AccountStore.invalidateCache()
        }
    }

    @Test func schemaVersion17AddsTheCashSwitch() {
        #expect(TideModel.currentVersion >= 17)
        #expect(TideModel.shared.entitiesByName["Account"]?.attributesByName["balanceIgnoresTransactions"] != nil)
        let v16 = TideModel.history.first { $0.versionIdentifiers == ["16"] }
        #expect(v16?.entitiesByName["Account"]?.attributesByName["balanceIgnoresTransactions"] == nil)
        #expect(v16?.entitiesByName["Pocket"] != nil) // v16 stays as it was
    }

    @Test func cashFollowsTransactionsByDefault() {
        let s = Setup()
        let cash = s.account("Wallet", .cash, opening: 100)
        s.entry(30, .expense, from: cash)
        #expect(cash.transactionsChangeBalance)
        #expect(AccountStore.balance(of: cash) == 70)
    }

    @Test func cashThatIgnoresTransactionsKeepsItsBalance() {
        let s = Setup()
        let main = s.account("Main", .current, opening: 1000)
        let cash = s.account("Wallet", .cash, opening: 100, ignores: true)
        s.entry(30, .expense, from: cash)
        s.entry(50, .transfer, from: main, to: cash) // cash machine
        #expect(!cash.transactionsChangeBalance)
        #expect(AccountStore.balance(of: cash) == 100)
        #expect(AccountStore.balance(of: main) == 950) // the other side still moves
        #expect(!PocketStore.canHavePockets(cash))
    }

    @Test func setBalanceStillWorks() {
        let s = Setup()
        let cash = s.account("Wallet", .cash, opening: 100, ignores: true)
        s.entry(30, .expense, from: cash)
        #expect(AccountStore.setBalance(42, for: cash, context: s.context))
        #expect(AccountStore.balance(of: cash) == 42)
    }

    @Test func onlyCashCanIgnoreTransactions() {
        let s = Setup()
        let main = s.account("Main", .current, opening: 500, ignores: true)
        s.entry(20, .expense, from: main)
        #expect(main.transactionsChangeBalance)
        #expect(AccountStore.balance(of: main) == 480)
    }

    @Test func cashHasItsOwnGroup() {
        #expect(AccountKind.cash.group == "Cash")
        #expect(AccountKind.current.group == "Everyday")
    }
}
