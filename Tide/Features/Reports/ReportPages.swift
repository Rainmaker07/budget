import Charts
import CoreData
import SwiftUI
import TideKit

// MARK: - Cash flow

/// Money in vs. out per month, with a forecast from recurring items.
struct CashFlowReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var months = 6
    @State private var drill: ReportDrill?

    var body: some View {
        let household = model.household
        let current = MonthKey(date: .now)
        let history = ReportsStore.monthlyFlow(household, context: context, last: current, count: months)
        let full = history.filter { $0.month < current }
        let forecast = ReportMath.forecast(
            history: full,
            historyRecurring: ReportsStore.recurringActuals(household, context: context, months: full.map(\.month)),
            scheduled: ReportsStore.scheduled(household, context: context, months: 3),
            after: current, months: 3)
        let all = history + forecast
        let income = history.reduce(Decimal(0)) { $0 + $1.income }
        let spending = history.reduce(Decimal(0)) { $0 + $1.spending }

        ReportPage(title: "Cash flow", document: { document(all) }) {
            Picker("Months", selection: $months) {
                Text("6 months").tag(6)
                Text("12 months").tag(12)
                Text("24 months").tag(24)
            }
            .pickerStyle(.segmented)

            GlassCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) {
                        amount("In", income, color: TidePalette.income)
                        amount("Out", spending, color: TidePalette.accent(for: .over))
                        amount("Left over", income - spending, color: .primary, signed: true)
                    }
                    CashFlowBars(months: all, height: 220) { month in
                        drill = ReportDrill(title: month.labelDate().formatted(.dateTime.month(.wide).year()),
                                            entries: ReportsStore.entries(household, context: context, in: month.interval(),
                                                                          kinds: [.income, .expense]))
                    }
                    HStack(spacing: 14) {
                        legend("In", TidePalette.income)
                        legend("Out", TidePalette.accent(for: .over))
                        legend("Forecast", Color.primary.opacity(0.3))
                    }
                    .font(.caption)
                }
            }

            SectionHeader(title: "Next 3 months", detail: "forecast")
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(forecast) { month in monthRow(month) }
                }
            }
            Text("Forecast: recurring income and bills that are scheduled, plus your average other income and spending over the last 3 months.")
                .font(.caption)
                .foregroundStyle(TidePalette.secondaryText)

            SectionHeader(title: "By month", detail: nil)
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(history.reversed()) { month in
                        Button {
                            drill = ReportDrill(title: month.month.labelDate().formatted(.dateTime.month(.wide).year()),
                                                entries: ReportsStore.entries(household, context: context, in: month.month.interval(),
                                                                              kinds: [.income, .expense]))
                        } label: {
                            monthRow(month).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .reportDrill($drill)
    }

    private func amount(_ title: String, _ value: Decimal, color: Color, signed: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
            Text(model.money(value).formatted(cents: false, signed: signed))
                .font(.tideNumber(19, weight: .bold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(title).foregroundStyle(TidePalette.secondaryText)
        }
    }

    private func monthRow(_ month: ReportMath.FlowMonth) -> some View {
        HStack {
            Text(month.month.labelDate().formatted(.dateTime.month(.wide).year()))
                .font(.subheadline.weight(.semibold))
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(model.money(month.net).formatted(cents: false, signed: true))
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(month.net >= 0 ? TidePalette.income : TidePalette.accent(for: .over))
                Text("\(model.money(month.income).formatted(cents: false)) in · \(model.money(month.spending).formatted(cents: false)) out")
                    .font(.caption2).foregroundStyle(TidePalette.secondaryText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func document(_ months: [ReportMath.FlowMonth]) -> ReportDocument {
        let rows = months.map { month in
            [month.month.labelDate().formatted(.dateTime.month(.wide).year()) + (month.isForecast ? " (forecast)" : ""),
             model.money(month.income).formatted(), model.money(month.spending).formatted(),
             model.money(month.net).formatted(signed: true)]
        }
        return ReportDocument(title: "Cash flow", subtitle: "Last \(self.months) months and 3-month forecast", tables: [
            .init(title: "Cash flow", header: ["Month", "In", "Out", "Net"], rows: rows),
        ])
    }
}

// MARK: - Where money goes

/// A flow chart from income to spending, savings, investments and debts.
struct FlowReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var period: ReportPeriod = .thisMonth

    var body: some View {
        let flow = ReportsStore.flow(model.household, context: context, in: period.interval())
        let income = flow.sources.reduce(Decimal(0)) { $0 + $1.amount }
        let out = flow.targets.reduce(Decimal(0)) { $0 + $1.amount }

        ReportPage(title: "Where money goes", document: { document(flow) }) {
            PeriodPicker(period: $period, options: [.thisMonth, .lastMonth, .threeMonths, .thisYear, .lastYear])

            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Came in").font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
                            Text(model.money(income).formatted(cents: false)).font(.tideNumber(20, weight: .bold))
                                .foregroundStyle(TidePalette.income)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(income >= out ? "Not yet used" : "More than came in")
                                .font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
                            Text(model.money(income - out).formatted(cents: false, signed: true)).font(.tideNumber(20, weight: .bold))
                        }
                    }
                    if flow.sources.isEmpty && flow.targets.isEmpty {
                        Text("No income or spending in this period.")
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: 160)
                    } else {
                        FlowChart(sources: flow.sources, targets: flow.targets, currency: model.currency)
                            .frame(height: max(280, CGFloat(max(flow.sources.count, flow.targets.count)) * 40))
                    }
                }
            }
            Text("Each income source is shown flowing to everything it paid for, in proportion. Savings, investments and debt payments are money you moved, not spent.")
                .font(.caption)
                .foregroundStyle(TidePalette.secondaryText)
        }
    }

    private func document(_ flow: (sources: [ReportSlice], targets: [ReportSlice])) -> ReportDocument {
        ReportDocument(title: "Where money comes from and goes", subtitle: period.title, tables: [
            .init(title: "Came in", header: ["Source", "Amount"],
                  rows: flow.sources.map { [$0.label, model.money($0.amount).formatted()] }),
            .init(title: "Went to", header: ["Where", "Amount"],
                  rows: flow.targets.map { [$0.label, model.money($0.amount).formatted()] }),
        ])
    }
}

