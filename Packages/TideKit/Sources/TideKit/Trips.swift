import Foundation

/// One transaction as the trip planner sees it.
public struct TripItem: Hashable, Sendable {
    public var id: String
    public var date: Date
    public var country: String
    public var amount: Decimal

    public init(id: String, date: Date, country: String, amount: Decimal) {
        self.id = id
        self.date = date
        self.country = country.uppercased()
        self.amount = amount
    }
}

/// A trip the user created or changed (merged, edited, split, hidden).
/// Saved trips are never changed by detection.
public struct SavedTrip: Hashable, Sendable {
    public var id: String
    /// nil = named automatically after its countries.
    public var name: String?
    public var start: Date
    public var end: Date
    public var countries: [String]
    /// Spending at home during the trip's dates counts too.
    public var includesHome: Bool
    public var isHidden: Bool
    /// Transactions added by hand (flights, hotels booked earlier…), wherever and whenever they were.
    public var bookings: Set<String>

    public init(id: String, name: String? = nil, start: Date, end: Date, countries: [String] = [], includesHome: Bool = false,
                isHidden: Bool = false, bookings: Set<String> = []) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
        self.countries = countries.map { $0.uppercased() }
        self.includesHome = includesHome
        self.isHidden = isHidden
        self.bookings = bookings
    }
}

/// A trip as shown: detected from spending abroad, or saved by the user.
public struct PlannedTrip: Hashable, Sendable, Identifiable {
    public var id: String
    /// The saved trip it comes from; nil for a detected one.
    public var savedID: String?
    public var customName: String?
    public var start: Date
    public var end: Date
    public var countries: [String]
    public var includesHome: Bool
    public var isHidden: Bool
    /// Spending during the trip.
    public var itemIDs: [String]
    /// Transactions added by hand.
    public var bookingIDs: [String]
    public var total: Decimal

    public var isSaved: Bool { savedID != nil }
    public var name: String { customName ?? TripPlanner.autoName(countries) }

    public func days(calendar: Calendar = .current) -> Int {
        (calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0) + 1
    }

    /// The trip as it would be saved (keeping its id when it already is).
    public func asSaved(id newID: String? = nil) -> SavedTrip {
        SavedTrip(id: savedID ?? newID ?? id, name: customName, start: start, end: end, countries: countries,
                  includesHome: includesHome, isHidden: isHidden, bookings: Set(bookingIDs))
    }
}

/// Builds the trip list from spending abroad plus the trips the user saved.
public enum TripPlanner {
    /// "India", "Austria & Switzerland", "Italy, Spain & Portugal".
    public static func autoName(_ countries: [String], locale: Locale = .current) -> String {
        let names = countries.map { Country.name($0, locale: locale) }
        switch names.count {
        case 0: return "Trip"
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " & " + names[names.count - 1]
        }
    }

