import CoreData
import TideKit

/// Goal progress: a starting amount plus money moved into the goal's
/// category since the goal was created, minus money moved back out.
@MainActor
enum GoalStore {
    static func progress(for goal: SavingsGoal, now: Date = .now) -> GoalProgress {
        GoalProgress(target: target(for: goal), saved: saved(for: goal),
                     start: goal.createdAt ?? now, deadline: goal.targetDate)
    }

    /// For emergency funds with a number of months, the target follows your
    /// average monthly spending; otherwise it's the amount you set.
    static func target(for goal: SavingsGoal) -> Decimal {
        if goal.kind == .emergency, goal.targetMonths > 0, let household = goal.household,
           let context = goal.managedObjectContext {
            let monthly = averageMonthlyExpenses(household, context: context)
            if monthly > 0 { return (monthly * Decimal(Int(goal.targetMonths))).rounded(scale: -2, mode: .up) }
        }
        return goal.target
    }

    static func saved(for goal: SavingsGoal) -> Decimal {
        // Net worth milestones track your current net worth.
        if goal.kind == .netWorth, let household = goal.household {
            return AccountStore.netWorth(household).total
        }
        guard goal.category != nil else { return goal.saved }
        return max(0, movements(for: goal).reduce(goal.saved) { $0 + $1.amount })
    }

    /// Money moved into the goal's category, and back out of it (negative),
    /// since the goal was created, newest first.
    static func payments(for goal: SavingsGoal) -> [(entry: LedgerEntry, amount: Decimal)] {
        guard goal.kind != .netWorth else { return [] }
        return movements(for: goal).sorted { ($0.entry.date ?? .distantPast) > ($1.entry.date ?? .distantPast) }
    }

    private static func movements(for goal: SavingsGoal) -> [(entry: LedgerEntry, amount: Decimal)] {
        guard let category = goal.category else { return [] }
        let since = goal.createdAt ?? .distantPast
        let ids = Set(category.subtree.map(\.objectID))
        var entries = Set(category.subtree.flatMap { node in
            ((node.entries as? Set<LedgerEntry>) ?? []).map { $0 } + ((node.splits as? Set<EntrySplit>) ?? []).compactMap(\.entry)
        })
        // Money taken out has no category of its own: it's found on the
        // accounts that belong to the goal's category.
        for node in category.subtree {
            for account in (node.accounts as? Set<Account>) ?? [] {
                for source in [account] + Array((account.cards as? Set<Account>) ?? []) {
                    entries.formUnion((source.entries as? Set<LedgerEntry>) ?? [])
                }
            }
        }
        return entries.compactMap { entry -> (entry: LedgerEntry, amount: Decimal)? in
            guard !entry.isPending, entry.kind == .transfer, let date = entry.date, date >= since else { return nil }
            let amount: Decimal
            if let source = entry.withdrawalCategory {
                amount = ids.contains(source.objectID) ? -entry.base : 0
            } else {
                amount = entry.fullAllocations.filter { $0.category.map { ids.contains($0.objectID) } ?? false }
                    .reduce(Decimal(0)) { $0 + $1.amount }
            }
            return amount == 0 ? nil : (entry, amount)
        }
    }

    /// Average monthly expenses over the last 3 full months (falls back to
    /// this month so far if there's no history yet).
    static func averageMonthlyExpenses(_ household: Household, context: NSManagedObjectContext, now: Date = .now) -> Decimal {
        let month = MonthKey(date: now)
        let history = BudgetStore.monthlyActuals(before: month, months: 3, household: household, context: context)
        let expenseIDs = Set(household.categoryList.filter { $0.kind == .expense }.map(\.objectID))
        let totals = (1...3).map { offset -> Decimal in
            (history[month.adding(months: -offset)] ?? [:])
                .filter { expenseIDs.contains($0.key) }
                .reduce(Decimal(0)) { $0 + $1.value }
        }
        let nonEmpty = totals.filter { $0 > 0 }
        if !nonEmpty.isEmpty { return BudgetSuggestion.average(nonEmpty) }
        let current = BudgetStore.monthlyActuals(before: month.next, months: 1, household: household, context: context)[month] ?? [:]
        return current.filter { expenseIDs.contains($0.key) }.reduce(Decimal(0)) { $0 + $1.value }
    }
}
