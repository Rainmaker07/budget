#if os(macOS)
import SwiftUI
import TideKit

/// Plan on the Mac: "Where the budget goes", one bar per expense category,
/// biggest budget first. A bar's length is the category's budget (against
/// the biggest one), the filled part what has been spent; over budget, the
/// fill turns coral. Clicking a row opens that budget.
struct MacBudgetBar: View {
    let items: [MonthSnapshot.CategoryProgress]
    let currency: CurrencyCode
    var onSelect: (BudgetCategory) -> Void = { _ in }

    var body: some View {
        let rows = items.filter { $0.line.available > 0 }.sorted { $0.line.available > $1.line.available }
        let total = rows.reduce(Decimal(0)) { $0 + $1.line.available }
        let spent = rows.reduce(Decimal(0)) { $0 + $1.line.actual }
        let biggest = rows.first?.line.available.doubleValue ?? 1
        if total > 0 {
            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Where the budget goes").font(.headline)
                        Spacer()
                        Text("\(Money(spent, currency).formatted(cents: false)) of \(Money(total, currency).formatted(cents: false)) spent")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    .padding(.bottom, 2)
                    ForEach(rows) { item in
                        Button {
                            onSelect(item.category)
                        } label: {
                            row(item, biggest: biggest)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func row(_ item: MonthSnapshot.CategoryProgress, biggest: Double) -> some View {
        let available = item.line.available.doubleValue
        let share = min(1, available / biggest)
        let filled = min(1, max(0, item.line.actual.doubleValue / available))
        let over = item.line.actual > item.line.available
        let color = over ? TidePalette.accent(for: .over) : item.category.color
        return HStack(spacing: 12) {
            Text(item.category.displayName)
                .font(.callout)
                .lineLimit(1)
                .frame(width: 130, alignment: .leading)
            GeometryReader { geometry in
                let width = max(10, geometry.size.width * share)
                Capsule()
                    .fill(item.category.color.opacity(0.2))
                    .frame(width: width)
                    .overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: width * filled)
                    }
            }
            .frame(height: 12)
            (Text(Money(item.line.actual, currency).formatted(cents: false)).fontWeight(.semibold)
             + Text(" of \(Money(item.line.available, currency).formatted(cents: false))").foregroundStyle(TidePalette.secondaryText))
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 150, alignment: .trailing)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.category.displayName): \(Money(item.line.actual, currency).formatted(cents: false)) of \(Money(item.line.available, currency).formatted(cents: false))\(over ? ", over budget" : "")")
    }
}
#endif
