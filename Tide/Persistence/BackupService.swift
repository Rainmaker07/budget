import CoreData
import Foundation
import TideKit

/// Full backups as a `.tide` file (JSON). Every record of every entity is
/// written with its attributes and to-one links (by id), so new data types
/// are included automatically as the schema grows.
@MainActor
enum BackupService {
    static let format = "tide-backup"
    static let fileExtension = "tide"

    enum BackupError: LocalizedError {
        case notABackup
        case newerSchema(Int)
        case sharedWithYou

        var errorDescription: String? {
            switch self {
            case .notABackup: "This file isn't a Tides backup."
            case .sharedWithYou: "This budget is your partner's, shared with you. Replacing it would delete it for both of you, so only Merge is possible on this device."
            case .newerSchema(let version): "This backup was made by a newer version of Tides (data version \(version)). Update Tides first."
            }
        }
    }

    struct Summary: Hashable {
        var transactions = 0
        var categories = 0
        var accounts = 0
        var places = 0
        var other = 0
        var exportedAt: Date?
        var appVersion: String?
    }

    enum RestoreMode { case replace, merge }

    /// Replace deletes everything it can reach. On a partner's device that is
    /// the budget shared with them, for both people.
    nonisolated static func canReplace(participant: Bool, hasSharedStore: Bool) -> Bool {
        !(participant && hasSharedStore)
    }

    static var replaceAllowed: Bool {
        canReplace(participant: ICloudSync.isParticipant, hasSharedStore: PersistenceController.shared.sharedStore != nil)
    }

    // MARK: - Export

