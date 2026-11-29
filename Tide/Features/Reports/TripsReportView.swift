import CoreData
import SwiftUI
import TideKit

/// Trips detected from spending abroad, a world map of the countries you've
/// spent money in, and how much of the world that is.
struct TripsReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        let household = model.household
        let trips = ReportsStore.trips(household, context: context)
        let visited = ReportsStore.visitedCountries(household, context: context)
        let share = Double(visited.count) / Double(Country.worldCount)
        let abroad = trips.reduce(Decimal(0)) { $0 + $1.total }

        ReportPage(title: "Trips", document: { document(trips, visited: visited) }) {
            GlassCard(padding: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    WorldMap(highlighted: visited, home: household.home)
                        .aspectRatio(2.05, contentMode: .fit)
                    HStack(alignment: .top) {
                        stat("Countries", "\(visited.count)")
                        stat("Of the world", share.formatted(.percent.precision(.fractionLength(1))))
                        stat("Trips", "\(trips.count)")
                    }
                    .padding(.horizontal, 6)
                }
            }

            if !trips.isEmpty {
                Text("Spent abroad: \(model.money(abroad).formatted(cents: false))")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 4)
            }

            SectionHeader(title: "Trips", detail: trips.isEmpty ? nil : "\(trips.count)")
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    if trips.isEmpty {
                        Text("Trips show up here automatically when you add spending in another country.")
                            .font(.subheadline).foregroundStyle(TidePalette.secondaryText).padding(14)
                    }
                    ForEach(Array(trips.enumerated()), id: \.offset) { _, trip in
                        tripRow(trip)
                    }
                }
            }

            SectionHeader(title: "Countries", detail: nil)
            GlassCard(padding: 12) {
                FlowingFlags(codes: visited.sorted { Country.name($0) < Country.name($1) })
            }
        }
    }

    private func tripRow(_ trip: DetectedTrip) -> some View {
        let days = (Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: trip.start),
                                                    to: Calendar.current.startOfDay(for: trip.end)).day ?? 0) + 1
        return HStack(spacing: 12) {
            Text(trip.countries.map(Country.flag).joined())
                .font(.title2)
                .frame(minWidth: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(trip.countries.map { Country.name($0) }.joined(separator: ", "))
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("\(trip.start.formatted(.dateTime.day().month(.abbreviated).year())) · \(days) \(days == 1 ? "day" : "days")")
                    .font(.caption).foregroundStyle(TidePalette.secondaryText)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(model.money(trip.total).formatted(cents: false)).font(.subheadline.weight(.semibold)).monospacedDigit()
                Text("\(model.money((trip.total / Decimal(max(days, 1))).rounded(scale: 0)).formatted(cents: false))/day")
                    .font(.caption2).foregroundStyle(TidePalette.secondaryText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(TidePalette.secondaryText)
            Text(value).font(.tideNumber(20, weight: .bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func document(_ trips: [DetectedTrip], visited: Set<String>) -> ReportDocument {
        ReportDocument(title: "Trips", subtitle: "\(visited.count) countries", tables: [
            .init(title: "Trips", header: ["From", "To", "Countries", "Spent"], rows: trips.map { trip in
                [trip.start.formatted(date: .abbreviated, time: .omitted), trip.end.formatted(date: .abbreviated, time: .omitted),
                 trip.countries.map { Country.name($0) }.joined(separator: ", "), model.money(trip.total).formatted()]
            }),
            .init(title: "Countries", header: ["Country"], rows: visited.sorted().map { ["\(Country.name($0)) (\($0))"] }),
        ])
    }
}

/// Flags wrapping onto lines.
struct FlowingFlags: View {
    var codes: [String]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(codes, id: \.self) { code in
                HStack(spacing: 6) {
                    Text(Country.flag(code))
                    Text(Country.name(code)).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Country outlines (Natural Earth, public domain) drawn flat, with the
/// countries you've visited filled in.
struct WorldMap: View {
    var highlighted: Set<String>
    var home: String

    var body: some View {
        let outlines = WorldOutlines.shared
        let accent = TidePalette.accent(for: .calm)
        Canvas { context, size in
            // Equirectangular, cropped to 84°N–56°S (no Antarctica).
            let top = 84.0, bottom = -56.0
            func point(_ lon: Double, _ lat: Double) -> CGPoint {
                CGPoint(x: (lon + 180) / 360 * size.width, y: (top - lat) / (top - bottom) * size.height)
            }
            for (code, rings) in outlines.countries {
                var path = Path()
                for ring in rings where ring.count >= 6 {
                    path.move(to: point(ring[0], ring[1]))
                    var index = 2
                    while index + 1 < ring.count {
                        path.addLine(to: point(ring[index], ring[index + 1]))
                        index += 2
                    }
                    path.closeSubpath()
                }
                let isHome = code == home
                let isVisited = highlighted.contains(code)
                let fill: Color = isHome ? accent : (isVisited ? accent.opacity(0.65) : Color.primary.opacity(0.12))
                context.fill(path, with: .color(fill))
                context.stroke(path, with: .color(Color.primary.opacity(0.15)), lineWidth: 0.3)
            }
        }
        .accessibilityLabel("World map with \(highlighted.count) countries visited")
    }
}

/// Simplified country outlines bundled with the app (WorldOutlines.json:
/// ISO code → rings of [lon, lat, lon, lat, …]).
final class WorldOutlines {
    static let shared = WorldOutlines()
    let countries: [String: [[Double]]]

    private init() {
        guard let url = Bundle.main.url(forResource: "WorldOutlines", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [[Double]]].self, from: data) else {
            countries = [:]
            return
        }
        countries = decoded
    }
}
