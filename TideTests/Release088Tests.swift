import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.8.8: upgrading in place and the sync folder.
@Suite("0.8.8")
@MainActor
struct Release088Tests {
    private func url() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Tide-088-\(UUID().uuidString).sqlite")
    }

    private func open(_ model: NSManagedObjectModel, at url: URL) throws -> (NSPersistentStoreCoordinator, NSPersistentStore) {
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let store = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url,
                                                       options: StoreMigrator.storeOptions)
        return (coordinator, store)
    }

    /// Every older version upgrades in place: same file (its identity and so
    /// iCloud's bookkeeping stay), same data.
    @Test func everyOldVersionUpgradesInPlace() throws {
        for old in TideModel.history {
            let file = url()
            let version = old.versionIdentifiers.first as? String ?? "?"
            let identity: String?
            do {
                let (coordinator, store) = try open(old, at: file)
                let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
                context.persistentStoreCoordinator = coordinator
                let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: context)
                household.setValue("Ours", forKey: "name")
                try context.save()
                identity = store.identifier
                try coordinator.remove(store)
            }

            try StoreMigrator.migrateInPlace(storeAt: file)

            let (coordinator, store) = try open(TideModel.shared, at: file)
            let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
            context.persistentStoreCoordinator = coordinator
            #expect(store.identifier == identity, "version \(version)")
            let count = try context.count(for: NSFetchRequest<NSManagedObject>(entityName: "Household"))
            #expect(count == 1, "version \(version)")
            try coordinator.remove(store)
        }
    }

    @Test func unchangedDataHasTheSameFingerprint() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        let first = try BackupService.read(try BackupService.makeBackup(context: context))
        let again = try BackupService.read(try BackupService.makeBackup(context: context))
        #expect(SyncFolder.fingerprint(first) == SyncFolder.fingerprint(again))

        household.name = "Changed"
        try context.save()
        let changed = try BackupService.read(try BackupService.makeBackup(context: context))
        #expect(SyncFolder.fingerprint(first) != SyncFolder.fingerprint(changed))
    }
}
