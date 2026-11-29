import Charts
import CoreData
import SwiftUI
import TideKit

/// Cumulative spending this month vs a comparison month, day by day.
@MainActor
enum ComparisonStore {
    enum Baseline: String, CaseIterable, Identifiable {
        case lastMonth, threeMonths, lastYear
        var id: String { rawValue }

        var title: String {
            switch self {
            case .lastMonth: "Last month"
            case .threeMonths: "3-month average"
            case .lastYear: "Same month last year"
            }
        }
    }

    struct Result {
        var current: [Decimal]
        var baseline: [Decimal]
        /// The day to compare on (today, or the last day for past months).
        var day: Int
        var baselineLabel: String

        var currentTotal: Decimal { SpendingComparison.total(current, onDay: day) }
        var baselineTotal: Decimal { SpendingComparison.total(baseline, onDay: day) }
        var difference: Decimal { currentTotal - baselineTotal }
        var percent: Int? {
            baselineTotal > 0 ? Int(((difference / baselineTotal).doubleValue * 100).rounded()) : nil
        }
    }

    static func series(for month: MonthKey, household: Household, context: NSManagedObjectContext,
                       categoryIDs: Set<NSManagedObjectID>?) -> [Decimal] {
        let range = month.interval()
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = LedgerEntry.visible(NSPredicate(format: "household == %@ AND kindRaw == %@ AND isPending == NO AND date >= %@ AND date < %@",
                                                            household, EntryKind.expense.rawValue, range.start as NSDate, range.end as NSDate))
        var items: [(date: Date, amount: Decimal)] = []
        for entry in (try? context.fetch(request)) ?? [] {
            guard let date = entry.date else { continue }
            let amount: Decimal
            if let categoryIDs {
                amount = entry.allocations.filter { $0.category.map { categoryIDs.contains($0.objectID) } ?? false }
                    .reduce(Decimal(0)) { $0 + $1.amount }
            } else {
                amount = entry.base
            }
            if amount != 0 { items.append((date, amount)) }
        }
        return SpendingComparison.cumulative(items, month: month)
    }

    static func compare(_ month: MonthKey, with baseline: Baseline, category: BudgetCategory? = nil,
                        household: Household, context: NSManagedObjectContext, now: Date = .now) -> Result {
        let ids = category.map { Set($0.subtree.map(\.objectID)) }
        let current = series(for: month, household: household, context: context, categoryIDs: ids)
        let isCurrent = MonthKey(date: now) == month
        let day = isCurrent ? Calendar.current.component(.day, from: now) : month.numberOfDays()
        let other: [Decimal]
        let label: String
        switch baseline {
        case .lastMonth:
            other = series(for: month.previous, household: household, context: context, categoryIDs: ids)
            label = month.previous.firstDay().formatted(.dateTime.month(.wide))
        case .threeMonths:
            let months = (1...3).map { month.adding(months: -$0) }
            other = SpendingComparison.average(months.map { series(for: $0, household: household, context: context, categoryIDs: ids) },
                                               days: month.numberOfDays())
            label = "3-month average"
        case .lastYear:
            let lastYear = month.adding(months: -12)
            other = series(for: lastYear, household: household, context: context, categoryIDs: ids)
            label = lastYear.firstDay().formatted(.dateTime.month(.wide).year())
        }
        return Result(current: current, baseline: other, day: day, baselineLabel: label)
    }
}

/// Home card: spent so far vs the same day last month, with a mini chart.
struct ComparisonCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var showsDetail = false
    /// Worked out once per month and data change, not on every redraw.
    @State private var cached: (key: String, result: ComparisonStore.Result)?

    private var cacheKey: String { "\(model.month.id)|\(model.dataVersion)" }

    var body: some View {
        let result = cached?.result ?? ComparisonStore.Result(current: [], baseline: [], day: 1, baselineLabel: "")
        Button {
            showsDetail = true
        } label: {
            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(headline(result))
                        .font(.headline)
                    Text(subline(result))
                        .font(.subheadline)
                        .foregroundStyle(result.baselineTotal == 0 ? Color.secondary
                                         : result.difference > 0 ? TidePalette.accent(for: .watch) : TidePalette.income)
                    ComparisonChart(result: result, compact: true)
                        .frame(height: 90)
                }
            }
        }
        .buttonStyle(.plain)
        .task(id: cacheKey) {
            cached = (cacheKey, ComparisonStore.compare(model.month, with: .lastMonth, household: model.household, context: context))
        }
        .sheet(isPresented: $showsDetail) {
            ComparisonDetailView()
        }
        .accessibilityHint("Shows the full comparison")
    }

    private func headline(_ result: ComparisonStore.Result) -> String {
        let date = model.month.firstDay().addingTimeInterval(Double(result.day - 1) * 86_400)
        return "\(model.money(result.currentTotal).formatted(cents: false)) spent by \(date.formatted(.dateTime.day().month(.abbreviated)))"
    }

    private func subline(_ result: ComparisonStore.Result) -> String {
        let amount = model.money(abs(result.difference)).formatted(cents: false)
        let percent = result.percent.map { " (\($0 > 0 ? "+" : "")\($0) %)" } ?? ""
        if result.baselineTotal == 0 { return "Nothing recorded by this day in \(result.baselineLabel)" }
        if result.difference == 0 { return "Same as by this day in \(result.baselineLabel)" }
        return "\(amount) \(result.difference > 0 ? "more" : "less") than by this day in \(result.baselineLabel)\(percent)"
    }
}

