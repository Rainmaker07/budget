import Charts
import CoreData
import SwiftUI
import TideKit

/// An account's balance after every transaction. Scroll sideways through the
/// history; press (Mac: hover) a point to see the transaction and the balance
/// it left. The picked transaction is highlighted in the list below.
struct AccountTrailChart: View {
    let trail: [AccountStore.TrailPoint]
    let color: Color
    let currency: CurrencyCode
    @Binding var selected: NSManagedObjectID?

    /// The points drawn: with many transactions, the last balance of each day
    /// (several steps within one day can't be told apart at this scale, and
    /// thousands of marks make the graph slow).
    private let drawn: [AccountStore.TrailPoint]

    @State private var pickedDate: Date?
    @State private var scrollX: Date

    private static let day: TimeInterval = 86_400

    init(trail: [AccountStore.TrailPoint], color: Color, currency: CurrencyCode, selected: Binding<NSManagedObjectID?>) {
        self.trail = trail
        self.color = color
        self.currency = currency
        _selected = selected
        drawn = Self.thinned(trail)
        let last = trail.last?.date ?? .now
        let first = trail.first?.date ?? last
        let visible = Self.visibleLength(first: first, last: last)
        _scrollX = State(initialValue: last.addingTimeInterval(-visible))
    }

    private static func thinned(_ trail: [AccountStore.TrailPoint]) -> [AccountStore.TrailPoint] {
        guard trail.count > 400 else { return trail }
        let calendar = Calendar.current
        var result: [AccountStore.TrailPoint] = []
        result.reserveCapacity(trail.count / 2)
        for (index, point) in trail.enumerated() {
            let isLastOfDay = index == trail.count - 1 || !calendar.isDate(point.date, inSameDayAs: trail[index + 1].date)
            if isLastOfDay { result.append(point) }
        }
        return result
    }

    /// Up to about four months at a time; shorter histories fit whole.
    private static func visibleLength(first: Date, last: Date) -> TimeInterval {
        min(max(last.timeIntervalSince(first) * 1.04, 14 * day), 120 * day)
    }

    private var visible: TimeInterval {
        Self.visibleLength(first: trail.first?.date ?? .now, last: trail.last?.date ?? .now)
    }

    private var point: AccountStore.TrailPoint? {
        guard let selected else { return nil }
        return trail.first { $0.id == selected }
    }

    var body: some View {
        Chart {
            ForEach(drawn) { item in
                LineMark(x: .value("Date", item.date), y: .value("Balance", item.balance.doubleValue))
                    .foregroundStyle(color)
                    .interpolationMethod(.stepEnd)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                if drawn.count <= 150 {
                    PointMark(x: .value("Date", item.date), y: .value("Balance", item.balance.doubleValue))
                        .foregroundStyle(color)
                        .symbolSize(16)
                }
            }
            if let point {
                RuleMark(x: .value("Date", point.date))
                    .foregroundStyle(.secondary.opacity(0.4))
                PointMark(x: .value("Date", point.date), y: .value("Balance", point.balance.doubleValue))
                    .foregroundStyle(color)
                    .symbolSize(110)
                    .annotation(position: .top, spacing: 6, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        tooltip(point)
                    }
            }
        }
        .chartXSelection(value: $pickedDate)
        .chartScrollableAxes(.horizontal)
        .chartXVisibleDomain(length: visible)
        .chartScrollPosition(x: $scrollX)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            }
        }
        .onChange(of: pickedDate) {
            guard let date = pickedDate else { return }
            selected = trail.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.id
        }
        .onChange(of: selected) {
            // A row picked in the list: scroll the graph so its marker is in view.
            guard let point, pickedDate == nil || abs(point.date.timeIntervalSince(pickedDate ?? point.date)) > Self.day else { return }
            let half = visible / 2
            withTideAnimation(.snappy) { scrollX = point.date.addingTimeInterval(-half) }
        }
        .accessibilityLabel("Balance after each transaction")
    }

    private func tooltip(_ point: AccountStore.TrailPoint) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(point.date.formatted(.dateTime.day().month(.abbreviated).year())) · \(point.title)")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            HStack(spacing: 6) {
                Text(Money(point.change, currency).formatted(signed: true))
                    .foregroundStyle(point.change < 0 ? TidePalette.accent(for: .over) : TidePalette.income)
                Text("→ \(Money(point.balance, currency).formatted())").fontWeight(.bold)
            }
            .font(.caption)
            .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
    }
}
