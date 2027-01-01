import CoreData
import Foundation

/// Results worked out from the database, kept until any data changes (or a
/// minute passes, for "today"). Screens ask for the same ones on every
/// redraw. Unsaved changes skip it, so nothing shown is out of date.
enum ModelCache {
    // Only touched on the main thread.
    nonisolated(unsafe) private static var store: [ObjectCacheKey: Any] = [:]
    nonisolated(unsafe) private static var started = Date.now
    nonisolated(unsafe) private static var observers: [NSObjectProtocol] = []

    static func clear() {
        store.removeAll()
    }

    private static func observe() {
        guard observers.isEmpty else { return }
        let handler: @Sendable (Notification) -> Void = { _ in
            if Thread.isMainThread { ModelCache.clear() } else { DispatchQueue.main.async { ModelCache.clear() } }
        }
        observers = [NSNotification.Name.NSManagedObjectContextObjectsDidChange, .NSManagedObjectContextDidSave].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: nil, using: handler)
        }
    }

    static func value<V>(_ key: String, for object: NSManagedObject, compute: () -> V) -> V {
        guard Thread.isMainThread, let context = object.managedObjectContext, !context.hasChanges,
              !object.isDeleted, !object.objectID.isTemporaryID else { return compute() }
        observe()
        if Date.now.timeIntervalSince(started) > 60 {
            store.removeAll()
            started = .now
        }
        let full = ObjectCacheKey(name: key, object: object.objectID)
        // Looked up first: a missing value would also cast to an optional `V`.
        if let stored = store[full], let hit = stored as? V { return hit }
        let result = compute()
        store[full] = result
        return result
    }
}

/// What was worked out, and for which object.
struct ObjectCacheKey: Hashable {
    let name: String
    let object: NSManagedObjectID
}

/// The same for one screen's state: worked out again when `key` changes.
@MainActor
final class Memo {
    private var slots: [String: (key: String, value: Any)] = [:]

    func callAsFunction<V>(_ slot: String, _ key: String, compute: () -> V) -> V {
        if let held = slots[slot], held.key == key, let value = held.value as? V { return value }
        let value = compute()
        slots[slot] = (key, value)
        return value
    }
}