/// Two columns of labeled bars joined by curved bands.
struct FlowChart: View {
    var sources: [ReportSlice]
    var targets: [ReportSlice]
    var currency: CurrencyCode

    var body: some View {
        GeometryReader { proxy in
            let nodeWidth: CGFloat = 10
            let labelWidth = min(110, proxy.size.width * 0.3)
            let height = proxy.size.height
            let layout = ReportMath.flow(sources: sources.map { ($0.key, $0.amount) },
                                         targets: targets.map { ($0.key, $0.amount) }, height: height, gap: 6, minNode: 26)
            let leftX = labelWidth
            let rightX = proxy.size.width - labelWidth - nodeWidth
            let colors = Dictionary((sources + targets).map { ($0.key, $0.color) }, uniquingKeysWith: { first, _ in first })
            let labels = Dictionary((sources + targets).map { ($0.key, $0.label) }, uniquingKeysWith: { first, _ in first })

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for link in layout.links {
                        var path = Path()
                        let x0 = leftX + nodeWidth, x1 = rightX
                        let mid = (x0 + x1) / 2
                        path.move(to: CGPoint(x: x0, y: link.fromY))
                        path.addCurve(to: CGPoint(x: x1, y: link.toY),
                                      control1: CGPoint(x: mid, y: link.fromY), control2: CGPoint(x: mid, y: link.toY))
                        path.addLine(to: CGPoint(x: x1, y: link.toY + link.toThickness))
                        path.addCurve(to: CGPoint(x: x0, y: link.fromY + link.thickness),
                                      control1: CGPoint(x: mid, y: link.toY + link.toThickness),
                                      control2: CGPoint(x: mid, y: link.fromY + link.thickness))
                        path.closeSubpath()
                        context.fill(path, with: .color((colors[link.to] ?? .gray).opacity(0.28)))
                    }
                    for node in layout.sources {
                        context.fill(Path(roundedRect: CGRect(x: leftX, y: node.y, width: nodeWidth, height: node.height), cornerRadius: 3),
                                     with: .color(colors[node.key] ?? TidePalette.income))
                    }
                    for node in layout.targets {
                        context.fill(Path(roundedRect: CGRect(x: rightX, y: node.y, width: nodeWidth, height: node.height), cornerRadius: 3),
                                     with: .color(colors[node.key] ?? .gray))
                    }
                }
                ForEach(layout.sources) { node in
                    label(labels[node.key] ?? node.key, node.amount, alignment: .trailing)
                        .frame(width: labelWidth - 6, alignment: .trailing)
                        .position(x: (labelWidth - 6) / 2, y: node.y + node.height / 2)
                }
                ForEach(layout.targets) { node in
                    label(labels[node.key] ?? node.key, node.amount, alignment: .leading)
                        .frame(width: labelWidth - 6, alignment: .leading)
                        .position(x: rightX + nodeWidth + 6 + (labelWidth - 6) / 2, y: node.y + node.height / 2)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func label(_ title: String, _ amount: Decimal, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1)
            Text(Money(amount, currency).formatted(cents: false)).font(.caption2).foregroundStyle(TidePalette.secondaryText)
        }
        .minimumScaleFactor(0.7)
    }
}