    /// - Parameters:
    ///   - items: spending (expenses) with their country.
    ///   - maxGap: days without spending abroad that still count as the same trip.
    /// - Returns: every trip, hidden ones included (flagged), oldest first.
    public static func plan(items: [TripItem], saved: [SavedTrip], home: String, maxGap: Int = 7,
                            calendar: Calendar = .current) -> [PlannedTrip] {
        let home = home.uppercased()
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var claimed = Set<String>()
        for trip in saved { claimed.formUnion(trip.bookings.filter { byID[$0] != nil }) }

        var result: [PlannedTrip] = []
        let sortedItems = items.sorted { $0.date < $1.date }
        for trip in saved.sorted(by: { $0.start < $1.start }) {
            let from = calendar.startOfDay(for: trip.start)
            let until = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: trip.end)) ?? trip.end
            var members: [TripItem] = []
            for item in sortedItems where item.date >= from && item.date < until && !claimed.contains(item.id) {
                if item.country != home || trip.includesHome {
                    members.append(item)
                }
            }
            claimed.formUnion(members.map(\.id))
            let bookings = trip.bookings.compactMap { byID[$0] }.sorted { $0.date < $1.date }
            var countries = trip.countries
            for item in members where item.country != home && !countries.contains(item.country) {
                countries.append(item.country)
            }
            let total = (members + bookings).reduce(Decimal(0)) { $0 + $1.amount }
            result.append(PlannedTrip(id: trip.id, savedID: trip.id, customName: trip.name, start: trip.start, end: trip.end,
                                      countries: countries, includesHome: trip.includesHome, isHidden: trip.isHidden,
                                      itemIDs: members.map(\.id), bookingIDs: bookings.map(\.id), total: total))
        }

        // Detection: what's left abroad, grouped with gaps of up to `maxGap` days.
        var detected: [[TripItem]] = []
        for item in sortedItems where item.country != home && !claimed.contains(item.id) {
            if let last = detected.last?.last,
               let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: last.date),
                                                 to: calendar.startOfDay(for: item.date)).day,
               gap - 1 <= maxGap {
                detected[detected.count - 1].append(item)
            } else {
                detected.append([item])
            }
        }
        for group in detected {
            guard let first = group.first, let last = group.last else { continue }
            var countries: [String] = []
            for item in group where !countries.contains(item.country) { countries.append(item.country) }
            let start = calendar.startOfDay(for: first.date)
            result.append(PlannedTrip(id: "auto-\(Int(start.timeIntervalSince1970))", savedID: nil, customName: nil,
                                      start: first.date, end: last.date, countries: countries, includesHome: false,
                                      isHidden: false, itemIDs: group.map(\.id), bookingIDs: [],
                                      total: group.reduce(Decimal(0)) { $0 + $1.amount }))
        }
        return result.sorted { $0.start < $1.start }
    }

    /// One trip covering all of `trips`: earliest start to latest end, every
    /// country and booking, named automatically.
    public static func merge(_ trips: [PlannedTrip], id: String) -> SavedTrip? {
        guard let start = trips.map(\.start).min(), let end = trips.map(\.end).max() else { return nil }
        var countries: [String] = []
        for trip in trips.sorted(by: { $0.start < $1.start }) {
            for code in trip.countries where !countries.contains(code) { countries.append(code) }
        }
        return SavedTrip(id: id, name: nil, start: start, end: end, countries: countries,
                         includesHome: trips.contains { $0.includesHome }, isHidden: false,
                         bookings: Set(trips.flatMap(\.bookingIDs)))
    }

    /// Splits a trip into "until the day before `day`" and "from `day`".
    /// Each part keeps the countries spent in during it; bookings stay with the first.
    public static func split(_ trip: PlannedTrip, at day: Date, items: [TripItem], firstID: String, secondID: String,
                             calendar: Calendar = .current) -> (SavedTrip, SavedTrip)? {
        let cut = calendar.startOfDay(for: day)
        guard cut > calendar.startOfDay(for: trip.start), cut <= calendar.startOfDay(for: trip.end),
              let dayBefore = calendar.date(byAdding: .day, value: -1, to: cut) else { return nil }
        let ids = Set(trip.itemIDs)
        let members = items.filter { ids.contains($0.id) }
        func countries(_ part: [TripItem]) -> [String] {
            var codes: [String] = []
            for item in part.sorted(by: { $0.date < $1.date }) where trip.countries.contains(item.country) && !codes.contains(item.country) {
                codes.append(item.country)
            }
            return codes.isEmpty ? trip.countries : codes
        }
        let before = members.filter { $0.date < cut }
        let after = members.filter { $0.date >= cut }
        let first = SavedTrip(id: firstID, start: trip.start, end: dayBefore, countries: countries(before),
                              includesHome: trip.includesHome, bookings: Set(trip.bookingIDs))
        let second = SavedTrip(id: secondID, start: cut, end: trip.end, countries: countries(after),
                               includesHome: trip.includesHome)
        return (first, second)
    }
}

extension Country {
    /// Countries used most recently, newest first, without home and duplicates.
    public static func recent(_ used: [(date: Date, code: String)], home: String, limit: Int = 8) -> [String] {
        var result: [String] = []
        for item in used.sorted(by: { $0.date > $1.date }) {
            let code = item.code.uppercased()
            guard code.count == 2, code != home.uppercased(), !result.contains(code) else { continue }
            result.append(code)
            if result.count == limit { break }
        }
        return result
    }
}
