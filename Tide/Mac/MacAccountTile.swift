#if os(macOS)
import Charts
import SwiftUI
import TideKit

/// An account as a tile for the Mac's Wealth screen: name, balance and a
/// small line of the last year.
struct MacAccountTile: View {
    @ObservedObject var account: Account
    let currency: CurrencyCode
    @Environment(AppModel.self) private var model

    var body: some View {
        let balance = AccountStore.balance(of: account)
        let history = account.kind.hasOwnBalance ? AccountStore.balanceHistory(account, months: 12) : []
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IconBadge(systemName: account.symbol, color: account.color, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.shortLabel).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(TidePalette.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if account.kind.hasOwnBalance {
                Text(account.kind.isLiability
                     ? "\(Money(-balance, account.currency).formatted(cents: false)) owed"
                     : Money(balance, account.currency).formatted(cents: false))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(account.kind.isLiability && balance < 0 ? TidePalette.accent(for: .over) : .primary)
                if history.count > 1 {
                    Chart {
                        ForEach(Array(history.enumerated()), id: \.offset) { index, point in
                            LineMark(x: .value("Month", index), y: .value("Balance", point.balance.doubleValue))
                                .foregroundStyle(account.color)
                                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                        }
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 34)
                    .accessibilityHidden(true)
                }
            } else {
                Text("Spends from its account").font(.caption).foregroundStyle(TidePalette.secondaryText)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect(cornerRadius: 24))
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
        .tideHover()
        .contextMenu {
            Button("Show Transactions", systemImage: "list.bullet.rectangle") {
                model.accountFilter = account.objectID
                model.pocketFilter = nil
                model.selectedTab = .activity
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts = [account.ownerLabel, account.institution, account.kind.title].compactMap { $0?.isEmpty == false ? $0 : nil }
        if account.currency != currency { parts.append(account.currency.rawValue) }
        return parts.joined(separator: " · ")
    }
}
#endif
