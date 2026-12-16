import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.8.0: iCloud sync (switched off by default; CloudKit itself can't be
/// exercised without an iCloud account, so these cover the switches).
@Suite("0.8.0", .serialized)
@MainActor
struct Release080Tests {
    @Test func syncIsOffByDefaultAndTheStoreHasNoCloudOptions() {
        UserDefaults.standard.removeObject(forKey: "sync.icloud")
        #expect(!ICloudSync.isOn)
        let controller = PersistenceController(inMemory: true)
        #expect(controller.container.persistentStoreDescriptions.first?.cloudKitContainerOptions == nil)
    }

    @Test func aFreshDeviceDoesNotWaitWhenSyncIsOff() {
        UserDefaults.standard.removeObject(forKey: "sync.icloud")
        let controller = PersistenceController(inMemory: true)
        let started = Date()
        let household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
        #expect(Date().timeIntervalSince(started) < 5)
        #expect(household.name == "Our Budget")
    }

    @Test func householdsAreCounted() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        #expect(ICloudSync.householdCount(context) == 0)
        _ = HouseholdBootstrap.ensureHousehold(in: context)
        #expect(ICloudSync.householdCount(context) == 1)
        let second = Household(context: context)
        second.name = "Other"
        try? context.save()
        #expect(ICloudSync.householdCount(context) == 2)
    }

    @Test func theContainerIDMatchesTheEntitlements() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Config/Tide.entitlements")
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains(ICloudSync.containerID))
        #expect(text.contains("CloudKit"))
        let mac = try String(contentsOf: url.deletingLastPathComponent().appendingPathComponent("TideMac.entitlements"), encoding: .utf8)
        #expect(mac.contains(ICloudSync.containerID))
        #expect(mac.contains("com.apple.developer.aps-environment"))
    }
}
