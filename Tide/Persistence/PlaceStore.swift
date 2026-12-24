import CoreData
import TideKit

/// Finding, creating, merging and summarizing places.
@MainActor
enum PlaceStore {
    static func all(in household: Household, context: NSManagedObjectContext) -> [Place] {
        let request = NSFetchRequest<Place>(entityName: "Place")
        request.predicate = NSPredicate(format: "household == %@", household)
        return (try? context.fetch(request)) ?? []
    }

    static func find(named name: String, in household: Household, context: NSManagedObjectContext) -> Place? {
        let key = PlaceName.key(name)
        guard !key.isEmpty else { return nil }
        return all(in: household, context: context).first { PlaceName.key($0.displayName) == key }
    }

    /// The existing place with this name (ignoring case and accents), or a new one.
    static func findOrCreate(named name: String, in household: Household, context: NSManagedObjectContext) -> Place? {
        let cleaned = PlaceName.clean(name)
        guard !cleaned.isEmpty else { return nil }
        if let existing = find(named: cleaned, in: household, context: context) { return existing }
        let place = Place(context: context)
        place.name = cleaned
        place.household = household
        return place
    }

    /// The places of one file being imported, read from the database once
    /// instead of once per row.
    @MainActor
    struct Lookup {
        private var known: [String: Place]?

        mutating func findOrCreate(named name: String, in household: Household, context: NSManagedObjectContext) -> Place? {
            let cleaned = PlaceName.clean(name)
            let key = PlaceName.key(cleaned)
            guard !cleaned.isEmpty, !key.isEmpty else { return nil }
            if known == nil {
                known = Dictionary(PlaceStore.all(in: household, context: context).map { (PlaceName.key($0.displayName), $0) },
                                   uniquingKeysWith: { first, _ in first })
            }
            if let place = known?[key] { return place }
            let place = Place(context: context)
            place.name = cleaned
            place.household = household
            known?[key] = place
            return place
        }
    }

    /// Links entries that only have a typed place name (from 0.1.0) to Place
    /// records. Spellings that differ only in case or accents become one place,
    /// named after the most common spelling (normal capitalization beats
    /// ALL CAPS on a tie). Safe to run on every launch.
    static func backfill(_ household: Household, context: NSManagedObjectContext) {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND place == nil AND payee != nil AND payee != ''", household)
        guard let entries = try? context.fetch(request), !entries.isEmpty else { return }

        var existing: [String: Place] = [:]
        for place in all(in: household, context: context) {
            existing[PlaceName.key(place.displayName)] = place
        }

        let groups = Dictionary(grouping: entries) { PlaceName.key($0.payee ?? "") }
        for (key, group) in groups where !key.isEmpty {
            let place: Place
            if let match = existing[key] {
                place = match
            } else {
                let spellings = Dictionary(grouping: group.map { PlaceName.clean($0.payee ?? "") }, by: { $0 })
                let best = spellings.max { lhs, rhs in
                    let left = (lhs.value.count, lhs.key == lhs.key.uppercased() ? 0 : 1, rhs.key)
                    let right = (rhs.value.count, rhs.key == rhs.key.uppercased() ? 0 : 1, lhs.key)
                    return left < right
                }?.key ?? PlaceName.clean(group[0].payee ?? "")
                place = Place(context: context)
                place.name = best
                place.household = household
                existing[key] = place
            }
            for entry in group { entry.place = place }
        }
        if context.hasChanges { context.saveReporting() }
    }

    private static let entryCache = StampedCache<NSManagedObjectID, [LedgerEntry]>()
    private static let usage = StampedCache<NSManagedObjectID, [(place: Place, count: Int, last: Date)]>()

    /// A place's transactions (outside investment accounts), newest first,
    /// sorted once and kept until the data changes.
    static func entries(of place: Place) -> [LedgerEntry] {
        guard let context = place.managedObjectContext else { return place.visibleEntryList }
        return entryCache.value(for: place.objectID, context: context) { place.visibleEntryList }
    }

    /// Every place with how often and when it was last used, worked out in
    /// one fetch instead of sorting each place's history.
    private static func usageList(in household: Household, context: NSManagedObjectContext) -> [(place: Place, count: Int, last: Date)] {
        usage.value(for: household.objectID, context: context) {
            let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
            request.predicate = LedgerEntry.visible(NSPredicate(format: "household == %@ AND place != nil", household))
            request.relationshipKeyPathsForPrefetching = ["place"]
            var counts: [NSManagedObjectID: (place: Place, count: Int, last: Date)] = [:]
            for entry in (try? context.fetch(request)) ?? [] {
                guard let place = entry.place else { continue }
                let date = entry.date ?? .distantPast
                var item = counts[place.objectID] ?? (place, 0, .distantPast)
                item.count += 1
                item.last = max(item.last, date)
                counts[place.objectID] = item
            }
            var result = Array(counts.values)
            for place in all(in: household, context: context) where counts[place.objectID] == nil {
                result.append((place, 0, .distantPast))
            }
            return result
        }
    }

    /// Places ordered by how often and how recently they're used: most used
    /// first, ties broken by most recent visit.
    static func ranked(in household: Household, context: NSManagedObjectContext) -> [Place] {
        usageList(in: household, context: context)
            .sorted { ($0.count, $0.last) > ($1.count, $1.last) }
            .map(\.place)
    }

    /// Places used most recently, newest first.
    static func recent(in household: Household, context: NSManagedObjectContext, limit: Int = 8) -> [Place] {
        usageList(in: household, context: context)
            .filter { $0.count > 0 }
            .sorted { $0.last > $1.last }
            .prefix(limit)
            .map(\.place)
    }

