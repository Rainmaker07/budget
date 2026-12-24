import CoreData

/// Upgrades an existing store to the current schema before it's opened.
///
/// Core Data can only migrate automatically when the old model is available
/// as a compiled `.momd` in the app bundle. Tide builds its models in code,
/// so this does the same "lightweight" migration by hand: find which old
/// version the store was made with, then let Core Data's staged migration
/// upgrade the file in place, one version at a time.
///
/// In place matters with iCloud: the sync bookkeeping lives in the same file,
/// and copying the data into a new one would lose it (everything would upload
/// again, as duplicates).
enum StoreMigrator {
    enum MigrationError: LocalizedError {
        case unknownModel

        var errorDescription: String? {
            "This data was made by a newer or unknown version of Tides."
        }
    }

    /// Store options Tide always opens with. Migration must use the same ones.
    static let storeOptions: [AnyHashable: Any] = [
        NSPersistentHistoryTrackingKey: true as NSNumber,
    ]

    /// Returns true if a migration ran.
    @discardableResult
    static func migrateIfNeeded(storeAt url: URL,
                                to current: NSManagedObjectModel = TideModel.shared,
                                history: @autoclosure () -> [NSManagedObjectModel] = TideModel.history) throws -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }

        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
            ofType: NSSQLiteStoreType, at: url, options: storeOptions
        )
        if current.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) {
            return false
        }
        // The old versions are only built when there's something to upgrade.
        let history = history()
        guard let source = history.first(where: { $0.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) }) else {
            throw MigrationError.unknownModel
        }

        do {
            try migrateInPlace(storeAt: url, to: current, history: history)
        } catch {
            // Never copy a synced store into a new file.
            guard !ICloudSync.isOn else { throw error }
            try migrateByCopy(storeAt: url, from: source, to: current)
        }
        return true
    }

    /// Core Data upgrades the file itself, keeping its identity, history and
    /// iCloud tables.
    static func migrateInPlace(storeAt url: URL,
                               to current: NSManagedObjectModel = TideModel.shared,
                               history: [NSManagedObjectModel] = TideModel.history) throws {
        var checksums = Set<String>()
        let chain = (Array(history.reversed()) + [current]).filter { checksums.insert($0.versionChecksum).inserted }
        let references = chain.map { NSManagedObjectModelReference(model: $0, versionChecksum: $0.versionChecksum) }
        let stages = zip(references, references.dropFirst()).map { NSCustomMigrationStage(migratingFrom: $0, to: $1) }

        var options = storeOptions
        options[NSPersistentStoreStagedMigrationManagerOptionKey] = NSStagedMigrationManager(stages)
        options[NSMigratePersistentStoresAutomaticallyOption] = true as NSNumber
        options[NSInferMappingModelAutomaticallyOption] = true as NSNumber
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: current)
        let store = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url, options: options)
        try coordinator.remove(store)
    }

    /// The way before 0.8.8, for a store without iCloud if the in-place
    /// upgrade fails.
    private static func migrateByCopy(storeAt url: URL, from source: NSManagedObjectModel,
                                      to current: NSManagedObjectModel) throws {
        let mapping = try NSMappingModel.inferredMappingModel(forSourceModel: source, destinationModel: current)
        let manager = NSMigrationManager(sourceModel: source, destinationModel: current)
        let temporaryURL = url.deletingLastPathComponent()
            .appendingPathComponent("Tide-migrating-\(UUID().uuidString).sqlite")

        try manager.migrateStore(
            from: url, sourceType: NSSQLiteStoreType, options: storeOptions,
            with: mapping,
            toDestinationURL: temporaryURL, destinationType: NSSQLiteStoreType, destinationOptions: storeOptions
        )

        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: current)
        try coordinator.replacePersistentStore(
            at: url, destinationOptions: storeOptions,
            withPersistentStoreFrom: temporaryURL, sourceOptions: storeOptions,
            ofType: NSSQLiteStoreType
        )
        try? coordinator.destroyPersistentStore(at: temporaryURL, ofType: NSSQLiteStoreType, options: storeOptions)
    }
}
