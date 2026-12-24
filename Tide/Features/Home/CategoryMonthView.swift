import Charts
import CoreData
import SwiftUI
import TideKit

/// One category in one month: budget, spent and left, roll-over, a 6-month
/// history, subcategories, and every transaction (split parts included).
struct CategoryMonthView: View {
    @ObservedObject var category: BudgetCategory
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var editingBudget = false
    @State private var memo = Memo()

    var body: some View {
        let month = model.month
        let key = "\(month.id)|\(model.dataVersion)|\(DataStamp.value)"
        let line = CategoryMonth.line(for: category, in: model.snapshot)
        let parts = memo("parts", key) { CategoryMonth.parts(of: category, in: month, household: model.household, context: context) }
        let history = memo("history", key) {
            CategoryMonth.history(of: category, ending: month, household: model.household, context: context)
        }
        let children = category.allChildren.filter { !$0.isHidden || (model.snapshot.lines[$0.objectID]?.actual ?? 0) > 0 }
        let color = TidePalette.status(line.status, base: category.color)

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Button { model.month = month.previous } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.glass)
                        .accessibilityLabel("Previous month")
                    Spacer()
                    Text(month.labelDate().formatted(.dateTime.month(.wide).year())).font(.headline)
                    Spacer()
                    Button { model.month = month.next } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(.glass)
                        .accessibilityLabel("Next month")
                }

                GlassCard {
                    HStack(spacing: 18) {
                        ZStack {
                            ProgressRing(progress: line.progress, color: color, lineWidth: 10)
                            IconBadge(systemName: category.symbol, color: category.color, size: 40)
                        }
                        .frame(width: 96, height: 96)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(model.money(line.actual).formatted(cents: false)) \(category.kind == .expense ? "spent" : "moved")")
                                .font(.tideNumber(24, weight: .bold))
                            if line.isBudgeted {
                                Text("of \(model.money(line.available).formatted(cents: false))")
                                    .foregroundStyle(TidePalette.secondaryText)
                                Text(line.remaining >= 0 ? "\(model.money(line.remaining).formatted(cents: false)) left"
                                                         : "\(model.money(-line.remaining).formatted(cents: false)) over")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(line.remaining >= 0 ? TidePalette.income : TidePalette.accent(for: .over))
                            } else {
                                Text("No budget for \(category.displayName)")
                                    .foregroundStyle(TidePalette.secondaryText)
                            }
                            if line.carryover != 0 {
                                Text("\(model.money(line.carryover).formatted(cents: false, signed: true)) carried in from \(month.previous.labelDate().formatted(.dateTime.month(.wide)))")
                                    .font(.caption)
                                    .foregroundStyle(TidePalette.secondaryText)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }

                Button {
                    editingBudget = true
                } label: {
                    Label(line.budgeted > 0 ? "Edit budget" : "Set budget", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)

                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Last 6 months").font(.headline)
                        Chart {
                            ForEach(history, id: \.month) { item in
                                BarMark(x: .value("Month", item.month.labelDate(), unit: .month), y: .value("Spent", item.actual.doubleValue))
                                    .foregroundStyle(item.budget > 0 && item.actual > item.budget ? TidePalette.accent(for: .over) : category.color)
                                    .cornerRadius(3)
                                if item.budget > 0 {
                                    RuleMark(xStart: .value("Start", item.month.labelDate(), unit: .month),
                                             xEnd: .value("End", item.month.next.labelDate(), unit: .month),
                                             y: .value("Budget", item.budget.doubleValue))
                                        .foregroundStyle(Color.primary.opacity(0.6))
                                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [3, 2]))
                                }
                            }
                        }
                        .chartXAxis {
                            AxisMarks(values: .stride(by: .month)) { _ in
                                AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
                            }
                        }
                        .frame(height: 130)
                    }
                }

                if !children.isEmpty {
                    SectionHeader(title: "Subcategories", detail: nil)
                    GlassCard(padding: 4) {
                        VStack(spacing: 0) {
                            ForEach(children, id: \.objectID) { child in
                                let childLine = CategoryMonth.line(for: child, in: model.snapshot)
                                NavigationLink {
                                    CategoryMonthView(category: child)
                                } label: {
                                    HStack(spacing: 10) {
                                        IconBadge(systemName: child.symbol, color: child.color, size: 28)
                                        Text(child.displayName).font(.subheadline.weight(.semibold))
                                        Spacer()
                                        VStack(alignment: .trailing, spacing: 1) {
                                            Text(model.money(childLine.actual).formatted(cents: false)).font(.subheadline).monospacedDigit()
                                            if childLine.isBudgeted {
                                                Text("of \(model.money(childLine.available).formatted(cents: false))")
                                                    .font(.caption2).foregroundStyle(TidePalette.secondaryText)
                                            }
                                        }
                                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                SectionHeader(title: "Transactions", detail: "\(parts.count)")
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        if parts.isEmpty {
                            Text("Nothing in \(category.displayName) this month.")
                                .font(.subheadline).foregroundStyle(TidePalette.secondaryText).padding(14)
                        }
                        ForEach(parts, id: \.entry.objectID) { part in
                            NavigationLink {
                                EntryDetailView(entry: part.entry)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    EntryRow(entry: part.entry, showsDate: true)
                                    if part.entry.isSplit {
                                        Text("\(model.money(part.amount).formatted()) of \(model.money(part.entry.base).formatted()) in \(category.displayName)")
                                            .font(.caption)
                                            .foregroundStyle(TidePalette.secondaryText)
                                            .padding(.leading, 56)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .tideBackground(model.snapshot.summary.health)
        .navigationTitle(category.displayName)
        .inlineTitle()
        .sheet(isPresented: $editingBudget) {
            BudgetEditorView(category: category, month: month)
        }
    }
}

/// The numbers behind the category page.
@MainActor
enum CategoryMonth {
    /// The category's line with its subcategories rolled in.
    static func line(for category: BudgetCategory, in snapshot: MonthSnapshot) -> CategoryBudgetLine {
        let lines = category.subtree.compactMap { snapshot.lines[$0.objectID] }
        return CategoryBudgetLine(kind: category.kind,
                                  budgeted: lines.reduce(Decimal(0)) { $0 + $1.budgeted },
                                  actual: lines.reduce(Decimal(0)) { $0 + $1.actual },
                                  carryover: lines.reduce(Decimal(0)) { $0 + $1.carryover })
    }

    /// Transactions in the month with the amount that falls in the category
    /// (a split counts only its part), newest first.
    static func parts(of category: BudgetCategory, in month: MonthKey, household: Household,
                      context: NSManagedObjectContext) -> [(entry: LedgerEntry, amount: Decimal)] {
        let ids = Set(category.subtree.map(\.objectID))
        let range = month.interval()
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = LedgerEntry.visible(NSPredicate(format: "household == %@ AND isPending == NO AND date >= %@ AND date < %@",
                                                            household, range.start as NSDate, range.end as NSDate))
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        return ((try? context.fetch(request)) ?? []).compactMap { entry in
            let amount = entry.allocations.filter { $0.category.map { ids.contains($0.objectID) } ?? false }
                .reduce(Decimal(0)) { $0 + $1.amount }
            return amount != 0 ? (entry, amount) : nil
        }
    }

    /// Spent and budget for the 6 months ending with `month`.
    static func history(of category: BudgetCategory, ending month: MonthKey, household: Household,
                        context: NSManagedObjectContext) -> [(month: MonthKey, actual: Decimal, budget: Decimal)] {
        let ids = category.subtree.map(\.objectID)
        let actuals = BudgetStore.monthlyActuals(before: month.next, months: 6, household: household, context: context)
        return (0..<6).map { offset in
            let key = month.adding(months: offset - 5)
            let budgets = BudgetStore.budgets(for: key, in: household, context: context)
            let budget = budgets.filter { $0.category.map { ids.contains($0.objectID) } ?? false }.reduce(Decimal(0)) { $0 + $1.value }
            let actual = ids.reduce(Decimal(0)) { $0 + (actuals[key]?[$1] ?? 0) }
            return (key, actual, budget)
        }
    }
}