    /// Removes the logo photo you chose (and its crop); the automatic logo or
    /// the initial shows again.
    static func removePhoto(_ place: Place) {
        place.logoData = nil
        place.logoOriginalData = nil
        place.logoCrop = nil
    }

    /// The category last used at this place for this kind of transaction.
    static func usualCategory(for place: Place, kind: EntryKind) -> BudgetCategory? {
        entries(of: place).first { $0.kind == kind && $0.category != nil && !($0.category?.isEffectivelyHidden ?? true) }?.category
    }

    /// The category used most often at a place (for its detail page).
    static func mostUsedCategory(for place: Place) -> BudgetCategory? {
        let counts = Dictionary(grouping: entries(of: place).compactMap(\.category), by: \.objectID)
        return counts.max { $0.value.count < $1.value.count }?.value.first
    }

    static func visits(for place: Place) -> [PlaceStats.Visit] {
        entries(of: place).compactMap { entry in
            guard let date = entry.date, entry.kind != .transfer else { return nil }
            return PlaceStats.Visit(date: date, amount: entry.spendingAmount)
        }
    }

    /// Only expenses (`.expense`) or only income (`.income`), as positive amounts.
    static func visits(for place: Place, kind: EntryKind) -> [PlaceStats.Visit] {
        entries(of: place).compactMap { entry in
            guard let date = entry.date, entry.kind == kind, !entry.isPending else { return nil }
            return PlaceStats.Visit(date: date, amount: entry.counted)
        }
    }

    static func stats(for place: Place, kind: EntryKind, period: StatsPeriod, now: Date = .now) -> PlaceStats {
        PlaceStats.compute(visits(for: place, kind: kind), in: period.interval(containing: now))
    }

    /// "earned" for salaries and side income, else "received".
    static func incomeWord(for place: Place) -> String {
        let names = entries(of: place).filter { $0.kind == .income }.compactMap { $0.category?.parent?.displayName ?? $0.category?.displayName }
        return names.contains { $0 == "Salary" || $0 == "Side income" } ? "earned" : "received"
    }

    static func stats(for place: Place, period: StatsPeriod, now: Date = .now) -> PlaceStats {
        PlaceStats.compute(visits(for: place), in: period.interval(containing: now))
    }

    /// Renames a place. Returns the place it collides with, if any, so the UI
    /// can offer a merge instead.
    static func rename(_ place: Place, to name: String, context: NSManagedObjectContext) -> Place? {
        let cleaned = PlaceName.clean(name)
        guard !cleaned.isEmpty, let household = place.household else { return nil }
        if let other = find(named: cleaned, in: household, context: context), other != place {
            return other
        }
        place.name = cleaned
        for entry in place.entryList { entry.payee = cleaned }
        context.saveReporting()
        return nil
    }

    /// Moves every transaction from `source` to `target` and deletes `source`.
    /// Keeps the target's logo, or takes the source's if the target has none.
    static func merge(_ source: Place, into target: Place, context: NSManagedObjectContext) {
        guard source != target else { return }
        for entry in source.entryList {
            entry.place = target
            entry.payee = target.name
        }
        // Recurring items, subscriptions and RevPoints rates come along; a
        // rate the target already has for the same account and person stays.
        for rule in (source.value(forKey: "recurringRules") as? Set<RecurringRule>) ?? [] { rule.place = target }
        for subscription in (source.value(forKey: "subscriptions") as? Set<Subscription>) ?? [] { subscription.place = target }
        let kept = (target.value(forKey: "pointsRates") as? Set<PointsRate>) ?? []
        for rate in (source.value(forKey: "pointsRates") as? Set<PointsRate>) ?? []
        where !kept.contains(where: { $0.account == rate.account && $0.member == rate.member }) {
            rate.place = target
        }
        if target.logoData == nil, target.emoji == nil, target.symbol == nil {
            target.logoData = source.logoData
            target.emoji = source.emoji
            target.symbol = source.symbol
        }
        context.delete(source)
        context.saveReporting()
    }

    /// Puts every transaction at `place` of the matching type (expense or
    /// income) into `category`. Split transactions keep their split. New
    /// transactions follow, since a place suggests its latest category.
    @discardableResult
    static func setCategory(_ category: BudgetCategory, forAllAt place: Place) -> Int {
        var count = 0
        for entry in place.entryList where !entry.isSplit && entry.kind.categoryKinds.contains(category.kind) {
            entry.category = category
            count += 1
        }
        for rule in (place.value(forKey: "recurringRules") as? Set<RecurringRule>) ?? [] where rule.kind.categoryKinds.contains(category.kind) {
            rule.category = category
        }
        place.managedObjectContext?.saveReporting()
        return count
    }

    /// Places with no transactions and no recurring items (e.g. after deleting test data).
    static func unused(in household: Household, context: NSManagedObjectContext) -> [Place] {
        all(in: household, context: context).filter { place in
            (place.entries?.count ?? 0) == 0 && ((place.value(forKey: "recurringRules") as? NSSet)?.count ?? 0) == 0
        }
    }

    @discardableResult
    static func removeUnused(in household: Household, context: NSManagedObjectContext) -> Int {
        let places = unused(in: household, context: context)
        UndoCenter.shared.delete(places, named: places.count == 1 ? "Remove Place" : "Remove \(places.count) Places", context: context)
        return places.count
    }
}
