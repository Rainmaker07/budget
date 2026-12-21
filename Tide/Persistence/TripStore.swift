import CoreData
import TideKit

/// Trips: detected from spending abroad plus the ones you saved (merged,
/// added, edited, split, hidden), with transactions added by hand.
@MainActor
enum TripStore {
    /// Days without spending abroad that still count as one trip.
    static var maxGap: Int {
        get { UserDefaults.standard.object(forKey: "trips.maxGap") as? Int ?? 7 }
        set { UserDefaults.standard.set(newValue, forKey: "trips.maxGap") }
    }

    nonisolated static func key(_ object: NSManagedObject) -> String { object.objectID.uriRepresentation().absoluteString }

    /// Every trip with the objects behind it.
    struct Plan {
        var trips: [PlannedTrip]
        var entries: [String: LedgerEntry]
        var saved: [String: Trip]

        var visible: [PlannedTrip] { trips.filter { !$0.isHidden } }
        var hidden: [PlannedTrip] { trips.filter(\.isHidden) }
        func trip(_ id: String) -> PlannedTrip? { trips.first { $0.id == id } }
        func members(of trip: PlannedTrip) -> [LedgerEntry] { trip.itemIDs.compactMap { entries[$0] } }
        func bookings(of trip: PlannedTrip) -> [LedgerEntry] { trip.bookingIDs.compactMap { entries[$0] } }
        /// Spending during the trip plus bookings, oldest first.
        func allEntries(of trip: PlannedTrip) -> [LedgerEntry] {
            (members(of: trip) + bookings(of: trip)).sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        }
        var items: [TripItem] {
            entries.values.compactMap { entry in
                entry.date.map { TripItem(id: TripStore.key(entry), date: $0, country: entry.country, amount: entry.counted) }
            }
        }
    }

    static func savedTrips(_ household: Household, context: NSManagedObjectContext) -> [Trip] {
        let request = NSFetchRequest<Trip>(entityName: "Trip")
        request.predicate = NSPredicate(format: "household == %@", household)
        return (try? context.fetch(request)) ?? []
    }

    private static let planCache = StampedCache<String, Plan>()

    /// Every trip, worked out once and kept until the data (or the gap) changes.
    static func plan(_ household: Household, context: NSManagedObjectContext) -> Plan {
        planCache.value(for: "\(key(household))|\(maxGap)", context: context) { makePlan(household, context: context) }
    }

    /// Which trip a transaction is on, without working out every trip when
    /// it can't be on one: spending at home only counts when it was added to
    /// a trip or a trip includes home spending on its date.
    static func trip(for entry: LedgerEntry, household: Household, context: NSManagedObjectContext) -> PlannedTrip? {
        guard entry.kind == .expense, let date = entry.date else { return nil }
        if entry.trip == nil, !entry.isAbroad {
            let request = NSFetchRequest<Trip>(entityName: "Trip")
            request.predicate = NSPredicate(format: "household == %@ AND includesHome == YES AND start <= %@ AND end >= %@",
                                            household, date as NSDate, Calendar.current.startOfDay(for: date) as NSDate)
            request.fetchLimit = 1
            guard ((try? context.count(for: request)) ?? 0) > 0 else { return nil }
        }
        return trip(containing: entry, plan: plan(household, context: context))
    }

    private static func makePlan(_ household: Household, context: NSManagedObjectContext) -> Plan {
        let all = ReportsStore.entries(household, context: context, in: ReportPeriod.allTime.interval(), kinds: [.expense])
        var entries: [String: LedgerEntry] = [:]
        var items: [TripItem] = []
        for entry in all {
            guard let date = entry.date else { continue }
            let id = key(entry)
            entries[id] = entry
            items.append(TripItem(id: id, date: date, country: entry.country, amount: entry.counted))
        }
        var saved: [String: Trip] = [:]
        var specs: [SavedTrip] = []
        for trip in savedTrips(household, context: context) {
            guard let spec = spec(trip) else { continue }
            saved[spec.id] = trip
            specs.append(spec)
        }
        let trips = TripPlanner.plan(items: items, saved: specs, home: household.home, maxGap: maxGap).reversed()
        return Plan(trips: Array(trips), entries: entries, saved: saved)
    }

    static func spec(_ trip: Trip) -> SavedTrip? {
        guard let id = trip.id?.uuidString, let start = trip.start, let end = trip.end else { return nil }
        return SavedTrip(id: id, name: trip.name, start: start, end: end, countries: trip.countryList,
                         includesHome: trip.includesHome, isHidden: trip.isHidden,
                         bookings: Set(trip.bookingList.map { key($0) }))
    }

