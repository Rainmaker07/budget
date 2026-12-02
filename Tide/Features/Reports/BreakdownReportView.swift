import Charts
import CoreData
import SwiftUI
import TideKit

/// Spending broken down by category, place, person, account or country,
/// as a donut or bars, with drill-down into categories and a comparison
/// with the period before.
struct BreakdownReportView: View {
    enum Style: String, CaseIterable, Identifiable {
        case donut, bars
        var id: String { rawValue }
    }

    var parent: BudgetCategory?
    var initialPeriod: ReportPeriod = .thisMonth

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var period: ReportPeriod = .thisMonth
    @State private var grouping: ReportGrouping = .category
    @State private var style: Style = .donut
    @State private var compares = false
    @State private var didSetUp = false
    @State private var drill: ReportDrill?
    @State private var tappedBar: String?

    var body: some View {
        let household = model.household
        let slices = ReportsStore.breakdown(household, context: context, in: period.interval(),
                                            by: parent == nil ? grouping : .category, within: parent)
        let previous = period.previous().map {
            ReportsStore.breakdown(household, context: context, in: $0, by: parent == nil ? grouping : .category, within: parent)
        } ?? []
        let previousByKey = Dictionary(previous.map { ($0.key, $0.amount) }, uniquingKeysWith: +)
        let total = slices.reduce(Decimal(0)) { $0 + $1.amount }
        let previousTotal = previous.reduce(Decimal(0)) { $0 + $1.amount }

        ReportPage(title: parent?.displayName ?? "Spending breakdown",
                   document: { document(slices, previous: previousByKey) }) {
            PeriodPicker(period: $period)

            if parent == nil {
                Picker("Group by", selection: $grouping) {
                    ForEach(ReportGrouping.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            GlassCard {
                VStack(spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Spent").font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
                            Text(model.money(total).formatted(cents: false)).font(.tideNumber(30, weight: .bold))
                        }
                        Spacer()
                        if period != .allTime {
                            change(total, previousTotal)
                        }
                    }
                    Picker("Chart", selection: $style) {
                        Image(systemName: "chart.pie.fill").tag(Style.donut).accessibilityLabel("Donut")
                        Image(systemName: "chart.bar.xaxis").tag(Style.bars).accessibilityLabel("Bars")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 120)
                    .frame(maxWidth: .infinity, alignment: .trailing)

                    if slices.isEmpty {
                        Text("Nothing spent in this period.")
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    } else if style == .donut {
                        DonutChart(slices: Array(slices.prefix(10)), size: 200)
                            .frame(maxWidth: .infinity)
                    } else {
                        Chart(slices.prefix(12)) { slice in
                            BarMark(x: .value("Amount", slice.amount.doubleValue), y: .value("Group", slice.label))
                                .foregroundStyle(slice.color)
                                .cornerRadius(4)
                            if compares, let before = previousByKey[slice.key] {
                                PointMark(x: .value("Amount", before.doubleValue), y: .value("Group", slice.label))
                                    .symbol(.diamond)
                                    .foregroundStyle(Color.primary)
                            }
                        }
                        .chartLegend(.hidden)
                        .chartYSelection(value: $tappedBar)
                        .frame(height: CGFloat(min(slices.count, 12)) * 30 + 20)
                    }
                }
            }

            if period != .allTime {
                Toggle("Compare with \(period.previousTitle)", isOn: $compares)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 4)
            }

            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(slices) { slice in
                        if parent == nil, grouping == .category, let id = slice.categoryID,
                           let category = try? context.existingObject(with: id) as? BudgetCategory,
                           !category.allChildren.isEmpty {
                            NavigationLink {
                                BreakdownReportView(parent: category, initialPeriod: period)
                            } label: {
                                row(slice, total: total, previous: previousByKey[slice.key], drills: true)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                drill = transactions(for: slice)
                            } label: {
                                row(slice, total: total, previous: previousByKey[slice.key], drills: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .onAppear {
            guard !didSetUp else { return }
            didSetUp = true
            period = initialPeriod
        }
        .onChange(of: tappedBar) {
            guard let label = tappedBar else { return }
            tappedBar = nil
            let slices = ReportsStore.breakdown(model.household, context: context, in: period.interval(),
                                                by: parent == nil ? grouping : .category, within: parent)
            if let slice = slices.first(where: { $0.label == label }) { drill = transactions(for: slice) }
        }
        .reportDrill($drill)
    }

    /// The transactions behind a slice.
    private func transactions(for slice: ReportSlice) -> ReportDrill {
        let by: ReportGrouping = parent == nil ? grouping : .category
        let entries = ReportsStore.entries(forSlice: slice.key, model.household, context: context, in: period.interval(),
                                           by: by, within: parent)
        return ReportDrill(title: slice.label, subtitle: period.title, entries: entries, order: .largest)
    }

    private func row(_ slice: ReportSlice, total: Decimal, previous: Decimal?, drills: Bool) -> some View {
        let share = total > 0 ? (slice.amount / total).doubleValue : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                if let symbol = slice.symbol {
                    IconBadge(systemName: symbol, color: slice.color, size: 28)
                } else {
                    Circle().fill(slice.color).frame(width: 12, height: 12).frame(width: 28)
                }
                Text(slice.label).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(model.money(slice.amount).formatted(cents: false)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    if compares, period != .allTime {
                        Text("\(model.money(previous ?? 0).formatted(cents: false)) before")
                            .font(.caption2).foregroundStyle(TidePalette.secondaryText)
                    } else {
                        Text(share.formatted(.percent.precision(.fractionLength(0))))
                            .font(.caption2).foregroundStyle(TidePalette.secondaryText)
                    }
                }
                if drills {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            GeometryReader { proxy in
                Capsule().fill(slice.color.opacity(0.8)).frame(width: max(proxy.size.width * share, 3), height: 5)
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(.rect)
    }

    private func change(_ total: Decimal, _ before: Decimal) -> some View {
        let difference = total - before
        let up = difference > 0
        return VStack(alignment: .trailing, spacing: 2) {
            Text("vs. \(period.previousTitle)").font(.caption).foregroundStyle(TidePalette.secondaryText)
            Label(model.money(difference).formatted(cents: false, signed: true),
                  systemImage: up ? "arrow.up.right" : "arrow.down.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(up ? TidePalette.accent(for: .over) : TidePalette.income)
        }
    }

    private func document(_ slices: [ReportSlice], previous: [String: Decimal]) -> ReportDocument {
        let rows = slices.map { slice in
            [slice.label, model.money(slice.amount).formatted(), model.money(previous[slice.key] ?? 0).formatted()]
        }
        let title = parent.map { "Spending in \($0.displayName)" } ?? "Spending by \(grouping.title.lowercased())"
        return ReportDocument(title: title, subtitle: period.title, tables: [
            .init(title: title, header: [grouping.title, period.title, "Before"], rows: rows),
        ])
    }
}
