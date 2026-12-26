import Charts
import SwiftUI
import TideKit

/// A month or a year in plain words, with the figures behind it.
struct RecapView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var period: RecapPeriod
    @State private var memo = Memo()

    init(period: RecapPeriod) {
        _period = State(initialValue: period)
    }

    private var isYear: Bool { if case .year = period { true } else { false } }

    var body: some View {
        let facts = memo("facts", "\(period.id)|\(model.dataVersion)") { RecapStore.facts(period, model.household, context: context) }
        ScrollView {
            VStack(spacing: 14) {
                Picker("Period", selection: Binding(get: { isYear }, set: { year in
                    withTideAnimation(.snappy) { period = year ? .latestYearWithMonth(of: period) : .latestMonth(of: period) }
                })) {
                    Text("Month").tag(false)
                    Text("Year").tag(true)
                }
                .pickerStyle(.segmented)
                stepper
                if facts.spent == 0, facts.income == 0 {
                    ContentUnavailableView("Nothing recorded", systemImage: "calendar",
                                           description: Text("There are no transactions in \(RecapStore.title(period))."))
                        .padding(.vertical, 40)
                } else {
                    chart(facts)
                    ForEach(Recap.lines(facts) { model.money($0).formatted(cents: false) }) { line in
                        LineCard(line: line)
                    }
                    Text(period.isOver(at: .now) ? "Written on this device from your own figures."
                         : "\(isYear ? "The year" : "The month") isn't over yet: this is how it stands today.")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .tideBackground(.calm)
        .navigationTitle(isYear ? "Yearly recap" : "Monthly recap")
        .inlineTitle()
        .onAppear { RecapStore.markSeen(period) }
        .onChange(of: period) { RecapStore.markSeen(period) }
    }

    private var stepper: some View {
        HStack {
            Button { withTideAnimation(.snappy) { period = period.previous } } label: {
                Image(systemName: "chevron.left").frame(width: 36, height: 36)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Previous \(isYear ? "year" : "month")")
            Spacer()
            Text(RecapStore.title(period)).font(.title2.weight(.bold))
            Spacer()
            Button { withTideAnimation(.snappy) { period = period.next } } label: {
                Image(systemName: "chevron.right").frame(width: 36, height: 36)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .disabled(period.next.interval.start > .now)
            .accessibilityLabel("Next \(isYear ? "year" : "month")")
        }
    }

    /// Years: spending per month. Months: the biggest categories.
    private func chart(_ facts: RecapFacts) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Spent").font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
                AmountText(money: model.money(facts.spent), cents: false)
                    .font(.tideNumber(40, weight: .bold))
                if facts.isYear {
                    Chart(Array(facts.months.enumerated()), id: \.offset) { _, month in
                        BarMark(x: .value("Month", String(month.name.prefix(3))), y: .value("Spent", month.amount.doubleValue))
                            .foregroundStyle(TidePalette.calm.gradient)
                            .cornerRadius(4)
                    }
                    .chartYAxis(.hidden)
                    .frame(height: 130)
                    .accessibilityLabel("Spending per month")
                } else {
                    let top = facts.categories.filter { $0.amount > 0 }.sorted { $0.amount > $1.amount }.prefix(5)
                    let most = top.first?.amount ?? 1
                    ForEach(Array(top), id: \.self) { category in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(category.name).lineLimit(1)
                                Spacer()
                                Text(model.money(category.amount).formatted(cents: false)).monospacedDigit()
                            }
                            .font(.footnote.weight(.medium))
                            ProgressCapsule(progress: (category.amount / most).doubleValue, color: TidePalette.calm, height: 6)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private struct LineCard: View {
        let line: Recap.Line

        var body: some View {
            GlassCard(cornerRadius: 24, padding: 14) {
                HStack(alignment: .top, spacing: 12) {
                    IconBadge(systemName: line.symbol, color: color, size: 38)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(line.title).font(.headline)
                        Text(line.text).font(.subheadline).foregroundStyle(TidePalette.secondaryText)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }

        private var color: Color {
            switch line.tone {
            case .good: TidePalette.income
            case .neutral: TidePalette.calm
            case .careful: TidePalette.watch
            }
        }
    }
}

extension RecapPeriod {
    /// The year a month belongs to.
    static func latestYearWithMonth(of period: RecapPeriod) -> RecapPeriod {
        .year(period.months[0].year)
    }

    /// The last month of a year that has begun.
    static func latestMonth(of period: RecapPeriod) -> RecapPeriod {
        .month(period.months.last { $0 <= MonthKey(date: .now) } ?? MonthKey(date: .now))
    }
}

/// Home, in the first days of a month: last month's recap (and in January
/// the year's) is ready.
struct RecapCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var memo = Memo()
    @State private var putAway = 0

    var body: some View {
        let day = Calendar.current.startOfDay(for: .now).timeIntervalSince1970
        let periods = memo("fresh", "\(model.dataVersion)|\(day)|\(putAway)|\(model.recapRequest?.id ?? "")") {
            RecapStore.fresh(model.household, context: context)
        }
        if !periods.isEmpty {
            VStack(spacing: 12) {
                ForEach(periods) { period in
                    HStack(spacing: 0) {
                        Button { model.recapRequest = period } label: {
                            HStack(spacing: 12) {
                                IconBadge(systemName: "sparkles", color: TidePalette.calm, size: 38)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(RecapStore.title(period)) recap").font(.headline)
                                    Text("Where the money went, in plain words").font(.caption).foregroundStyle(TidePalette.secondaryText)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(14)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        Button("Put away", systemImage: "xmark") {
                            RecapStore.markSeen(period)
                            withTideAnimation(.snappy) { putAway += 1 }
                        }
                        .labelStyle(.iconOnly)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(TidePalette.secondaryText)
                        .buttonStyle(.plain)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                        .padding(.trailing, 6)
                    }
                    .tideCard(cornerRadius: 24, tint: TidePalette.calm.opacity(0.12), interactive: true)
                }
            }
        }
    }
}
