import Charts
import CoreData
import SwiftUI
import TideKit

/// Net worth ahead: where today's net worth goes if you keep earning and
/// spending like in the past months (0.5.9).
struct ProjectionReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var years = 1
    @State private var data: ProjectionData?

    var body: some View {
        ReportPage(title: "Net worth ahead", document: nil) {
            Picker("Years", selection: $years) {
                Text("1 year").tag(1)
                Text("3 years").tag(3)
                Text("5 years").tag(5)
                Text("10 years").tag(10)
            }
            .pickerStyle(.segmented)

            if let data {
                content(data)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            }
        }
        .task(id: model.dataVersion) { data = ProjectionData.load(model.household, context: context, years: 10) }
    }

    @ViewBuilder
    private func content(_ data: ProjectionData) -> some View {
        let months = years * 12
        let result = data.result
        let points = result.points.filter { $0.monthsAhead <= months }
        let end = points.last

        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("In \(years == 1 ? "1 year" : "\(years) years")")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TidePalette.secondaryText)
                AmountText(money: Money(end?.expected ?? data.current, model.currency), cents: false)
                    .font(.tideNumber(40, weight: .bold))
                    .foregroundStyle((end?.expected ?? 0) < 0 ? TidePalette.accent(for: .over) : .primary)
                if let end, end.high != end.low {
                    Text("Likely between \(model.money(end.low).formatted(cents: false)) and \(model.money(end.high).formatted(cents: false))")
                        .font(.footnote)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                chart(data, points: points)
                HStack(spacing: 14) {
                    Label("So far", systemImage: "line.diagonal").foregroundStyle(TidePalette.accent(for: .calm))
                    Label("Ahead", systemImage: "line.diagonal").foregroundStyle(TidePalette.income)
                }
                .font(.caption)
            }
        }

        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Net worth now", value: model.money(data.current).formatted(cents: false))
                LabeledContent(result.monthlyChange >= 0 ? "Kept per month" : "Short per month",
                               value: model.money(abs(result.monthlyChange)).formatted(cents: false))
                if result.monthlySpread > 0 {
                    LabeledContent("Typical swing", value: "± \(model.money(result.monthlySpread).formatted(cents: false))")
                }
                LabeledContent("Based on", value: result.basedOnMonths == 1 ? "1 month" : "\(result.basedOnMonths) months")
            }
            .font(.subheadline)
        }

        let milestones = NetWorthProjection.milestones(above: data.current)
        if !milestones.isEmpty {
            SectionHeader(title: "Milestones", detail: nil)
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(Array(milestones.enumerated()), id: \.offset) { index, target in
                        if index > 0 { Divider().padding(.leading, 12) }
                        HStack {
                            Text(model.money(target).formatted(cents: false))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                            Spacer()
                            Text(when(target, data: data))
                                .font(.subheadline)
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                        .padding(12)
                    }
                }
            }
        }

        Text(result.basedOnMonths == 0
             ? "Not enough history yet: once you have a full month of income and spending, Tides projects from it."
             : "A straight line from the average of income minus spending over the last \(result.basedOnMonths == 1 ? "month" : "\(result.basedOnMonths) months"). It doesn't include investment growth, price changes, interest or one-off events; the range widens with how much months usually differ.")
            .font(.caption)
            .foregroundStyle(TidePalette.secondaryText)
    }

    private func chart(_ data: ProjectionData, points: [NetWorthProjection.Point]) -> some View {
        let now = MonthKey(date: .now)
        return Chart {
            ForEach(data.history, id: \.month) { item in
                LineMark(x: .value("Month", item.month.labelDate(), unit: .month),
                         y: .value("Net worth", item.total.doubleValue),
                         series: .value("Line", "So far"))
                    .foregroundStyle(TidePalette.accent(for: .calm))
                    .interpolationMethod(.monotone)
            }
            ForEach(points, id: \.monthsAhead) { point in
                let date = now.adding(months: point.monthsAhead).firstDay()
                AreaMark(x: .value("Month", date, unit: .month),
                         yStart: .value("Low", point.low.doubleValue),
                         yEnd: .value("High", point.high.doubleValue))
                    .foregroundStyle(TidePalette.income.opacity(0.15))
                LineMark(x: .value("Month", date, unit: .month),
                         y: .value("Net worth", point.expected.doubleValue),
                         series: .value("Line", "Ahead"))
                    .foregroundStyle(TidePalette.income)
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits))
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text(model.money(Decimal(v)).formatted(cents: false)) }
                }
            }
        }
        .frame(height: 200)
        .accessibilityLabel("Net worth so far and ahead")
    }

    private func when(_ target: Decimal, data: ProjectionData) -> String {
        guard let months = NetWorthProjection.monthsToReach(target, from: data.current, monthlyChange: data.result.monthlyChange) else {
            return "Not at this pace"
        }
        let date = MonthKey(date: .now).adding(months: months).labelDate().formatted(.dateTime.month(.abbreviated).year())
        let years = months / 12, rest = months % 12
        let span = years == 0 ? "\(rest) mo" : rest == 0 ? "\(years) yr" : "\(years) yr \(rest) mo"
        return "\(date) · \(span)"
    }
}

/// Net worth now, its last 12 months and the projection.
struct ProjectionData {
    var current: Decimal
    var history: [(month: MonthKey, total: Decimal)]
    var result: NetWorthProjection.Result

    /// Months of income and spending the projection averages over.
    static let historyMonths = 12

    @MainActor
    static func load(_ household: Household, context: NSManagedObjectContext, years: Int) -> ProjectionData {
        let current = AccountStore.netWorth(household).total
        let history = AccountStore.netWorthHistory(household, months: 12).map { (month: $0.month, total: $0.worth.total) }
        return ProjectionData(current: current, history: history,
                              result: projection(household, context: context, current: current, months: years * 12))
    }

    /// Only full months count, and none before you started (no income or spending).
    @MainActor
    static func projection(_ household: Household, context: NSManagedObjectContext, current: Decimal,
                           months: Int) -> NetWorthProjection.Result {
        let flows = ReportsStore.monthlyFlow(household, context: context, last: MonthKey(date: .now).previous, count: historyMonths)
        let net = flows.drop(while: { $0.income == 0 && $0.spending == 0 }).map(\.net)
        return NetWorthProjection.project(current: current, monthlyNet: Array(net), months: months)
    }
}
