import CoreData
import Foundation
import Observation

/// Undo after deleting. Before something is deleted, the object and
/// everything that goes with it (its splits, a pocket's transfers …) is
/// remembered as plain values; Undo makes them again with the same IDs and
/// links. It plugs into the window's `UndoManager` (⌘Z on the Mac, shake on
/// iPhone) and shows a short "Undo" bar after each delete.
@Observable
final class UndoCenter {
    static let shared = UndoCenter()

    /// The bar shown after a delete.
    struct Toast: Equatable {
        let id = UUID()
        let message: String
    }

    private(set) var toast: Toast?
    /// The front window's undo manager; the root views keep it up to date.
    @ObservationIgnored weak var undoManager: UndoManager? {
        didSet { undoManager?.levelsOfUndo = 20 }
    }
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var fallback: (() -> Void)?
    /// One target per delete, so the bar undoes exactly that delete and not
    /// something typed afterwards.
    private final class Delete {
        /// Undone once; the bar and ⌘Z share this, so it can't come back twice.
        var isUndone = false
    }
    @ObservationIgnored private var deletes: [Delete] = []
    @ObservationIgnored private var lastDelete: Delete?

    // MARK: Snapshot

    struct Snapshot {
        struct Item {
            let entity: NSEntityDescription
            let oldID: NSManagedObjectID
            var attributes: [String: Any]
            var toOne: [String: NSManagedObjectID]
            var toMany: [String: [NSManagedObjectID]]
        }
        var items: [Item]
        var rootIDs: [NSManagedObjectID]
    }

    /// Remembers `roots` and what is deleted along with them (cascade
    /// relationships). Call before changing anything.
    func capture(_ roots: [NSManagedObject]) -> Snapshot {
        var order: [NSManagedObject] = []
        var seen = Set<NSManagedObjectID>()
        var queue = roots
        while let next = queue.first {
            queue.removeFirst()
            guard !next.isDeleted, seen.insert(next.objectID).inserted else { continue }
            order.append(next)
            for (name, relation) in next.entity.relationshipsByName where relation.deleteRule == .cascadeDeleteRule {
                if relation.isToMany {
                    queue.append(contentsOf: (next.value(forKey: name) as? Set<NSManagedObject>) ?? [])
                } else if let child = next.value(forKey: name) as? NSManagedObject {
                    queue.append(child)
                }
            }
        }
        let items = order.map { object -> Snapshot.Item in
            var attributes: [String: Any] = [:]
            for (name, attribute) in object.entity.attributesByName where !attribute.isTransient {
                if let value = object.value(forKey: name) { attributes[name] = value }
            }
            var toOne: [String: NSManagedObjectID] = [:]
            var toMany: [String: [NSManagedObjectID]] = [:]
            for (name, relation) in object.entity.relationshipsByName {
                if relation.isToMany {
                    let set = (object.value(forKey: name) as? Set<NSManagedObject>) ?? []
                    if !set.isEmpty { toMany[name] = set.map(\.objectID) }
                } else if let target = object.value(forKey: name) as? NSManagedObject {
                    toOne[name] = target.objectID
                }
            }
            return Snapshot.Item(entity: object.entity, oldID: object.objectID,
                                 attributes: attributes, toOne: toOne, toMany: toMany)
        }
        return Snapshot(items: items, rootIDs: roots.map(\.objectID))
    }

    /// Makes the remembered objects again. Returns the new roots.
    @discardableResult
    func restore(_ snapshot: Snapshot, in context: NSManagedObjectContext) -> [NSManagedObject] {
        var made: [NSManagedObjectID: NSManagedObject] = [:]
        for item in snapshot.items {
            made[item.oldID] = NSManagedObject(entity: item.entity, insertInto: context)
        }
        func target(_ id: NSManagedObjectID) -> NSManagedObject? {
            made[id] ?? (try? context.existingObject(with: id))
        }
        for item in snapshot.items {
            guard let object = made[item.oldID] else { continue }
            for (name, value) in item.attributes { object.setValue(value, forKey: name) }
            for (name, id) in item.toOne {
                if let other = target(id) { object.setValue(other, forKey: name) }
            }
            for (name, ids) in item.toMany {
                let others = Set(ids.compactMap(target))
                if !others.isEmpty { object.setValue(others, forKey: name) }
            }
        }
        MainActor.assumeIsolated { ReimbursementStore.relink(made.values.compactMap { $0 as? LedgerEntry }) }
        context.saveReporting()
        return snapshot.rootIDs.compactMap { made[$0] }
    }