    /// Writes a saved-trip description into a stored trip.
    static func write(_ spec: SavedTrip, to trip: Trip, entries: [String: LedgerEntry]) {
        trip.name = spec.name
        trip.start = spec.start
        trip.end = spec.end
        trip.countryList = spec.countries
        trip.includesHome = spec.includesHome
        trip.isHidden = spec.isHidden
        for entry in trip.bookingList where !spec.bookings.contains(key(entry)) { entry.trip = nil }
        for id in spec.bookings { entries[id]?.trip = trip }
    }

    /// The stored trip for a planned one, saving a detected trip first.
    @discardableResult
    static func materialize(_ planned: PlannedTrip, plan: Plan, household: Household, context: NSManagedObjectContext) -> Trip {
        if let id = planned.savedID, let trip = plan.saved[id] { return trip }
        let trip = Trip(context: context)
        trip.household = household
        write(planned.asSaved(id: trip.id?.uuidString), to: trip, entries: plan.entries)
        return trip
    }

    static func tripID(_ trip: Trip) -> String { trip.id?.uuidString ?? "" }

    // MARK: Changes

    /// Merges trips into one with an automatic name. Returns its id.
    @discardableResult
    static func merge(_ trips: [PlannedTrip], plan: Plan, household: Household, context: NSManagedObjectContext) -> String? {
        guard trips.count > 1 else { return trips.first?.id }
        let trip = Trip(context: context)
        trip.household = household
        guard let spec = TripPlanner.merge(trips, id: tripID(trip)) else { return nil }
        for old in trips { if let id = old.savedID, let stored = plan.saved[id] { context.delete(stored) } }
        write(spec, to: trip, entries: plan.entries)
        context.saveReporting()
        return tripID(trip)
    }

