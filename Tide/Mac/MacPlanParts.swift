#if os(macOS)
import SwiftUI
import TideKit

/// Plan on the Mac: one stacked bar showing how the month's expense budget
/// splits across categories, each block filled by what has been spent.
struct MacBudgetBar: View {
    let items: [MonthSnapshot.CategoryProgress]
    let currency: CurrencyCode

    var body: some View {
        let segments = items.filter { $0.line.available > 0 }
        let total = segments.reduce(Decimal(0)) { $0 + $1.line.available }
        let spent = segments.reduce(Decimal(0)) { $0 + $1.line.actual }
        if total > 0 {
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Where the budget goes").font(.headline)
                        Spacer()
                        Text("\(Money(spent, currency).formatted(cents: false)) of \(Money(total, currency).formatted(cents: false)) spent")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    GeometryReader { geometry in
                        let gaps = CGFloat(max(segments.count - 1, 0)) * 3
                        HStack(spacing: 3) {
                            ForEach(segments) { item in
                                let share = item.line.available.doubleValue / total.doubleValue
                                let width = max(8, (geometry.size.width - gaps) * share)
                                let filled = min(1, max(0, item.line.actual.doubleValue / item.line.available.doubleValue))
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 8).fill(item.category.color.opacity(0.25))
                                    RoundedRectangle(cornerRadius: 8).fill(item.category.color).frame(width: width * filled)
                                    if width > 90 {
                                        Text(item.category.displayName)
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                            .padding(.horizontal, 8)
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .frame(width: width)
                                .help("\(item.category.displayName): \(Money(item.line.actual, currency).formatted(cents: false)) of \(Money(item.line.available, currency).formatted(cents: false))")
                            }
                        }
                    }
                    .frame(height: 34)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Budget split by category")
                }
            }
        }
    }
}
#endif
