import Foundation

/// What you buy again and again (the same place, category and amount), for
/// "Add again" when adding a transaction.
public enum FrequentPurchases {
    public struct Item<ID: Hashable>: Hashable {
        public var id: ID
        /// What makes two purchases the same (place, category, amount …).
        public var key: String
        public var date: Date

        public init(id: ID, key: String, date: Date) {
            self.id = id
            self.key = key
            self.date = date
        }
    }

    /// The latest purchase of each kind bought at least `minimum` times, most
    /// often bought first (the more recent one first if equally often).
    public static func rank<ID: Hashable>(_ items: [Item<ID>], minimum: Int = 2, limit: Int = 5) -> [ID] {
        Dictionary(grouping: items, by: \.key).values
            .filter { $0.count >= minimum }
            .compactMap { group in group.max { $0.date < $1.date }.map { (latest: $0, count: group.count) } }
            .sorted { ($0.count, $0.latest.date) > ($1.count, $1.latest.date) }
            .prefix(limit)
            .map(\.latest.id)
    }
}