// MARK: - Trends

/// Spending over time and the categories that changed most.
struct TrendsReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var yearOverYear = false
    @State private var drill: ReportDrill?

    var body: some View {
        let household = model.household
        let current = MonthKey(date: .now)
        let last = current.previous
        let history = ReportsStore.monthlyFlow(household, context: context, last: current, count: 12)
        let compareMonth = yearOverYear ? last.adding(months: -12) : last.previous
        let now = ReportsStore.categoryTotals(household, context: context, in: last.interval())
        let before = ReportsStore.categoryTotals(household, context: context, in: compareMonth.interval())
        let movers = ReportMath.movers(current: now, previous: before, minimumChange: 5, limit: 5)
        let lastName = last.labelDate().formatted(.dateTime.month(.wide))
        let beforeName = compareMonth.labelDate().formatted(.dateTime.month(.wide).year())

        ReportPage(title: "Trends", document: { document(history: history, movers: movers, lastName: lastName, beforeName: beforeName) }) {
            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Spending per month").font(.headline)
                    // Not the months before the records begin: they'd read as nothing spent.
                    let recorded = Set(ReportsStore.recorded(history.map(\.month), household, context: context))
                    Chart(history.filter { recorded.contains($0.month) }) { month in
                        LineMark(x: .value("Month", month.month.labelDate(), unit: .month), y: .value("Spent", month.spending.doubleValue))
                            .foregroundStyle(TidePalette.accent(for: .calm))
                            .interpolationMethod(.monotone)
                            .symbol(.circle)
                        AreaMark(x: .value("Month", month.month.labelDate(), unit: .month), y: .value("Spent", month.spending.doubleValue))
                            .foregroundStyle(LinearGradient(colors: [TidePalette.accent(for: .calm).opacity(0.3), .clear],
                                                            startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                            AxisValueLabel(format: .dateTime.month(.abbreviated))
                        }
                    }
                    .frame(height: 180)
                }
            }

            Picker("Compare", selection: $yearOverYear) {
                Text("Month over month").tag(false)
                Text("Year over year").tag(true)
            }
            .pickerStyle(.segmented)

            SectionHeader(title: "Biggest increases", detail: "\(lastName) vs. \(beforeName)")
            moverList(movers.up, increase: true, month: last, before: compareMonth)
            SectionHeader(title: "Biggest decreases", detail: nil)
            moverList(movers.down, increase: false, month: last, before: compareMonth)
        }
        .reportDrill($drill)
    }

    /// Both months' transactions in the category a mover is about.
    private func openMover(_ mover: ReportMath.Mover, month: MonthKey, before: MonthKey) {
        let household = model.household
        var found: [LedgerEntry] = []
        for item in [month, before] {
            let interval = item.interval()
            guard let slice = ReportsStore.breakdown(household, context: context, in: interval, by: .category)
                .first(where: { $0.label == mover.key }) else { continue }
            found += ReportsStore.entries(forSlice: slice.key, household, context: context, in: interval, by: .category)
        }
        drill = ReportDrill(title: mover.key,
                            subtitle: "\(before.labelDate().formatted(.dateTime.month(.wide).year())) and \(month.labelDate().formatted(.dateTime.month(.wide).year()))",
                            entries: found)
    }

    private func moverList(_ movers: [ReportMath.Mover], increase: Bool, month: MonthKey, before: MonthKey) -> some View {
        GlassCard(padding: 4) {
            VStack(spacing: 0) {
                if movers.isEmpty {
                    Text(increase ? "No category went up noticeably." : "No category went down noticeably.")
                        .font(.subheadline).foregroundStyle(TidePalette.secondaryText).padding(14)
                }
                ForEach(movers) { mover in
                    Button {
                        openMover(mover, month: month, before: before)
                    } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mover.key).font(.subheadline.weight(.semibold))
                            Text("\(model.money(mover.previous).formatted(cents: false)) → \(model.money(mover.current).formatted(cents: false))")
                                .font(.caption).foregroundStyle(TidePalette.secondaryText)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(model.money(mover.change).formatted(cents: false, signed: true))
                                .font(.subheadline.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(increase ? TidePalette.watch : TidePalette.income)
                            if let rate = mover.rate {
                                Text(rate.formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always())))
                                    .font(.caption2).foregroundStyle(TidePalette.secondaryText)
                            } else {
                                Text("new").font(.caption2).foregroundStyle(TidePalette.secondaryText)
                            }
                        }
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

    private func document(history: [ReportMath.FlowMonth], movers: (up: [ReportMath.Mover], down: [ReportMath.Mover]),
                          lastName: String, beforeName: String) -> ReportDocument {
        let moverRows = (movers.up + movers.down).map { mover in
            [mover.key, model.money(mover.previous).formatted(), model.money(mover.current).formatted(),
             model.money(mover.change).formatted(signed: true)]
        }
        return ReportDocument(title: "Trends", subtitle: "\(lastName) vs. \(beforeName)", tables: [
            .init(title: "Spending per month", header: ["Month", "Spent"],
                  rows: history.map { [$0.month.labelDate().formatted(.dateTime.month(.wide).year()), model.money($0.spending).formatted()] }),
            .init(title: "Biggest movers", header: ["Category", beforeName, lastName, "Change"], rows: moverRows),
        ])
    }
}

