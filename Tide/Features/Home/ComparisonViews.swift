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
        for entry in context.readAll(request) {
            guard let date = entry.date else { continue }
            let amount: Decimal
            if let categoryIDs {
                amount = entry.allocations.filter { $0.category.map { categoryIDs.contains($0.objectID) } ?? false }
                    .reduce(Decimal(0)) { $0 + $1.amount }
            } else {
                amount = entry.counted
            }
            if amount != 0 { items.append((date, amount)) }
        }
        return SpendingComparison.cumulative(items, month: month)
    }

    // MARK: By category

    struct CategoryLine: Identifiable {
        var category: BudgetCategory
        var current: Decimal
        var before: Decimal
        var id: NSManagedObjectID { category.objectID }
    }

    /// The months a baseline compares with.
    static func baselineMonths(_ baseline: Baseline, for month: MonthKey) -> [MonthKey] {
        switch baseline {
        case .lastMonth: [month.previous]
        case .threeMonths: (1...3).map { month.adding(months: -$0) }
        case .lastYear: [month.adding(months: -12)]
        }
    }

    /// Days 1…`day` of `month`.
    static func window(_ month: MonthKey, through day: Int) -> DateInterval {
        let range = month.interval()
        let days = min(max(day, 1), month.numberOfDays())
        let end = Calendar.current.date(byAdding: .day, value: days, to: range.start) ?? range.end
        return DateInterval(start: range.start, end: min(end, range.end))
    }

    /// The category a part of a transaction is shown under: its top-level
    /// category, or the child of `parent` when looking inside one.
    static func group(_ category: BudgetCategory?, within parent: BudgetCategory?) -> BudgetCategory? {
        guard var category else { return nil }
        if let parent {
            guard parent.subtree.contains(category) else { return nil }
            if category == parent { return parent }
            while let up = category.parent, up != parent { category = up }
            return category
        }
        while let up = category.parent { category = up }
        return category
    }

    static func expenses(in interval: DateInterval, household: Household, context: NSManagedObjectContext) -> [LedgerEntry] {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = LedgerEntry.visible(NSPredicate(format: "household == %@ AND kindRaw == %@ AND isPending == NO AND date >= %@ AND date < %@",
                                                            household, EntryKind.expense.rawValue, interval.start as NSDate, interval.end as NSDate))
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        return context.readAll(request)
    }

    /// Spending per category up to `day`, this month vs. the baseline
    /// (averaged over its months), largest first.
    static func byCategory(_ month: MonthKey, baseline: Baseline, within parent: BudgetCategory?, day: Int,
                           household: Household, context: NSManagedObjectContext) -> [CategoryLine] {
        func totals(_ month: MonthKey) -> [NSManagedObjectID: (BudgetCategory, Decimal)] {
            var result: [NSManagedObjectID: (BudgetCategory, Decimal)] = [:]
            for entry in expenses(in: window(month, through: day), household: household, context: context) {
                for part in entry.allocations {
                    guard let shown = group(part.category, within: parent) else { continue }
                    result[shown.objectID, default: (shown, 0)].1 += part.amount
                }
            }
            return result
        }
        let current = totals(month)
        let months = ReportsStore.recorded(baselineMonths(baseline, for: month), household, context: context)
        var before: [NSManagedObjectID: (BudgetCategory, Decimal)] = [:]
        for other in months {
            for (id, value) in totals(other) { before[id, default: (value.0, 0)].1 += value.1 }
        }
        let ids = Set(current.keys).union(before.keys)
        return ids.compactMap { id -> CategoryLine? in
            guard let category = current[id]?.0 ?? before[id]?.0 else { return nil }
            let previous = (before[id]?.1 ?? 0) / Decimal(max(months.count, 1))
            return CategoryLine(category: category, current: current[id]?.1 ?? 0, before: previous.rounded(scale: 2))
        }
        .filter { $0.current > 0 || $0.before > 0 }
        .sorted { ($0.current, $0.before) > ($1.current, $1.before) }
    }

    static func compare(_ month: MonthKey, with baseline: Baseline, category: BudgetCategory? = nil,
                        household: Household, context: NSManagedObjectContext, now: Date = .now) -> Result {
        let ids = category.map { Set($0.subtree.map(\.objectID)) }
        let current = series(for: month, household: household, context: context, categoryIDs: ids)
        let isCurrent = MonthKey(date: now) == month
        let day = isCurrent ? month.dayIndex(of: now) : month.numberOfDays()
        let other: [Decimal]
        let label: String
        switch baseline {
        case .lastMonth:
            other = series(for: month.previous, household: household, context: context, categoryIDs: ids)
            label = month.previous.labelDate().formatted(.dateTime.month(.wide))
        case .threeMonths:
            let months = ReportsStore.recorded((1...3).map { month.adding(months: -$0) }, household, context: context)
            other = SpendingComparison.average(months.map { series(for: $0, household: household, context: context, categoryIDs: ids) },
                                               days: month.numberOfDays())
            label = "3-month average"
        case .lastYear:
            let lastYear = month.adding(months: -12)
            other = series(for: lastYear, household: household, context: context, categoryIDs: ids)
            label = lastYear.labelDate().formatted(.dateTime.month(.wide).year())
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
    @State private var cached: (key: String, result: ComparisonStore.Result)? = ComparisonCard.lastResult
    /// Kept between visits, so coming back to Home doesn't work it out again.
    private static var lastResult: (key: String, result: ComparisonStore.Result)?
    #if os(macOS)
    /// The day under the pointer on the chart (nil: today).
    @State private var hoverDay: Int?
    #endif

    private var cacheKey: String { "\(model.month.id)|\(model.dataVersion)" }

    var body: some View {
        let result = cached?.result ?? ComparisonStore.Result(current: [], baseline: [], day: 1, baselineLabel: "")
        Button {
            showsDetail = true
        } label: {
            GlassCard {
                #if os(macOS)
                HStack(alignment: .top, spacing: 32) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("This month vs. before").font(.caption.weight(.bold)).textCase(.uppercase)
                            .foregroundStyle(TidePalette.secondaryText)
                        Text(headline(result))
                            .font(.title2.weight(.bold))
                        Text(subline(result))
                            .font(.subheadline)
                            .foregroundStyle(result.baselineTotal == 0 ? Color.secondary
                                             : result.difference > 0 ? TidePalette.watch : TidePalette.income)
                        Divider()
                        let day = hoverDay.map { min(max(1, $0), max(1, result.current.count)) } ?? result.day
                        let now = hoverDay == nil ? result.currentTotal : SpendingComparison.total(result.current, onDay: min(day, result.day))
                        let before = hoverDay == nil ? result.baselineTotal : SpendingComparison.total(result.baseline, onDay: day)
                        statRow(hoverDay == nil ? "So far this month" : "This month by day \(day)", model.money(now).formatted(cents: false))
                        statRow(hoverDay == nil ? "By this day in \(result.baselineLabel)" : "\(result.baselineLabel) by day \(day)", model.money(before).formatted(cents: false))
                        statRow("Difference", model.money(now - before).formatted(cents: false, signed: true))
                    }
                    .frame(width: 320, alignment: .leading)
                    ComparisonChart(result: result, compact: false, selectedDay: $hoverDay)
                        .frame(height: 210)
                }
                #else
                VStack(alignment: .leading, spacing: 10) {
                    Text(headline(result))
                        .font(.headline)
                    Text(subline(result))
                        .font(.subheadline)
                        .foregroundStyle(result.baselineTotal == 0 ? Color.secondary
                                         : result.difference > 0 ? TidePalette.watch : TidePalette.income)
                    ComparisonChart(result: result, compact: true)
                        .frame(height: 90)
                }
                #endif
            }
        }
        .buttonStyle(.plain)
        .task(id: cacheKey) {
            guard cached?.key != cacheKey else { return }
            let fresh = (key: cacheKey, result: ComparisonStore.compare(model.month, with: .lastMonth, household: model.household, context: context))
            cached = fresh
            Self.lastResult = fresh
        }
        .sheet(isPresented: $showsDetail) {
            ComparisonDetailView()
        }
        .accessibilityHint("Shows the full comparison")
    }

    #if os(macOS)
    private func statRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.callout).foregroundStyle(TidePalette.secondaryText)
            Spacer()
            Text(value).font(.callout.weight(.semibold)).monospacedDigit()
        }
    }
    #endif

    private func headline(_ result: ComparisonStore.Result) -> String {
        let date = Calendar.current.date(byAdding: .day, value: result.day - 1, to: model.month.firstDay()) ?? model.month.firstDay()
        return "\(model.money(result.currentTotal).formatted(cents: false)) spent by \(date.formatted(.dateTime.day().month(.abbreviated)))"
    }

    private func subline(_ result: ComparisonStore.Result) -> String {
        let amount = model.money(abs(result.difference)).formatted(cents: false)
        let percent = result.percent.map { " (\($0 > 0 ? "+" : "")\($0)\u{00A0}%)" } ?? ""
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
    /// Worked out when the month, baseline, category or day changes (not on
    /// every frame of a drag).
    @State private var lines: [ComparisonStore.CategoryLine] = []
    @State private var memo = Memo()

    var body: some View {
        // A drag redraws on every frame: the months are read once.
        let result = memo("result", "\(model.month.id)|\(baseline.rawValue)|\(category?.objectID.uriRepresentation().absoluteString ?? "")|\(DataStamp.value)") {
            ComparisonStore.compare(model.month, with: baseline, category: category,
                                    household: model.household, context: context)
        }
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
                            Button { category = top } label: { Label(top.displayName, symbol: top.symbol) }
                        }
                    } label: {
                        Label(category?.displayName ?? "All spending", symbol: category?.symbol ?? "cart.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.glass)

                    GlassCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .top) {
                                value(model.month.labelDate().formatted(.dateTime.month(.wide)),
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

                    if !lines.isEmpty {
                        SectionHeader(title: category == nil ? "By category" : "In \(category?.displayName ?? "")",
                                      detail: "by day \(day)")
                        let total = lines.reduce(Decimal(0)) { $0 + $1.current }
                        GlassCard(padding: 4) {
                            VStack(spacing: 0) {
                                ForEach(lines) { line in
                                    NavigationLink {
                                        ComparisonTransactionsView(category: line.category, month: model.month,
                                                                   baselineMonths: ComparisonStore.baselineMonths(baseline, for: model.month),
                                                                   baselineLabel: result.baselineLabel, day: day, line: line)
                                    } label: {
                                        categoryRow(line, total: total)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    Text("Expenses only. Transfers to savings and recurring items waiting for confirmation don't count.")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                .padding(16)
                .task(id: "\(model.month.id)|\(baseline.rawValue)|\(category?.objectID.uriRepresentation().absoluteString ?? "all")|\(day)|\(model.dataVersion)") {
                    lines = ComparisonStore.byCategory(model.month, baseline: baseline, within: category, day: day,
                                                       household: model.household, context: context)
                }
            }
            .tideBackground(model.snapshot.summary.health)
            .navigationTitle("This month vs before")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }

    private func categoryRow(_ line: ComparisonStore.CategoryLine, total: Decimal) -> some View {
        let difference = line.current - line.before
        let share = total > 0 ? (line.current / total).doubleValue : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                IconBadge(systemName: line.category.symbol, color: line.category.color, size: 28)
                Text(line.category.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(model.money(line.current).formatted(cents: false))
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                    HStack(spacing: 3) {
                        Text(model.money(line.before).formatted(cents: false))
                            .foregroundStyle(TidePalette.secondaryText)
                        if difference != 0 {
                            Label(model.money(abs(difference)).formatted(cents: false),
                                  systemImage: difference > 0 ? "arrow.up" : "arrow.down")
                                .foregroundStyle(difference > 0 ? TidePalette.watch : TidePalette.income)
                        }
                    }
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            GeometryReader { proxy in
                Capsule().fill(line.category.color.opacity(0.8)).frame(width: max(proxy.size.width * share, 3), height: 5)
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(.rect)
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

/// One category's transactions in this month's window, or in the months it's
/// compared with.
struct ComparisonTransactionsView: View {
    let category: BudgetCategory
    let month: MonthKey
    let baselineMonths: [MonthKey]
    let baselineLabel: String
    let day: Int
    let line: ComparisonStore.CategoryLine

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var showsBefore = false

    var body: some View {
        let ids = Set(category.subtree.map(\.objectID))
        let months = showsBefore ? baselineMonths : [month]
        let entries = months.flatMap { ComparisonStore.expenses(in: ComparisonStore.window($0, through: day), household: model.household, context: context) }
            .filter { $0.touches(ids) }
        let calendar = Calendar.current
        let days = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date ?? .distantPast) }
            .sorted { $0.key > $1.key }

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 4) {
                    IconBadge(systemName: category.symbol, color: category.color, size: 52)
                    Text(category.displayName).font(.title2.weight(.semibold))
                    Text("\(model.money(line.current).formatted(cents: false)) vs. \(model.money(line.before).formatted(cents: false)) \(baselineLabel) · by day \(day)")
                        .font(.subheadline)
                        .foregroundStyle(TidePalette.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)

                Picker("Show", selection: $showsBefore) {
                    Text(month.labelDate().formatted(.dateTime.month(.wide))).tag(false)
                    Text(baselineLabel).tag(true)
                }
                .pickerStyle(.segmented)

                if entries.isEmpty {
                    Text("No transactions.")
                        .font(.subheadline)
                        .foregroundStyle(TidePalette.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 20)
                }
                ForEach(days, id: \.key) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group.key.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(TidePalette.secondaryText)
                            .padding(.horizontal, 4)
                        GlassCard(padding: 4) {
                            VStack(spacing: 0) {
                                ForEach(group.value, id: \.objectID) { entry in
                                    NavigationLink {
                                        EntryDetailView(entry: entry)
                                    } label: {
                                        EntryRow(entry: entry).padding(.horizontal, 12).padding(.vertical, 8)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .tideBackground(model.snapshot.summary.health)
        .navigationTitle(category.displayName)
        .inlineTitle()
    }
}
