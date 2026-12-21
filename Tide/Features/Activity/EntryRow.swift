import SwiftUI
import TideKit

/// One transaction: place logo (with who paid), place name, time and
/// category, amount (and the original amount when paid abroad).
struct EntryRow: View {
    @ObservedObject var entry: LedgerEntry
    /// Show the date instead of the time (for lists not grouped by day).
    var showsDate = false
    @AppStorage("settings.verify.enabled") private var verifyEnabled = false

    var body: some View {
        HStack(spacing: 12) {
            EntryLogo(entry: entry, size: 44)
                .overlay(alignment: .bottomTrailing) {
                    if entry.paidByOther {
                        Image(systemName: "gift.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background(TidePalette.accent(for: .calm), in: .circle)
                            .offset(x: 3, y: 3)
                    } else if let payer = entry.payer, (entry.household?.memberList.count ?? 0) > 1 {
                        MemberAvatar(member: payer, size: 18)
                            .offset(x: 3, y: 3)
                    }
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(TidePalette.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if verifyEnabled { VerifyButton(entry: entry) }

            VStack(alignment: .trailing, spacing: 3) {
                Text(amountText)
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(amountColor)
                if let received = entry.exchangeReceived {
                    Text("→ \(received.formatted())")
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(TidePalette.secondaryText)
                } else if entry.isForeign {
                    Text(entry.original.formatted())
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(TidePalette.secondaryText)
                }
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var currency: CurrencyCode { entry.household?.currency ?? .eur }

    private var subtitle: String {
        let when = entry.date.map { showsDate ? $0.formatted(.dateTime.day().month(.abbreviated).year()) : $0.formatted(date: .omitted, time: .shortened) }
        var parts = [when].compactMap { $0 }
        // The category is the title when there's no place; don't repeat it.
        if entry.isSplit {
            // Split transactions list their parts' count instead.
        } else if entry.placeName != nil, let category = entry.category {
            parts.append(category.displayName)
        } else if entry.placeName == nil, let parent = entry.category?.parent {
            parts.append(parent.displayName)
        }
        if entry.isSplit { parts.append("Split · \(entry.splitList.count)") }
        if let account = entry.account, (entry.household?.spendingAccounts.count ?? 0) > 1 {
            parts.append(account.shortLabel)
        }
        if !PocketStore.isPocketMove(entry), let pockets = PocketStore.label(for: entry) { parts.append(pockets) }
        if entry.isPending { parts.append("To confirm") }
        if let name = entry.paidByName { parts.insert("Paid by \(name)", at: min(1, parts.count)) }
        if let counting = EntryCountingLabel.text(for: entry, currency: currency) { parts.insert(counting, at: min(1, parts.count)) }
        if entry.isAbroad { parts.insert(Country.flag(entry.country), at: 0) }
        return parts.joined(separator: " · ")
    }

    private var amountText: String {
        let money = Money(entry.base, currency)
        if entry.isExchange { return entry.original.formatted() }
        switch entry.kind {
        case .income: return money.formatted(signed: true)
        case .expense: return (-money).formatted(signed: true)
        case .transfer: return money.formatted()
        }
    }

    private var amountColor: Color {
        if entry.paidByOther { return TidePalette.secondaryText }
        switch entry.kind {
        case .income: return TidePalette.income
        case .expense: return .primary
        case .transfer: return entry.category?.color ?? .secondary
        }
    }
}

/// Checkmark for the data-entry phase: tap to mark a transaction as checked
/// against the real one.
struct VerifyButton: View {
    @ObservedObject var entry: LedgerEntry

    var body: some View {
        Button {
            withAnimation(.snappy) { entry.setVerified(!entry.verified) }
            entry.managedObjectContext?.saveReporting()
        } label: {
            Image(systemName: entry.verified ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(entry.verified ? TidePalette.income : TidePalette.secondaryText)
                .frame(width: 32, height: 32)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(entry.verified ? "Verified" : "Not verified")
        .accessibilityHint("Double tap to change")
    }
}
