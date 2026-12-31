import CoreData
import Foundation
import TideKit

/// Other assets: a house, a car or anything whose value you update yourself.
/// An asset is worth the latest value you gave it as of a date (nothing
/// before the first one). Values are in the household's currency.
@MainActor
enum AssetStore {
    static func all(_ household: Household, includeArchived: Bool = false) -> [Asset] {
        (household.assets as? Set<Asset> ?? [])
            .filter { includeArchived || !$0.isArchived }
            .sorted { ($0.sortOrder, $0.displayName) < ($1.sortOrder, $1.displayName) }
    }

    static func value(of asset: Asset, at date: Date = .now) -> Decimal {
        asset.valueList.first(where: { ($0.date ?? .distantFuture) <= date })?.value ?? 0
    }

    /// What the assets were worth then, ones sold later included.
    static func total(_ household: Household, at date: Date = .now) -> Decimal {
        all(household, includeArchived: true)
            .filter { AccountStore.counts(closed: closedDate($0), at: date) }
            .reduce(Decimal(0)) { $0 + value(of: $1, at: date) }
    }

    static func closedDate(_ asset: Asset) -> Date? {
        guard asset.isArchived else { return nil }
        return asset.closedAt ?? asset.valueList.compactMap(\.date).max() ?? .distantPast
    }

    /// Sold or given away: gone from today, still part of earlier months.
    static func close(_ asset: Asset, on date: Date = .now, context: NSManagedObjectContext) {
        asset.isArchived = true
        asset.closedAt = date
        context.saveReporting()
    }

    /// Adds an asset with its first value.
    @discardableResult
    static func add(name: String, icon: String, colorName: String, value: Decimal, on date: Date,
                    household: Household, context: NSManagedObjectContext) -> Asset {
        let asset = Asset(context: context)
        asset.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        asset.icon = icon
        asset.colorName = colorName
        asset.sortOrder = Int16(min(all(household, includeArchived: true).count, Int(Int16.max)))
        asset.household = household
        record(value, on: date, for: asset, context: context, save: false)
        context.saveReporting()
        return asset
    }

    /// Records what the asset is worth on a day (a second value on the same
    /// day replaces the first).
    @discardableResult
    static func record(_ value: Decimal, on date: Date, for asset: Asset, context: NSManagedObjectContext, save: Bool = true) -> AssetValue {
        let day = Calendar.current.startOfDay(for: date)
        let entry = asset.valueList.first { $0.date.map { Calendar.current.isDate($0, inSameDayAs: day) } ?? false }
            ?? AssetValue(context: context)
        entry.date = day
        entry.amount = value.number
        entry.asset = asset
        if save { context.saveReporting() }
        return entry
    }
}
