import Charts
import CoreData
import SwiftUI
import TideKit

/// Wealth ▸ tap the net worth chart: the total of every account (plus other
/// assets) month by month, split by account, with a way to fill in the
/// month-end balances of accounts that have no transactions to work them
/// out from.
struct NetWorthDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var range = Range.year
    @State private var breakdown: AccountStore.NetWorthBreakdown?
    @State private var gaps: [(account: Account, month: MonthKey)] = []
    @State private var selected: MonthKey?
    @State private var chartSelection: Date?
    @State private var filling: [GapItem]?

    enum Range: String, CaseIterable, Identifiable {
        case year = "1 year", three = "3 years", all = "All"
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let breakdown {
                    summary(breakdown)
                    gapsCard
                    stackedChart(breakdown)
                    monthDetail(breakdown)
                    monthList(breakdown)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .tideBackground(model.snapshot.summary.health)
        .navigationTitle("Net worth")
        .inlineTitle()
        .onAppear(perform: reload)
        .onChange(of: range) { reload() }
        .onChange(of: model.dataVersion) { reload() }
        .sheet(item: Binding(get: { filling.map { FillSheetID(items: $0) } }, set: { if $0 == nil { filling = nil } })) { sheet in
            FillBalancesSheet(items: sheet.items, prefill: sheet.items.count == 1) { reload() }
        }
    }

    private func reload() {
        let household = model.household
        let first = AccountStore.firstDataMonth(household) ?? MonthKey(date: .now)
        let current = MonthKey(date: .now)
        let span = max(1, (current.year - first.year) * 12 + current.month - first.month + 1)
        let months: Int
        switch range {
        case .year: months = 12
        case .three: months = 36
        case .all: months = min(max(span, 12), 240)
        }
        breakdown = AccountStore.netWorthBreakdown(household, months: months)
        gaps = AccountStore.allGaps(household)
    }

    // MARK: Summary

    private func summary(_ data: AccountStore.NetWorthBreakdown) -> some View {
        let total = data.totals.last ?? 0
        let before = data.totals.dropLast().last ?? total
        let points = Array(zip(data.months, data.totals))
        return VStack(alignment: .leading, spacing: 10) {
            Text("TOTAL NET WORTH")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TidePalette.secondaryText)
                .tracking(0.6)
            AmountText(money: model.money(total), cents: false)
                .font(.tideNumber(48, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text("\(model.money(total - before).formatted(cents: false, signed: true)) vs last month · all accounts and other assets added together")
                .font(.caption.weight(.semibold))
                .foregroundStyle(total >= before ? TidePalette.income : TidePalette.accent(for: .over))
            Picker("Range", selection: $range) {
                ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Chart {
                ForEach(points, id: \.0) { month, value in
                    AreaMark(x: .value("Month", month.labelDate(), unit: .month), y: .value("Net worth", value.doubleValue))
                        .foregroundStyle(LinearGradient(colors: [TidePalette.accent(for: .calm).opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Month", month.labelDate(), unit: .month), y: .value("Net worth", value.doubleValue))
                        .foregroundStyle(TidePalette.accent(for: .calm))
                        .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                if let selected, let value = points.first(where: { $0.0 == selected })?.1 {
                    PointMark(x: .value("Month", selected.labelDate(), unit: .month), y: .value("Net worth", value.doubleValue))
                        .symbolSize(90)
                        .foregroundStyle(TidePalette.accent(for: .calm))
                }
            }
            .chartXSelection(value: $chartSelection)
            .chartYAxis { AxisMarks { value in AxisGridLine(); AxisValueLabel { if let v = value.as(Double.self) { Text(model.money(Decimal(v)).formatted(cents: false)) } } } }
            .frame(height: 200)
            .onChange(of: chartSelection) {
                guard let chartSelection else { return }
                selected = data.months.min { abs($0.labelDate().timeIntervalSince(chartSelection)) < abs($1.labelDate().timeIntervalSince(chartSelection)) }
            }
        }
        .padding(.top, 8)
    }

    // MARK: Gaps

    @ViewBuilder
    private var gapsCard: some View {
        if !gaps.isEmpty {
            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label("\(gaps.count) month-end \(gaps.count == 1 ? "value is" : "values are") missing", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("These months have no transactions and no balance you entered, so the figure is just carried over from before. If you know the balance at the end of those months, enter it and the chart will use it.")
                        .font(.footnote)
                        .foregroundStyle(TidePalette.secondaryText)
                    Button("Fill in missing values", systemImage: "square.and.pencil") {
                        filling = gaps.map { GapItem(account: $0.account, month: $0.month) }
                    }
                    .buttonStyle(.glass)
                }
            }
        }
    }

    // MARK: Per account

    private func stackedChart(_ data: AccountStore.NetWorthBreakdown) -> some View {
        let labels = uniqueLabels(data.series.map(\.account.shortLabel))
        let names = labels + (data.assets.contains { $0 != 0 } ? ["Other assets"] : [])
        let colors = data.series.map(\.account.color) + (data.assets.contains { $0 != 0 } ? [Color.gray] : [])
        // A long "All" shows the balance at the end of each quarter or year.
        let shown = Self.barIndices(data.months, grouped: range == .all)
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "By account", detail: nil)
            GlassCard {
                Chart {
                    ForEach(Array(data.series.enumerated()), id: \.offset) { seriesIndex, item in
                        ForEach(shown, id: \.self) { index in
                            bar(data.months[index], item.values[index], account: labels[seriesIndex], count: data.months.count)
                        }
                    }
                    if data.assets.contains(where: { $0 != 0 }) {
                        ForEach(shown, id: \.self) { index in
                            bar(data.months[index], data.assets[index], account: "Other assets", count: data.months.count)
                        }
                    }
                }
                .chartForegroundStyleScale(domain: names, range: colors)
                .chartYAxis { AxisMarks { value in AxisGridLine(); AxisValueLabel { if let v = value.as(Double.self) { Text(model.money(Decimal(v)).formatted(cents: false)) } } } }
                .chartLegend(position: .bottom)
                .frame(height: 220)
            }
        }
    }

    /// Which months get a bar: all of them up to 3 years, else the last month
    /// of each quarter (up to 10 years) or year, and always the newest.
    static func barIndices(_ months: [MonthKey], grouped: Bool) -> [Int] {
        guard grouped, months.count > 36 else { return Array(months.indices) }
        let size = months.count > 120 ? 12 : 3
        return months.indices.filter { months[$0].month % size == 0 || $0 == months.count - 1 }
    }

    @ChartContentBuilder
    private func bar(_ month: MonthKey, _ value: Decimal, account: String, count: Int) -> some ChartContent {
        if range == .all, count > 36 {
            let label = count > 120 ? "\(month.year)" : "Q\((month.month - 1) / 3 + 1) \(String(format: "%02d", month.year % 100))"
            BarMark(x: .value("Period", label), y: .value("Balance", value.doubleValue))
                .foregroundStyle(by: .value("Account", account))
        } else {
            BarMark(x: .value("Month", month.labelDate(), unit: .month), y: .value("Balance", value.doubleValue))
                .foregroundStyle(by: .value("Account", account))
        }
    }

    /// Two accounts with the same name get a number, so the chart tells them apart.
    private func uniqueLabels(_ names: [String]) -> [String] {
        var seen: [String: Int] = [:]
        return names.map { name in
            seen[name, default: 0] += 1
            return seen[name] == 1 ? name : "\(name) (\(seen[name]!))"
        }
    }

    /// The accounts of the picked month (the newest by default).
    private func monthDetail(_ data: AccountStore.NetWorthBreakdown) -> some View {
        // A picked month outside a shorter range falls back to the newest.
        let index = selected.flatMap { data.months.firstIndex(of: $0) } ?? data.months.count - 1
        let month = data.months.indices.contains(index) ? data.months[index] : MonthKey(date: .now)
        let current = MonthKey(date: .now)
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: month.labelDate().formatted(.dateTime.month(.wide).year()),
                          detail: model.money(data.totals[index]).formatted(cents: false))
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(data.series) { item in
                        let isGap = item.gaps.contains(month)
                        Button {
                            if month < current { filling = [GapItem(account: item.account, month: month)] }
                        } label: {
                            HStack(spacing: 10) {
                                IconBadge(systemName: item.account.symbol, color: item.account.color, size: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.account.shortLabel).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    if item.entered[index] {
                                        Label("Entered by you", systemImage: "pencil").font(.caption2).foregroundStyle(TidePalette.secondaryText)
                                    } else if isGap {
                                        Label("No data: carried over", systemImage: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.orange)
                                    }
                                }
                                Spacer()
                                Text(model.money(item.values[index]).formatted(cents: false)).monospacedDigit().font(.subheadline.weight(.semibold))
                            }
                            .padding(10)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if month < current {
                                Button("Enter the balance", systemImage: "pencil") { filling = [GapItem(account: item.account, month: month)] }
                            }
                            if item.entered[index], let snapshot = AccountStore.snapshot(for: item.account, month: month) {
                                Button("Remove the entered balance", systemImage: "trash", role: .destructive) {
                                    UndoCenter.shared.delete([snapshot], named: "Delete Balance", context: context)
                                }
                            }
                        }
                        Divider().padding(.leading, 52)
                    }
                    if data.assets[index] != 0 {
                        HStack {
                            Text("Other assets").font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(model.money(data.assets[index]).formatted(cents: false)).monospacedDigit().font(.subheadline.weight(.semibold))
                        }
                        .padding(10)
                    }
                }
            }
            Text("Tap an account to enter or correct its balance at the end of that month. A balance you enter is used as it is; later months start from it plus the transactions after it.")
                .font(.caption)
                .foregroundStyle(TidePalette.secondaryText)
        }
    }

    private func monthList(_ data: AccountStore.NetWorthBreakdown) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Month by month", detail: nil)
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(Array(data.months.enumerated().reversed()), id: \.offset) { index, month in
                        let change = index > 0 ? data.totals[index] - data.totals[index - 1] : nil
                        Button { selected = month } label: {
                            HStack {
                                Text(month.labelDate().formatted(.dateTime.month(.abbreviated).year()))
                                    .foregroundStyle(selected == month ? TidePalette.accent(for: .calm) : .primary)
                                Spacer()
                                if let change {
                                    Text(model.money(change).formatted(cents: false, signed: true))
                                        .font(.caption)
                                        .foregroundStyle(change >= 0 ? TidePalette.income : TidePalette.accent(for: .over))
                                }
                                Text(model.money(data.totals[index]).formatted(cents: false)).monospacedDigit().frame(minWidth: 90, alignment: .trailing)
                            }
                            .font(.subheadline)
                            .padding(10)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct GapItem: Identifiable, Hashable {
    let account: Account
    let month: MonthKey
    var id: String { "\(account.objectID.uriRepresentation().absoluteString)|\(month.id)" }
}

private struct FillSheetID: Identifiable {
    let items: [GapItem]
    var id: String { items.map(\.id).joined(separator: ",") }
}

/// Month-end balances for accounts that have no transactions to work them
/// out from. Nothing is saved for a row you leave empty.
struct FillBalancesSheet: View {
    let items: [GapItem]
    let prefill: Bool
    let done: () -> Void
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: Decimal] = [:]

    var body: some View {
        NavigationStack {
            TideForm {
                ForEach(accounts, id: \.objectID) { account in
                    Section {
                        ForEach(items.filter { $0.account == account }) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                AmountTextField(title: item.month.labelDate().formatted(.dateTime.month(.wide).year()),
                                                value: binding(item), currency: account.currency, allowsNegative: true)
                                if values[item.id] == nil, let carried = carried(item) {
                                    Button("Same as before (\(Money(carried, account.currency).formatted(cents: false))\(account.kind.isLiability ? " owed" : ""))") {
                                        values[item.id] = carried
                                    }
                                    .font(.caption)
                                    .buttonStyle(.plain)
                                    .foregroundStyle(TidePalette.accent(for: .calm))
                                }
                            }
                        }
                    } header: {
                        Text(account.shortLabel)
                    }
                }
                Section {} footer: {
                    Text("The balance of the account at the end of each month, from a statement or your own records. For debts, enter what you owe. Rows you leave empty stay as they are.")
                }
            }
            .navigationTitle("Month-end balances")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { save() }.disabled(values.isEmpty)
                }
            }
            .onAppear {
                guard prefill else { return }
                for item in items { values[item.id] = carried(item) ?? 0 }
            }
        }
    }

    private var accounts: [Account] {
        var seen: [Account] = []
        for item in items where !seen.contains(item.account) { seen.append(item.account) }
        return seen
    }

    /// An empty row isn't an entered value: only a typed one (even 0) counts.
    private func binding(_ item: GapItem) -> Binding<Decimal> {
        Binding(get: { values[item.id] ?? 0 }, set: { values[item.id] = $0 })
    }

    /// What the balance is without an entered value (native currency; debts
    /// as the amount owed, like the fields).
    private func carried(_ item: GapItem) -> Decimal? {
        let current = MonthKey(date: .now)
        let balance = AccountStore.monthEndBalance(item.account, month: item.month, current: current, now: .now, preloaded: nil).balance
        return item.account.kind.isLiability ? -balance : balance
    }

    private func save() {
        for item in items {
            guard let value = values[item.id] else { continue }
            // Debts are typed as the amount owed and kept as a negative balance.
            AccountStore.confirm(item.account.kind.isLiability ? -value : value, for: item.account, month: item.month, context: context)
        }
        AccountStore.invalidateCache()
        done()
        dismiss()
    }
}