// MARK: - Ways to improve

struct InsightsReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        let tips = ReportsStore.insights(model.household, context: context)
        ReportPage(title: "Ways to improve", document: {
            ReportDocument(title: "Ways to improve", subtitle: Date.now.formatted(date: .abbreviated, time: .omitted), tables: [
                .init(title: "Tips", header: ["Tip", "Details"], rows: tips.map { [$0.title, $0.detail] }),
            ])
        }) {
            if tips.isEmpty {
                GlassCard {
                    Label("Nothing to flag right now. Tips appear once there's a few months of spending to compare.",
                          systemImage: "checkmark.seal.fill")
                        .font(.subheadline)
                }
            }
            ForEach(tips) { tip in
                GlassCard {
                    InsightRow(tip: tip)
                }
            }
            Text("Worked out on your iPhone from your own data. Nothing is sent anywhere.")
                .font(.caption)
                .foregroundStyle(TidePalette.secondaryText)
        }
    }
}

// MARK: - Budget history

struct BudgetHistoryReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var months = 6
    @State private var drill: ReportDrill?

    var body: some View {
        let current = MonthKey(date: .now)
        let rows = ReportsStore.budgetHistory(model.household, context: context, last: current, count: months)
        let budgeted = rows.flatMap { $0.months.map(\.record) }.filter { $0.budgeted > 0 }
        let within = ReportMath.withinBudget(budgeted)
        let monthList = (0..<months).map { current.adding(months: -(months - 1) + $0) }

        ReportPage(title: "Budget history", document: { document(rows, months: monthList) }) {
            Picker("Months", selection: $months) {
                Text("6 months").tag(6)
                Text("12 months").tag(12)
            }
            .pickerStyle(.segmented)

            GlassCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Stayed within budget").font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
                        Text(within.budgeted > 0 ? "\(within.within) of \(within.budgeted)" : "No budgets yet")
                            .font(.tideNumber(24, weight: .bold))
                    }
                    Spacer()
                    if within.budgeted > 0 {
                        ProgressRing(progress: Double(within.within) / Double(within.budgeted), color: TidePalette.income, lineWidth: 8)
                            .frame(width: 54, height: 54)
                    }
                }
            }

            ForEach(rows) { row in
                BudgetHistoryCard(row: row, months: months) { drill = $0 }
            }
            Text("Bars are what was spent; the dashed line is the budget. Tap a category or a bar to see its transactions.")
                .font(.caption)
                .foregroundStyle(TidePalette.secondaryText)
        }
        .reportDrill($drill)
    }

    private func document(_ rows: [ReportsStore.BudgetHistoryRow], months: [MonthKey]) -> ReportDocument {
        let header = ["Category"] + months.map { $0.labelDate().formatted(.dateTime.month(.abbreviated).year(.twoDigits)) }
        let table = rows.map { row in
            [row.category.displayName] + row.months.map { item in
                item.record.budgeted > 0
                    ? "\(model.money(item.record.actual).formatted(cents: false)) / \(model.money(item.record.budgeted).formatted(cents: false))"
                    : model.money(item.record.actual).formatted(cents: false)
            }
        }
        return ReportDocument(title: "Budget history", subtitle: "Spent / budget per month", tables: [
            .init(title: "Budget history", header: header, rows: table),
        ])
    }
}

