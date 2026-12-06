import Charts
import CoreData
import SwiftUI
import TideKit

/// Income per month: received, planned (Plan → Income) and the difference,
/// with each month opening its own summary (0.5.9).
struct IncomeReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var months = 12

    var body: some View {
        let household = model.household
        let current = MonthKey(date: .now)
        let rows = IncomeReport.months(household, context: context, last: current, count: months)
        let complete = rows.filter { $0.month < current && $0.received > 0 }
        let average = complete.isEmpty ? Decimal(0) : complete.reduce(Decimal(0)) { $0 + $1.received } / Decimal(complete.count)
        let year = Calendar.current.component(.year, from: .now)
        let yearToDate = IncomeReport.months(household, context: context, last: current,
                                             count: Calendar.current.component(.month, from: .now))
            .filter { Calendar.current.component(.year, from: $0.month.firstDay()) == year }
            .reduce(Decimal(0)) { $0 + $1.received }

        ReportPage(title: "Income", document: nil) {
            Picker("Months", selection: $months) {
                Text("6 months").tag(6)
                Text("12 months").tag(12)
                Text("24 months").tag(24)
            }
            .pickerStyle(.segmented)

            GlassCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) {
                        stat("This month", rows.last?.received ?? 0)
                        stat("Average", average)
                        stat("\(String(year)) so far", yearToDate)
                    }
                    IncomeBars(rows: rows, highlighted: current)
                    HStack(spacing: 14) {
                        Label("Received", systemImage: "square.fill").foregroundStyle(TidePalette.income)
                        Label("Planned", systemImage: "circle.fill").foregroundStyle(TidePalette.secondaryText)
                    }
                    .font(.caption)
                    .labelStyle(.titleAndIcon)
                }
            }

            SectionHeader(title: "Months", detail: nil)
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.reversed().enumerated()), id: \.element.month) { index, row in
                        if index > 0 { Divider().padding(.leading, 12) }
                        NavigationLink {
                            IncomeMonthView(month: row.month)
                        } label: {
                            monthRow(row, isCurrent: row.month == current)
                                .padding(12)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Text("Planned income comes from Plan → Income. The average leaves out this month and months without income.")
                .font(.caption)
                .foregroundStyle(TidePalette.secondaryText)
        }
    }

    private func stat(_ title: String, _ value: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(TidePalette.secondaryText)
            Text(model.money(value).formatted(cents: false))
                .font(.headline)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func monthRow(_ row: IncomeReport.Month, isCurrent: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.month.firstDay().formatted(.dateTime.month(.wide).year()))
                    .font(.subheadline.weight(.semibold))
                if row.planned > 0 {
                    Text("\(model.money(row.planned).formatted(cents: false)) planned")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(model.money(row.received).formatted(cents: false))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(TidePalette.income)
                if row.planned > 0 {
                    let difference = row.received - row.planned
                    Text(difference >= 0
                         ? "\(model.money(difference).formatted(cents: false, signed: true)) vs. plan"
                         : isCurrent ? "\(model.money(-difference).formatted(cents: false)) to come"
                         : "\(model.money(difference).formatted(cents: false, signed: true)) vs. plan")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(difference < 0 && !isCurrent ? TidePalette.accent(for: .over) : TidePalette.secondaryText)
                }
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
    }
}

/// Received income as bars, planned income as dots.
struct IncomeBars: View {
    var rows: [IncomeReport.Month]
    var highlighted: MonthKey?
    var height: CGFloat = 160

