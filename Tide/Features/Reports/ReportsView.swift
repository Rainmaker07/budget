import Charts
import CoreData
import SwiftUI
import TideKit

/// The Reports tab: a preview card for every report, each opening its page.
struct ReportsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var path = NavigationPath()
    /// Previews are worked out once, then again only when data changes.
    /// Kept between visits so switching tabs doesn't recompute it.
    @State private var hub: Hub? = ReportsView.lastHub?.hub
    private static var lastHub: (version: Int, hub: Hub)?

    struct Hub {
        var daily: [Decimal]
        var slices: [ReportSlice]
        var flow: [ReportMath.FlowMonth]
        var tips: [Insights.Insight]
        var tripCount: Int
        var countryCount: Int
        var pointsThisMonth: Decimal
        /// Net worth expected in a year at the past months' pace.
        var worthInAYear: Decimal?
        /// Mac tiles: net worth by month and savings rate by month.
        var worthHistory: [Double] = []
        var savingsRates: [Double] = []
        /// Mac tiles: share of the budget used per month, flags of visited
        /// countries, biggest category changes, RevPoints per month.
        var budgetUsed: [Double] = []
        var flags: [String] = []
        var movers: [Double] = []
        var pointsByMonth: [Double] = []
    }

    /// Works the hub out in steps and lets the screen draw in between, so the
    /// page appears at once and fills in instead of freezing for a moment.
    /// Returns nil if the data changed meanwhile (the next run starts over).
    private func loadHub() async -> Hub? {
        let household = model.household
        let month = MonthKey(date: .now)
        var hub = self.hub ?? Hub(daily: [], slices: [], flow: [], tips: [], tripCount: 0, countryCount: 0, pointsThisMonth: 0)

        hub.daily = ReportsStore.dailySpending(household, context: context, month: month)
        hub.slices = ReportsStore.breakdown(household, context: context, in: ReportPeriod.thisMonth.interval(), by: .category)
        hub.flow = ReportsStore.monthlyFlow(household, context: context, last: month, count: 6)
        hub.pointsThisMonth = PointsStore.months(household, context: context, last: month, count: 1).first?.earned ?? 0
        self.hub = hub
        await Task.yield()
        if Task.isCancelled { return nil }

        hub.tips = ReportsStore.insights(household, context: context)
        self.hub = hub
        await Task.yield()
        if Task.isCancelled { return nil }

        hub.tripCount = TripStore.plan(household, context: context).visible.count
        let countries = ReportsStore.visitedCountries(household, context: context)
        hub.countryCount = countries.count
        #if os(macOS)
        hub.flags = countries.sorted().prefix(24).map { Country.flag($0) }
        #endif
        self.hub = hub
        await Task.yield()
        if Task.isCancelled { return nil }

        let result = ProjectionData.projection(household, context: context,
                                               current: AccountStore.netWorth(household).total, months: 12)
        hub.worthInAYear = result.basedOnMonths > 0 ? result.end?.expected : nil
        #if os(macOS)
        hub.worthHistory = AccountStore.netWorthHistory(household).map { $0.worth.total.doubleValue }
        #endif
        self.hub = hub
        await Task.yield()
        if Task.isCancelled { return nil }

        #if os(macOS)
        hub.savingsRates = AccountStore.savingsRates(household, context: context, months: 6).map { $0.rate ?? 0 }
        let history = ReportsStore.budgetHistory(household, context: context, last: month, count: 6)
        hub.budgetUsed = (0..<6).map { index in
            let records = history.compactMap { row in index < row.months.count ? row.months[index].record : nil }.filter { $0.budgeted > 0 }
            let budgeted = records.reduce(Decimal(0)) { $0 + $1.budgeted }
            let actual = records.reduce(Decimal(0)) { $0 + $1.actual }
            return budgeted > 0 ? (actual / budgeted).doubleValue : 0
        }
        let last = month.previous
        let moved = ReportMath.movers(current: ReportsStore.categoryTotals(household, context: context, in: last.interval()),
                                      previous: ReportsStore.categoryTotals(household, context: context, in: last.previous.interval()),
                                      minimumChange: 5, limit: 4)
        hub.movers = (moved.up + moved.down).map { $0.change.doubleValue }
        hub.pointsByMonth = PointsStore.months(household, context: context, last: month, count: 6).map { $0.earned.doubleValue }
        #endif
        return hub
    }

    /// Two tiles across on the iPhone; as many as fit on the Mac.
    private var tileColumns: [GridItem] {
        #if os(macOS)
        [GridItem(.adaptive(minimum: 300), spacing: 14)]
        #else
        [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        #endif
    }

    enum Page: String, Hashable, CaseIterable {
        case calendar, breakdown, cashFlow, flow, trends, insights, budgets, year, trips, savings, points, income, projection, planner, recap, yearRecap
    }

    var body: some View {
        let month = MonthKey(date: .now)
        let data = hub ?? Hub(daily: [], slices: [], flow: [], tips: [], tripCount: 0, countryCount: 0, pointsThisMonth: 0)
        let daily = data.daily
        let slices = data.slices
        let flow = data.flow
        let tips = data.tips

        NavigationStack(path: $path) {
            ScrollView {
                TideSections(spacing: 14) {
                    #if os(macOS)
                    macInsights(tips)
                        .spansColumns()
                    #endif
                    card(.calendar, title: "Calendar", symbol: "calendar",
                         detail: "Spent \(model.money(daily.reduce(0, +)).formatted(cents: false)) this month") {
                        MiniHeatMap(month: month, values: daily)
                    }

                    card(.breakdown, title: "Spending breakdown", symbol: "chart.pie.fill",
                         detail: slices.first.map { "Most on \($0.label)" } ?? "Nothing spent yet this month") {
                        HStack(spacing: 16) {
                            DonutChart(slices: Array(slices.prefix(6)), size: 96)
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(slices.prefix(4)) { slice in
                                    HStack(spacing: 6) {
                                        Circle().fill(slice.color).frame(width: 8, height: 8)
                                        Text(slice.label).font(.caption).lineLimit(1)
                                        Spacer(minLength: 4)
                                        Text(model.money(slice.amount).formatted(cents: false))
                                            .font(.caption.weight(.semibold)).monospacedDigit()
                                    }
                                }
                            }
                        }
                    }

                    card(.cashFlow, title: "Cash flow", symbol: "water.waves",
                         detail: flow.last.map { "\(model.money($0.net).formatted(cents: false, signed: true)) this month" } ?? "") {
                        CashFlowBars(months: flow, height: 90, compact: true)
                    }

                    #if os(iOS)
                    card(.insights, title: "Ways to improve", symbol: "lightbulb.fill",
                         detail: tips.isEmpty ? "Nothing to flag right now" : "\(tips.count) tips") {
                        if let tip = tips.first {
                            InsightRow(tip: tip, compact: true)
                        }
                    }
                    #endif

                    LazyVGrid(columns: tileColumns, spacing: 14) {
                        tile(.recap, title: "Monthly recap", symbol: "sparkles",
                             detail: RecapStore.title(.latestMonth(at: .now))) {
                            TileBars(values: flow.map { $0.spending.doubleValue }, color: TidePalette.accent(for: .calm))
                        }
                        tile(.yearRecap, title: "Yearly recap", symbol: "calendar.badge.checkmark",
                             detail: RecapStore.title(yearRecap)) {
                            TileBars(values: flow.map { $0.spending.doubleValue }, color: TidePalette.accent(for: .calm))
                        }
                        tile(.income, title: "Income", symbol: "arrow.down.circle",
                             detail: flow.last.map { "\(model.money($0.income).formatted(cents: false)) this month" }) {
                            TileBars(values: flow.map { $0.income.doubleValue }, color: TidePalette.income)
                        }
                        tile(.projection, title: "Net worth ahead", symbol: "chart.line.text.clipboard",
                             detail: data.worthInAYear.map { "\(model.money($0).formatted(cents: false)) in a year" }) {
                            TileLine(values: data.worthHistory)
                        }
                        tile(.planner, title: "What if?", symbol: "slider.horizontal.3",
                             detail: "When could I stop working?") {
                            TileLine(values: data.worthHistory)
                        }
                        tile(.flow, title: "Where money goes", symbol: "arrow.triangle.branch") {
                            TileSplit(slices: Array(slices.prefix(6)))
                        }
                        tile(.trends, title: "Trends & movers", symbol: "chart.line.uptrend.xyaxis") {
                            TileBars(values: data.movers, color: TidePalette.accent(for: .calm))
                        }
                        tile(.budgets, title: "Budget history", symbol: "checklist") {
                            TileBudgetMonths(used: data.budgetUsed, fallback: model.snapshot.expenseCategories)
                        }
                        tile(.year, title: "Year overview", symbol: "calendar.badge.clock") {
                            TileBars(values: flow.map { $0.net.doubleValue }, color: TidePalette.income)
                        }
                        tile(.savings, title: "Savings & investing", symbol: "banknote.fill") {
                            TileBars(values: data.savingsRates, color: TidePalette.accent(for: .calm))
                        }
                        tile(.trips, title: "Trips", symbol: "airplane",
                             detail: "\(data.countryCount) countries · \(data.tripCount) trips") {
                            VStack(alignment: .leading, spacing: 4) {
                                TileFigure(value: "\(data.countryCount)", caption: data.countryCount == 1 ? "country visited" : "countries visited")
                                Text(data.flags.joined())
                                    .font(.title3)
                                    .lineLimit(1)
                            }
                        }
                        tile(.points, title: "RevPoints", symbol: "sparkle",
                             detail: "\(RevPoints.format(data.pointsThisMonth)) this month") {
                            VStack(alignment: .leading, spacing: 4) {
                                TileLine(values: data.pointsByMonth)
                                    .frame(height: 28)
                                TileFigure(value: RevPoints.format(data.pointsThisMonth), caption: "earned this month")
                            }
                        }
                    }
                    .spansColumns()
                }
                .tideContentPadding()
            }
            .scrollIndicators(.hidden)
            .tideBackground(model.snapshot.summary.health)
            .navigationTitle("Reports")
            .tidePhoneToolbar {
                ToolbarItem(placement: .tideLeading) { AddButton() }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .calendar: CalendarReportView()
                case .breakdown: BreakdownReportView()
                case .cashFlow: CashFlowReportView()
                case .flow: FlowReportView()
                case .trends: TrendsReportView()
                case .insights: InsightsReportView()
                case .budgets: BudgetHistoryReportView()
                case .year: YearOverviewView()
                case .trips: TripsReportView()
                case .savings: SavingsTrendsView()
                case .points: RevPointsReportView()
                case .income: IncomeReportView()
                case .projection: ProjectionReportView()
                case .planner: WhatIfReportView()
                case .recap: RecapView(period: .latestMonth(at: .now))
                case .yearRecap: RecapView(period: yearRecap)
                }
            }
            .task(id: model.dataVersion) {
                if Self.lastHub?.version != model.dataVersion || hub == nil {
                    let version = model.dataVersion
                    if let loaded = await loadHub() {
                        hub = loaded
                        Self.lastHub = (version, loaded)
                    }
                }
            }
            .task {
                if let page = LaunchOptions.reportPage.flatMap(Page.init(rawValue:)), path.isEmpty {
                    path.append(page)
                }
            }
        }
    }

    /// Last year's in January, else the year so far.
    private var yearRecap: RecapPeriod {
        let month = MonthKey(date: .now)
        return .year(month.month == 1 ? month.year - 1 : month.year)
    }

    private func card<Content: View>(_ page: Page, title: String, symbol: String, detail: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        NavigationLink(value: page) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    IconBadge(systemName: symbol, color: TidePalette.accent(for: .calm), size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.headline)
                        Text(detail).font(.caption).foregroundStyle(TidePalette.secondaryText).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
        .tideHover(cornerRadius: 28)
    }

    private func tile<Graphic: View>(_ page: Page, title: String, symbol: String, detail: String? = nil,
                                   @ViewBuilder chart: () -> Graphic = { EmptyView() }) -> some View {
        NavigationLink(value: page) {
            VStack(alignment: .leading, spacing: 10) {
                IconBadge(systemName: symbol, color: TidePalette.accent(for: .calm), size: 34)
                #if os(macOS)
                chart()
                    .frame(height: 64)
                #endif
                Spacer(minLength: 0)
                Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(TidePalette.secondaryText).lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: tileHeight, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
        .tideHover()
    }
}

#if os(macOS)
extension ReportsView {
    /// "Ways to improve" as a strip across the top, not a card among the tiles.
    @ViewBuilder
    fileprivate func macInsights(_ tips: [Insights.Insight]) -> some View {
        NavigationLink(value: Page.insights) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    IconBadge(systemName: "lightbulb.fill", color: TidePalette.accent(for: .calm), size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Ways to improve").font(.headline)
                        Text(tips.isEmpty ? "Nothing to flag right now" : tips.count > 3 ? "\(tips.count) tips · the first 3 here" : "\(tips.count) tips")
                            .font(.caption).foregroundStyle(TidePalette.secondaryText)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                if !tips.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 20, alignment: .top)], alignment: .leading, spacing: 12) {
                        ForEach(Array(tips.prefix(3).enumerated()), id: \.offset) { _, tip in
                            InsightRow(tip: tip, compact: true)
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
        .tideHover(cornerRadius: 28)
    }
}
#endif

private var tileHeight: CGFloat {
    #if os(macOS)
    168
    #else
    112
    #endif
}

// MARK: - Tile charts (Mac)

private struct TileBars: View {
    var values: [Double]
    var color: Color

    var body: some View {
        Chart {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                BarMark(x: .value("Month", index), y: .value("Amount", value))
                    .foregroundStyle(value >= 0 ? color : TidePalette.accent(for: .over))
                    .cornerRadius(2)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .accessibilityHidden(true)
    }
}

private struct TileLine: View {
    var values: [Double]

    var body: some View {
        Chart {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                LineMark(x: .value("Month", index), y: .value("Amount", value))
                    .foregroundStyle(TidePalette.accent(for: .calm))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                AreaMark(x: .value("Month", index), y: .value("Amount", value))
                    .foregroundStyle(TidePalette.accent(for: .calm).opacity(0.15))
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: .automatic(includesZero: false))
        .accessibilityHidden(true)
    }
}

/// One bar split by where the month's money went.
private struct TileSplit: View {
    var slices: [ReportSlice]

    var body: some View {
        let total = slices.reduce(Decimal(0)) { $0 + $1.amount }
        GeometryReader { geometry in
            if total > 0 {
                HStack(spacing: 2) {
                    ForEach(slices) { slice in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(slice.color)
                            .frame(width: max(4, (geometry.size.width - 10) * (slice.amount.doubleValue / total.doubleValue)))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
        }
        .accessibilityHidden(true)
    }
}

/// This month's expense budgets: how much of the money is used up.
private struct TileProgress: View {
    var items: [MonthSnapshot.CategoryProgress]

    var body: some View {
        let available = items.reduce(Decimal(0)) { $0 + $1.line.available }
        let actual = items.reduce(Decimal(0)) { $0 + $1.line.actual }
        let used = available > 0 ? min(1, actual.doubleValue / available.doubleValue) : 0
        VStack(alignment: .leading, spacing: 6) {
            Spacer(minLength: 0)
            Text("\(Int((used * 100).rounded())) % used")
                .font(.title3.weight(.bold))
                .monospacedDigit()
            Capsule().fill(TidePalette.accent(for: .calm).opacity(0.18))
                .frame(height: 8)
                .overlay(alignment: .leading) {
                    GeometryReader { geometry in
                        Capsule().fill(TidePalette.accent(for: .calm)).frame(width: geometry.size.width * used)
                    }
                }
        }
    }
}

/// Share of the budget used in each of the last months (bars; over 100 % in red).
private struct TileBudgetMonths: View {
    var used: [Double]
    var fallback: [MonthSnapshot.CategoryProgress]

    var body: some View {
        if used.contains(where: { $0 > 0 }) {
            Chart {
                ForEach(Array(used.enumerated()), id: \.offset) { index, value in
                    BarMark(x: .value("Month", index), y: .value("Used", min(value, 1.5)))
                        .foregroundStyle(value > 1 ? TidePalette.accent(for: .over) : TidePalette.accent(for: .calm))
                        .cornerRadius(2)
                }
                RuleMark(y: .value("Budget", 1))
                    .foregroundStyle(.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .accessibilityHidden(true)
        } else {
            TileProgress(items: fallback)
        }
    }
}

private struct TileFigure: View {
    var value: String
    var caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            Text(value).font(.system(size: 30, weight: .bold)).monospacedDigit()
            Text(caption).font(.caption).foregroundStyle(TidePalette.secondaryText)
        }
    }
}

// MARK: - Shared pieces

/// A small month grid shaded by spending.
struct MiniHeatMap: View {
    var month: MonthKey
    var values: [Decimal]

    var body: some View {
        let levels = ReportMath.heatLevels(values)
        let offset = MonthGrid.leadingBlanks(month)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
            ForEach(0..<(offset + values.count), id: \.self) { index in
                if index < offset {
                    Color.clear.frame(height: 14)
                } else {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(HeatColor.color(levels[index - offset]))
                        .frame(height: 14)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

enum HeatColor {
    static func color(_ level: Int) -> Color {
        let accent = TidePalette.accent(for: .calm)
        switch level {
        case 0: return Color.primary.opacity(0.06)
        case 1: return accent.opacity(0.25)
        case 2: return accent.opacity(0.45)
        case 3: return accent.opacity(0.7)
        default: return accent
        }
    }
}

enum MonthGrid {
    /// Empty cells before the 1st, so days line up under weekday headers.
    static func leadingBlanks(_ month: MonthKey, calendar: Calendar = .current) -> Int {
        let weekday = calendar.component(.weekday, from: month.firstDay(calendar: calendar))
        return (weekday - calendar.firstWeekday + 7) % 7
    }

    static func weekdaySymbols(calendar: Calendar = .current) -> [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }
}

/// A donut of slices.
struct DonutChart: View {
    var slices: [ReportSlice]
    var size: CGFloat = 160

    var body: some View {
        Chart(slices) { slice in
            SectorMark(angle: .value("Amount", slice.amount.doubleValue), innerRadius: .ratio(0.6), angularInset: 1.5)
                .foregroundStyle(slice.color)
                .cornerRadius(3)
        }
        .chartLegend(.hidden)
        .frame(width: size, height: size)
        .overlay {
            if slices.isEmpty {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: size * 0.16).padding(size * 0.08)
            }
        }
    }
}

/// Income vs. spending bars per month, forecast months faded.
struct CashFlowBars: View {
    var months: [ReportMath.FlowMonth]
    var height: CGFloat = 200
    var compact = false
    /// Tapping a month's bars (not forecast months).
    var onMonth: ((MonthKey) -> Void)?

    var body: some View {
        Chart {
            ForEach(months) { month in
                BarMark(x: .value("Month", month.month.labelDate(), unit: .month),
                        y: .value("Amount", month.income.doubleValue))
                    .foregroundStyle(TidePalette.income.opacity(month.isForecast ? 0.35 : 1))
                    .position(by: .value("Type", "In"))
                    .cornerRadius(3)
                BarMark(x: .value("Month", month.month.labelDate(), unit: .month),
                        y: .value("Amount", month.spending.doubleValue))
                    .foregroundStyle(TidePalette.accent(for: .over).opacity(month.isForecast ? 0.35 : 1))
                    .position(by: .value("Type", "Out"))
                    .cornerRadius(3)
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { _ in
                AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
            }
        }
        .chartYAxis(compact ? .hidden : .automatic)
        .chartOverlay { proxy in
            if let onMonth {
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(.rect)
                        .onTapGesture { location in
                            guard let frame = proxy.plotFrame.map({ geometry[$0] }),
                                  let date: Date = proxy.value(atX: location.x - frame.origin.x) else { return }
                            let month = MonthKey(date: date)
                            if months.contains(where: { $0.month == month && !$0.isForecast }) { onMonth(month) }
                        }
                }
            }
        }
        .frame(height: height)
    }
}

/// One tip from "Ways to improve".
struct InsightRow: View {
    var tip: Insights.Insight
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: tip.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.15), in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text(tip.title).font(.subheadline.weight(.semibold))
                Text(tip.detail)
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
                    .lineLimit(compact ? 2 : nil)
                    .fixedSize(horizontal: false, vertical: !compact)
            }
            Spacer(minLength: 0)
        }
    }

    private var color: Color {
        switch tip.kind {
        case .spendingDown: TidePalette.income
        case .spendingUp, .overBudget: TidePalette.watch
        case .savingsRate, .unbudgeted: TidePalette.accent(for: .watch)
        case .subscriptions, .frequentPlace: TidePalette.accent(for: .calm)
        }
    }
}

/// A segmented choice of report period.
struct PeriodPicker: View {
    @Binding var period: ReportPeriod
    var options: [ReportPeriod] = ReportPeriod.allCases

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(options) { option in
                    Button {
                        period = option
                    } label: {
                        Text(option.title)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(option == period ? .regular.tint(TidePalette.accent(for: .calm).opacity(0.45)).interactive()
                                                  : .regular.interactive(), in: .capsule)
                    .accessibilityAddTraits(option == period ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
    }
}

/// Page wrapper with Tide's background and an export button.
struct ReportPage<Content: View>: View {
    var title: String
    var document: (() -> ReportDocument)?
    @ViewBuilder var content: Content
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .tideBackground(model.snapshot.summary.health)
        .navigationTitle(title)
        .inlineTitle()
        .tideToolbar {
            if let document {
                ToolbarItem(placement: .tideTrailing) {
                    ReportExportMenu(document: document)
                }
            }
        }
    }
}