/// One category's months in Budget history. The name opens every month's
/// transactions, a bar opens that month's.
private struct BudgetHistoryCard: View {
    var row: ReportsStore.BudgetHistoryRow
    var months: Int
    var open: (ReportDrill) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    guard let first = row.months.first?.month, let last = row.months.last?.month else { return }
                    let interval = DateInterval(start: first.firstDay(), end: last.next.firstDay())
                    open(ReportDrill(title: row.category.displayName, subtitle: "Last \(months) months",
                                     entries: ReportsStore.entries(in: row.category, model.household, context: context, in: interval)))
                } label: {
                    HStack(spacing: 10) {
                        IconBadge(systemName: row.category.symbol, color: row.category.color, size: 28)
                        Text(row.category.displayName).font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                        Spacer()
                        let summary = ReportMath.withinBudget(row.months.map(\.record))
                        if summary.budgeted > 0 {
                            Text("\(summary.within)/\(summary.budgeted) within")
                                .font(.caption).foregroundStyle(TidePalette.secondaryText)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Chart {
                    ForEach(row.months, id: \.month) { item in
                        BarMark(x: .value("Month", item.month.labelDate(), unit: .month),
                                y: .value("Spent", item.record.actual.doubleValue))
                            .foregroundStyle(item.record.isOver ? TidePalette.accent(for: .over) : row.category.color)
                            .cornerRadius(3)
                        if item.record.budgeted > 0 {
                            RuleMark(xStart: .value("Start", calendarMonth(item.month).start),
                                     xEnd: .value("End", calendarMonth(item.month).end),
                                     y: .value("Budget", item.record.budgeted.doubleValue))
                                .foregroundStyle(Color.primary.opacity(0.6))
                                .lineStyle(StrokeStyle(lineWidth: 2, dash: [3, 2]))
                        }
                    }
                }
                // Ends with the last month shown: no empty slot after it.
                .chartXScale(domain: (row.months.first.map { calendarMonth($0.month).start } ?? .now)
                    ... (row.months.last.map { calendarMonth($0.month).end } ?? .now))
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month, count: months > 6 ? 2 : 1)) { _ in
                        AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle().fill(.clear).contentShape(.rect)
                            .onTapGesture { location in
                                guard let frame = proxy.plotFrame.map({ geometry[$0] }),
                                      let date: Date = proxy.value(atX: location.x - frame.origin.x) else { return }
                                openMonth(MonthKey(date: date))
                            }
                    }
                }
                .frame(height: 110)
            }
        }
    }

    /// The calendar month the bar of `month` stands in.
    private func calendarMonth(_ month: MonthKey) -> DateInterval {
        let date = month.labelDate()
        return Calendar.current.dateInterval(of: .month, for: date) ?? DateInterval(start: date, duration: 0)
    }

    private func openMonth(_ month: MonthKey) {
        guard row.months.contains(where: { $0.month == month }) else { return }
        open(ReportDrill(title: row.category.displayName, subtitle: month.labelDate().formatted(.dateTime.month(.wide).year()),
                         entries: ReportsStore.entries(in: row.category, model.household, context: context, in: month.interval())))
    }
}

// MARK: - Year overview

