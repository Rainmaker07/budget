import Charts
import CoreData
import SwiftUI
import TideKit

/// Income for a month: received so far, what's still expected from
/// recurring income, and the last six months as bars. Tapping opens the
/// month's income in Activity. Used on Home, Plan, Wealth and Reports.
struct MonthIncomeCard: View {
    /// The month shown (the last bar).
    var month: MonthKey
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        let household = model.household
        let months = ReportsStore.monthlyFlow(household, context: context, last: month, count: 6)
        let current = months.last
        let received = current?.income ?? 0
        let previous = months.dropLast().last?.income
        let isThisMonth = month == MonthKey(date: .now)
        let expected = isThisMonth ? RecurringStore.upcomingIncome(in: month, household: household, context: context) : 0

        Button {
            model.activityRequest = .monthIncome(month)
            model.selectedTab = .activity
        } label: {
            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Income · \(month.firstDay().formatted(.dateTime.month(.wide)))")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(TidePalette.secondaryText)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    AmountText(money: Money(received, model.currency), cents: false)
                        .font(.tideNumber(34, weight: .bold))
                        .foregroundStyle(TidePalette.income)
                    Text(detail(received: received, previous: previous, expected: expected))
                        .font(.footnote)
                        .foregroundStyle(TidePalette.secondaryText)
                    Chart(months) { point in
                        BarMark(x: .value("Month", point.month.firstDay(), unit: .month),
                                y: .value("Income", point.income.doubleValue))
                            .foregroundStyle(TidePalette.income.opacity(point.month == month ? 1 : 0.4))
                            .cornerRadius(4)
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .month)) { _ in
                            AxisValueLabel(format: .dateTime.month(.narrow))
                        }
                    }
                    .chartYAxis(.hidden)
                    .frame(height: 60)
                }
            }
            .contentShape(.rect(cornerRadius: 28))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows this month's income transactions")
    }

    private func detail(received: Decimal, previous: Decimal?, expected: Decimal) -> String {
        var parts: [String] = []
        if expected > 0 { parts.append("\(model.money(expected).formatted(cents: false)) more expected") }
        if let previous, previous > 0 {
            let change = received - previous
            parts.append("\(model.money(change).formatted(cents: false, signed: true)) vs. last month")
        }
        return parts.isEmpty ? "received" : parts.joined(separator: " · ")
    }
}
