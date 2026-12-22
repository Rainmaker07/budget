import CoreData

/// Owns the Core Data stack.
///
/// Uses `NSPersistentCloudKitContainer` from day one, with CloudKit switched
/// off for now. v0.5 turns on iCloud sync and adds a second store for
/// budgets shared with a partner — that needs a CloudKit container ID and an
/// Apple Developer team, which this version doesn't require.
final class PersistenceController {
    static let shared = PersistenceController(inMemory: LaunchOptions.isDemo)

    let container: NSPersistentCloudKitContainer

    /// The store holding a budget somebody shared with you (only when iCloud
    /// sync is on).
    private(set) var sharedStore: NSPersistentStore?

    var viewContext: NSManagedObjectContext { container.viewContext }

    /// The Mac app isn't sandboxed, so its default data folder can follow the
    /// app's name. It stays in "Tide" after the rename to Tides, or the app
    /// would open an empty budget.
    nonisolated static func keepingDataFolder(_ url: URL) -> URL {
        let folder = url.deletingLastPathComponent()
        guard folder.lastPathComponent == "Tides" else { return url }
        return folder.deletingLastPathComponent()
            .appendingPathComponent("Tide", isDirectory: true)
            .appendingPathComponent(url.lastPathComponent)
    }

    /// - Parameters:
    ///   - inMemory: use a throwaway store (demo data, previews, tests).
    ///   - storeURL: a specific SQLite file (tests); defaults to the app's store.
    init(inMemory: Bool = false, storeURL: URL? = nil) {
        container = NSPersistentCloudKitContainer(name: "Tide", managedObjectModel: TideModel.shared)

        let description = container.persistentStoreDescriptions.first ?? NSPersistentStoreDescription()
        if inMemory {
            description.url = URL(fileURLWithPath: "/dev/null")
        } else if let storeURL {
            description.url = storeURL
        } else if let url = description.url {
            #if os(macOS)
            description.url = Self.keepingDataFolder(url)
            #endif
        }
        // iCloud only for the real store, when switched on in Settings (never
        // in demo mode, previews or tests).
        let usesCloud = !inMemory && storeURL == nil && ICloudSync.isOn
        description.cloudKitContainerOptions = usesCloud
            ? NSPersistentCloudKitContainerOptions(containerIdentifier: ICloudSync.containerID)
            : nil
        for (key, value) in StoreMigrator.storeOptions {
            if let key = key as? String { description.setOption(value as? NSObject, forKey: key) }
        }
        description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
        // Encrypted on disk whenever the iPhone is locked (kept readable while
        // Tide already has it open).
#if os(iOS)
        if !inMemory {
            description.setOption(FileProtectionType.completeUnlessOpen as NSObject, forKey: NSPersistentStoreFileProtectionKey)
        }
        #endif
        var descriptions = [description]
        var sharedURL: URL?
        if usesCloud, let privateURL = description.url {
            // A second store receives budgets shared with you by a partner. On
            // a partner's device it comes first, so what they add goes into
            // the shared budget.
            let url = privateURL.deletingLastPathComponent().appendingPathComponent("Tide-shared.sqlite")
            sharedURL = url
            let shared = NSPersistentStoreDescription(url: url)
            for (key, value) in StoreMigrator.storeOptions {
                if let key = key as? String { shared.setOption(value as? NSObject, forKey: key) }
            }
            shared.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
            #if os(iOS)
            shared.setOption(FileProtectionType.completeUnlessOpen as NSObject, forKey: NSPersistentStoreFileProtectionKey)
            #endif
            let options = NSPersistentCloudKitContainerOptions(containerIdentifier: ICloudSync.containerID)
            options.databaseScope = .shared
            shared.cloudKitContainerOptions = options
            descriptions = ICloudSync.isParticipant ? [shared, description] : [description, shared]
        }
        container.persistentStoreDescriptions = descriptions

        for url in [description.url, sharedURL].compactMap({ $0 }) where !inMemory {
            do {
                try StoreMigrator.migrateIfNeeded(storeAt: url)
            } catch {
                fatalError("Tides could not upgrade its data store: \(error)")
            }
        }

        nonisolated(unsafe) var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError, usesCloud {
            // iCloud couldn't start (no iCloud capability in this build, say):
            // open the same data without it instead of not at all.
            let plain = description.copy() as! NSPersistentStoreDescription // swiftlint:disable:this force_cast
            plain.cloudKitContainerOptions = nil
            container.persistentStoreDescriptions = [plain]
            nonisolated(unsafe) var retryError: Error?
            container.loadPersistentStores { _, error in retryError = error }
            if let retryError { fatalError("Tides could not open its data store: \(retryError)") }
            let message = loadError.localizedDescription
            Task { @MainActor in ICloudStatus.shared.startupError = message }
        } else if let loadError {
            // A store that can't open is unrecoverable at this stage.
            fatalError("Tides could not open its data store: \(loadError)")
        } else if usesCloud {
            ICloudSync.activeThisLaunch = true
            if let sharedURL { sharedStore = container.persistentStoreCoordinator.persistentStore(for: sharedURL) }
            // Listen before the first events arrive.
            if Thread.isMainThread { MainActor.assumeIsolated { ICloudStatus.shared.start() } }
            Task { @MainActor in
                ICloudStatus.shared.start()
                SharingService.acceptPendingInvitation()
            }
            #if DEBUG
            // A Debug build (signed for development) creates every record type
            // in CloudKit's Development environment once, so the schema can be
            // deployed to Production before TestFlight (docs/ICLOUD.md).
            let schemaKey = "sync.schema.v\(TideModel.currentVersion)"
            if !UserDefaults.standard.bool(forKey: schemaKey) {
                // A separate throwaway container with only the private store:
                // creating the schema fails when it shares a container with
                // the live (or the shared-scope) store.
                DispatchQueue.global(qos: .utility).async {
                    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("TideSchema-\(UUID().uuidString).sqlite")
                    let schema = NSPersistentCloudKitContainer(name: "TideSchema", managedObjectModel: TideModel.shared)
                    let desc = NSPersistentStoreDescription(url: temp)
                    desc.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: ICloudSync.containerID)
                    schema.persistentStoreDescriptions = [desc]
                    nonisolated(unsafe) var loadFailure: Error?
                    schema.loadPersistentStores { _, error in loadFailure = error }
                    do {
                        if let loadFailure { throw loadFailure }
                        try schema.initializeCloudKitSchema(options: [])
                        UserDefaults.standard.set(true, forKey: schemaKey)
                    } catch {
                        let message = "Creating the iCloud tables failed: \(ICloudSync.describeFully(error))"
                        Task { @MainActor in ICloudStatus.shared.schemaError = message }
                    }
                    try? FileManager.default.removeItem(at: temp)
                }
            }
            #endif
        }

        container.viewContext.automaticallyMergesChangesFromParent = true
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        container.viewContext.name = "viewContext"
    }

    /// An in-memory store filled with demo data, for SwiftUI previews.
    @MainActor
    static let preview: PersistenceController = {
        let controller = PersistenceController(inMemory: true)
        DemoData.populate(controller.viewContext)
        return controller
    }()
}
