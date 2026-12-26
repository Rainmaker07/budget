#if os(macOS)
import CoreData
import SwiftUI
import TideKit

/// Which screens show the accounts sidebar: all of them unless switched off
/// (Settings → Accounts sidebar, the toolbar button or View ▸ Accounts Sidebar).
/// Stored as the comma-separated tabs that hide it.
enum MacSidebarSetting {
    static let key = SettingsKey.macHiddenSidebars

    static func hidden(_ raw: String) -> Set<String> {
        Set(raw.split(separator: ",").map(String.init))
    }

    static func isVisible(_ tab: AppTab, in raw: String) -> Bool {
        !hidden(raw).contains(tab.rawValue)
    }

    static func setting(_ tab: AppTab, visible: Bool, in raw: String) -> String {
        var tabs = hidden(raw)
        if visible { tabs.remove(tab.rawValue) } else { tabs.insert(tab.rawValue) }
        return tabs.sorted().joined(separator: ",")
    }

    /// Flips the sidebar for one screen (menu command).
    static func toggle(_ tab: AppTab) {
        let raw = UserDefaults.standard.string(forKey: key) ?? ""
        UserDefaults.standard.set(setting(tab, visible: !isVisible(tab, in: raw), in: raw), forKey: key)
    }
}

/// Net worth and every account with its balance (pockets underneath), as a
/// frosted panel on the left. Choosing an account shows its transactions in
/// Activity; the net worth line opens Wealth.
struct MacSidebar: View {
    @Environment(AppModel.self) private var model
    @State private var addingCash = false

    var body: some View {
        let _ = model.dataVersion
        let household = model.household
        let accounts = AccountStore.ownBalanceAccounts(household).filter { !$0.isArchived }
        let groups = grouped(accounts)
        let worth = AccountStore.netWorth(household).total

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    model.accountFilter = nil
                    model.pocketFilter = nil
                    model.selectedTab = .wealth
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Net worth")
                            .font(.caption.weight(.bold))
                            .tracking(0.6)
                            .textCase(.uppercase)
                            .foregroundStyle(TidePalette.secondaryText)
                        Text(Money(worth, model.currency).formatted(cents: false))
                            .font(.system(size: 26, weight: .bold))
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Open Wealth")

                row(title: "All accounts", symbol: "tray.full.fill", color: TidePalette.accent(for: .calm), value: nil,
                    selected: model.accountFilter == nil) {
                    model.accountFilter = nil
                    model.pocketFilter = nil
                }

                ForEach(groups, id: \.title) { group in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title)
                            .font(.caption.weight(.bold))
                            .tracking(0.6)
                            .textCase(.uppercase)
                            .foregroundStyle(TidePalette.secondaryText)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 2)
                        ForEach(group.accounts, id: \.objectID) { account in
                            row(title: account.displayName, symbol: account.symbol, color: account.color,
                                value: Money(AccountStore.balance(of: account), account.currency).formatted(cents: false),
                                selected: model.accountFilter == account.objectID && model.pocketFilter == nil) {
                                model.accountFilter = account.objectID
                                model.pocketFilter = nil
                                model.selectedTab = .activity
                            }
                            ForEach(account.pocketList, id: \.objectID) { pocket in
                                row(title: pocket.displayName, symbol: pocket.symbol, color: pocket.color,
                                    value: Money(PocketStore.balance(of: pocket), account.currency).formatted(cents: false),
                                    selected: model.pocketFilter == pocket.objectID, indent: true) {
                                    model.accountFilter = account.objectID
                                    model.pocketFilter = pocket.objectID
                                    model.selectedTab = .activity
                                }
                            }
                        }
                    }
                }

                // Cash has its own group; until there's a cash account, the
                // group offers to add one (0.7.13).
                if !accounts.contains(where: { $0.kind == .cash }) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cash")
                            .font(.caption.weight(.bold))
                            .tracking(0.6)
                            .textCase(.uppercase)
                            .foregroundStyle(TidePalette.secondaryText)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 2)
                        row(title: "Add cash…", symbol: "plus", color: TidePalette.income, value: nil, selected: false) {
                            addingCash = true
                        }
                    }
                }
            }
            .padding(12)
        }
        .sheet(isPresented: $addingCash) {
            AccountEditorView(target: .newCash)
                .frame(minWidth: 460, minHeight: 520)
        }
        .scrollIndicators(.never)
        .frame(width: 270)
        .background(.regularMaterial, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.35)) }
        .padding(.leading, 10)
        .padding(.vertical, 10)
    }

    private func row(title: String, symbol: String, color: Color, value: String?, selected: Bool, indent: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                IconBadge(systemName: symbol, color: color, size: indent ? 22 : 26)
                Text(title)
                    .font(.callout.weight(indent ? .regular : .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let value {
                    Text(value)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(TidePalette.secondaryText)
                }
            }
            .padding(.vertical, 5)
            .padding(.leading, indent ? 26 : 8)
            .padding(.trailing, 8)
            .background(selected ? TidePalette.accent(for: .calm).opacity(0.18) : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .tideHover(cornerRadius: 10)
    }

    private func grouped(_ accounts: [Account]) -> [(title: String, accounts: [Account])] {
        var order: [String] = []
        var byGroup: [String: [Account]] = [:]
        for account in accounts {
            let title = account.kind.group
            if byGroup[title] == nil { order.append(title) }
            byGroup[title, default: []].append(account)
        }
        return order.map { ($0, byGroup[$0] ?? []) }
    }
}
#endif
