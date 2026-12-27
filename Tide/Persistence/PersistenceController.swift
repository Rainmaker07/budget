import CoreData

/// Owns the Core Data stack.
///
/// With iCloud sync on (Settings) it mirrors your private store and opens a
/// second one for a budget a partner shared with you. If the data can't be
/// opened, `problem` says why; it never starts an empty budget in its place.
final class PersistenceController {
    /// Replaced only by `reopen()`, before any screen uses the data.
    nonisolated(unsafe) private(set) static var shared = PersistenceController(inMemory: LaunchOptions.isDemo)

    /// Why the data couldn't be opened (nil: all is well). Nothing may read
    /// or write while this is set; `Launcher` shows what can be done.
    private(set) var problem: StartProblem?

    /// iCloud couldn't start, so the data was opened without it.
    private(set) var cloudError: String?

    /// The files behind the stores, for moving damaged ones aside.
    private(set) var storeURLs: [URL] = []

    /// Closes the data and opens it again: after unlocking, "Try again", or
    /// switching iCloud on before there is a budget.
    @MainActor
    static func reopen() {
        let coordinator = shared.container.persistentStoreCoordinator
        for store in coordinator.persistentStores { try? coordinator.remove(store) }
        ICloudSync.activeThisLaunch = false
        ICloudStatus.shared.startupError = nil
        shared = PersistenceController(inMemory: LaunchOptions.isDemo)
    }

    /// Whether the file exists but can't be read, which is what a locked
    /// iPhone does with Tide's data (it's encrypted until you unlock).
    nonisolated static func isLockedAway(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let file = open(url.path, O_RDONLY)
        guard file < 0 else { close(file); return false }
        return errno == EPERM || errno == EACCES
    }

    let container: NSPersistentCloudKitContainer

    /// The store holding a budget somebody shared with you (only when iCloud
    /// sync is on).
    private(set) var sharedStore: NSPersistentStore?

    var viewContext: NSManagedObjectContext { container.viewContext }

    /// The Mac's default data folder can follow the app's name. It stays in
    /// "Tide" after the rename to Tides, or a build without the sandbox would
    /// open an empty budget. (Sandboxed, it's inside the app's container.)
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
        storeURLs = inMemory ? [] : [description.url, sharedURL].compactMap { $0 }

        // iCloud can start Tide in the background while the iPhone is locked.
        if storeURLs.contains(where: Self.isLockedAway) {
            problem = .locked
            return
        }
        for url in storeURLs {
            do {
                try StoreMigrator.migrateIfNeeded(storeAt: url)
            } catch StoreMigrator.MigrationError.unknownModel {
                problem = .newerVersion
                return
            } catch {
                problem = .upgrade(ICloudSync.describeFully(error))
                return
            }
        }

        // The first failure counts, whichever store it is.
        nonisolated(unsafe) var loadError: Error?
        container.loadPersistentStores { _, error in loadError = loadError ?? error }
        if let loadError, usesCloud {
            // iCloud couldn't start (no iCloud capability in this build, say):
            // open the same data without it instead of not at all.
            let coordinator = container.persistentStoreCoordinator
            for store in coordinator.persistentStores { try? coordinator.remove(store) }
            // A partner's budget is in the shared store: that one, too.
            container.persistentStoreDescriptions = (ICloudSync.isParticipant ? descriptions : [description]).map { original in
                let plain = original.copy() as! NSPersistentStoreDescription // swiftlint:disable:this force_cast
                plain.cloudKitContainerOptions = nil
                return plain
            }
            nonisolated(unsafe) var retryError: Error?
            container.loadPersistentStores { _, error in retryError = retryError ?? error }
            if let retryError {
                problem = .open(ICloudSync.describeFully(retryError))
                return
            }
            if ICloudSync.isParticipant, let sharedURL { sharedStore = coordinator.persistentStore(for: sharedURL) }
            let message = loadError.localizedDescription
            cloudError = message
            Task { @MainActor in ICloudStatus.shared.startupError = message }
        } else if let loadError {
            problem = .open(ICloudSync.describeFully(loadError))
            return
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
            let schemaKey = "sync.schema.v\(TideModel.currentVersion).\(ICloudSync.containerID)"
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

/// Why Tides can't show your budget right now.
enum StartProblem: Equatable {
    /// Started while the iPhone is locked: opens by itself after unlocking.
    case locked
    /// The data was made by a newer version of Tides.
    case newerVersion
    case upgrade(String)
    case open(String)
    /// The budget a partner shared isn't here (yet).
    case sharedMissing
    /// iCloud hasn't answered, so whether it holds a budget isn't known.
    case cloudSilent
    /// iCloud couldn't start and this device has no budget of its own.
    case cloudFailed(String)
}

extension PersistenceController {
    /// Moves the damaged data files out of the way, keeping them under a new
    /// name in the same folder (nothing is deleted). Close the stores first.
    nonisolated static func moveAside(_ urls: [URL], now: Date = .now) throws {
        let files = FileManager.default
        let stamp = now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: "-")
        for url in urls {
            let folder = url.deletingLastPathComponent()
            let name = url.deletingPathExtension().lastPathComponent
            let aside = "\(name) kept \(stamp)"
            let pairs = ["", "-wal", "-shm"].map { ("\(name).sqlite\($0)", "\(aside).sqlite\($0)") }
                // Photos and other large values live beside the file.
                + [(".\(name)_SUPPORT", ".\(aside)_SUPPORT")]
            for (old, new) in pairs where files.fileExists(atPath: folder.appendingPathComponent(old).path) {
                try files.moveItem(at: folder.appendingPathComponent(old), to: folder.appendingPathComponent(new))
            }
        }
    }
}
