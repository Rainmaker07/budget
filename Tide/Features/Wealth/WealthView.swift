import Charts
import CoreData
import SwiftUI
import TideKit

/// The Wealth tab: net worth, month-end check-in, accounts and cards,
/// savings rate, and the debt payoff planner.
struct WealthView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    /// Net worth, its history and savings rates are worked out once per data
    /// change (`model.dataVersion`), not on every redraw.
    /// Kept between visits so switching tabs doesn't recompute it.
    @State private var figures: Figures? = WealthView.lastFigures
    private static var lastFigures: Figures?

    private struct Figures {
        var version: Int
        var worth: AccountStore.NetWorth
        var history: [(month: MonthKey, worth: AccountStore.NetWorth)]
        var pending: [Account]
        var rates: [(month: MonthKey, income: Decimal, expenses: Decimal, rate: Double?)]
    }

    private func loadFigures() -> Figures {
        let household = model.household
        return Figures(version: model.dataVersion,
                       worth: AccountStore.netWorth(household),
                       history: AccountStore.netWorthHistory(household),
                       pending: AccountStore.pendingCheckIns(household),
                       rates: AccountStore.savingsRates(household, context: context, months: 6))
    }

    @State private var editing: AccountEditorView.Target?
    @State private var opensMonthly = LaunchOptions.opensMonthly
    @State private var checkingIn = false
    @State private var path = NavigationPath()

    var body: some View {
        let data = figures ?? Figures(version: -1, worth: .init(assets: 0, debts: 0), history: [], pending: [], rates: [])
        let worth = data.worth
        let history = data.history
        let pending = data.pending

        NavigationStack(path: $path) {
            ScrollView {
                TideSections(spacing: 24) {
                    NavigationLink {
                        NetWorthDetailView()
                    } label: {
                        NetWorthCard(worth: worth, history: history, currency: model.currency)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .macPageActions {
                        Button("Add account", systemImage: "plus") { editing = .new }
                    }
                    .spansColumns()

                    if !pending.isEmpty, let month = AccountStore.checkInMonth() {
                        checkInCard(month: month, count: pending.count)
                    }

                    ForEach(groups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(title: group.title, detail: groupTotal(group.accounts))
                            #if os(macOS)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 380), spacing: 12)], spacing: 12) {
                                ForEach(group.accounts, id: \.objectID) { account in
                                    NavigationLink {
                                        AccountDetailView(account: account)
                                    } label: {
                                        MacAccountTile(account: account, currency: model.currency)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            #else
                            GlassCard(padding: 4) {
                                VStack(spacing: 0) {
                                    ForEach(Array(group.accounts.enumerated()), id: \.element.objectID) { index, account in
                                        NavigationLink {
                                            AccountDetailView(account: account)
                                        } label: {
                                            AccountRow(account: account, currency: model.currency)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 10)
                                        }
                                        .buttonStyle(.plain)
                                        if index < group.accounts.count - 1 {
                                            Divider().padding(.leading, 64)
                                        }
                                    }
                                }
                            }
                            #endif
                        }
                        .spansColumnsOnMac()
                    }

                    AssetsSection()
                        .spansColumnsOnMac()

                    Button {
                        editing = .new
                    } label: {
                        Label("Add account or card", systemImage: "plus.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)

                    NavigationLink {
                        SavingsTrendsView()
                    } label: {
                        SavingsRateCard(rates: data.rates)
                            .contentShape(.rect(cornerRadius: 28))
                    }
                    .buttonStyle(.plain)

                    if !MonthlyResultsStore.accounts(model.household).isEmpty {
                        NavigationLink {
                            MonthlyResultsView()
                        } label: {
                            HStack(spacing: 12) {
                                IconBadge(systemName: "chart.bar.xaxis", color: TidePalette.income, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Investments month by month").font(.headline)
                                    Text("Profit and loss per month, all investments together").font(.caption).foregroundStyle(TidePalette.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                            .padding(14)
                            .contentShape(.rect(cornerRadius: 24))
                            .tideCard(cornerRadius: 24, interactive: true)
                        }
                        .buttonStyle(.plain)
                    }

                    if !AccountStore.debts(model.household).isEmpty {
                        NavigationLink {
                            DebtPlannerView()
                        } label: {
                            HStack(spacing: 12) {
                                IconBadge(systemName: "calendar.badge.checkmark", color: TidePalette.accent(for: .over), size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Debt payoff planner").font(.headline)
                                    Text(debtSummary).font(.caption).foregroundStyle(TidePalette.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                            .padding(14)
                            .contentShape(.rect(cornerRadius: 24))
                            .tideCard(cornerRadius: 24, interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .tideContentPadding()
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(LaunchOptions.scrollsToBottom ? .bottom : .top)
            .tideBackground(model.snapshot.summary.health)
            .navigationTitle("Wealth")
            .task(id: model.dataVersion) {
                if figures?.version != model.dataVersion {
                    figures = loadFigures()
                    Self.lastFigures = figures
                }
            }
            .tidePhoneToolbar {
                ToolbarItem(placement: .tideLeading) { AddButton() }
                // In words: the "+" on every tab adds a transaction.
                ToolbarItem(placement: .tideTrailing) {
                    Button("New account") { editing = .new }
                }
            }
            .sheet(item: $editing) { target in
                AccountEditorView(target: target)
            }
            .navigationDestination(for: NSManagedObjectID.self) { id in
                if let account = try? context.existingObject(with: id) as? Account {
                    AccountDetailView(account: account)
                }
            }
            .onChange(of: model.accountRequest, initial: true) {
                guard let id = model.accountRequest else { return }
                model.accountRequest = nil
                path = NavigationPath([id])
            }
            .task {
                if LaunchOptions.opensMetals, path.isEmpty,
                   let metals = model.household.accountList.first(where: { $0.kind == .metals }) {
                    path.append(metals.objectID)
                }
                if LaunchOptions.opensPortfolio, path.isEmpty,
                   let investments = model.household.accountList.first(where: { $0.kind == .investment && !$0.holdingList.isEmpty }) {
                    path.append(investments.objectID)
                }
            }
            .navigationDestination(isPresented: $opensMonthly) { MonthlyResultsView() }
            .sheet(isPresented: $checkingIn) {
                CheckInView(month: AccountStore.checkInMonth() ?? MonthKey(date: .now).previous)
            }
        }
    }

    private struct Group {
        let title: String
        let accounts: [Account]
    }

    private var groups: [Group] {
        _ = model.dataVersion
        let visible = model.household.accountList
        let order = ["Everyday", "Cash", "Credit cards", "Savings", "Investments", "Loans"]
        return order.compactMap { title in
            let members = visible.filter { $0.kind.group == title }
            return members.isEmpty ? nil : Group(title: title, accounts: members)
        }
    }

    private func groupTotal(_ accounts: [Account]) -> String? {
        let total = accounts.filter(\.kind.hasOwnBalance).reduce(Decimal(0)) {
            $0 + AccountStore.inBase(AccountStore.balance(of: $1), account: $1, on: .now)
        }
        return model.money(total).formatted(cents: false)
    }

    private var debtSummary: String {
        let debts = AccountStore.debts(model.household)
        let total = debts.reduce(Decimal(0)) { $0 + $1.balance }
        return "\(model.money(total).formatted(cents: false)) owed across \(debts.count == 1 ? "1 debt" : "\(debts.count) debts")"
    }

    private func checkInCard(month: MonthKey, count: Int) -> some View {
        GlassCard(tint: TidePalette.accent(for: .watch)) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Month-end check-in", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                Text("Confirm \(count == 1 ? "1 balance" : "\(count) balances") for \(month.labelDate().formatted(.dateTime.month(.wide))). Takes a minute and keeps your net worth accurate.")
                    .font(.subheadline)
                    .foregroundStyle(TidePalette.secondaryText)
                Button("Check in") { checkingIn = true }
                    .buttonStyle(.glassProminent)
            }
        }
    }
}

/// Net worth with a 12-month chart, assets and debts.
private struct NetWorthCard: View {
    let worth: AccountStore.NetWorth
    let history: [(month: MonthKey, worth: AccountStore.NetWorth)]
    let currency: CurrencyCode

    var body: some View {
        let lastMonth = history.dropLast().last?.worth.total ?? worth.total
        let yearAgo = history.first?.worth.total ?? worth.total
        VStack(alignment: .leading, spacing: 10) {
            Text("NET WORTH")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TidePalette.secondaryText)
                .tracking(0.6)
            AmountText(money: Money(worth.total, currency), cents: false)
                .font(.tideNumber(52, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            HStack(spacing: 14) {
                change("vs last month", worth.total - lastMonth)
                change("in 12 months", worth.total - yearAgo)
            }
            Chart {
                ForEach(history, id: \.month) { point in
                    AreaMark(x: .value("Month", point.month.labelDate(), unit: .month),
                             y: .value("Net worth", point.worth.total.doubleValue))
                        .foregroundStyle(LinearGradient(colors: [TidePalette.accent(for: .calm).opacity(0.4), .clear],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.catmullRom)
                    LineMark(x: .value("Month", point.month.labelDate(), unit: .month),
                             y: .value("Net worth", point.worth.total.doubleValue))
                        .foregroundStyle(TidePalette.accent(for: .calm))
                        .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                        .interpolationMethod(.catmullRom)
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated))
                }
            }
            .chartYAxis(.hidden)
            .frame(height: 120)
            HStack {
                Label(Money(worth.assets, currency).formatted(cents: false), systemImage: "arrow.up.circle.fill")
                    .foregroundStyle(TidePalette.income)
                Spacer()
                Label("\(Money(worth.debts, currency).formatted(cents: false)) owed", systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(TidePalette.accent(for: .over))
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.top, 8)
    }

    private func change(_ title: String, _ value: Decimal) -> some View {
        HStack(spacing: 4) {
            Image(systemName: value >= 0 ? "arrow.up.right" : "arrow.down.right")
            Text("\(Money(value, currency).formatted(cents: false, signed: true)) \(title)")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(value >= 0 ? TidePalette.income : TidePalette.accent(for: .over))
    }
}

/// One account or card with its balance.
struct AccountRow: View {
    @ObservedObject var account: Account
    let currency: CurrencyCode

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemName: account.symbol, color: account.color, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.shortLabel)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            if account.kind.hasOwnBalance {
                let balance = AccountStore.balance(of: account)
                Text(account.kind.isLiability
                     ? "\(Money(-balance, account.currency).formatted()) owed"
                     : Money(balance, account.currency).formatted())
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(account.kind.isLiability && balance < 0 ? TidePalette.accent(for: .over) : .primary)
            } else {
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts = [account.ownerLabel, account.institution, account.kind.title].compactMap { $0?.isEmpty == false ? $0 : nil }
        if account.kind == .debitCard, let parent = account.parentAccount { parts.append("spends from \(parent.displayName)") }
        if account.currency != currency { parts.append(account.currency.rawValue) }
        return parts.joined(separator: " · ")
    }
}

/// Share of income kept each month.
private struct SavingsRateCard: View {
    let rates: [(month: MonthKey, income: Decimal, expenses: Decimal, rate: Double?)]

    var body: some View {
        let valid = rates.compactMap(\.rate)
        let average = valid.isEmpty ? nil : valid.reduce(0, +) / Double(valid.count)
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Savings rate", detail: average.map { "avg \(Int(($0 * 100).rounded())) %" })
            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    Chart {
                        ForEach(rates, id: \.month) { point in
                            BarMark(x: .value("Month", point.month.labelDate(), unit: .month),
                                    y: .value("Saved", (point.rate ?? 0) * 100))
                                .foregroundStyle((point.rate ?? 0) >= 0 ? TidePalette.income.gradient : TidePalette.accent(for: .over).gradient)
                                .cornerRadius(6)
                        }
                        RuleMark(y: .value("Zero", 0)).foregroundStyle(.secondary.opacity(0.4))
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .month)) { _ in
                            AxisValueLabel(format: .dateTime.month(.abbreviated))
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { value in
                            AxisGridLine()
                            AxisValueLabel { if let v = value.as(Double.self) { Text("\(Int(v)) %") } }
                        }
                    }
                    .frame(height: 140)
                    Text("Share of income you didn't spend each month.")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
            }
        }
    }
}
