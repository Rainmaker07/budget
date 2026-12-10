import CoreData
import SwiftUI
import TideKit

/// Trips (detected from spending abroad, plus the ones you added, merged or
/// edited), a world map of the countries you've spent money in, and how
/// much of the world that is.
struct TripsReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var opensFirstTrip = LaunchOptions.opensTrip
    @State private var selecting = false
    @State private var selection = Set<String>()
    @State private var adding = false
    @State private var gap = TripStore.maxGap
    @State private var opened: TripLink?

    struct TripLink: Hashable, Identifiable {
        var id: String
    }

    var body: some View {
        let _ = model.dataVersion
        let household = model.household
        let plan = TripStore.plan(household, context: context)
        let trips = plan.visible
        let visited = ReportsStore.visitedCountries(household, context: context)

        ReportPage(title: "Trips", document: { document(trips, visited: visited) }) {
            summary(trips, visited: visited)

            SectionHeader(title: "Trips", detail: trips.isEmpty ? nil : "\(trips.count)")
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    if trips.isEmpty {
                        Text("Trips show up here automatically when you add spending in another country. You can also add one with ⋯ → Add trip.")
                            .font(.subheadline).foregroundStyle(TidePalette.secondaryText).padding(14)
                    }
                    ForEach(trips) { trip in
                        tripButton(trip)
                    }
                }
            }
            if selecting {
                Button {
                    let chosen = trips.filter { selection.contains($0.id) }
                    if let id = TripStore.merge(chosen, plan: plan, household: household, context: context) {
                        selecting = false
                        selection = []
                        opened = TripLink(id: id)
                    }
                } label: {
                    Label(selection.count < 2 ? "Select trips to merge" : "Merge \(selection.count) trips",
                          systemImage: "arrow.triangle.merge")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .disabled(selection.count < 2)
            }
            if !plan.hidden.isEmpty {
                NavigationLink {
                    HiddenTripsView()
                } label: {
                    Label("Hidden trips (\(plan.hidden.count))", systemImage: "eye.slash")
                        .font(.subheadline)
                }
                .buttonStyle(.glass)
            }

            SectionHeader(title: "Countries", detail: nil)
            GlassCard(padding: 12) {
                FlowingFlags(codes: visited.sorted { Country.name($0) < Country.name($1) })
            }
        }
        .tideToolbar {
            ToolbarItem(placement: .tideLeading) {
                if selecting {
                    Button("Done") {
                        selecting = false
                        selection = []
                    }
                }
            }
            ToolbarItem(placement: .tideTrailing) {
                StableMenu(key: gap, accessibilityLabel: "Trip options") {
                    Button("Add trip", systemImage: "plus") { adding = true }
                    Button("Select to merge", systemImage: "checkmark.circle") { selecting = true }
                    Picker(selection: $gap) {
                        ForEach([1, 2, 3, 5, 7, 10, 14], id: \.self) { days in
                            Text("\(days) \(days == 1 ? "day" : "days")").tag(days)
                        }
                    } label: {
                        Label("Join trips with up to \(gap) days in between", systemImage: "calendar.badge.clock")
                    }
                    .pickerStyle(.menu)
                }
                .equatable()
            }
        }
        .onChange(of: gap) { TripStore.maxGap = gap; model.scheduleRefresh(dataChanged: true) }
        .sheet(isPresented: $adding) {
            TripEditorView(trip: nil) { id in opened = TripLink(id: id) }
        }
        .navigationDestination(item: $opened) { link in
            TripDetailView(tripID: link.id)
        }
        .navigationDestination(isPresented: $opensFirstTrip) {
            if let trip = trips.first { TripDetailView(tripID: trip.id) }
        }
    }

    private func summary(_ trips: [PlannedTrip], visited: Set<String>) -> some View {
        let share = Double(visited.count) / Double(Country.worldCount)
        let abroad = trips.reduce(Decimal(0)) { $0 + $1.total }
        return VStack(alignment: .leading, spacing: 16) {
            GlassCard(padding: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    WorldMap(highlighted: visited, home: model.household.home)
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
                Text("Spent on trips: \(model.money(abroad).formatted(cents: false))")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 4)
            }
        }
    }

    @ViewBuilder
    private func tripButton(_ trip: PlannedTrip) -> some View {
        if selecting {
            Button {
                if selection.contains(trip.id) { selection.remove(trip.id) } else { selection.insert(trip.id) }
            } label: {
                HStack(spacing: 0) {
                    Image(systemName: selection.contains(trip.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selection.contains(trip.id) ? AnyShapeStyle(.tint) : AnyShapeStyle(TidePalette.secondaryText))
                        .padding(.leading, 12)
                    TripRow(trip: trip)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else {
            Button { opened = TripLink(id: trip.id) } label: { TripRow(trip: trip) }
                .buttonStyle(.plain)
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(TidePalette.secondaryText)
            Text(value).font(.tideNumber(20, weight: .bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func document(_ trips: [PlannedTrip], visited: Set<String>) -> ReportDocument {
        ReportDocument(title: "Trips", subtitle: "\(visited.count) countries", tables: [
            .init(title: "Trips", header: ["Trip", "From", "To", "Countries", "Spent"], rows: trips.map { trip in
                [trip.name, trip.start.formatted(date: .abbreviated, time: .omitted), trip.end.formatted(date: .abbreviated, time: .omitted),
                 trip.countries.map { Country.name($0) }.joined(separator: ", "), model.money(trip.total).formatted()]
            }),
            .init(title: "Countries", header: ["Country"], rows: visited.sorted().map { ["\(Country.name($0)) (\($0))"] }),
        ])
    }
}

/// A trip in a list: flags, name, dates, total and per day.
struct TripRow: View {
    var trip: PlannedTrip
    @Environment(AppModel.self) private var model

    var body: some View {
        let days = trip.days()
        HStack(spacing: 12) {
            Text(trip.countries.isEmpty ? "✈️" : trip.countries.prefix(3).map(Country.flag).joined())
                .font(.title2)
                .frame(minWidth: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(trip.name).font(.subheadline.weight(.semibold)).lineLimit(1)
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
}

/// One trip: countries, dates, totals, breakdowns and every transaction
/// (with bookings made before the trip), plus editing.
struct TripDetailView: View {
    @State var tripID: String
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var addingPrice: ObjectRef<LedgerEntry>?
    @State private var editing = false
    @State private var addingBookings = false
    @State private var splitting = false
    @State private var confirmingReset = false

    var body: some View {
        let _ = model.dataVersion
        let plan = TripStore.plan(model.household, context: context)
        if let trip = plan.trip(tripID) {
            page(trip, plan: plan)
        } else {
            ContentUnavailableView("Trip not found", systemImage: "airplane", description: Text("It may have been merged or removed."))
                .tideBackground(model.snapshot.summary.health)
        }
    }

    private func page(_ trip: PlannedTrip, plan: TripStore.Plan) -> some View {
        let entries = plan.allEntries(of: trip)
        let calendar = Calendar.current
        let firstDay = calendar.startOfDay(for: trip.start)
        let afterLast = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: trip.end)) ?? trip.end
        let bookingIDs = Set(trip.bookingIDs)
        let outside = entries.filter { bookingIDs.contains(TripStore.key($0)) && (($0.date ?? .distantPast) < firstDay || ($0.date ?? .distantPast) >= afterLast) }
        let outsideIDs = Set(outside.map { TripStore.key($0) })
        let during = entries.filter { !outsideIDs.contains(TripStore.key($0)) }
        let byDay = Dictionary(grouping: during) { calendar.startOfDay(for: $0.date ?? .distantPast) }.sorted { $0.key < $1.key }
        let neighbors = neighbors(of: trip, in: plan.visible)

        return ReportPage(title: trip.name, document: { document(trip, entries: entries) }) {
            TripHeader(trip: trip)

            GlassCard(padding: 10) {
                WorldMap(highlighted: Set(trip.countries), home: model.household.home)
                    .aspectRatio(2.05, contentMode: .fit)
            }

            TripBreakdowns(trip: trip, entries: entries, members: plan.members(of: trip))

            if !outside.isEmpty {
                let before = outside.allSatisfy { ($0.date ?? .distantPast) < firstDay }
                SectionHeader(title: before ? "Booked before the trip" : "Added to this trip", detail: "\(outside.count)")
                entryCard(outside, bookingIDs: bookingIDs)
            }

            SectionHeader(title: "Transactions", detail: "\(during.count)")
            ForEach(byDay, id: \.key) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.key.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TidePalette.secondaryText)
                        .padding(.horizontal, 4)
                    entryCard(group.value, bookingIDs: bookingIDs)
                }
            }

            Button {
                addingBookings = true
            } label: {
                Label("Add transactions…", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
        }
        .tideToolbar {
            ToolbarItem(placement: .tideTrailing) {
                StableMenu(key: [trip.id, neighbors.previous?.id ?? "", neighbors.previous?.name ?? "", neighbors.next?.id ?? "",
                                 neighbors.next?.name ?? "", "\(trip.days())", "\(trip.isSaved)"],
                           accessibilityLabel: "Trip options") {
                    Button("Edit trip", systemImage: "pencil") { editing = true }
                    Button("Add transactions…", systemImage: "plus") { addingBookings = true }
                    if let previous = neighbors.previous {
                        Button("Merge with \(previous.name) (before)", systemImage: "arrow.triangle.merge") {
                            if let id = TripStore.merge([previous, trip], plan: plan, household: model.household, context: context) { tripID = id }
                        }
                    }
                    if let next = neighbors.next {
                        Button("Merge with \(next.name) (after)", systemImage: "arrow.triangle.merge") {
                            if let id = TripStore.merge([trip, next], plan: plan, household: model.household, context: context) { tripID = id }
                        }
                    }
                    if trip.days() > 1 {
                        Button("Split…", systemImage: "scissors") { splitting = true }
                    }
                    Divider()
                    Button("Hide trip", systemImage: "eye.slash") {
                        TripStore.setHidden(true, trip, plan: plan, household: model.household, context: context)
                        dismiss()
                    }
                    if trip.isSaved {
                        Button("Remove my changes", systemImage: "arrow.uturn.backward", role: .destructive) { confirmingReset = true }
                    }
                }
                .equatable()
            }
        }
        .sheet(item: $addingPrice) { ref in
            OriginalPriceSheet(entry: ref.object)
        }
        .sheet(isPresented: $editing) {
            TripEditorView(trip: trip) { id in tripID = id }
        }
        .sheet(isPresented: $addingBookings) {
            TripBookingsPicker(trip: trip) { id in tripID = id }
        }
        .sheet(isPresented: $splitting) {
            TripSplitSheet(trip: trip) { id in tripID = id }
        }
        .confirmationDialog("Remove your changes to this trip?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Remove changes", role: .destructive) {
                TripStore.reset(trip, plan: plan, context: context)
                dismiss()
            }
        } message: {
            Text("A trip you added disappears; a detected trip comes back as detected. Transactions you added to it are taken off the trip (they're not deleted).")
        }
    }

    private func neighbors(of trip: PlannedTrip, in trips: [PlannedTrip]) -> (previous: PlannedTrip?, next: PlannedTrip?) {
        let sorted = trips.sorted { $0.start < $1.start }
        guard let index = sorted.firstIndex(where: { $0.id == trip.id }) else { return (nil, nil) }
        return (index > 0 ? sorted[index - 1] : nil, index + 1 < sorted.count ? sorted[index + 1] : nil)
    }

    private func entryCard(_ entries: [LedgerEntry], bookingIDs: Set<String>) -> some View {
        GlassCard(padding: 4) {
            VStack(spacing: 0) {
                ForEach(entries, id: \.objectID) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        NavigationLink {
                            EntryDetailView(entry: entry)
                        } label: {
                            EntryRow(entry: entry)
                        }
                        .buttonStyle(.plain)
                        if !entry.isForeign, entry.isAbroad, let currency = TripStore.localCurrency(for: entry.country),
                           currency != model.currency {
                            Button("+ Add \(currency.symbol()) price") { addingPrice = ObjectRef(object: entry) }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.borderless)
                                .padding(.leading, 56)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contextMenu {
                        if bookingIDs.contains(TripStore.key(entry)) {
                            Button("Remove from trip", systemImage: "minus.circle", role: .destructive) {
                                TripStore.removeBooking(entry, context: context)
                            }
                        }
                    }
                }
            }
        }
    }

    private func document(_ trip: PlannedTrip, entries: [LedgerEntry]) -> ReportDocument {
        ReportDocument(title: "Trip: \(trip.name)",
                       subtitle: "\(trip.start.formatted(date: .abbreviated, time: .omitted)) – \(trip.end.formatted(date: .abbreviated, time: .omitted))",
                       tables: [
                        .init(title: "Transactions", header: ["Date", "Place", "Category", "Amount", "Local price"], rows: entries.map { entry in
                            [entry.date?.formatted(date: .abbreviated, time: .shortened) ?? "", entry.title, entry.category?.path ?? "",
                             model.money(entry.counted).formatted(), entry.isForeign ? entry.original.formatted() : ""]
                        }),
                       ])
    }
}

/// Flags, dates, total and per day.
private struct TripHeader: View {
    var trip: PlannedTrip
    @Environment(AppModel.self) private var model

    var body: some View {
        let days = trip.days()
        VStack(spacing: 6) {
            Text(trip.countries.isEmpty ? "✈️" : trip.countries.map(Country.flag).joined()).font(.system(size: 44))
            Text("\(trip.start.formatted(.dateTime.day().month(.abbreviated).year())) – \(trip.end.formatted(.dateTime.day().month(.abbreviated).year())) · \(days) \(days == 1 ? "day" : "days")")
                .font(.subheadline)
                .foregroundStyle(TidePalette.secondaryText)
            Text(model.money(trip.total).formatted(cents: false))
                .font(.tideNumber(36, weight: .bold))
            Text("\(model.money((trip.total / Decimal(max(days, 1))).rounded(scale: 0)).formatted(cents: false)) a day")
                .font(.subheadline)
                .foregroundStyle(TidePalette.secondaryText)
            if trip.includesHome {
                Label("Includes spending at home during the trip", systemImage: "house")
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// By category (bookings included) and by country.
private struct TripBreakdowns: View {
    var trip: PlannedTrip
    var entries: [LedgerEntry]
    var members: [LedgerEntry]
    @Environment(AppModel.self) private var model

    var body: some View {
        let categories = TripStore.byCategory(entries)
        VStack(alignment: .leading, spacing: 16) {
            if !categories.isEmpty {
                SectionHeader(title: "By category", detail: nil)
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(categories, id: \.key) { item in
                            NavigationLink {
                                EntryListPage(title: item.key, subtitle: trip.name,
                                              entries: entries.filter { TripStore.topCategoryName($0).contains(item.key) },
                                              order: .largest)
                            } label: {
                                HStack(spacing: 10) {
                                    IconBadge(systemName: item.value.0?.symbol ?? "questionmark", color: item.value.0?.color ?? .gray, size: 28)
                                    Text(item.key).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(model.money(item.value.1).formatted(cents: false)).font(.subheadline).monospacedDigit()
                                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            if trip.countries.count > 1 {
                SectionHeader(title: "By country", detail: nil)
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(trip.countries, id: \.self) { code in
                            NavigationLink {
                                EntryListPage(title: "\(Country.flag(code)) \(Country.name(code))", subtitle: trip.name,
                                              entries: members.filter { $0.country == code }, order: .largest)
                            } label: {
                                HStack {
                                    Text("\(Country.flag(code)) \(Country.name(code))").font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(model.money(members.filter { $0.country == code }.reduce(Decimal(0)) { $0 + $1.counted }).formatted(cents: false))
                                        .font(.subheadline).monospacedDigit()
                                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}
