import Charts
import CoreData
import SwiftUI
import TideKit

/// RevPoints for each of you and together: balance, months, shops, rewards
/// and redemptions.
struct RevPointsReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var scope: PointsStore.Scope = .both
    @State private var redeeming = false
    @State private var askingOwners = false
    @State private var showsAllShops = false

    private static let askedKey = SettingsKey.askedRedemptionOwners

    var body: some View {
        let household = model.household
        let members = household.memberList
        let months = PointsStore.months(household, context: context, last: MonthKey(date: .now), count: 12, scope: scope)
        let totals = PointsStore.totals(household, context: context, scope: scope)
        let thisYear = months.filter { $0.month.year == MonthKey(date: .now).year }.reduce(Decimal(0)) { $0 + $1.earned }
        let entries = PointsStore.earningEntries(household, context: context).filter { PointsStore.matches($0, scope) }
        let byPlace = Dictionary(grouping: entries.filter { $0.placeName != nil }) { $0.placeName ?? "" }
            .map { (name: $0.key, points: $0.value.reduce(Decimal(0)) { $0 + $1.points }) }
            .sorted { $0.points > $1.points }
        let byAccount = PointsStore.byAccount(entries)
        let redemptions = PointsStore.redemptions(household, context: context).filter { PointsStore.matches($0, scope) }
        let unassigned = PointsStore.unassigned(household, context: context)

        ReportPage(title: "RevPoints", document: { document(months, totals: totals) }) {
            if members.count > 1 {
                Picker("Whose points", selection: $scope) {
                    ForEach(members, id: \.objectID) { Text($0.displayName).tag(PointsStore.Scope.person($0)) }
                    Text("Both").tag(PointsStore.Scope.both)
                }
                .pickerStyle(.segmented)
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        stat("Balance", RevPoints.format(totals.earned - totals.redeemed))
                        stat("Earned", RevPoints.format(totals.earned))
                        stat("Redeemed", RevPoints.format(totals.redeemed))
                    }
                    Text("\(RevPoints.format(thisYear)) earned this year").font(.caption).foregroundStyle(TidePalette.secondaryText)
                    if byAccount.count > 1 || (byAccount.count == 1 && members.count > 1) {
                        Text(byAccount.map { "\($0.name) \(RevPoints.format($0.points))" }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
            }

            NavigationLink {
                RewardsView(scope: scope)
            } label: {
                RewardsTeaser(balance: totals.earned - totals.redeemed)
            }
            .buttonStyle(.plain)

            if !unassigned.isEmpty, members.count > 1 {
                NavigationLink {
                    UnassignedPointsView()
                } label: {
                    GlassCard(tint: TidePalette.accent(for: .watch)) {
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.circle.badge.questionmark")
                                .font(.title2)
                                .foregroundStyle(TidePalette.accent(for: .watch))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Not assigned").font(.headline)
                                Text("\(RevPoints.format(unassigned.reduce(Decimal(0)) { $0 + $1.points })) points from \(unassigned.count) joint purchases with no payer")
                                    .font(.caption)
                                    .foregroundStyle(TidePalette.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Earned per month").font(.headline)
                    Chart(months) { month in
                        BarMark(x: .value("Month", month.month.labelDate(), unit: .month), y: .value("Points", month.earned.doubleValue))
                            .foregroundStyle(TidePalette.accent(for: .calm))
                            .cornerRadius(3)
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                            AxisValueLabel(format: .dateTime.month(.abbreviated))
                        }
                    }
                    .frame(height: 170)
                    if let latest = PointsStore.latestRate(months), let rate = latest.perHundred {
                        Text("\(rate.formatted(.number.precision(.fractionLength(1)))) points per 100 \(model.currency.symbol()) spent in \(latest.month.labelDate().formatted(.dateTime.month(.wide)))")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
            }

            if !byPlace.isEmpty {
                SectionHeader(title: "Where you earned most", detail: nil)
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(showsAllShops ? byPlace : Array(byPlace.prefix(8)), id: \.name) { item in
                            NavigationLink {
                                EntryListPage(title: item.name, subtitle: "RevPoints earned",
                                              entries: entries.filter { $0.placeName == item.name },
                                              order: .mostPoints, showsPoints: true)
                            } label: {
                                HStack {
                                    Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Spacer()
                                    Text(RevPoints.format(item.points)).font(.subheadline).monospacedDigit()
                                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                        if byPlace.count > 8 {
                            Button(showsAllShops ? "Show fewer" : "Show all \(byPlace.count)") {
                                withTideAnimation(.snappy) { showsAllShops.toggle() }
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity)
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
                        RedemptionRow(redemption: redemption, showsPerson: members.count > 1)
                    }
                }
            }
            Button {
                redeeming = true
            } label: {
                Label("Add redeemed points", systemImage: "gift")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
        }
        .sheet(isPresented: $redeeming) {
            RedeemSheet(member: scope.member)
        }
        .sheet(isPresented: $askingOwners, onDismiss: { UserDefaults.standard.set(true, forKey: Self.askedKey) }) {
            RedemptionOwnersSheet()
        }
        .onAppear {
            guard members.count > 1, !UserDefaults.standard.bool(forKey: Self.askedKey) else { return }
            if PointsStore.redemptionsWithoutPerson(household, context: context).isEmpty {
                UserDefaults.standard.set(true, forKey: Self.askedKey)
            } else {
                askingOwners = true
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
            Text(value).font(.tideNumber(22, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func document(_ months: [PointsStore.Month], totals: (earned: Decimal, redeemed: Decimal)) -> ReportDocument {
        ReportDocument(title: "RevPoints\(scope.member.map { " – \($0.displayName)" } ?? "")",
                       subtitle: "Balance \(RevPoints.format(totals.earned - totals.redeemed)) · earned \(RevPoints.format(totals.earned)) · redeemed \(RevPoints.format(totals.redeemed))", tables: [
            .init(title: "Per month", header: ["Month", "Earned", "Redeemed", "Spent"], rows: months.map { month in
                [month.month.labelDate().formatted(.dateTime.month(.wide).year()), RevPoints.format(month.earned), RevPoints.format(month.redeemed), model.money(month.spent).formatted()]
            }),
        ])
    }
}

extension PointsStore.Scope {
    var member: Member? {
        if case .person(let member) = self { return member }
        return nil
    }
}

/// One redemption, with whose points it used.
private struct RedemptionRow: View {
    @ObservedObject var redemption: PointsRedemption
    var showsPerson: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        HStack(spacing: 10) {
            if showsPerson {
                if let member = redemption.member {
                    MemberAvatar(member: member, size: 24)
                } else {
                    Image(systemName: "person.2.circle").font(.title3).foregroundStyle(TidePalette.secondaryText)
                }
            }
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
        .contentShape(.rect)
        .contextMenu {
            if showsPerson {
                Menu("Whose points", systemImage: "person.2") {
                    ForEach(model.household.memberList, id: \.objectID) { member in
                        Button(member.displayName) {
                            redemption.member = member
                            context.saveReporting()
                        }
                    }
                    Button("Not said") {
                        redemption.member = nil
                        context.saveReporting()
                    }
                }
            }
            Button("Delete", systemImage: "trash", role: .destructive) {
                UndoCenter.shared.delete([redemption], named: "Delete Redemption", context: context)
            }
        }
    }
}

/// Adds redeemed points by hand, for one of you.
struct RedeemSheet: View {
    var member: Member?
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var pointsText = ""
    @State private var note = ""
    @State private var chosen: Member?
    @State private var loaded = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    TextField("Points", text: $pointsText)
                        .tideKeyboard(.decimal)
                        .focused($focused)
                        .font(.title3.weight(.semibold))
                    TextField("What for (optional)", text: $note)
                }
                if model.household.memberList.count > 1 {
                    Section {
                        Picker("Whose points", selection: $chosen) {
                            ForEach(model.household.memberList, id: \.objectID) { Text($0.displayName).tag(Optional($0)) }
                            Text("Not said").tag(Member?.none)
                        }
                    }
                }
            }
            .navigationTitle("Redeemed points")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", systemImage: "checkmark") {
                        if let points = RevPoints.parse(pointsText), points > 0 {
                            PointsStore.redeem(points, note: note.isEmpty ? nil : note, on: .now, member: chosen,
                                               household: model.household, context: context)
                        }
                        dismiss()
                    }
                    .disabled((RevPoints.parse(pointsText) ?? 0) <= 0)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                chosen = member ?? model.household.memberList.first
                focused = true
            }
        }
        .presentationDetents([.medium])
    }
}

/// Once after 0.5.6: whose points earlier redemptions used.
private struct RedemptionOwnersSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var redemptions: [PointsRedemption] = []

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    ForEach(redemptions, id: \.objectID) { redemption in
                        Picker(selection: Binding(get: { redemption.member }, set: { redemption.member = $0 })) {
                            ForEach(model.household.memberList, id: \.objectID) { Text($0.displayName).tag(Optional($0)) }
                            Text("Both").tag(Member?.none)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(redemption.note?.isEmpty == false ? redemption.note! : "Redeemed")
                                Text("\(RevPoints.format(redemption.spent)) points · \(redemption.date?.formatted(date: .abbreviated, time: .omitted) ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(TidePalette.secondaryText)
                            }
                        }
                    }
                } footer: {
                    Text("RevPoints are now counted for each of you. Ones left on Both only count in the Both total.")
                }
            }
            .navigationTitle("Whose points were these?")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") {
                        context.saveReporting()
                        dismiss()
                    }
                }
            }
            // Swiped away: the choices made are kept, like with Done.
            .onDisappear { if context.hasChanges { context.saveReporting() } }
            .onAppear {
                if redemptions.isEmpty {
                    redemptions = PointsStore.redemptionsWithoutPerson(model.household, context: context)
                }
            }
        }
    }
}

