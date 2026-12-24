import CoreData
import SwiftUI
import TideKit

/// "Groceries bought in march" in the search field: what the plain-rule
/// parser understood, applied to transactions. Shared by iPhone and Mac.
@MainActor
struct AskedSearch {
    let parsed: ParsedSearch
    private let categories: Set<String>
    private let places: Set<String>
    private let tags: Set<String>

    init(parsed: ParsedSearch) {
        self.parsed = parsed
        categories = Set(parsed.categories.map { $0.lowercased() })
        places = Set(parsed.places.map { PlaceName.key($0) })
        tags = Set(parsed.tags.map { $0.lowercased() })
    }

    /// A search typed as a question (nothing structured: plain text search).
    static func read(_ text: String, ignored: Set<String>, context: NSManagedObjectContext) -> AskedSearch {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.split(separator: " ").count >= 2 else {
            var plain = ParsedSearch()
            plain.text = trimmed
            return AskedSearch(parsed: plain)
        }
        return AskedSearch(parsed: SearchParser.parse(trimmed, vocabulary: Vocabulary.current(context), ignored: ignored))
    }

    var chips: [SearchChip] { parsed.chips }
    var isStructured: Bool { parsed.isStructured }
    /// What the text-search part looks for.
    var text: String { parsed.text }

    /// A value that changes when the reading changes (for cache keys).
    var key: String {
        let range = parsed.interval.map { "\($0.start.timeIntervalSince1970)-\($0.end.timeIntervalSince1970)" } ?? ""
        return [parsed.chips.map(\.id).joined(separator: ","), range, text].joined(separator: "|")
    }

    /// The structured part (the words left over are matched by the caller).
    func matches(_ entry: LedgerEntry) -> Bool {
        guard isStructured else { return true }
        if let interval = parsed.interval, let date = entry.date, date < interval.start || date >= interval.end { return false }
        if let min = parsed.minAmount, entry.base < min { return false }
        if let max = parsed.maxAmount, entry.base > max { return false }
        if let income = parsed.income {
            if income, entry.kind != .income { return false }
            if !income, entry.kind != .expense { return false }
        }
        if !categories.isEmpty {
            let hit = entry.allocations.contains { part in
                guard let category = part.category else { return false }
                return categories.contains((category.name ?? "").lowercased())
                    || categories.contains((category.parent?.name ?? "").lowercased())
            }
            if !hit { return false }
        }
        if !places.isEmpty {
            if !places.contains(PlaceName.key(entry.place?.displayName ?? entry.title)) { return false }
        }
        if !tags.isEmpty {
            let own = Set((entry.tags as? Set<Tag> ?? []).map { $0.displayName.lowercased() })
            if tags.isDisjoint(with: own) { return false }
        }
        return true
    }

    /// Category, place and tag names, fetched once per data change.
    @MainActor
    private enum Vocabulary {
        static var stamp = -1
        static var cached = SearchVocabulary()

        static func current(_ context: NSManagedObjectContext) -> SearchVocabulary {
            if stamp == DataStamp.value { return cached }
            func names<T: NSManagedObject>(_ type: T.Type, _ entity: String, _ key: String) -> [String] {
                let request = NSFetchRequest<T>(entityName: entity)
                return ((try? context.fetch(request)) ?? []).compactMap { $0.value(forKey: key) as? String }
            }
            cached = SearchVocabulary(categories: names(BudgetCategory.self, "BudgetCategory", "name"),
                                      places: names(Place.self, "Place", "name"),
                                      tags: names(Tag.self, "Tag", "name"))
            stamp = DataStamp.value
            return cached
        }
    }
}

/// The way the question was read, as chips you can remove.
struct AskedSearchChips: View {
    let chips: [SearchChip]
    let remove: (SearchChip) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(chips) { chip in
                    Button { remove(chip) } label: {
                        HStack(spacing: 4) {
                            Text(chip.label)
                            Image(systemName: "xmark.circle.fill").imageScale(.small)
                        }
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Color.primary.opacity(0.08), in: .capsule)
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(chip.label), read from your search. Tap to ignore.")
                }
            }
        }
    }
}