/// Two cumulative lines: this month (solid, to today) and the baseline (dashed).
struct ComparisonChart: View {
    let result: ComparisonStore.Result
    var compact = false
    var selectedDay: Binding<Int?>? = nil

    var body: some View {
        let accent = TidePalette.accent(for: .calm)
        Chart {
            ForEach(Array(result.baseline.enumerated()), id: \.offset) { index, value in
                LineMark(x: .value("Day", index + 1), y: .value("Spent", value.doubleValue), series: .value("Series", "baseline"))
                    .foregroundStyle(TidePalette.secondaryText)
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
            }
            ForEach(Array(result.current.prefix(result.day).enumerated()), id: \.offset) { index, value in
                LineMark(x: .value("Day", index + 1), y: .value("Spent", value.doubleValue), series: .value("Series", "current"))
                    .foregroundStyle(accent)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            PointMark(x: .value("Day", result.day), y: .value("Spent", result.currentTotal.doubleValue))
                .foregroundStyle(accent)
                .symbolSize(60)
            PointMark(x: .value("Day", result.day), y: .value("Spent", result.baselineTotal.doubleValue))
                .foregroundStyle(TidePalette.secondaryText)
                .symbolSize(40)
            if let day = selectedDay?.wrappedValue {
                RuleMark(x: .value("Day", day))
                    .foregroundStyle(.secondary.opacity(0.5))
            }
        }
        .chartXScale(domain: 1...max(28, result.baseline.count, result.current.count))
        .chartXAxis(compact ? .hidden : .automatic)
        .chartYAxis(compact ? .hidden : .automatic)
        .modifier(SelectionModifier(selectedDay: selectedDay))
    }
}

private struct SelectionModifier: ViewModifier {
    var selectedDay: Binding<Int?>?

    func body(content: Content) -> some View {
        if let selectedDay {
            content.chartXSelection(value: selectedDay)
        } else {
            content
        }
    }
}

/// The full comparison: choose the baseline and a category, drag to read days.
struct ComparisonDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var baseline: ComparisonStore.Baseline = .lastMonth
    @State private var category: BudgetCategory?
    @State private var selectedDay: Int?

    var body: some View {
        let result = ComparisonStore.compare(model.month, with: baseline, category: category,
                                             household: model.household, context: context)
        let day = selectedDay.map { min(max(1, $0), result.current.count) } ?? result.day
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Compare to", selection: $baseline) {
                        ForEach(ComparisonStore.Baseline.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    Menu {
                        Button("All spending") { category = nil }
                        ForEach(model.household.topCategories(.expense), id: \.objectID) { top in
                            Button(top.displayName, systemImage: top.symbol) { category = top }
                        }
                    } label: {
                        Label(category?.displayName ?? "All spending", systemImage: category?.symbol ?? "cart.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.glass)

                    GlassCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .top) {
                                value(model.month.firstDay().formatted(.dateTime.month(.wide)),
                                      SpendingComparison.total(result.current, onDay: day), color: TidePalette.accent(for: .calm))
                                value(result.baselineLabel, SpendingComparison.total(result.baseline, onDay: day), color: .secondary)
                            }
                            Text(selectedDay == nil ? "By day \(day) · drag on the chart to compare any day" : "By day \(day)")
                                .font(.caption)
                                .foregroundStyle(TidePalette.secondaryText)
                            ComparisonChart(result: result, selectedDay: $selectedDay)
                                .frame(height: 240)
                        }
                    }

                    Text("Expenses only. Transfers to savings and recurring items waiting for confirmation don't count.")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                .padding(16)
            }
            .tideBackground(model.snapshot.summary.health)
            .navigationTitle("This month vs before")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }

    private func value(_ title: String, _ amount: Decimal, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(color)
            Text(model.money(amount).formatted(cents: false))
                .font(.tideNumber(26, weight: .bold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
