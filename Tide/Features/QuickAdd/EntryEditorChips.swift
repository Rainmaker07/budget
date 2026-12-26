import SwiftUI
import TideKit

/// Two rows of swipeable category chips. Long-press to manage categories.
struct CategoryChips: View {
    var categories: [BudgetCategory]
    @Binding var selection: BudgetCategory?
    var onManage: () -> Void

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 8) {
                            ForEach(rowItems(row), id: \.objectID) { category in
                                chip(category)
                            }
                            if row == 1 {
                                Button(action: onManage) {
                                    Image(systemName: "slider.horizontal.3")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(width: 40, height: 40)
                                        .glassEffect(.regular.interactive(), in: .circle)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Edit categories")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -16)
    }

    /// Splits categories across two rows, keeping the order reading left to right.
    private func rowItems(_ row: Int) -> [BudgetCategory] {
        let half = (categories.count + 1) / 2
        return row == 0 ? Array(categories.prefix(half)) : Array(categories.dropFirst(half))
    }

    private func chip(_ category: BudgetCategory) -> some View {
        let isSelected = selection == category
        return Button {
            withTideAnimation(.snappy) { selection = category }
        } label: {
            HStack(spacing: 6) {
                SymbolImage(name: category.symbol, size: 15)
                    .foregroundStyle(isSelected ? .white : category.color)
                Text(category.displayName)
                    .foregroundStyle(isSelected ? .white : .primary)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(height: 40)
            .glassEffect(isSelected ? .regular.tint(category.color).interactive() : .regular.interactive(),
                         in: .capsule)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Edit categories…", systemImage: "slider.horizontal.3", action: onManage)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Picks a pocket inside an account, when it has any (0.5.10).
struct PocketChip: View {
    let account: Account?
    @Binding var selection: Pocket?
    var title: String

    var body: some View {
        let pockets = account?.balanceAccount.pocketList ?? []
        if !pockets.isEmpty {
            Menu {
                Button("No pocket", systemImage: "tray") { selection = nil }
                ForEach(pockets, id: \.objectID) { option in
                    Button(option.displayName, systemImage: option.symbol) { selection = option }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: selection?.symbol ?? "tray")
                        .foregroundStyle(selection?.color ?? .secondary)
                    Text(selection?.displayName ?? title).lineLimit(1)
                }
                .detailChip()
            }
            .accessibilityLabel("\(title) \(selection?.displayName ?? "none")")
        }
    }
}

extension View {
    func detailChip() -> some View {
        font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .glassEffect(.regular.interactive(), in: .capsule)
    }
}
