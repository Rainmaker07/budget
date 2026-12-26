import CoreData
import SwiftUI
import TideKit

/// "You could set aside …": worked out from what you kept in past months and
/// what your goals need. A suggestion only: nothing moves until you plan it
/// (which sets this month's budget for the goal's category) or ignore it.
struct SavingsSuggestionCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @AppStorage(SettingsKey.savingsSuggestionIgnored) private var ignoredMonth = ""
    @State private var suggestion: SavingsSuggester.Suggestion?
    @State private var goalsByID: [String: SavingsGoal] = [:]

    var body: some View {
        Group {
            if let suggestion, ignoredMonth != model.month.id, model.month == MonthKey(date: .now) {
                card(suggestion)
            }
        }
        .task(id: model.dataVersion) { reload() }
    }

    private func card(_ s: SavingsSuggester.Suggestion) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Savings suggestion", systemImage: "lightbulb.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TidePalette.accent(for: .calm))
                Text("You keep about \(model.money(s.averageKept).formatted(cents: false)) a month (last \(s.basedOnMonths) months). You could set aside \(model.money(s.total).formatted(cents: false)) and still have a cushion.")
                    .font(.subheadline)
                ForEach(s.shares) { share in
                    HStack {
                        Text(share.name)
                        Spacer()
                        Text(model.money(share.amount).formatted(cents: false)).monospacedDigit()
                        if let goal = goalsByID[share.id], let category = goal.category {
                            if isPlanned(share.amount, category) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(TidePalette.income)
                            } else {
                                Button("Plan it") { plan(share.amount, category) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                    }
                    .font(.subheadline)
                }
                if s.leftover > 0 {
                    Text(s.shares.isEmpty ? "Add a goal with a date to see where it could go."
                                          : "\(model.money(s.leftover).formatted(cents: false)) left after your goals.")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                Text("Planning it sets this month's budget for the goal's category. Tides never moves money for you.")
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
                HStack {
                    Spacer()
                    Button("Ignore this month") { ignoredMonth = model.month.id }
                        .font(.footnote)
                        .buttonStyle(.plain)
                        .foregroundStyle(TidePalette.secondaryText)
                        .contentShape(.rect)
                }
            }
        }
    }

    private func isPlanned(_ amount: Decimal, _ category: BudgetCategory) -> Bool {
        (BudgetStore.budget(for: category, month: model.month, context: context)?.amount?.decimalValue ?? 0) >= amount
    }

    private func plan(_ amount: Decimal, _ category: BudgetCategory) {
        let existing = BudgetStore.budget(for: category, month: model.month, context: context)
        BudgetStore.setBudget(amount, rollsOver: existing?.rollsOver ?? false, for: category, month: model.month, context: context)
    }

    private func reload() {
        let household = model.household
        let flows = ReportsStore.monthlyFlow(household, context: context, last: MonthKey(date: .now).previous, count: 6)
        let kept = flows.drop(while: { $0.income == 0 && $0.spending == 0 }).map(\.net)
        var byID: [String: SavingsGoal] = [:]
        var needs: [SavingsSuggester.GoalNeed] = []
        for goal in household.goalList where goal.kind != .netWorth {
            let progress = GoalStore.progress(for: goal)
            guard let needed = progress.monthlyNeeded(from: .now) else { continue }
            let id = goal.objectID.uriRepresentation().absoluteString
            byID[id] = goal
            needs.append(.init(id: id, name: goal.displayName, monthlyNeeded: needed))
        }
        goalsByID = byID
        suggestion = SavingsSuggester.suggest(monthlyKept: Array(kept), goals: needs)
    }
}
