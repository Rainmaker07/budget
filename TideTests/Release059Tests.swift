import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.5.9: planned income, the Income report and net worth ahead.
@Suite("0.5.9")
@MainActor
struct Release059Tests {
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

        @discardableResult
        func entry(_ amount: Decimal, category: String, kind: EntryKind, date: Date = .now) -> LedgerEntry {
            let entry = LedgerEntry(context: context)
            entry.kind = kind
            entry.date = date
            entry.baseAmount = amount.number
            entry.originalAmount = amount.number
            entry.originalCurrency = "EUR"
            entry.category = self.category(category)
            entry.household = household
            entry.payer = household.memberList.first
            try? context.save()
            return entry
        }
    }

    @Test func incomeCanBePlanned() {
        let s = Setup()
        let salary = s.category("Salary")
        #expect(BudgetStore.plannableCategories(s.household).contains(salary))
        #expect(!BudgetStore.budgetableCategories(s.household).contains(salary)) // not for Move money
    }

    @Test func everyEuroAssignsPlannedIncomeStillToCome() {
        let s = Setup()
        s.household.budgetMode = .everyDollar
        let month = MonthKey(date: .now)
        s.entry(1000, category: "Salary", kind: .income)
        BudgetStore.setBudget(3000, rollsOver: false, for: s.category("Salary"), month: month, context: s.context)
        BudgetStore.setBudget(2500, rollsOver: false, for: s.category("Groceries"), month: month, context: s.context)

        let snapshot = MonthSnapshot.build(for: month, household: s.household, context: s.context)
        #expect(snapshot.summary.incomeReceived == 1000)
        #expect(snapshot.summary.incomePlanned == 3000)
        #expect(snapshot.summary.incomeExpected == 2000)
        #expect(snapshot.summary.headline == 500)          // 1000 + 2000 − 2500
        #expect(snapshot.summary.totalAssigned == 2500)     // income budgets aren't assigned money
        #expect(snapshot.lines[s.category("Salary").objectID]?.actual == 1000)
    }

    @Test func plannedIncomeThatNeverCameDoesntCountAfterTheMonth() {
        let s = Setup()
        s.household.budgetMode = .everyDollar
        let last = MonthKey(date: .now).previous
        BudgetStore.setBudget(3000, rollsOver: false, for: s.category("Salary"), month: last, context: s.context)
        let snapshot = MonthSnapshot.build(for: last, household: s.household, context: s.context)
        #expect(snapshot.summary.incomePlanned == 3000)
        #expect(snapshot.summary.incomeExpected == 0)
        #expect(snapshot.summary.headline == 0)
        // Nor in the next month's carry-in.
        #expect(MonthSnapshot.build(for: last.next, household: s.household, context: s.context).summary.headline == 0)
    }

    @Test func recurringIncomeSuggestsThePlan() {
        let s = Setup()
        let target = MonthKey(date: .now).next
        let start = Calendar.current.date(byAdding: .day, value: 4, to: MonthKey(date: .now).adding(months: -2).firstDay())!
        func rule(_ name: String, _ amount: Decimal, category: String, kind: EntryKind, paused: Bool = false) {
            let rule = RecurringRule(context: s.context)
            rule.name = name
            rule.kind = kind
            rule.amount = amount.number
            rule.cadence = .monthly
            rule.interval = 1
            rule.startDate = start
            rule.isPaused = paused
            rule.category = s.category(category)
            rule.household = s.household
        }
        rule("Salary", 3200, category: "Salary", kind: .income)
        rule("Old job", 900, category: "Salary", kind: .income, paused: true)
        rule("Rent", 1100, category: "Groceries", kind: .expense)
        try? s.context.save()
        #expect(RecurringStore.monthlyAmount(for: s.category("Salary"), in: target, context: s.context) == 3200)
    }

    @Test func incomeReportShowsReceivedAndPlanned() {
        let s = Setup()
        let month = MonthKey(date: .now)
        s.entry(1200, category: "Salary", kind: .income)
        s.entry(300, category: "Salary", kind: .income)
        s.entry(80, category: "Groceries", kind: .expense)
        BudgetStore.setBudget(2000, rollsOver: false, for: s.category("Salary"), month: month, context: s.context)

        let rows = IncomeReport.months(s.household, context: s.context, last: month, count: 3)
        #expect(rows.count == 3)
        #expect(rows.last?.received == 1500)
        #expect(rows.last?.planned == 2000)

        let detail = IncomeReport.detail(s.household, context: s.context, month: month)
        #expect(detail.received == 1500)
        #expect(detail.planned == 2000)
        #expect(detail.categories.first?.category == s.category("Salary"))
        #expect(detail.sources.reduce(0) { $0 + $1.count } == 2)
    }

    @Test func projectionWithoutHistoryIsFlat() {
        let s = Setup()
        let result = ProjectionData.projection(s.household, context: s.context, current: 1000, months: 12)
        #expect(result.basedOnMonths == 0)
        #expect(result.end?.expected == 1000)
    }
}
