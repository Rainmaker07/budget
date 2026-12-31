import CloudKit
import CoreData
import Foundation
import Observation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Sharing your budget with a partner through iCloud (CloudKit sharing): you
/// invite them from Settings ▸ iCloud sync; they open the link on their
/// device and then see and edit the same budget. Everything hangs off the
/// household, so sharing it shares the whole budget.
@MainActor
@Observable
final class SharingService {
    static let shared = SharingService()

    /// An invitation was accepted: Tide has to start again to open the shared budget.
    var needsRestart = false
    var message: String?

    private static let pendingKey = SettingsKey.pendingShare
    private init() {}

    struct Prepared: @unchecked Sendable {
        let share: CKShare
        let container: CKContainer
    }

    /// The share of the household (made if there isn't one yet).
    static func prepare(_ household: Household, persistence: PersistenceController = .shared) async throws -> Prepared {
        let container = persistence.container
        if let existing = try? container.fetchShares(matching: [household.objectID])[household.objectID] {
            return Prepared(share: existing, container: CKContainer(identifier: ICloudSync.containerID))
        }
        return try await withCheckedThrowingContinuation { continuation in
            container.share([household], to: nil) { _, share, ckContainer, error in
                if let share, let ckContainer {
                    share[CKShare.SystemFieldKey.title] = "Our Budget (Tides)" as CKRecordValue
                    continuation.resume(returning: Prepared(share: share, container: ckContainer))
                } else {
                    continuation.resume(throwing: error ?? CKError(.internalError))
                }
            }
        }
    }

    /// Whether this household is shared with anybody.
    static func isShared(_ household: Household, persistence: PersistenceController = .shared) -> Bool {
        ((try? persistence.container.fetchShares(matching: [household.objectID])[household.objectID]) ?? nil) != nil
    }

    // MARK: Accepting an invitation

    /// Called when the system hands Tide an invitation (the partner opened the link).
    nonisolated static func accept(_ metadata: CKShare.Metadata) {
        Task { @MainActor in
            let persistence = PersistenceController.shared
            if ICloudSync.activeThisLaunch, let store = persistence.sharedStore {
                persistence.container.acceptShareInvitations(from: [metadata], into: store) { _, error in
                    Task { @MainActor in
                        if let error {
                            SharingService.shared.message = "The invitation couldn't be accepted: \(error.localizedDescription)"
                        } else {
                            ICloudSync.becomeParticipant()
                            SharingService.shared.needsRestart = true
                        }
                    }
                }
            } else {
                // Sync is off on this device: keep the invitation, turn sync on
                // and accept it when Tide starts again.
                if let data = try? NSKeyedArchiver.archivedData(withRootObject: metadata, requiringSecureCoding: true) {
                    UserDefaults.standard.set(data, forKey: pendingKey)
                    ICloudSync.becomeParticipant()
                    SharingService.shared.needsRestart = true
                }
            }
        }
    }

    /// A partner's second device: the shared budget arrives through their
    /// iCloud without opening the invitation there. It becomes this device's
    /// budget, unless this device already has transactions of its own.
    static func adoptSharedBudget(persistence: PersistenceController = .shared) {
        guard !ICloudSync.isParticipant, let shared = persistence.sharedStore else { return }
        let budgets = NSFetchRequest<NSManagedObject>(entityName: "Household")
        budgets.affectedStores = [shared]
        guard persistence.viewContext.countAll(budgets) > 0 else { return }
        let own = NSFetchRequest<NSManagedObject>(entityName: "LedgerEntry")
        own.affectedStores = persistence.container.persistentStoreCoordinator.persistentStores.filter { $0 != shared }
        guard persistence.viewContext.countAll(own) == 0 else {
            SharingService.shared.message = "A budget shared with you arrived, but this device has transactions of its own, so Tides keeps showing them. Open the invitation link here to switch."
            return
        }
        ICloudSync.becomeParticipant()
        SharingService.shared.needsRestart = true
    }

    /// An invitation kept from a start without iCloud, accepted now.
    static func acceptPendingInvitation() {
        guard let data = UserDefaults.standard.data(forKey: pendingKey) else { return }
        UserDefaults.standard.removeObject(forKey: pendingKey)
        guard let metadata = try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKShare.Metadata.self, from: data) else { return }
        accept(metadata)
    }
}

#if os(iOS)
import SwiftUI

/// Apple's own sheet for inviting people and managing who has access.
struct CloudSharingView: UIViewControllerRepresentable {
    let prepared: SharingService.Prepared

    func makeUIViewController(context: Context) -> UICloudSharingController {
        let controller = UICloudSharingController(share: prepared.share, container: prepared.container)
        controller.availablePermissions = [.allowReadWrite, .allowPrivate]
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UICloudSharingController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UICloudSharingControllerDelegate {
        func itemTitle(for csc: UICloudSharingController) -> String? { "Our Budget (Tides)" }
        func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
            Task { @MainActor in SharingService.shared.message = "Sharing failed: \(error.localizedDescription)" }
        }
    }
}

/// Receives the invitation when the partner opens the link.
final class TideAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        NotificationPresenter.install()
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = TideSceneDelegate.self
        return configuration
    }
}

final class TideSceneDelegate: NSObject, UIWindowSceneDelegate {
    /// The invitation that started Tide arrives here, not below.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata { SharingService.accept(metadata) }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        SharingService.accept(cloudKitShareMetadata)
    }
}
#else
/// The Mac's sharing sheet and the receiving end of an invitation.
enum MacSharing {
    @MainActor
    static func present(_ prepared: SharingService.Prepared) {
        let provider = NSItemProvider()
        provider.registerCloudKitShare(prepared.share, container: prepared.container)
        NSSharingService(named: .cloudSharing)?.perform(withItems: [provider])
    }
}

final class TideMacDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationPresenter.install()
    }

    /// Here and not in a window: quitting from the menu bar with every window
    /// closed still saves to the sync folder.
    func applicationWillTerminate(_ notification: Notification) {
        MacWindows.primary?.syncWriteOnExit()
    }

    func application(_ application: NSApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        SharingService.accept(metadata)
    }
}
#endif
