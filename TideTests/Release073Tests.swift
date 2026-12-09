import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.7.3: current balances are cached until data changes.
@Suite("0.7.3")
@MainActor
struct Release073Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household

        init() {
            household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
        }

        func account(_ name: String, opening: Decimal) -> Account {
            let account = Account(context: context)
            account.name = name
            account.kind = .current
            account.currencyCode = "EUR"
            account.openingBalance = opening.number
            account.household = household
            try? context.save()
            return account
        }

        @discardableResult
        func expense(_ amount: Decimal, from account: Account, date: Date = .now.addingTimeInterval(-60)) -> LedgerEntry {
            let entry = LedgerEntry(context: context)
            entry.kind = .expense
            entry.date = date
            entry.baseAmount = amount.number
            entry.originalAmount = amount.number
            entry.originalCurrency = "EUR"
            entry.household = household
            entry.account = account
            try? context.save()
            return entry
        }
    }

    @Test func cachedBalanceFollowsSavedChanges() {
        let s = Setup()
        let giro = s.account("Giro", opening: 1000)
        #expect(AccountStore.balance(of: giro) == 1000)
        let coffee = s.expense(4, from: giro)
        #expect(AccountStore.balance(of: giro) == 996)
        coffee.baseAmount = Decimal(10).number
        coffee.originalAmount = Decimal(10).number
        try? s.context.save()
        #expect(AccountStore.balance(of: giro) == 990)
        s.context.delete(coffee)
        try? s.context.save()
        #expect(AccountStore.balance(of: giro) == 1000)
    }

    @Test func unsavedChangesAreNeverServedFromTheCache() {
        let s = Setup()
        let giro = s.account("Giro", opening: 500)
        #expect(AccountStore.balance(of: giro) == 500)
        let entry = LedgerEntry(context: s.context)
        entry.kind = .expense
        entry.date = .now.addingTimeInterval(-60)
        entry.baseAmount = Decimal(20).number
        entry.originalAmount = Decimal(20).number
        entry.originalCurrency = "EUR"
        entry.household = s.household
        entry.account = giro
        #expect(AccountStore.balance(of: giro) == 480)
    }

    @Test func cachedValuesMatchDirectOnes() {
        let s = Setup()
        let giro = s.account("Giro", opening: 2000)
        for day in 1...40 { s.expense(Decimal(day), from: giro, date: .now.addingTimeInterval(Double(-day) * 86_400)) }
        let now = Date.now
        let cached = AccountStore.balance(of: giro)
        let direct = AccountStore.balance(of: giro, at: now.addingTimeInterval(-2))
        #expect(cached == direct)
        let history = AccountStore.balanceHistory(giro)
        let again = AccountStore.balanceHistory(giro)
        #expect(history.map(\.balance) == again.map(\.balance))
        #expect(history.last?.balance == cached)
    }

    @Test func netWorthHistoryMatchesDirectNetWorth() {
        let s = Setup()
        let giro = s.account("Giro", opening: 1500)
        let savings = s.account("Savings", opening: 300)
        for day in 1...60 {
            s.expense(Decimal(day), from: day % 2 == 0 ? giro : savings, date: .now.addingTimeInterval(Double(-day) * 86_400))
        }
        let history = AccountStore.netWorthHistory(s.household, months: 6)
        #expect(history.count == 6)
        #expect(history.last?.worth.total == AccountStore.netWorth(s.household).total)
        // A past month-end worked out the long way gives the same figure.
        let monthEnd = MonthKey(date: .now).previous.next.firstDay().addingTimeInterval(-1)
        let direct = AccountStore.netWorth(s.household, at: monthEnd)
        #expect(history[history.count - 2].worth.total == direct.total)
    }

    @Test func settingTheBalanceMovesTheStartingPoint() {
        let s = Setup()
        let giro = s.account("Giro", opening: 100)
        s.expense(30, from: giro)
        #expect(AccountStore.balance(of: giro) == 70)
        #expect(AccountStore.setBalance(500, for: giro, context: s.context))
        #expect(AccountStore.balance(of: giro) == 500)
        #expect(giro.opening == 530)

        // With a confirmed month-end, that figure moves instead.
        let last = MonthKey(date: .now).previous
        AccountStore.confirm(200, for: giro, month: last, context: s.context)
        s.expense(20, from: giro)
        let before = AccountStore.balance(of: giro)
        #expect(AccountStore.setBalance(before + 1000, for: giro, context: s.context))
        #expect(AccountStore.balance(of: giro) == before + 1000)
        #expect(AccountStore.snapshot(for: giro, month: last)?.balance?.decimalValue == 1200)
    }
}
