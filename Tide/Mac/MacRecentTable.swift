#if os(macOS)
import SwiftUI
import TideKit

/// Home's "Recent" on the Mac: a table with the payee, category, account,
/// date and amount, instead of phone-sized rows.
struct MacRecentTable: View {
    var entries: [LedgerEntry]

    var body: some View {
        GlassCard(padding: 6) {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    Color.clear.frame(width: 32, height: 1)
                    Text("Payee").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Category").frame(width: 190, alignment: .leading)
                    Text("Account").frame(width: 190, alignment: .leading)
                    Text("Date").frame(width: 100, alignment: .leading)
                    Text("Amount").frame(width: 110, alignment: .trailing)
                }
                .font(.caption.weight(.bold))
                .textCase(.uppercase)
                .foregroundStyle(TidePalette.secondaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                ForEach(entries, id: \.objectID) { entry in
                    Divider().padding(.horizontal, 12)
                    NavigationLink {
                        EntryDetailView(entry: entry)
                    } label: {
                        MacRecentRow(entry: entry)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct MacRecentRow: View {
    @ObservedObject var entry: LedgerEntry
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            EntryLogo(entry: entry, size: 32)
            Text(entry.title)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(entry.category?.path ?? entry.typeTitle)
                .lineLimit(1)
                .frame(width: 190, alignment: .leading)
            Text(accountText)
                .lineLimit(1)
                .frame(width: 190, alignment: .leading)
            Text(entry.date ?? .distantPast, format: .dateTime.day().month(.abbreviated).year())
                .frame(width: 100, alignment: .leading)
            Text(amountText)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .frame(width: 110, alignment: .trailing)
        }
        .font(.callout)
        .foregroundStyle(.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(hovering ? TidePalette.accent(for: .calm).opacity(0.10) : .clear, in: .rect(cornerRadius: 12))
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }

    private var accountText: String {
        let from = entry.account?.shortLabel
        if entry.kind == .transfer, let to = entry.toAccount?.shortLabel {
            return [from, to].compactMap { $0 }.joined(separator: " → ")
        }
        return from ?? ""
    }

    private var amountText: String {
        if entry.isExchange { return entry.original.formatted() }
        let money = Money(entry.base, entry.household?.currency ?? .eur)
        switch entry.kind {
        case .income: return money.formatted(signed: true)
        case .expense: return (-money).formatted(signed: true)
        case .transfer: return money.formatted()
        }
    }
}
#endif