struct YearOverviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var year = Calendar.current.component(.year, from: .now)
    @State private var drill: ReportDrill?

    var body: some View {
        let household = model.household
        let december = MonthKey(year: year, month: 12)
        let months = ReportsStore.monthlyFlow(household, context: context, last: december, count: 12)
            .filter { $0.month <= MonthKey(date: .now) }
        let summary = ReportMath.year(months, unfinished: MonthKey(date: .now))
        let interval = DateInterval(start: MonthKey(year: year, month: 1).firstDay(), end: december.next.firstDay())
        let categories = ReportsStore.breakdown(household, context: context, in: interval, by: .category)
        let places = ReportsStore.breakdown(household, context: context, in: interval, by: .place)
        let worthNow = AccountStore.netWorth(household, at: min(interval.end, .now)).total
        let worthStart = AccountStore.netWorth(household, at: interval.start).total
        let thisYear = MonthKey(date: .now).year

        ReportPage(title: "Year overview", document: { document(summary, months: months, categories: categories) }) {
            HStack {
                Button { year -= 1 } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Previous year")
                Spacer()
                Text(String(year)).font(.title2.weight(.bold))
                Spacer()
                Button { year += 1 } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.glass)
                    .disabled(year >= thisYear)
                    .accessibilityLabel("Next year")
            }

            GlassCard {
                VStack(spacing: 14) {
                    HStack(alignment: .top) {
                        stat("Income", summary.income, color: TidePalette.income)
                        stat("Spent", summary.spending, color: TidePalette.accent(for: .over))
                    }
                    HStack(alignment: .top) {
                        stat("Left over", summary.saved, signed: true)
                        stat("Net worth change", worthNow - worthStart, signed: true)
                    }
                    if let rate = summary.savingsRate {
                        HStack {
                            Text("Savings rate").font(.subheadline).foregroundStyle(TidePalette.secondaryText)
                            Spacer()
                            Text(rate.formatted(.percent.precision(.fractionLength(0)))).font(.subheadline.weight(.semibold))
                        }
                    }
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Month by month").font(.headline)
                    CashFlowBars(months: months, height: 170) { month in
                        drill = ReportDrill(title: month.labelDate().formatted(.dateTime.month(.wide).year()),
                                            entries: ReportsStore.entries(household, context: context, in: month.interval(),
                                                                          kinds: [.income, .expense]))
                    }
                    if let best = summary.bestMonth, let worst = summary.worstMonth {
                        Label("Best: \(best.labelDate().formatted(.dateTime.month(.wide)))", systemImage: "hand.thumbsup.fill")
                            .font(.caption).foregroundStyle(TidePalette.income)
                        Label("Toughest: \(worst.labelDate().formatted(.dateTime.month(.wide)))", systemImage: "exclamationmark.circle.fill")
                            .font(.caption).foregroundStyle(TidePalette.accent(for: .over))
                    }
                    Text("Average spending \(model.money(summary.averageSpending).formatted(cents: false)) a month")
                        .font(.caption).foregroundStyle(TidePalette.secondaryText)
                }
            }

            SectionHeader(title: "Top categories", detail: nil)
            topList(categories, by: .category, in: interval)
            SectionHeader(title: "Top places", detail: nil)
            topList(places, by: .place, in: interval)
        }
        .reportDrill($drill)
    }

    private func stat(_ title: String, _ value: Decimal, color: Color = .primary, signed: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
            Text(model.money(value).formatted(cents: false, signed: signed))
                .font(.tideNumber(20, weight: .bold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func topList(_ slices: [ReportSlice], by grouping: ReportGrouping, in interval: DateInterval) -> some View {
        GlassCard(padding: 4) {
            VStack(spacing: 0) {
                if slices.isEmpty {
                    Text("Nothing yet.").font(.subheadline).foregroundStyle(TidePalette.secondaryText).padding(14)
                }
                ForEach(Array(slices.prefix(5).enumerated()), id: \.element.id) { index, slice in
                    Button {
                        drill = ReportDrill(title: slice.label, subtitle: String(year),
                                            entries: ReportsStore.entries(forSlice: slice.key, model.household, context: context,
                                                                          in: interval, by: grouping),
                                            order: .largest)
                    } label: {
                        HStack(spacing: 10) {
                            Text("\(index + 1)").font(.caption.weight(.bold)).foregroundStyle(TidePalette.secondaryText).frame(width: 18)
                            Circle().fill(slice.color).frame(width: 10, height: 10)
                            Text(slice.label).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Spacer()
                            Text(model.money(slice.amount).formatted(cents: false)).font(.subheadline).monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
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

    private func document(_ summary: ReportMath.YearSummary, months: [ReportMath.FlowMonth], categories: [ReportSlice]) -> ReportDocument {
        ReportDocument(title: "Year overview \(year)", subtitle: "Income \(model.money(summary.income).formatted()) · spent \(model.money(summary.spending).formatted())", tables: [
            .init(title: "Months", header: ["Month", "In", "Out", "Net"], rows: months.map { month in
                [month.month.labelDate().formatted(.dateTime.month(.wide)), model.money(month.income).formatted(),
                 model.money(month.spending).formatted(), model.money(month.net).formatted(signed: true)]
            }),
            .init(title: "Categories", header: ["Category", "Spent"],
                  rows: categories.map { [$0.label, model.money($0.amount).formatted()] }),
        ])
    }
}

// MARK: - Savings & investments

struct SavingsTrendsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        let household = model.household
        let current = MonthKey(date: .now)
        let trend = ReportsStore.savingsTrend(household, context: context, last: current, count: 12)
        let investments = household.accountList.filter { $0.kind == .investment }
        let saved = trend.reduce(Decimal(0)) { $0 + $1.saved }
        let invested = trend.reduce(Decimal(0)) { $0 + $1.invested }

        ReportPage(title: "Savings & investing", document: {
            ReportDocument(title: "Savings & investing", subtitle: "Last 12 months", tables: [
                .init(title: "Per month", header: ["Month", "To savings", "To investments", "Savings rate"], rows: trend.map { item in
                    [item.month.labelDate().formatted(.dateTime.month(.wide).year()), model.money(item.saved).formatted(),
                     model.money(item.invested).formatted(), item.rate.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "–"]
                }),
            ])
        }) {
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("To savings").font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
                            Text(model.money(saved).formatted(cents: false)).font(.tideNumber(20, weight: .bold)).foregroundStyle(.mint)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("To investments").font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
                            Text(model.money(invested).formatted(cents: false)).font(.tideNumber(20, weight: .bold)).foregroundStyle(.indigo)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    let recorded = Set(ReportsStore.recorded(trend.map(\.month), household, context: context))
                    Chart {
                        ForEach(trend.filter { recorded.contains($0.month) }, id: \.month) { item in
                            BarMark(x: .value("Month", item.month.labelDate(), unit: .month), y: .value("Amount", item.saved.doubleValue))
                                .foregroundStyle(by: .value("Type", "Savings"))
                            BarMark(x: .value("Month", item.month.labelDate(), unit: .month), y: .value("Amount", item.invested.doubleValue))
                                .foregroundStyle(by: .value("Type", "Investments"))
                        }
                    }
                    .chartForegroundStyleScale(["Savings": Color.mint, "Investments": Color.indigo])
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                            AxisValueLabel(format: .dateTime.month(.abbreviated))
                        }
                    }
                    .frame(height: 170)
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Savings rate").font(.headline)
                    Chart {
                        ForEach(trend.filter { $0.rate != nil }, id: \.month) { item in
                            LineMark(x: .value("Month", item.month.labelDate(), unit: .month), y: .value("Rate", item.rate ?? 0))
                                .foregroundStyle(TidePalette.accent(for: .calm))
                                .symbol(.circle)
                        }
                        RuleMark(y: .value("Goal", 0.2))
                            .foregroundStyle(TidePalette.income.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                    .chartYAxis {
                        AxisMarks(format: FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0)))
                    }
                    .frame(height: 150)
                    Text("Share of income not spent. The dashed line marks 20 %.")
                        .font(.caption).foregroundStyle(TidePalette.secondaryText)
                }
            }

            ForEach(investments, id: \.objectID) { account in
                let summary = InvestmentStore.portfolio(account)
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(account.displayName).font(.headline)
                        HStack {
                            Text("You put in").foregroundStyle(TidePalette.secondaryText)
                            Spacer()
                            Text(Money(summary.putIn - summary.fromOthers, account.currency).formatted(cents: false))
                        }
                        if summary.fromOthers != 0 {
                            HStack {
                                Text("From others").foregroundStyle(TidePalette.secondaryText)
                                Spacer()
                                Text(Money(summary.fromOthers, account.currency).formatted(cents: false))
                            }
                        }
                        HStack {
                            Text("Growth and income").foregroundStyle(TidePalette.secondaryText)
                            Spacer()
                            Text(Money(summary.totalReturn, account.currency).formatted(cents: false, signed: true))
                                .foregroundStyle(summary.totalReturn >= 0 ? TidePalette.income : TidePalette.accent(for: .over))
                        }
                        HStack {
                            Text("Worth now").foregroundStyle(TidePalette.secondaryText)
                            Spacer()
                            Text(Money(summary.total, account.currency).formatted(cents: false)).fontWeight(.semibold)
                        }
                    }
                    .font(.subheadline)
                }
            }
        }
    }
}