    var body: some View {
        Chart {
            ForEach(rows, id: \.month) { row in
                BarMark(x: .value("Month", row.month.firstDay(), unit: .month),
                        y: .value("Received", row.received.doubleValue))
                    .foregroundStyle(TidePalette.income.opacity(highlighted == nil || row.month == highlighted ? 1 : 0.55))
                    .cornerRadius(4)
                if row.planned > 0 {
                    PointMark(x: .value("Month", row.month.firstDay(), unit: .month),
                              y: .value("Planned", row.planned.doubleValue))
                        .foregroundStyle(TidePalette.secondaryText)
                        .symbolSize(30)
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { _ in
                AxisValueLabel(format: .dateTime.month(.narrow))
            }
        }
        .frame(height: height)
        .accessibilityLabel("Income per month")
    }
}

/// One month's income: received vs. planned, by category and by source.
struct IncomeMonthView: View {
    let month: MonthKey
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        let household = model.household
        let detail = IncomeReport.detail(household, context: context, month: month)
        let previous = IncomeReport.months(household, context: context, last: month.previous, count: 1).first?.received ?? 0
        let isCurrent = month == MonthKey(date: .now)
        let stillToCome = isCurrent ? RecurringStore.upcomingIncome(in: month, household: household, context: context) : 0

        ReportPage(title: month.firstDay().formatted(.dateTime.month(.wide).year()), document: nil) {
            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Received")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TidePalette.secondaryText)
                    AmountText(money: Money(detail.received, model.currency), cents: false)
                        .font(.tideNumber(40, weight: .bold))
                        .foregroundStyle(TidePalette.income)
                    if detail.planned > 0 {
                        ProgressCapsule(progress: min((detail.received / detail.planned).doubleValue, 1), color: TidePalette.income)
                        Text("\(model.money(detail.planned).formatted(cents: false)) planned · "
                             + (detail.received >= detail.planned
                                ? "\(model.money(detail.received - detail.planned).formatted(cents: false)) more"
                                : "\(model.money(detail.planned - detail.received).formatted(cents: false)) \(isCurrent ? "to come" : "less")"))
                            .font(.footnote)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    if previous > 0 {
                        Text("\(model.money(detail.received - previous).formatted(cents: false, signed: true)) vs. \(month.previous.firstDay().formatted(.dateTime.month(.wide)))")
                            .font(.footnote)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    if stillToCome > 0 {
                        Text("\(model.money(stillToCome).formatted(cents: false)) more expected from recurring income")
                            .font(.footnote)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !detail.categories.isEmpty {
                SectionHeader(title: "By category", detail: nil)
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(Array(detail.categories.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { Divider().padding(.leading, 52) }
                            HStack(spacing: 12) {
                                IconBadge(systemName: row.category.symbol, color: row.category.color, size: 30)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.category.displayName).font(.subheadline.weight(.medium))
                                    Text(row.planned > 0
                                         ? "\(model.money(row.planned).formatted(cents: false)) planned · \(share(row.received, of: detail.received))"
                                         : share(row.received, of: detail.received))
                                        .font(.caption)
                                        .foregroundStyle(TidePalette.secondaryText)
                                }
                                Spacer()
                                Text(model.money(row.received).formatted(cents: false))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                            }
                            .padding(12)
                        }
                    }
                }
            }

            if !detail.sources.isEmpty {
                SectionHeader(title: "From", detail: nil)
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(Array(detail.sources.enumerated()), id: \.element.name) { index, source in
                            if index > 0 { Divider().padding(.leading, 12) }
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                    Text(source.count == 1 ? "1 payment" : "\(source.count) payments")
                                        .font(.caption)
                                        .foregroundStyle(TidePalette.secondaryText)
                                }
                                Spacer()
                                Text(model.money(source.amount).formatted(cents: false))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                            }
                            .padding(12)
                        }
                    }
                }
            }

            if detail.received == 0, detail.planned == 0 {
                Text("No income this month.")
                    .font(.subheadline)
                    .foregroundStyle(TidePalette.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
            }
        }
    }

    private func share(_ part: Decimal, of total: Decimal) -> String {
        guard total > 0 else { return "0 %" }
        return "\(Int(((part / total).doubleValue * 100).rounded())) %"
    }
}

/// Income figures for the Income report.
enum IncomeReport {
    struct Month: Hashable {
        var month: MonthKey
        var received: Decimal
        var planned: Decimal
    }

    struct CategoryRow: Identifiable {
        let category: BudgetCategory
        var received: Decimal
        var planned: Decimal
        var id: NSManagedObjectID { category.objectID }
    }

    struct Source: Hashable {
        var name: String
        var amount: Decimal
        var count: Int
    }

    struct Detail {
        var received: Decimal
        var planned: Decimal
        var categories: [CategoryRow]
        var sources: [Source]
    }

    /// Income received and planned per month, oldest first, ending with `last`.
    @MainActor
    static func months(_ household: Household, context: NSManagedObjectContext, last: MonthKey, count: Int) -> [Month] {
        guard count > 0 else { return [] }
        return ReportsStore.monthlyFlow(household, context: context, last: last, count: count).map { flow in
            Month(month: flow.month, received: flow.income, planned: planned(household, context: context, month: flow.month))
        }
    }

    /// Income budgeted for a month (Plan → Income).
    @MainActor
    static func planned(_ household: Household, context: NSManagedObjectContext, month: MonthKey) -> Decimal {
        BudgetStore.budgets(for: month, in: household, context: context)
            .filter { $0.category?.kind == .income }
            .reduce(Decimal(0)) { $0 + $1.value }
    }

    @MainActor
    static func detail(_ household: Household, context: NSManagedObjectContext, month: MonthKey) -> Detail {
        let entries = ReportsStore.entries(household, context: context, in: month.interval(), kinds: [.income])
        var byCategory: [NSManagedObjectID: Decimal] = [:]
        var sources: [String: Source] = [:]
        var received: Decimal = 0
        for entry in entries {
            let amount = entry.counted
            guard amount != 0 else { continue }
            received += amount
            if let category = entry.category { byCategory[category.objectID, default: 0] += amount }
            let name = entry.title
            var source = sources[name] ?? Source(name: name, amount: 0, count: 0)
            source.amount += amount
            source.count += 1
            sources[name] = source
        }
        var plannedBy: [NSManagedObjectID: Decimal] = [:]
        for budget in BudgetStore.budgets(for: month, in: household, context: context) where budget.category?.kind == .income {
            if let id = budget.category?.objectID { plannedBy[id, default: 0] += budget.value }
        }
        let categories = household.categoryList
            .filter { $0.kind == .income && (byCategory[$0.objectID] != nil || plannedBy[$0.objectID] != nil) }
            .map { CategoryRow(category: $0, received: byCategory[$0.objectID] ?? 0, planned: plannedBy[$0.objectID] ?? 0) }
            .sorted { ($0.received, $0.planned) > ($1.received, $1.planned) }
        return Detail(received: received,
                      planned: plannedBy.values.reduce(Decimal(0), +),
                      categories: categories,
                      sources: sources.values.sorted { $0.amount > $1.amount })
    }
}
