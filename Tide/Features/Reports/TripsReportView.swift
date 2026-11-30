import CoreData
import SwiftUI
import TideKit

/// Trips detected from spending abroad, a world map of the countries you've
/// spent money in, and how much of the world that is.
struct TripsReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var opensFirstTrip = LaunchOptions.opensTrip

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
                        NavigationLink {
                            TripDetailView(trip: trip)
                        } label: {
                            tripRow(trip)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            SectionHeader(title: "Countries", detail: nil)
            GlassCard(padding: 12) {
                FlowingFlags(codes: visited.sorted { Country.name($0) < Country.name($1) })
            }
        }
        .navigationDestination(isPresented: $opensFirstTrip) {
            if let trip = trips.first { TripDetailView(trip: trip) }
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
        .contentShape(.rect)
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

/// One trip: countries, dates, totals, breakdowns and every transaction, with
/// the price in the local currency where known.
struct TripDetailView: View {
    let trip: DetectedTrip
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var addingPrice: ObjectRef<LedgerEntry>?

    var body: some View {
        let entries = TripStore.entries(of: trip, household: model.household, context: context)
        let days = TripStore.days(trip)
        let calendar = Calendar.current
        let byDay = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date ?? .distantPast) }.sorted { $0.key < $1.key }
        let categories = TripStore.byCategory(entries)

        ReportPage(title: trip.countries.map { Country.name($0) }.joined(separator: ", "), document: { document(entries) }) {
            VStack(spacing: 6) {
                Text(trip.countries.map(Country.flag).joined()).font(.system(size: 44))
                Text("\(trip.start.formatted(.dateTime.day().month(.abbreviated).year())) – \(trip.end.formatted(.dateTime.day().month(.abbreviated).year())) · \(days) \(days == 1 ? "day" : "days")")
                    .font(.subheadline)
                    .foregroundStyle(TidePalette.secondaryText)
                Text(model.money(trip.total).formatted(cents: false))
                    .font(.tideNumber(36, weight: .bold))
                Text("\(model.money((trip.total / Decimal(max(days, 1))).rounded(scale: 0)).formatted(cents: false)) a day")
                    .font(.subheadline)
                    .foregroundStyle(TidePalette.secondaryText)
            }
            .frame(maxWidth: .infinity)

            GlassCard(padding: 10) {
                WorldMap(highlighted: Set(trip.countries), home: model.household.home)
                    .aspectRatio(2.05, contentMode: .fit)
            }

            if !categories.isEmpty {
                SectionHeader(title: "By category", detail: nil)
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(categories, id: \.key) { item in
                            HStack(spacing: 10) {
                                IconBadge(systemName: item.value.0?.symbol ?? "questionmark", color: item.value.0?.color ?? .gray, size: 28)
                                Text(item.key).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(model.money(item.value.1).formatted(cents: false)).font(.subheadline).monospacedDigit()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                    }
                }
            }

            if trip.countries.count > 1 {
                SectionHeader(title: "By country", detail: nil)
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(trip.countries, id: \.self) { code in
                            HStack {
                                Text("\(Country.flag(code)) \(Country.name(code))").font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(model.money(entries.filter { $0.country == code }.reduce(Decimal(0)) { $0 + $1.base }).formatted(cents: false))
                                    .font(.subheadline).monospacedDigit()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                    }
                }
            }

            SectionHeader(title: "Transactions", detail: "\(entries.count)")
            ForEach(byDay, id: \.key) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.key.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TidePalette.secondaryText)
                        .padding(.horizontal, 4)
                    GlassCard(padding: 4) {
                        VStack(spacing: 0) {
                            ForEach(group.value, id: \.objectID) { entry in
                                VStack(alignment: .leading, spacing: 4) {
                                    NavigationLink {
                                        EntryDetailView(entry: entry)
                                    } label: {
                                        EntryRow(entry: entry)
                                    }
                                    .buttonStyle(.plain)
                                    if !entry.isForeign, let currency = TripStore.localCurrency(for: entry.country),
                                       currency != model.currency {
                                        Button("+ Add \(currency.symbol()) price") { addingPrice = ObjectRef(object: entry) }
                                            .font(.caption.weight(.semibold))
                                            .buttonStyle(.borderless)
                                            .padding(.leading, 56)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $addingPrice) { ref in
            OriginalPriceSheet(entry: ref.object)
        }
    }

    private func document(_ entries: [LedgerEntry]) -> ReportDocument {
        ReportDocument(title: "Trip: \(trip.countries.map { Country.name($0) }.joined(separator: ", "))",
                       subtitle: "\(trip.start.formatted(date: .abbreviated, time: .omitted)) – \(trip.end.formatted(date: .abbreviated, time: .omitted))",
                       tables: [
                        .init(title: "Transactions", header: ["Date", "Place", "Category", "Amount", "Local price"], rows: entries.map { entry in
                            [entry.date?.formatted(date: .abbreviated, time: .shortened) ?? "", entry.title, entry.category?.path ?? "",
                             model.money(entry.base).formatted(), entry.isForeign ? entry.original.formatted() : ""]
                        }),
                       ])
    }
}

/// Which transactions belong to a trip, and the local currency of a country.
@MainActor
enum TripStore {
    static func entries(of trip: DetectedTrip, household: Household, context: NSManagedObjectContext) -> [LedgerEntry] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: trip.start)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: trip.end)) ?? trip.end
        return ReportsStore.entries(household, context: context, in: DateInterval(start: start, end: end), kinds: [.expense])
            .filter { trip.countries.contains($0.country) }
            .sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }

    /// Spending per top-level category, largest first.
    static func byCategory(_ entries: [LedgerEntry]) -> [(key: String, value: (BudgetCategory?, Decimal))] {
        var totals: [String: (BudgetCategory?, Decimal)] = [:]
        for entry in entries {
            for part in entry.allocations {
                var top = part.category
                while let up = top?.parent { top = up }
                totals[top?.displayName ?? "Other", default: (top, 0)].1 += part.amount
            }
        }
        return totals.sorted { $0.value.1 > $1.value.1 }
    }

    static func days(_ trip: DetectedTrip) -> Int {
        let calendar = Calendar.current
        return (calendar.dateComponents([.day], from: calendar.startOfDay(for: trip.start),
                                        to: calendar.startOfDay(for: trip.end)).day ?? 0) + 1
    }

    /// The currency used in a country (e.g. GB → GBP), from the system's locale data.
    static func localCurrency(for country: String) -> CurrencyCode? {
        let locale = Locale(components: Locale.Components(languageCode: "en", languageRegion: Locale.Region(country)))
        return locale.currency.map { CurrencyCode($0.identifier) }
    }
}