    nonisolated static func makeBackup(context: NSManagedObjectContext) throws -> Data {
        var objects: [String: [[String: Any]]] = [:]
        for entity in TideModel.shared.entities {
            guard let name = entity.name else { continue }
            let request = NSFetchRequest<NSManagedObject>(entityName: name)
            let records = (try context.fetch(request)).compactMap { record(for: $0, entity: entity) }
            if !records.isEmpty { objects[name] = records }
        }
        let root: [String: Any] = [
            "format": format,
            "schema": TideModel.currentVersion,
            "app": AppInfo.version,
            "exportedAt": ISO8601DateFormatter().string(from: .now),
            "objects": objects,
        ]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    /// The same backup made on a background queue, so screens don't stall.
    static func makeBackupInBackground(context: NSManagedObjectContext) async throws -> Data {
        if context.hasChanges { context.saveReporting() }
        let background = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        background.persistentStoreCoordinator = context.persistentStoreCoordinator
        return try await background.perform { try makeBackup(context: background) }
    }

    /// Writes a backup to a temporary file for sharing.
    static func writeBackup(context: NSManagedObjectContext) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName())
        try makeBackup(context: context).write(to: url, options: .atomic)
        return url
    }

    static func fileName(date: Date = .now) -> String {
        "Tides Backup \(date.formatted(.iso8601.year().month().day())).\(fileExtension)"
    }

    nonisolated private static func record(for object: NSManagedObject, entity: NSEntityDescription) -> [String: Any]? {
        guard let id = object.value(forKey: "id") as? UUID else { return nil }
        var attributes: [String: Any] = [:]
        for (key, attribute) in entity.attributesByName where key != "id" {
            guard let value = object.value(forKey: key) else { continue }
            attributes[key] = encode(value, type: attribute.attributeType)
        }
        var links: [String: String] = [:]
        for (key, relationship) in entity.relationshipsByName where !relationship.isToMany {
            if let target = object.value(forKey: key) as? NSManagedObject, let targetID = target.value(forKey: "id") as? UUID {
                links[key] = targetID.uuidString
            }
        }
        // Many-to-many links (tags on transactions), written from both sides.
        var many: [String: [String]] = [:]
        for (key, relationship) in entity.relationshipsByName
        where relationship.isToMany && relationship.inverseRelationship?.isToMany == true {
            let targets = (object.value(forKey: key) as? Set<NSManagedObject>) ?? []
            let ids = targets.compactMap { ($0.value(forKey: "id") as? UUID)?.uuidString }.sorted()
            if !ids.isEmpty { many[key] = ids }
        }
        var record: [String: Any] = ["id": id.uuidString, "attributes": attributes, "links": links]
        if !many.isEmpty { record["many"] = many }
        return record
    }

    nonisolated private static func encode(_ value: Any, type: NSAttributeType) -> Any {
        switch type {
        case .decimalAttributeType: return (value as? NSDecimalNumber)?.stringValue ?? "\(value)"
        case .dateAttributeType: return (value as? Date).map { ISO8601DateFormatter.full.string(from: $0) } ?? ""
        case .UUIDAttributeType: return (value as? UUID)?.uuidString ?? ""
        case .binaryDataAttributeType: return (value as? Data)?.base64EncodedString() ?? ""
        default: return value
        }
    }

    private static func decode(_ value: Any, type: NSAttributeType) -> Any? {
        switch type {
        case .decimalAttributeType: return (value as? String).map { NSDecimalNumber(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        case .dateAttributeType: return (value as? String).flatMap { ISO8601DateFormatter.full.date(from: $0) }
        case .UUIDAttributeType: return (value as? String).flatMap(UUID.init(uuidString:))
        case .binaryDataAttributeType: return (value as? String).flatMap { Data(base64Encoded: $0) }
        case .booleanAttributeType, .integer16AttributeType, .integer32AttributeType, .integer64AttributeType,
             .doubleAttributeType, .floatAttributeType:
            return value as? NSNumber
        default: return value as? String
        }
    }

    // MARK: - Import

    nonisolated static func read(_ data: Data) throws -> [String: Any] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["format"] as? String == format, root["objects"] is [String: Any] else { throw BackupError.notABackup }
        if let schema = root["schema"] as? Int, schema > TideModel.currentVersion { throw BackupError.newerSchema(schema) }
        return root
    }

    nonisolated static func summary(of root: [String: Any]) -> Summary {
        let objects = root["objects"] as? [String: [[String: Any]]] ?? [:]
        var summary = Summary()
        for (name, records) in objects {
            switch name {
            case "LedgerEntry": summary.transactions = records.count
            case "BudgetCategory": summary.categories = records.count
            case "Account": summary.accounts = records.count
            case "Place": summary.places = records.count
            default: summary.other += records.count
            }
        }
        summary.exportedAt = (root["exportedAt"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        summary.appVersion = root["app"] as? String
        return summary
    }

    /// Restores a backup. Replace deletes everything first; merge adds what's
    /// missing (matching people, categories, accounts and places by name).
    /// A backup of the current data is saved to the Backups folder first; if
    /// that fails, nothing is restored. Everything is saved in one go, so a
    /// restore that fails leaves your data as it was.
    @discardableResult
    static func restore(_ root: [String: Any], mode: RestoreMode, context: NSManagedObjectContext) throws -> Int {
        // Only the app's own data can hold a shared budget (not a test store).
        if mode == .replace, context.persistentStoreCoordinator === PersistenceController.shared.container.persistentStoreCoordinator,
           !replaceAllowed {
            throw BackupError.sharedWithYou
        }
        if context.hasChanges { try context.save() }
        // Nothing to back up when a new or repaired Tides restores a backup.
        if try context.count(for: NSFetchRequest<NSManagedObject>(entityName: "Household")) > 0 {
            try AutoBackup.save(context: context, reason: "before restore")
        }
        do {
            return try apply(root, mode: mode, context: context)
        } catch {
            context.rollback()
            throw error
        }
    }

    private static func apply(_ root: [String: Any], mode: RestoreMode, context: NSManagedObjectContext) throws -> Int {
        let objects = root["objects"] as? [String: [[String: Any]]] ?? [:]
        let model = TideModel.shared

        var byID: [UUID: NSManagedObject] = [:]
        var existingByID: [String: [UUID: NSManagedObject]] = [:]

        if mode == .replace {
            for entity in model.entities {
                guard let name = entity.name else { continue }
                for object in try context.fetch(NSFetchRequest<NSManagedObject>(entityName: name)) {
                    context.delete(object)
                }
            }
        } else {
            for entity in model.entities {
                guard let name = entity.name else { continue }
                var map: [UUID: NSManagedObject] = [:]
                for object in try context.fetch(NSFetchRequest<NSManagedObject>(entityName: name)) {
                    if let id = object.value(forKey: "id") as? UUID { map[id] = object }
                }
                existingByID[name] = map
                byID.merge(map) { first, _ in first }
            }
        }

        // Merge: map imported records onto matching existing ones by name.
        let matcher = mode == .merge ? MergeMatcher(context: context) : nil
        var created: [(NSManagedObject, [String: Any])] = []
        var count = 0

        // Order matters for name matching: parents before children.
        let order = ["Household", "Member", "BudgetCategory", "Account", "Place", "Tag"]
        let entities = model.entities.sorted { lhs, rhs in
            (order.firstIndex(of: lhs.name ?? "") ?? order.count) < (order.firstIndex(of: rhs.name ?? "") ?? order.count)
        }

        for entity in entities {
            guard let name = entity.name else { continue }
            var records = objects[name] ?? []
            // Categories: top-level before subcategories.
            if name == "BudgetCategory" { records.sort { (($0["links"] as? [String: String])?["parent"] == nil ? 0 : 1) < (($1["links"] as? [String: String])?["parent"] == nil ? 0 : 1) } }
            for record in records {
                guard let idText = record["id"] as? String, let id = UUID(uuidString: idText) else { continue }
                if existingByID[name]?[id] != nil { continue }
                if let matcher, let match = matcher.match(entity: name, record: record, resolved: byID) {
                    byID[id] = match
                    continue
                }
                let object = NSManagedObject(entity: entity, insertInto: context)
                object.setValue(id, forKey: "id")
                for (key, value) in record["attributes"] as? [String: Any] ?? [:] {
                    guard let attribute = entity.attributesByName[key], let decoded = decode(value, type: attribute.attributeType) else { continue }
                    object.setValue(decoded, forKey: key)
                }
                byID[id] = object
                created.append((object, record))
                count += 1
            }
        }

        for (object, record) in created {
            for (key, target) in record["links"] as? [String: String] ?? [:] {
                guard object.entity.relationshipsByName[key] != nil,
                      let targetID = UUID(uuidString: target), let destination = byID[targetID] else { continue }
                object.setValue(destination, forKey: key)
            }
            for (key, targets) in record["many"] as? [String: [String]] ?? [:] {
                guard object.entity.relationshipsByName[key]?.isToMany == true else { continue }
                let set = object.mutableSetValue(forKey: key)
                for target in targets {
                    if let targetID = UUID(uuidString: target), let destination = byID[targetID] { set.add(destination) }
                }
            }
        }
        try context.save()
        return count
    }
}

/// Finds existing records that an imported one should merge into.
@MainActor
private struct MergeMatcher {
    let household: Household?

    init(context: NSManagedObjectContext) {
        // The budget on screen: on a partner's device, the shared one.
        household = try? HouseholdBootstrap.existing(in: context)
    }

    func match(entity: String, record: [String: Any], resolved: [UUID: NSManagedObject]) -> NSManagedObject? {
        guard let household else { return nil }
        let attributes = record["attributes"] as? [String: Any] ?? [:]
        let links = record["links"] as? [String: String] ?? [:]
        let name = (attributes["name"] as? String).map(PlaceName.key)
        switch entity {
        case "Household":
            return household
        case "Member":
            return household.memberList.first { PlaceName.key($0.displayName) == name }
        case "Account":
            return household.accountList.first { PlaceName.key($0.displayName) == name }
        case "Place":
            return ((household.places as? Set<Place>) ?? []).first { PlaceName.key($0.displayName) == name }
        case "Tag":
            return ((household.tags as? Set<Tag>) ?? []).first { PlaceName.key($0.name ?? "") == name }
        case "MonthlyBudget":
            // One budget per category and month.
            guard let month = attributes["monthID"] as? String,
                  let category = links["category"].flatMap(UUID.init(uuidString:)).flatMap({ resolved[$0] }) as? BudgetCategory
            else { return nil }
            return ((category.value(forKey: "budgets") as? Set<NSManagedObject>) ?? []).first {
                $0.value(forKey: "monthID") as? String == month
            }
        case "BalanceSnapshot":
            guard let month = attributes["monthID"] as? String,
                  let account = links["account"].flatMap(UUID.init(uuidString:)).flatMap({ resolved[$0] }) as? Account
            else { return nil }
            return AccountStore.snapshots(for: account).first { $0.monthID == month }
        case "BudgetCategory":
            let kind = attributes["kindRaw"] as? String
            let parent = links["parent"].flatMap(UUID.init(uuidString:)).flatMap { resolved[$0] } as? BudgetCategory
            if links["parent"] != nil, parent == nil { return nil }
            return household.categoryList.first {
                $0.kindRaw == kind && PlaceName.key($0.displayName) == name && $0.parent == parent
            }
        default:
            return nil
        }
    }
}

/// Automatic weekly backups in Files → On My iPhone → Tide → Backups.
@MainActor
enum AutoBackup {
    nonisolated static let keep = 8
    static let interval: TimeInterval = 7 * 86_400

    static var folder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Backups")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func files() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return urls.filter { $0.pathExtension == BackupService.fileExtension }.sorted { modified($0) > modified($1) }
    }

    static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    @discardableResult
    static func save(context: NSManagedObjectContext, reason: String? = nil) throws -> URL {
        try write(BackupService.makeBackup(context: context), reason: reason)
    }

    private static func write(_ data: Data, reason: String?) throws -> URL {
        let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "-")
        let suffix = reason.map { " (\($0))" } ?? ""
        let url = folder.appendingPathComponent("Tides Backup \(stamp)\(suffix).\(BackupService.fileExtension)")
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
        for old in expired(files()) { try? FileManager.default.removeItem(at: old) }
        return url
    }

    /// Made before a big change ("… (before restore).tide").
    nonisolated static func isSafetyCopy(_ url: URL) -> Bool {
        url.deletingPathExtension().lastPathComponent.hasSuffix(")")
    }

    /// Which to remove. Weekly backups and safety copies are counted apart,
    /// so a busy day can't push the weekly ones out.
    nonisolated static func expired(_ newestFirst: [URL]) -> [URL] {
        Array(newestFirst.filter { !isSafetyCopy($0) }.dropFirst(keep))
            + Array(newestFirst.filter { isSafetyCopy($0) }.dropFirst(keep))
    }

    /// Saves a weekly backup if it's on and the last one is a week old.
    static func runIfDue(context: NSManagedObjectContext) {
        guard AppSettings.weeklyBackup, !LaunchOptions.isDemo, !running else { return }
        let last = files().first { !isSafetyCopy($0) }
        if let last, Date.now.timeIntervalSince(modified(last)) < interval { return }
        running = true
        Task {
            defer { running = false }
            guard let data = try? await BackupService.makeBackupInBackground(context: context) else { return }
            // Unchanged since the last one: that file still covers this week.
            if let last, await Task.detached(operation: { sameContents(last, data) }).value {
                try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: last.path)
                return
            }
            _ = try? write(data, reason: nil)
        }
    }

    private static var running = false

    private nonisolated static func sameContents(_ file: URL, _ data: Data) -> Bool {
        guard let old = try? Data(contentsOf: file), let a = try? BackupService.read(old), let b = try? BackupService.read(data),
              let mine = SyncFolder.fingerprint(a) else { return false }
        return mine == SyncFolder.fingerprint(b)
    }
}

extension ISO8601DateFormatter {
    static let full: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