/// Joint-account purchases that earned points with nobody set as the payer.
struct UnassignedPointsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var entries: [LedgerEntry] = []

    var body: some View {
        TideList {
            Section {
                ForEach(model.household.memberList, id: \.objectID) { member in
                    Button {
                        PointsStore.assign(entries, to: member, context: context)
                        reload()
                    } label: {
                        Label("All to \(member.displayName)", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .disabled(entries.isEmpty)
                }
            } footer: {
                Text("Assigning sets who paid, so the points count for that person.")
            }
            Section {
                ForEach(entries, id: \.objectID) { entry in
                    HStack(spacing: 8) {
                        NavigationLink {
                            EntryDetailView(entry: entry)
                        } label: {
                            EntryRow(entry: entry, showsDate: true)
                        }
                        Menu {
                            ForEach(model.household.memberList, id: \.objectID) { member in
                                Button(member.displayName) {
                                    PointsStore.assign([entry], to: member, context: context)
                                    reload()
                                }
                            }
                        } label: {
                            Text("+\(RevPoints.format(entry.points))")
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                        }
                        .buttonStyle(.glass)
                    }
                }
            }
        }
        .navigationTitle("Not assigned")
        .inlineTitle()
        .onAppear(perform: reload)
    }

    private func reload() {
        entries = PointsStore.unassigned(model.household, context: context)
    }
}
