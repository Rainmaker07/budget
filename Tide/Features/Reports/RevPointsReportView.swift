import Charts
import CoreData
import SwiftUI
import TideKit

struct RevPointsReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var redeeming = false
    @State private var redeemText = ""
    @State private var redeemNote = ""

    var body: some View {
        let household = model.household
        let months = PointsStore.months(household, context: context, last: MonthKey(date: .now), count: 12)
        let totals = PointsStore.totals(household, context: context)
        let thisYear = months.filter { $0.month.year == MonthKey(date: .now).year }.reduce(Decimal(0)) { $0 + $1.earned }
        let entries = PointsStore.earningEntries(household, context: context)
        let byPlace = Dictionary(grouping: entries.filter { $0.placeName != nil }) { $0.placeName ?? "" }
            .map { (name: $0.key, points: $0.value.reduce(Decimal(0)) { $0 + $1.points }) }
            .sorted { $0.points > $1.points }
        let redemptions = PointsStore.redemptions(household, context: context)

        ReportPage(title: "RevPoints", document: { document(months, totals: totals) }) {
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        stat("Balance", RevPoints.format(totals.earned - totals.redeemed))
                        stat("Earned", RevPoints.format(totals.earned))
                        stat("Redeemed", RevPoints.format(totals.redeemed))
                    }
                    Text("\(RevPoints.format(thisYear)) earned this year").font(.caption).foregroundStyle(TidePalette.secondaryText)
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Earned per month").font(.headline)
                    Chart(months) { month in
                        BarMark(x: .value("Month", month.month.firstDay(), unit: .month), y: .value("Points", month.earned.doubleValue))
                            .foregroundStyle(TidePalette.accent(for: .calm))
                            .cornerRadius(3)
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                            AxisValueLabel(format: .dateTime.month(.abbreviated))
                        }
                    }
                    .frame(height: 170)
                    if let latest = months.last(where: { $0.perHundred != nil }), let rate = latest.perHundred {
                        Text("\(rate.formatted(.number.precision(.fractionLength(1)))) points per 100 \(model.currency.symbol()) spent in \(latest.month.firstDay().formatted(.dateTime.month(.wide)))")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
            }

            if !byPlace.isEmpty {
                SectionHeader(title: "Where you earned most", detail: nil)
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(byPlace.prefix(8), id: \.name) { item in
                            HStack {
                                Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Spacer()
                                Text(RevPoints.format(item.points)).font(.subheadline).monospacedDigit()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                        }
                    }
                }
            }

            SectionHeader(title: "Redeemed", detail: redemptions.isEmpty ? nil : "\(redemptions.count)")
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    if redemptions.isEmpty {
                        Text("Points you spend on rewards go here, so the balance matches Revolut.")
                            .font(.subheadline).foregroundStyle(TidePalette.secondaryText).padding(14)
                    }
                    ForEach(redemptions, id: \.objectID) { redemption in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(redemption.note?.isEmpty == false ? redemption.note! : "Redeemed").font(.subheadline.weight(.semibold))
                                Text(redemption.date?.formatted(date: .abbreviated, time: .omitted) ?? "")
                                    .font(.caption).foregroundStyle(TidePalette.secondaryText)
                            }
                            Spacer()
                            Text("−\(RevPoints.format(redemption.spent))").font(.subheadline.weight(.semibold)).monospacedDigit()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .contextMenu {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                context.delete(redemption)
                                try? context.save()
                            }
                        }
                    }
                }
            }
            Button {
                redeemText = ""
                redeemNote = ""
                redeeming = true
            } label: {
                Label("Add redeemed points", systemImage: "gift")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
        }
        .alert("Redeemed points", isPresented: $redeeming) {
            TextField("Points", text: $redeemText).keyboardType(.decimalPad)
            TextField("What for (optional)", text: $redeemNote)
            Button("Cancel", role: .cancel) {}
            Button("Add") {
                if let points = RevPoints.parse(redeemText), points > 0 {
                    PointsStore.redeem(points, note: redeemNote.isEmpty ? nil : redeemNote, on: .now, household: model.household, context: context)
                }
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
            Text(value).font(.tideNumber(22, weight: .bold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func document(_ months: [PointsStore.Month], totals: (earned: Decimal, redeemed: Decimal)) -> ReportDocument {
        ReportDocument(title: "RevPoints", subtitle: "Balance \(RevPoints.format(totals.earned - totals.redeemed)) · earned \(RevPoints.format(totals.earned)) · redeemed \(RevPoints.format(totals.redeemed))", tables: [
            .init(title: "Per month", header: ["Month", "Earned", "Redeemed", "Spent"], rows: months.map { month in
                [month.month.firstDay().formatted(.dateTime.month(.wide).year()), RevPoints.format(month.earned), RevPoints.format(month.redeemed), model.money(month.spent).formatted()]
            }),
        ])
    }
}
