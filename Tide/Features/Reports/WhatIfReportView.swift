import Charts
import CoreData
import SwiftUI
import TideKit

/// What if? When could you stop working, or reach an amount, with sliders
/// for saving more, spending less and returns (0.7.18). It builds on "Net
/// worth ahead": the same net worth and what you keep each month, with a
/// steady yearly return added.
struct WhatIfReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    private struct Basis {
        var current: Decimal
        var keptPerMonth: Decimal
        var spendingPerMonth: Decimal
    }

    @State private var basis: Basis?
    @State private var stopsWorking = true
    @State private var goalAmount: Decimal = 100_000
    @State private var extraSaving = 0.0
    @State private var spendLess = 0.0
    @State private var annualReturn = 4.0

    var body: some View {
        ReportPage(title: "What if?", document: nil) {
            if let basis {
                content(basis)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            }
        }
        .task(id: model.dataVersion) { basis = Self.load(model.household, context: context) }
    }

    private func plan(_ basis: Basis, returnPercent: Double) -> WhatIfPlanner.Plan {
        WhatIfPlanner.Plan(current: basis.current, monthlySaving: basis.keptPerMonth, monthlySpending: basis.spendingPerMonth,
                           annualReturn: returnPercent / 100, goalAmount: stopsWorking ? nil : goalAmount)
    }

    @ViewBuilder
    private func content(_ basis: Basis) -> some View {
        let base = WhatIfPlanner.result(plan(basis, returnPercent: 4))
        let changed = WhatIfPlanner.result(plan(basis, returnPercent: annualReturn),
                                           .init(extraSaving: Decimal(extraSaving), spendLess: spendLess / 100))

        Picker("Goal", selection: $stopsWorking) {
            Text("Stop working").tag(true)
            Text("Reach an amount").tag(false)
        }
        .pickerStyle(.segmented)

        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(stopsWorking ? "You could stop working in" : "You could reach \(model.money(goalAmount).formatted(cents: false)) in")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TidePalette.secondaryText)
                Text(changed.months.map(WhatIfPlanner.describe(months:)) ?? "More than 100 years")
                    .font(.tideNumber(34, weight: .bold))
                if let months = changed.months, months > 0,
                   let date = Calendar.current.date(byAdding: .month, value: months, to: .now) {
                    Text(date.formatted(.dateTime.month(.wide).year()))
                        .font(.subheadline)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                comparison(base, changed)
                chart(basis, base: base, changed: changed)
            }
        }

        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                if !stopsWorking {
                    AmountTextField(title: "Amount to reach", value: $goalAmount, currency: model.currency)
                }
                slider("Save more each month", value: $extraSaving, range: 0...max(1_000, (basis.keptPerMonth * 2).doubleValue.rounded()),
                       step: 25, text: "+\(model.money(Decimal(extraSaving)).formatted(cents: false))")
                if stopsWorking {
                    slider("Spend less", value: $spendLess, range: 0...40, step: 1, text: "\(Int(spendLess)) %")
                }
                slider("Yearly return", value: $annualReturn, range: 0...10, step: 0.5,
                       text: "\(annualReturn.formatted(.number.precision(.fractionLength(0...1)))) %")
                Button("Back to how things are", systemImage: "arrow.uturn.backward") {
                    extraSaving = 0; spendLess = 0; annualReturn = 4
                }
                .font(.footnote)
                .disabled(extraSaving == 0 && spendLess == 0 && annualReturn == 4)
            }
        }

        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Net worth now", value: model.money(basis.current).formatted(cents: false))
                LabeledContent(basis.keptPerMonth >= 0 ? "Kept per month" : "Short per month",
                               value: model.money(abs(basis.keptPerMonth)).formatted(cents: false))
                LabeledContent("Spent per month", value: model.money(basis.spendingPerMonth).formatted(cents: false))
                LabeledContent(stopsWorking ? "Needed to stop working" : "Amount to reach", value: model.money(changed.target).formatted(cents: false))
            }
            .font(.subheadline)
        }

        Text("An estimate, not advice. It assumes what you keep and spend stays as in your last months, a steady yearly return on everything you have, and (to stop working) that you can take 4 % of it out each year. No inflation, taxes or pensions.")
            .font(.caption)
            .foregroundStyle(TidePalette.secondaryText)
            .padding(.horizontal, 4)
    }

    @ViewBuilder
    private func comparison(_ base: WhatIfPlanner.Result, _ changed: WhatIfPlanner.Result) -> some View {
        if let baseMonths = base.months, let months = changed.months, baseMonths != months {
            let difference = abs(baseMonths - months)
            Label("\(WhatIfPlanner.describe(months: difference)) \(months < baseMonths ? "sooner" : "later") than as things are",
                  systemImage: months < baseMonths ? "hare.fill" : "tortoise.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(months < baseMonths ? TidePalette.income : TidePalette.accent(for: .over))
        } else if base.months != nil, changed.months == nil {
            Label("Out of reach with these numbers", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(TidePalette.accent(for: .over))
        } else if let baseMonths = base.months, baseMonths > 0 {
            Text("As things are: \(WhatIfPlanner.describe(months: baseMonths))")
                .font(.footnote)
                .foregroundStyle(TidePalette.secondaryText)
        } else if base.months == nil && changed.months == nil {
            Text("At the pace of your last months it doesn't get there. Try saving more.")
                .font(.footnote)
                .foregroundStyle(TidePalette.secondaryText)
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(text).font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
        }
    }

    private func chart(_ basis: Basis, base: WhatIfPlanner.Result, changed: WhatIfPlanner.Result) -> some View {
        let horizon = min(WhatIfPlanner.maxMonths, max(24, ((changed.months ?? base.months ?? 120) + 12)))
        let step = max(1, horizon / 60)
        let before = WhatIfPlanner.series(from: basis.current, monthlySaving: base.monthlySaving, annualReturn: base.annualReturn, months: horizon)
        let after = WhatIfPlanner.series(from: basis.current, monthlySaving: changed.monthlySaving, annualReturn: changed.annualReturn, months: horizon)
        return Chart {
            ForEach(Array(stride(from: 0, through: horizon, by: step)), id: \.self) { month in
                LineMark(x: .value("Months", Double(month) / 12), y: .value("Net worth", before[month].doubleValue),
                         series: .value("Line", "As things are"))
                    .foregroundStyle(TidePalette.accent(for: .calm).opacity(0.5))
                LineMark(x: .value("Months", Double(month) / 12), y: .value("Net worth", after[month].doubleValue),
                         series: .value("Line", "Your plan"))
                    .foregroundStyle(TidePalette.income)
            }
            RuleMark(y: .value("Target", changed.target.doubleValue))
                .foregroundStyle(.secondary)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        .chartXAxisLabel("Years from now")
        .frame(height: 180)
    }

    @MainActor
    private static func load(_ household: Household, context: NSManagedObjectContext) -> Basis {
        let current = AccountStore.netWorth(household).total
        let flows = ReportsStore.monthlyFlow(household, context: context, last: MonthKey(date: .now).previous, count: 12)
            .drop(while: { $0.income == 0 && $0.spending == 0 })
        let count = Decimal(max(1, flows.count))
        let kept = flows.reduce(Decimal(0)) { $0 + $1.net } / count
        let spent = flows.reduce(Decimal(0)) { $0 + $1.spending } / count
        return Basis(current: current, keptPerMonth: kept.rounded(scale: 0), spendingPerMonth: spent.rounded(scale: 0))
    }
}
