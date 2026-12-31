import Charts
import CoreData
import SwiftUI
import TideKit

/// Month-by-month profit and loss of all investments together.
@MainActor
enum MonthlyResultsStore {
    struct HoldingResult: Identifiable {
        var name: String
        var profit: Decimal
        /// Two holdings can share a name.
        let id = UUID()
    }

    struct Result {
        var months: [MonthlyResults.Month]
        /// Per month id: holdings by gain, best first.
        var holdings: [String: [HoldingResult]]
        var total: Decimal { months.reduce(Decimal(0)) { $0 + $1.profit } }
    }

    static func accounts(_ household: Household) -> [Account] {
        household.accountList.filter { $0.kind == .investment || $0.kind == .metals }
    }

    /// From the first month with investments (at most 5 years back) to now.
    static func result(_ household: Household, now: Date = .now, maxMonths: Int = 60) -> Result {
        let accounts = accounts(household)
        var earliest: Date?
        for account in accounts {
            let tradeDates = account.holdingList.flatMap(\.tradeList).compactMap(\.date)
            let entryDates = AccountStore.entries(for: account).compactMap(\.date)
            if let first = (tradeDates + entryDates).min() { earliest = min(earliest ?? first, first) }
        }
        guard let earliest else { return Result(months: [], holdings: [:]) }
        let last = MonthKey(date: now)
        let first = max(MonthKey(date: earliest), last.adding(months: -(maxMonths - 1)))
        let dates = MonthlyResults.boundaries(first: first, last: last, now: now)

        var perAccount: [[MonthlyResults.Month]] = []
        var holdings: [String: [HoldingResult]] = [:]
        for account in accounts {
            let timeline = InvestmentHistory.timeline(for: account)
            perAccount.append(MonthlyResults.months(timeline.points(at: dates), first: first))
            let names = account.holdingList.map(\.displayName)
            for index in 1..<dates.count {
                let month = first.adding(months: index - 1)
                let profits = timeline.holdingProfits(from: dates[index - 1], to: dates[index])
                for (h, profit) in profits.enumerated() where profit != 0 && h < names.count {
                    holdings[month.id, default: []].append(HoldingResult(name: names[h], profit: profit))
                }
            }
        }
        for key in holdings.keys { holdings[key]?.sort { $0.profit > $1.profit } }
        return Result(months: MonthlyResults.combine(perAccount), holdings: holdings)
    }
}

struct MonthlyResultsView: View {
    @Environment(AppModel.self) private var model
    @State private var result: MonthlyResultsStore.Result?
    @State private var showsPercent = false
    @State private var selected: MonthlyResults.Month?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let result {
                    if result.months.isEmpty {
                        GlassCard {
                            Text("Add an investment account with trades to see your results month by month.")
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                    } else {
                        summary(result)
                        chart(result.months.suffix(12))
                        ForEach(MonthlyResults.years(result.months)) { year in
                            yearSection(year)
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .tideBackground(model.snapshot.summary.health)
        .navigationTitle("Month by month")
        .inlineTitle()
        .tideToolbar {
            ToolbarItem(placement: .tideTrailing) {
                Picker("Show", selection: $showsPercent) {
                    Text("€").tag(false)
                    Text("%").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 96)
                .padding(.horizontal, 6)
            }
        }
        .sheet(item: $selected) { month in
            MonthHoldingsSheet(month: month, holdings: result?.holdings[month.id] ?? [])
        }
        .task(id: model.dataVersion) {
            result = MonthlyResultsStore.result(model.household)
        }
    }

    private func color(_ value: Decimal) -> Color {
        value >= 0 ? TidePalette.income : TidePalette.accent(for: .over)
    }

    private func text(_ month: MonthlyResults.Month) -> String {
        if showsPercent {
            return month.rate.map { $0.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always())) } ?? "–"
        }
        return model.money(month.profit).formatted(signed: true)
    }

    private func summary(_ result: MonthlyResultsStore.Result) -> some View {
        let thisYear = result.months.filter { $0.month.year == MonthKey(date: .now).year }.reduce(Decimal(0)) { $0 + $1.profit }
        let best = result.months.max { $0.profit < $1.profit }
        let worst = result.months.min { $0.profit < $1.profit }
        return GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    stat("This year", model.money(thisYear).formatted(cents: false, signed: true), color(thisYear))
                    stat("Since \(result.months.first?.month.labelDate().formatted(.dateTime.month(.abbreviated).year()) ?? "")",
                         model.money(result.total).formatted(cents: false, signed: true), color(result.total))
                }
                if let best, let worst, result.months.count > 1 {
                    Text("Best: \(best.month.labelDate().formatted(.dateTime.month(.wide).year())) \(model.money(best.profit).formatted(cents: false, signed: true)) · Worst: \(worst.month.labelDate().formatted(.dateTime.month(.wide).year())) \(model.money(worst.profit).formatted(cents: false, signed: true))")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                Text("All investments together. Money you put in or take out doesn't count; dividends and interest do.")
                    .font(.caption2)
                    .foregroundStyle(TidePalette.secondaryText)
            }
        }
    }

    private func stat(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
            Text(value).font(.tideNumber(22, weight: .bold)).foregroundStyle(color).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chart(_ months: ArraySlice<MonthlyResults.Month>) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Last \(months.count) months").font(.headline)
                Chart(Array(months)) { month in
                    BarMark(x: .value("Month", month.month.labelDate(), unit: .month),
                            y: .value("Result", showsPercent ? (month.rate ?? 0) * 100 : month.profit.doubleValue))
                        .foregroundStyle(color(month.profit))
                        .cornerRadius(3)
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated))
                    }
                }
                .frame(height: 180)
            }
        }
    }

    private func yearSection(_ year: MonthlyResults.Year) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: String(year.year), detail: model.money(year.profit).formatted(cents: false, signed: true))
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(year.months) { month in
                        Button { selected = month } label: {
                            HStack {
                                Text(month.month.labelDate().formatted(.dateTime.month(.wide)))
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(text(month))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(color(month.profit))
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// Which holdings made or lost the most in a month.
private struct MonthHoldingsSheet: View {
    var month: MonthlyResults.Month
    var holdings: [MonthlyResultsStore.HoldingResult]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TideList {
                Section {
                    LabeledContent("Result", value: model.money(month.profit).formatted(signed: true))
                    LabeledContent("Value at the start", value: model.money(month.startValue).formatted())
                    LabeledContent("Value at the end", value: model.money(month.endValue).formatted())
                    if month.putIn != 0 {
                        LabeledContent(month.putIn > 0 ? "Put in" : "Taken out", value: model.money(abs(month.putIn)).formatted())
                    }
                }
                if !holdings.isEmpty {
                    Section("By holding (price changes)") {
                        ForEach(holdings) { holding in
                            HStack {
                                Text(holding.name).lineLimit(1)
                                Spacer()
                                Text(model.money(holding.profit).formatted(signed: true))
                                    .monospacedDigit()
                                    .foregroundStyle(holding.profit >= 0 ? TidePalette.income : TidePalette.accent(for: .over))
                            }
                        }
                    }
                }
            }
            .navigationTitle(month.month.labelDate().formatted(.dateTime.month(.wide).year()))
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
