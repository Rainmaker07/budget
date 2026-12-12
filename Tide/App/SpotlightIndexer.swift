import CoreData
import CoreSpotlight
import Foundation
import TideKit
import UniformTypeIdentifiers

/// Puts transactions, places and accounts into system search (Spotlight on
/// iPhone and Mac). Off until switched on in Settings, because it makes
/// payees and amounts findable from the lock screen's search; switching it
/// off deletes everything again. "Hide amounts" keeps amounts out of the
/// index.
@MainActor
final class SpotlightIndexer {
    static let shared = SpotlightIndexer()
    static let key = "settings.spotlight"
    static let domain = "app.tide.spotlight"
    /// Newest transactions to index.
    static let transactionLimit = 500

    private var pending: Task<Void, Never>?

    var isOn: Bool { UserDefaults.standard.bool(forKey: Self.key) }

    func set(_ on: Bool, context: NSManagedObjectContext) {
        UserDefaults.standard.set(on, forKey: Self.key)
        if on { reindex(context: context) } else { removeAll() }
    }

    func removeAll() {
        pending?.cancel()
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [Self.domain]) { _ in }
    }

    /// Rebuilds the index shortly after the data last changed.
    func scheduleReindex(context: NSManagedObjectContext) {
        guard isOn else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.reindex(context: context)
        }
    }

    func reindex(context: NSManagedObjectContext) {
        guard isOn else { return }
        let hideAmounts = PrivacyMode.shared.isOn
        var items: [CSSearchableItem] = []

        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        request.fetchLimit = Self.transactionLimit
        for entry in (try? context.fetch(request)) ?? [] {
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = entry.title
            var parts: [String] = []
            if let date = entry.date { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
            if let path = entry.category?.path { parts.append(path) }
            if !hideAmounts { parts.append(entry.base.formatted()) }
            attributes.contentDescription = parts.joined(separator: " · ")
            items.append(CSSearchableItem(uniqueIdentifier: "tx:\(entry.objectID.uriRepresentation().absoluteString)",
                                          domainIdentifier: Self.domain, attributeSet: attributes))
        }

        for place in (try? context.fetch(NSFetchRequest<Place>(entityName: "Place"))) ?? [] {
            guard let name = place.name, !name.isEmpty else { continue }
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = name
            attributes.contentDescription = "Place in Tide"
            items.append(CSSearchableItem(uniqueIdentifier: "place:\(name)", domainIdentifier: Self.domain, attributeSet: attributes))
        }

        for account in (try? context.fetch(NSFetchRequest<Account>(entityName: "Account"))) ?? [] {
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = account.displayName
            attributes.contentDescription = "Account in Tide"
            items.append(CSSearchableItem(uniqueIdentifier: "account:\(account.objectID.uriRepresentation().absoluteString)",
                                          domainIdentifier: Self.domain, attributeSet: attributes))
        }

        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [Self.domain]) { _ in
            index.indexSearchableItems(items) { _ in }
        }
    }

    /// What a tapped result should show: the search text to put into Activity.
    static func searchText(for identifier: String) -> String? {
        if identifier.hasPrefix("place:") { return String(identifier.dropFirst(6)) }
        return nil
    }
}
