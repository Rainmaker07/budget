import CoreData
import SwiftUI
import TideKit

/// Calendar with Spent (daily spending heat map) and Upcoming (recurring
/// bills and income for the next 12 months).
struct CalendarReportView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case spent, upcoming
        var id: String { rawValue }
        var title: String { self == .spent ? "Spent" : "Upcoming" }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var mode: Mode = .spent
    @State private var month = MonthKey(date: .now)
    @State private var selectedDay: Int?

    var body: some View {
        let household = model.household
        let current = MonthKey(date: .now)
        let daily = ReportsStore.dailySpending(household, context: context, month: month)
        let upcoming = ReportsStore.upcoming(household, context: context)

        ReportPage(title: "Calendar", document: { document(daily: daily, upcoming: upcoming) }) {
            Picker("Show", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            HStack {
                Button { step(-1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.glass)
                    .disabled(mode == .upcoming && month <= current)
                    .accessibilityLabel("Previous month")
                Spacer()
                Text(month.labelDate().formatted(.dateTime.month(.wide).year()))
                    .font(.headline)
                Spacer()
                Button { step(1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.glass)
                    .disabled(mode == .spent ? month >= current : month >= current.adding(months: 11))
                    .accessibilityLabel("Next month")
            }

            GlassCard {
                VStack(spacing: 8) {
                    HStack(spacing: 4) {
                        ForEach(Array(MonthGrid.weekdaySymbols().enumerated()), id: \.offset) { _, symbol in
                            Text(symbol)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(TidePalette.secondaryText)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    if mode == .spent {
                        spentGrid(daily)
                    } else {
                        upcomingGrid(upcoming.filter { MonthKey(date: $0.date) == month })
                    }
                }
            }

            if mode == .spent {
                spentDetail(daily)
            } else {
                upcomingList(upcoming)
            }
        }
        .onChange(of: mode) {
            selectedDay = nil
            if mode == .upcoming, month < current { month = current }
        }
    }

    private func step(_ delta: Int) {
        selectedDay = nil
        withTideAnimation(.snappy) { month = month.adding(months: delta) }
    }

    // MARK: Spent

    private func spentGrid(_ daily: [Decimal]) -> some View {
        let levels = ReportMath.heatLevels(daily)
        let blanks = MonthGrid.leadingBlanks(month)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
            ForEach(0..<(blanks + daily.count), id: \.self) { index in
                if index < blanks {
                    Color.clear.frame(height: 44)
                } else {
                    let day = index - blanks + 1
                    let level = levels[day - 1]
                    Button {
                        selectedDay = selectedDay == day ? nil : day
                    } label: {
                        VStack(spacing: 1) {
                            Text("\(month.calendarDay(ofDay: day))").font(.caption.weight(.semibold))
                            if daily[day - 1] > 0 {
                                Text(model.money(daily[day - 1]).formattedCompact())
                                    .font(.system(size: 8, weight: .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.6)
                            }
                        }
                        .foregroundStyle(level >= 3 ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(HeatColor.color(level), in: .rect(cornerRadius: 8))
                        .overlay {
                            if selectedDay == day {
                                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary, lineWidth: 2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(day): \(model.money(daily[day - 1]).formatted())")
                }
            }
        }
    }

    @ViewBuilder
    private func spentDetail(_ daily: [Decimal]) -> some View {
        let total = daily.reduce(0, +)
        let activeDays = daily.filter { $0 > 0 }.count
        HStack(spacing: 12) {
            stat("Spent", model.money(total).formatted(cents: false))
            stat("Days with spending", "\(activeDays)")
            stat("Per day", model.money(daily.isEmpty ? 0 : (total / Decimal(daily.count)).rounded(scale: 2)).formatted(cents: false))
        }

        if let day = selectedDay {
            let date = Calendar.current.date(byAdding: .day, value: day - 1, to: month.firstDay()) ?? .now
            let interval = Calendar.current.dateInterval(of: .day, for: date) ?? DateInterval(start: date, duration: 86_400)
            let entries = ReportsStore.entries(model.household, context: context, in: interval)
            SectionHeader(title: date.formatted(date: .complete, time: .omitted), detail: nil)
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    if entries.isEmpty {
                        Text("Nothing on this day.").font(.subheadline).foregroundStyle(TidePalette.secondaryText).padding(14)
                    }
                    ForEach(entries, id: \.objectID) { entry in
                        NavigationLink {
                            EntryDetailView(entry: entry)
                        } label: {
                            EntryRow(entry: entry).padding(.horizontal, 12).padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        } else {
            Text("Tap a day to see what was spent.")
                .font(.caption)
                .foregroundStyle(TidePalette.secondaryText)
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(TidePalette.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.tideNumber(18, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    // MARK: Upcoming

    private func upcomingGrid(_ items: [UpcomingItem]) -> some View {
        let blanks = MonthGrid.leadingBlanks(month)
        let days = month.numberOfDays()
        let byDay = Dictionary(grouping: items) { month.dayIndex(of: $0.date) }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
            ForEach(0..<(blanks + days), id: \.self) { index in
                if index < blanks {
                    Color.clear.frame(height: 44)
                } else {
                    let day = index - blanks + 1
                    let due = byDay[day] ?? []
                    VStack(spacing: 3) {
                        Text("\(month.calendarDay(ofDay: day))").font(.caption.weight(.semibold))
                        HStack(spacing: 2) {
                            ForEach(due.prefix(3)) { item in
                                Circle()
                                    .fill(item.kind == .income ? TidePalette.income : TidePalette.accent(for: .over))
                                    .frame(width: 5, height: 5)
                            }
                        }
                        .frame(height: 5)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.primary.opacity(due.isEmpty ? 0.04 : 0.09), in: .rect(cornerRadius: 8))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day): \(due.map(\.name).joined(separator: ", "))")
                }
            }
        }
    }

    @ViewBuilder
    private func upcomingList(_ items: [UpcomingItem]) -> some View {
        let inMonth = items.filter { MonthKey(date: $0.date) == month }
        let bills = inMonth.filter { $0.kind == .expense }.reduce(Decimal(0)) { $0 + $1.amount }
        let income = inMonth.filter { $0.kind == .income }.reduce(Decimal(0)) { $0 + $1.amount }
        HStack(spacing: 12) {
            stat("Bills due", model.money(bills).formatted(cents: false))
            stat("Income due", model.money(income).formatted(cents: false))
        }
        GlassCard(padding: 4) {
            VStack(spacing: 0) {
                if inMonth.isEmpty {
                    Text("No recurring items due this month. Add them in Plan → Recurring.")
                        .font(.subheadline).foregroundStyle(TidePalette.secondaryText).padding(14)
                }
                ForEach(inMonth) { item in
                    HStack(spacing: 12) {
                        IconBadge(systemName: item.symbol, color: item.color, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(item.date.formatted(.dateTime.weekday(.abbreviated).day().month()))
                                .font(.caption).foregroundStyle(TidePalette.secondaryText)
                        }
                        Spacer()
                        Text(model.money(item.kind == .income ? item.amount : -item.amount).formatted(signed: true))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(item.kind == .income ? TidePalette.income : Color.primary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                }
            }
        }
    }

    private func document(daily: [Decimal], upcoming: [UpcomingItem]) -> ReportDocument {
        let money = { (value: Decimal) in model.money(value).formatted() }
        let spentRows = daily.enumerated().compactMap { index, value -> [String]? in
            guard value > 0, let date = Calendar.current.date(byAdding: .day, value: index, to: month.firstDay()) else { return nil }
            return [date.formatted(date: .abbreviated, time: .omitted), money(value)]
        }
        let upcomingRows = upcoming.map { item in
            [item.date.formatted(date: .abbreviated, time: .omitted), item.name, item.kind.title, money(item.amount)]
        }
        return ReportDocument(title: "Calendar", subtitle: month.labelDate().formatted(.dateTime.month(.wide).year()), tables: [
            .init(title: "Spent per day", header: ["Day", "Spent"], rows: spentRows),
            .init(title: "Upcoming (12 months)", header: ["Date", "Item", "Type", "Amount"], rows: upcomingRows),
        ])
    }
}
