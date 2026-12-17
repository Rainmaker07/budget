import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.8.4: sharing the budget with a partner (CloudKit itself can't run in
/// tests; these cover the switches and the stores).
@Suite("0.8.4", .serialized)
@MainActor
struct Release084Tests {
    private func reset() {
        ICloudSync.set(false)
        UserDefaults.standard.removeObject(forKey: "sync.pendingShare")
    }

    @Test func aDeviceIsNotAPartnerByDefault() {
        reset()
        #expect(!ICloudSync.isParticipant)
        #expect(!ICloudSync.isOn)
    }

    @Test func acceptingAnInvitationTurnsSyncOnAndMarksThePartner() {
        reset()
        ICloudSync.becomeParticipant()
        #expect(ICloudSync.isParticipant)
        #expect(ICloudSync.isOn)
        ICloudSync.set(false)
        #expect(!ICloudSync.isParticipant)
        #expect(!ICloudSync.isOn)
    }

    @Test func theLocalStoreHasNoSharedStoreWithoutSync() {
        reset()
        let controller = PersistenceController(inMemory: true)
        #expect(controller.sharedStore == nil)
        #expect(controller.container.persistentStoreDescriptions.count == 1)
    }

    @Test func noPendingInvitationMeansNothingHappens() {
        reset()
        SharingService.acceptPendingInvitation()
        #expect(!SharingService.shared.needsRestart)
    }
}
