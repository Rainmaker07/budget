import SwiftUI
import WidgetKit

struct WidgetEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot?
}

/// Shows what the app last wrote. The app asks for a new timeline whenever
/// the figures change; besides that there's one entry a day, so paid bills
/// and an ended month leave on their own.
struct WidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> WidgetEntry { WidgetEntry(date: .now, snapshot: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (WidgetEntry) -> Void) {
        let saved = WidgetSnapshot.load()
        completion(WidgetEntry(date: .now, snapshot: context.isPreview ? saved ?? .sample : saved))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetEntry>) -> Void) {
        let snapshot = WidgetSnapshot.load()
        let today = Calendar.current.startOfDay(for: .now)
        var dates = [Date.now] + (1...7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
        if let end = snapshot?.monthEnd, end > .now { dates.append(end) }
        completion(Timeline(entries: Set(dates).sorted().map { WidgetEntry(date: $0, snapshot: snapshot) }, policy: .atEnd))
    }
}

struct SafeToSpendWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.tide.Tide.safe", provider: WidgetProvider()) { entry in
            SafeToSpendEntryView(entry: entry)
                .containerBackground(for: .widget) { WidgetLook.background }
        }
        .configurationDisplayName("Safe to spend")
        .description("What's left this month after upcoming bills, with a button to add a transaction.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct SafeToSpendEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: WidgetEntry

    var body: some View {
        switch family {
        case .systemMedium: SafeToSpendMedium(snapshot: entry.snapshot, date: entry.date)
        case .accessoryCircular: SafeToSpendCircle(snapshot: entry.snapshot, date: entry.date)
        case .accessoryRectangular: SafeToSpendRectangle(snapshot: entry.snapshot, date: entry.date)
        case .accessoryInline:
            if let snapshot = entry.snapshot, entry.date < snapshot.monthEnd {
                Label("\(snapshot.amount) \(snapshot.title.lowercased())", systemImage: "drop.fill").privacySensitive()
            } else {
                Label("Open Tides", systemImage: "drop.fill")
            }
        default: SafeToSpendSmall(snapshot: entry.snapshot, date: entry.date)
        }
    }
}

struct UpcomingBillsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.tide.Tide.bills", provider: WidgetProvider()) { entry in
            UpcomingBillsEntryView(entry: entry)
                .containerBackground(for: .widget) { WidgetLook.background }
        }
        .configurationDisplayName("Upcoming bills")
        .description("The next recurring bills and when they're due.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct UpcomingBillsEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: WidgetEntry

    var body: some View {
        switch family {
        case .systemSmall: UpcomingBillsList(snapshot: entry.snapshot, date: entry.date, limit: 3, compact: true)
        case .systemLarge: UpcomingBillsList(snapshot: entry.snapshot, date: entry.date, limit: 8)
        default: UpcomingBillsList(snapshot: entry.snapshot, date: entry.date, limit: 3)
        }
    }
}