    // MARK: Deleting with undo

    /// Deletes `roots` (running `work` if the delete needs more than
    /// `context.delete`, such as moving transactions first), saves, and
    /// offers Undo.
    func delete(_ roots: [NSManagedObject], named name: String, context: NSManagedObjectContext,
                revert: (() -> Void)? = nil, work: (() -> Void)? = nil) {
        let roots = roots.filter { !$0.isDeleted }
        guard !roots.isEmpty else { return }
        let snapshot = capture(roots)
        MainActor.assumeIsolated { ReimbursementStore.unlink(roots.compactMap { $0 as? LedgerEntry }) }
        if let work {
            work()
        } else {
            for root in roots { context.delete(root) }
        }
        context.saveReporting()
        register(snapshot, named: name, context: context, revert: revert)
    }

    /// Records a delete that has already happened.
    func register(_ snapshot: Snapshot, named name: String, context: NSManagedObjectContext, revert: (() -> Void)? = nil) {
        let target = Delete()
        let undo: () -> Void = { [weak self, weak context] in
            guard let self, let context, !target.isUndone else { return }
            target.isUndone = true
            // Undone with ⌘Z or a shake: its bar goes too.
            if self.lastDelete === target {
                self.lastDelete = nil
                self.fallback = nil
                self.dismissToast()
            }
            let restored = self.restore(snapshot, in: context)
            // What the delete changed elsewhere.
            if let revert {
                revert()
                context.saveReporting()
            }
            // Redo: delete what came back, with a fresh snapshot.
            self.registerRedo(restored, named: name, context: context)
        }
        fallback = undo
        lastDelete = target
        if let manager = undoManager {
            // The manager doesn't keep its targets.
            deletes = Array(deletes.suffix(30)) + [target]
            manager.registerUndo(withTarget: target) { _ in
                MainActor.assumeIsolated { undo() }
            }
            manager.setActionName(name)
        }
        let parts = name.split(separator: " ", maxSplits: 1).map(String.init)
        let verb = parts.first == "Remove" ? "Removed" : "Deleted"
        show("\(verb) \((parts.count > 1 ? parts[1] : name).lowercased())")
    }

    private func registerRedo(_ restored: [NSManagedObject], named name: String, context: NSManagedObjectContext) {
        guard let manager = undoManager, !restored.isEmpty else { return }
        let snapshot = capture(restored)
        manager.registerUndo(withTarget: self) { center in
            MainActor.assumeIsolated {
                let roots = snapshot.rootIDs.compactMap { try? context.existingObject(with: $0) }
                ReimbursementStore.unlink(roots.compactMap { $0 as? LedgerEntry })
                for root in roots { context.delete(root) }
                context.saveReporting()
                center.registerAgain(snapshot, named: name, context: context)
            }
        }
        manager.setActionName(name)
    }

    private func registerAgain(_ snapshot: Snapshot, named name: String, context: NSManagedObjectContext) {
        guard let manager = undoManager else { return }
        manager.registerUndo(withTarget: self) { center in
            MainActor.assumeIsolated {
                let restored = center.restore(snapshot, in: context)
                center.registerRedo(restored, named: name, context: context)
            }
        }
        manager.setActionName(name)
    }

    // MARK: Toast

    private func show(_ message: String) {
        toast = Toast(message: message)
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.toast = nil }
        }
    }

    func dismissToast() {
        hideTask?.cancel()
        toast = nil
    }

    /// The bar's Undo button.
    func undoFromToast() {
        if let lastDelete { undoManager?.removeAllActions(withTarget: lastDelete) }
        let undo = fallback
        fallback = nil
        undo?()
        dismissToast()
    }
}
