import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.5.7: payments made by someone outside the household.
@Suite("0.5.7")
@MainActor
struct Release057Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household

        init() {
            household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
        }

        func category(_ name: String) -> BudgetCategory {
            let matches = household.categoryList.filter { $0.name == name }
            return matches.first { $0.parent != nil } ?? matches.first!
        }

        func account(_ name: String, _ kind: AccountKind, opening: Decimal = 0, rate: Decimal = 0) -> Account {
            let account = Account(context: context)
            account.name = name
            account.kind = kind
            account.currencyCode = "EUR"
            account.openingBalance = opening.number
            account.interestRate = rate.number
            account.household = household
            try? context.save()
            return account
        }

        @discardableResult
        func entry(_ amount: Decimal, category: String, kind: EntryKind = .expense, from: Account? = nil, to: Account? = nil,
                   paidBy other: String? = nil, date: Date = .now) -> LedgerEntry {
            let entry = LedgerEntry(context: context)
            entry.kind = kind
            entry.date = date
            entry.baseAmount = amount.number
            entry.originalAmount = amount.number
            entry.originalCurrency = "EUR"
            entry.category = self.category(category)
            entry.household = household
            entry.account = from
            entry.toAccount = to
            entry.payer = household.memberList.first
            if let other { OtherPayerStore.mark(entry, paidBy: other) }
            AccountStore.splitDebtPayment(entry)
            try? context.save()
            return entry
        }
    }

    // MARK: - Debts

    @Test func debtPaymentBySomeoneElseLowersTheDebtOnly() {
        let s = Setup()
        let current = s.account("Giro", .current, opening: 2000)
        let loan = s.account("Loan", .loan, opening: -8600, rate: Decimal(string: "5.4")!)
        let gift = s.entry(280, category: "Car loan", kind: .transfer, from: current, to: loan, paidBy: "Mum")

        // Split like your own payments: interest first, the rest pays it off.
        #expect(gift.interestAmount?.decimalValue == Decimal(string: "38.70"))
        #expect(AccountStore.balance(of: loan) == Decimal(string: "-8358.70"))
        // Nothing left your account.
        #expect(gift.account == nil)
        #expect(gift.payer == nil)
        #expect(AccountStore.balance(of: current) == 2000)
        #expect(AccountStore.netWorth(s.household).debts == Decimal(string: "8358.70"))
        // Not your transfers or cash flow.
        #expect(gift.counted == 0)
        #expect(gift.allocations.allSatisfy { $0.amount == 0 })
        #expect(AccountStore.debts(s.household).first?.balance == Decimal(string: "8358.70"))
    }

    @Test func accountSetLaterStillDoesNotLoseMoney() {
        let s = Setup()
        let current = s.account("Giro", .current, opening: 500)
        let expense = s.entry(40, category: "Groceries", paidBy: "Mum")
        expense.account = current // e.g. bulk-edited afterwards
        #expect(AccountStore.balance(of: current) == 500)
    }

    // MARK: - Expenses

    @Test func expenseBySomeoneElseIsNotYourSpending() {
        let s = Setup()
        let current = s.account("Giro", .current, opening: 1000)
        s.entry(30, category: "Groceries", from: current)
        let dinner = s.entry(50, category: "Restaurants", from: current, paidBy: "Alex's dad")
        s.entry(1000, category: "Salary", kind: .income, from: current)

        #expect(dinner.spendingAmount == 0)
        #expect(!dinner.countsFully)
        #expect(dinner.paidByName == "Alex's dad")
        let rates = AccountStore.savingsRates(s.household, context: s.context, months: 1)
        #expect(rates.last?.expenses == 30)
        #expect(rates.last?.income == 1000)
        #expect(AccountStore.balance(of: current) == 1970)
        let totals = MonthTotalsCache.shared.totals(for: MonthKey(date: .now), household: s.household, context: s.context)
        #expect(totals.spending == 30)
    }

    // MARK: - Savings and investments

    @Test func giftIntoSavingsRaisesBalanceAndGoalButNotSavingsTrend() {
        let s = Setup()
        let savings = s.account("Savings", .savings)
        let goal = SavingsGoal(context: s.context)
        goal.name = "Emergency fund"
        goal.kindRaw = GoalKind.save.rawValue
        goal.targetAmount = Decimal(1000).number
        goal.category = s.category("Emergency fund")
        goal.household = s.household
        goal.createdAt = .distantPast
        s.entry(100, category: "Emergency fund", kind: .transfer, to: savings, paidBy: "Grandma")

        #expect(AccountStore.balance(of: savings) == 100)
        #expect(GoalStore.saved(for: goal) == 100)
        #expect(GoalStore.payments(for: goal).count == 1)
        let trend = ReportsStore.savingsTrend(s.household, context: s.context, last: MonthKey(date: .now), count: 1)
        #expect(trend.last?.saved == 0)
        let rates = AccountStore.savingsRates(s.household, context: s.context, months: 1)
        #expect(rates.last?.income == 0)
    }

    @Test func giftIntoInvestmentsIsMoneyPutInNotAGain() {
        let s = Setup()
        let broker = s.account("Broker", .investment)
        let own = s.account("Giro", .current, opening: 1000)
        s.entry(300, category: "ETF portfolio", kind: .transfer, from: own, to: broker)
        s.entry(500, category: "ETF portfolio", kind: .transfer, to: broker, paidBy: "Dad")

        let portfolio = InvestmentStore.portfolio(broker)
        #expect(portfolio.putIn == 800)
        #expect(portfolio.fromOthers == 500)
        #expect(portfolio.cash == 800)
        #expect(portfolio.totalReturn == 0)
        #expect(AccountStore.balance(of: own) == 700)
        let movement = InvestmentStore.cashMovements(broker).first { $0.amount == 500 }
        #expect(movement?.title == "From Dad")
    }

    // MARK: - Names

    @Test func namesCanBeAddedRenamedAndRemoved() {
        let s = Setup()
        #expect(OtherPayerStore.add("  Mum ", to: s.household) == "Mum")
        #expect(OtherPayerStore.add("mum", to: s.household) == "Mum") // once
        OtherPayerStore.add("Dad", to: s.household)
        #expect(OtherPayerStore.names(s.household) == ["Mum", "Dad"])
        #expect(OtherPayerStore.add("   ", to: s.household) == nil)

        let loan = s.account("Loan", .loan, opening: -1000)
        let first = s.entry(100, category: "Car loan", kind: .transfer, to: loan, paidBy: "Mum")
        s.entry(50, category: "Car loan", kind: .transfer, to: loan, paidBy: "Mum")
        s.entry(20, category: "Groceries", paidBy: "Dad")

        OtherPayerStore.rename("Mum", to: "Mom", household: s.household, context: s.context)
        #expect(OtherPayerStore.names(s.household) == ["Mom", "Dad"])
        #expect(first.otherPayer == "Mom")
        #expect(OtherPayerStore.entries(paidBy: "Mom", household: s.household, context: s.context).count == 2)

        let forLoan = OtherPayerStore.totals(for: loan)
        #expect(forLoan.map(\.name) == ["Mom"])
        #expect(forLoan.first?.amount == 150)

        // Taken off the list, their payments stay theirs and still show.
        OtherPayerStore.remove("Dad", from: s.household)
        #expect(OtherPayerStore.names(s.household) == ["Mom"])
        let people = OtherPayerStore.people(s.household, context: s.context)
        #expect(people.map(\.name) == ["Mom", "Dad"])
        #expect(people.last?.amount == 20)
    }

    @Test func markingAndUnmarking() {
        let s = Setup()
        let current = s.account("Giro", .current)
        let entry = s.entry(25, category: "Groceries", from: current)
        entry.countedAmount = Decimal(10).number
        OtherPayerStore.mark(entry, paidBy: "Mum")
        #expect(entry.paidByOther)
        #expect(entry.account == nil)
        #expect(entry.countedAmount == nil)
        #expect(entry.paidByOtherNote.contains("Mum"))
        OtherPayerStore.mark(entry, paidBy: nil)
        #expect(!entry.paidByOther)
        #expect(entry.otherPayer == nil)
        #expect(entry.counted == 25)
    }

    // MARK: - Schema

    @Test func schemaVersion14AddsPaidByOthers() {
        #expect(TideModel.currentVersion >= 14)
        let entry = TideModel.shared.entitiesByName["LedgerEntry"]
        #expect(entry?.attributesByName["paidByOther"] != nil)
        #expect(entry?.attributesByName["otherPayer"]?.isOptional == true)
        #expect(TideModel.shared.entitiesByName["Household"]?.attributesByName["otherPeople"] != nil)
        let v13 = TideModel.history.first { $0.versionIdentifiers.contains("13") }
        #expect(v13 != nil)
        #expect(v13?.entitiesByName["LedgerEntry"]?.attributesByName["paidByOther"] == nil)
    }
}