    /// Adds a trip by hand. Spending abroad on its dates joins it.
    @discardableResult
    static func add(name: String?, start: Date, end: Date, countries: [String], includesHome: Bool,
                    household: Household, context: NSManagedObjectContext) -> String {
        let trip = Trip(context: context)
        trip.household = household
        trip.name = name.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0.trimmingCharacters(in: .whitespaces) }
        trip.start = Calendar.current.startOfDay(for: min(start, end))
        trip.end = Calendar.current.startOfDay(for: max(start, end))
        trip.countryList = countries
        trip.includesHome = includesHome
        context.saveReporting()
        return tripID(trip)
    }

    /// Changes name, dates, countries or "spending at home". Returns the (saved) id.
    @discardableResult
    static func update(_ planned: PlannedTrip, name: String?, start: Date, end: Date, countries: [String], includesHome: Bool,
                       plan: Plan, household: Household, context: NSManagedObjectContext) -> String {
        let trip = materialize(planned, plan: plan, household: household, context: context)
        let cleaned = name?.trimmingCharacters(in: .whitespaces)
        trip.name = (cleaned?.isEmpty ?? true) || cleaned == TripPlanner.autoName(countries) ? nil : cleaned
        trip.start = Calendar.current.startOfDay(for: min(start, end))
        trip.end = Calendar.current.startOfDay(for: max(start, end))
        trip.countryList = countries
        trip.includesHome = includesHome
        context.saveReporting()
        return tripID(trip)
    }

    /// Splits a trip in two at a day; returns both ids.
    @discardableResult
    static func split(_ planned: PlannedTrip, at day: Date, plan: Plan, household: Household,
                      context: NSManagedObjectContext) -> (String, String)? {
        let first = Trip(context: context), second = Trip(context: context)
        guard let parts = TripPlanner.split(planned, at: day, items: plan.items, firstID: tripID(first), secondID: tripID(second)) else {
            context.delete(first)
            context.delete(second)
            return nil
        }
        if let id = planned.savedID, let old = plan.saved[id] { context.delete(old) }
        first.household = household
        second.household = household
        write(parts.0, to: first, entries: plan.entries)
        write(parts.1, to: second, entries: plan.entries)
        context.saveReporting()
        return (tripID(first), tripID(second))
    }

    static func setHidden(_ hidden: Bool, _ planned: PlannedTrip, plan: Plan, household: Household, context: NSManagedObjectContext) {
        let trip = materialize(planned, plan: plan, household: household, context: context)
        trip.isHidden = hidden
        context.saveReporting()
    }

    /// Forgets your changes: a detected trip comes back as detected (bookings are removed).
    static func reset(_ planned: PlannedTrip, plan: Plan, context: NSManagedObjectContext) {
        guard let id = planned.savedID, let trip = plan.saved[id] else { return }
        for entry in trip.bookingList { entry.trip = nil }
        context.delete(trip)
        context.saveReporting()
    }

    /// Adds transactions (e.g. flights booked earlier) to a trip. Returns its id.
    @discardableResult
    static func addBookings(_ entries: [LedgerEntry], to planned: PlannedTrip, plan: Plan, household: Household,
                            context: NSManagedObjectContext) -> String {
        let trip = materialize(planned, plan: plan, household: household, context: context)
        for entry in entries { entry.trip = trip }
        context.saveReporting()
        return tripID(trip)
    }

    static func removeBooking(_ entry: LedgerEntry, context: NSManagedObjectContext) {
        entry.trip = nil
        context.saveReporting()
    }

    /// The trip a transaction belongs to (added by hand or by date and country).
    static func trip(containing entry: LedgerEntry, plan: Plan) -> PlannedTrip? {
        let id = key(entry)
        return plan.trips.first { $0.itemIDs.contains(id) || $0.bookingIDs.contains(id) }
    }

    // MARK: Suggestions for "Add transactions…"

    private static let travelWords = ["air", "flug", "flight", "lufthansa", "ryanair", "easyjet", "eurowings", "condor", "wizz",
                                      "emirates", "qatar", "indigo", "vistara", "klm", "iberia", "vueling", "booking", "airbnb",
                                      "hotel", "hostel", "expedia", "agoda", "trivago", "bahn", "flixbus", "trainline", "sixt",
                                      "hertz", "europcar", "visa fee", "evisa", "travel", "reise", "insurance"]

    /// Expenses not on a trip yet, most likely bookings first: travel
    /// categories, airlines and hotels, the trip's currency; from the six
    /// months before the trip to its end.
    static func candidates(for planned: PlannedTrip, plan: Plan, search: String = "") -> [LedgerEntry] {
        let calendar = Calendar.current
        let from = calendar.date(byAdding: .month, value: -6, to: calendar.startOfDay(for: planned.start)) ?? planned.start
        let until = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: planned.end)) ?? planned.end
        let taken = Set(plan.trips.flatMap { $0.itemIDs + $0.bookingIDs })
        let currencies = Set(planned.countries.compactMap { localCurrency(for: $0)?.rawValue })
        let query = PlaceName.key(search)
        let scored = plan.entries.compactMap { id, entry -> (LedgerEntry, Int)? in
            guard !taken.contains(id), let date = entry.date, date >= from, date < until else { return nil }
            if !query.isEmpty, !PlaceName.key(entry.title).contains(query),
               !PlaceName.key(entry.category?.path ?? "").contains(query) { return nil }
            return (entry, score(entry, currencies: currencies))
        }
        return scored.sorted { ($0.1, $0.0.date ?? .distantPast) > ($1.1, $1.0.date ?? .distantPast) }.map(\.0)
    }

    /// Higher = more likely a booking for the trip.
    static func score(_ entry: LedgerEntry, currencies: Set<String>) -> Int {
        var score = 0
        var top = entry.category
        while let up = top?.parent { top = up }
        if PlaceName.key(top?.displayName ?? "") == "travel" { score += 3 }
        let name = PlaceName.key(entry.title)
        if travelWords.contains(where: { name.contains($0) }) { score += 2 }
        if entry.isForeign, currencies.contains(entry.original.currency.rawValue) { score += 2 }
        return score
    }

    static func isLikelyBooking(_ entry: LedgerEntry) -> Bool { score(entry, currencies: []) > 0 }

    // MARK: Figures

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

    /// The top-level category names a transaction is filed under (split
    /// transactions can have several), as `byCategory` names them.
    static func topCategoryName(_ entry: LedgerEntry) -> Set<String> {
        Set(entry.allocations.map { part in
            var top = part.category
            while let up = top?.parent { top = up }
            return top?.displayName ?? "Other"
        })
    }

    /// The currency used in a country (e.g. GB → GBP), from the system's locale data.
    static func localCurrency(for country: String) -> CurrencyCode? {
        let locale = Locale(components: Locale.Components(languageCode: "en", languageRegion: Locale.Region(country)))
        return locale.currency.map { CurrencyCode($0.identifier) }
    }

    // MARK: Recent countries

    /// Countries used most recently (transactions and trips), newest first, without home.
    static func recentCountries(_ household: Household, context: NSManagedObjectContext, limit: Int = 8) -> [String] {
        let request = NSFetchRequest<NSDictionary>(entityName: "LedgerEntry")
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["date", "countryCode"]
        request.predicate = NSPredicate(format: "household == %@ AND countryCode != nil AND countryCode != %@", household, household.home)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        request.fetchLimit = 600
        var used: [(date: Date, code: String)] = ((try? context.fetch(request)) ?? []).compactMap { row in
            guard let date = row["date"] as? Date, let code = row["countryCode"] as? String else { return nil }
            return (date, code)
        }
        for trip in savedTrips(household, context: context) {
            let date = trip.createdAt ?? trip.start ?? .distantPast
            for code in trip.countryList { used.append((date, code)) }
        }
        return Country.recent(used, home: household.home, limit: limit)
    }
}
