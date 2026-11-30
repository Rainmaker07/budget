import Charts
import CoreData
import SwiftUI
import TideKit

/// RevPoints earned on transactions and redeemed for rewards.
@MainActor
enum PointsStore {
    static func earningEntries(_ household: Household, context: NSManagedObjectContext, in interval: DateInterval? = nil) -> [LedgerEntry] {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        var predicate = NSPredicate(format: "household == %@ AND rewardPoints != 0", household)
        if let interval {
            predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                predicate, NSPredicate(format: "date >= %@ AND date < %@", interval.start as NSDate, interval.end as NSDate),
            ])
        }
        request.predicate = predicate
        return (try? context.fetch(request)) ?? []
    }

    static func redemptions(_ household: Household, context: NSManagedObjectContext) -> [PointsRedemption] {
        let request = NSFetchRequest<PointsRedemption>(entityName: "PointsRedemption")
        request.predicate = NSPredicate(format: "household == %@", household)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        return (try? context.fetch(request)) ?? []
    }

    struct Month: Identifiable {
        var month: MonthKey
        var earned: Int
        var redeemed: Int
        /// Card spending on accounts that collect points.
        var spent: Decimal
        var id: String { month.id }
        var perHundred: Double? { spent > 0 ? Double(earned) / spent.doubleValue * 100 : nil }
    }

    /// Earned, redeemed and spending per month, oldest first.
    static func months(_ household: Household, context: NSManagedObjectContext, last: MonthKey, count: Int) -> [Month] {
        let first = last.adding(months: -(count - 1))
        let interval = DateInterval(start: first.firstDay(), end: last.next.firstDay())
        var earned: [MonthKey: Int] = [:]
        for entry in earningEntries(household, context: context, in: interval) {
            guard let date = entry.date else { continue }
            earned[MonthKey(date: date), default: 0] += Int(entry.rewardPoints)
        }
        var redeemed: [MonthKey: Int] = [:]
        for redemption in redemptions(household, context: context) {
            guard let date = redemption.date, interval.contains(date) else { continue }
            redeemed[MonthKey(date: date), default: 0] += Int(redemption.points)
        }
        var spent: [MonthKey: Decimal] = [:]
        for entry in ReportsStore.entries(household, context: context, in: interval, kinds: [.expense])
        where entry.account?.balanceAccount.collectsPoints == true {
            guard let date = entry.date else { continue }
            spent[MonthKey(date: date), default: 0] += entry.base
        }
        return (0..<count).map { offset in
            let month = first.adding(months: offset)
            return Month(month: month, earned: earned[month] ?? 0, redeemed: redeemed[month] ?? 0, spent: spent[month] ?? 0)
        }
    }

    static func totals(_ household: Household, context: NSManagedObjectContext) -> (earned: Int, redeemed: Int) {
        let earned = earningEntries(household, context: context).reduce(0) { $0 + Int($1.rewardPoints) }
        let redeemed = redemptions(household, context: context).reduce(0) { $0 + Int($1.points) }
        return (earned, redeemed)
    }

    @discardableResult
    static func redeem(_ points: Int, note: String?, on date: Date, household: Household, context: NSManagedObjectContext) -> PointsRedemption {
        let redemption = PointsRedemption(context: context)
        redemption.points = Int32(points)
        redemption.note = note
        redemption.date = date
        redemption.household = household
        try? context.save()
        return redemption
    }
}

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
        let thisYear = months.filter { $0.month.year == MonthKey(date: .now).year }.reduce(0) { $0 + $1.earned }
        let entries = PointsStore.earningEntries(household, context: context)
        let byPlace = Dictionary(grouping: entries.filter { $0.placeName != nil }) { $0.placeName ?? "" }
            .map { (name: $0.key, points: $0.value.reduce(0) { $0 + Int($1.rewardPoints) }) }
            .sorted { $0.points > $1.points }
        let redemptions = PointsStore.redemptions(household, context: context)

        ReportPage(title: "RevPoints", document: { document(months, totals: totals) }) {
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        stat("Balance", "\(totals.earned - totals.redeemed)")
                        stat("Earned", "\(totals.earned)")
                        stat("Redeemed", "\(totals.redeemed)")
                    }
                    Text("\(thisYear) earned this year").font(.caption).foregroundStyle(TidePalette.secondaryText)
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Earned per month").font(.headline)
                    Chart(months) { month in
                        BarMark(x: .value("Month", month.month.firstDay(), unit: .month), y: .value("Points", month.earned))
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
                                Text("\(item.points)").font(.subheadline).monospacedDigit()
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
                            Text("−\(redemption.points)").font(.subheadline.weight(.semibold)).monospacedDigit()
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
            TextField("Points", text: $redeemText).keyboardType(.numberPad)
            TextField("What for (optional)", text: $redeemNote)
            Button("Cancel", role: .cancel) {}
            Button("Add") {
                if let points = Int(redeemText.filter(\.isNumber)), points > 0 {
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

    private func document(_ months: [PointsStore.Month], totals: (earned: Int, redeemed: Int)) -> ReportDocument {
        ReportDocument(title: "RevPoints", subtitle: "Balance \(totals.earned - totals.redeemed) · earned \(totals.earned) · redeemed \(totals.redeemed)", tables: [
            .init(title: "Per month", header: ["Month", "Earned", "Redeemed", "Spent"], rows: months.map { month in
                [month.month.firstDay().formatted(.dateTime.month(.wide).year()), "\(month.earned)", "\(month.redeemed)", model.money(month.spent).formatted()]
            }),
        ])
    }
}