/// Adds the price in the local currency to a transaction booked in euros.
/// The euro amount stays: it's what the bank charged.
struct OriginalPriceSheet: View {
    @ObservedObject var entry: LedgerEntry
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var amount: Decimal = 0
    @State private var currency: CurrencyCode = .usd
    @State private var choosingCurrency = false
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    LabeledContent("Charged", value: model.money(entry.base).formatted())
                    HStack {
                        AmountTextField(title: "Price", value: $amount, currency: currency)
                        Button(currency.rawValue) { choosingCurrency = true }
                            .buttonStyle(.glass)
                    }
                    if let rate = ExchangeRate.implied(original: Money(amount, currency), converted: Money(entry.base, model.currency)) {
                        LabeledContent("You paid", value: "1 \(rate.from.rawValue) = \(rate.rate.rounded(scale: 4).formatted()) \(rate.to.rawValue)")
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                } footer: {
                    Text("The price on the receipt in the local currency. The euro amount stays as your bank charged it.")
                }
                if entry.isForeign {
                    Section {
                        Button("Remove original price", role: .destructive) {
                            entry.originalAmount = entry.baseAmount
                            entry.originalCurrency = model.currency.rawValue
                            try? context.save()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Original price")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        entry.originalAmount = amount.number
                        entry.originalCurrency = currency.rawValue
                        try? context.save()
                        dismiss()
                    }
                    .disabled(amount <= 0 || currency == model.currency)
                }
            }
            .sheet(isPresented: $choosingCurrency) { CurrencyPicker(selection: $currency) }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if entry.isForeign {
                    amount = entry.original.amount
                    currency = entry.original.currency
                } else {
                    currency = TripStore.localCurrency(for: entry.country) ?? .usd
                }
            }
        }
    }
}
