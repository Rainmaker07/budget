import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.9.0: speed. What's remembered must never be out of date.
@Suite("0.9.0")
@MainActor
struct Release090Tests {
    private func household() -> (PersistenceController, NSManagedObjectContext, Household) {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        return (controller, context, HouseholdBootstrap.ensureHousehold(in: context))
    }

    @Test func rememberedReportsFollowEveryChange() throws {
        let (controller, context, household) = household()
        defer { _ = controller }
        try context.save()
        let month = MonthKey(date: .now).interval()
        let before = ReportsStore.entries(household, context: context, in: month).count

        let entry = LedgerEntry(context: context)
        entry.kind = .expense
        entry.date = .now
        entry.baseAmount = 12
        entry.originalAmount = 12
        entry.household = household
        // Unsaved, then saved, then deleted: never an old answer.
        #expect(ReportsStore.entries(household, context: context, in: month).count == before + 1)
        try context.save()
        #expect(ReportsStore.entries(household, context: context, in: month).count == before + 1)
        #expect(ReportsStore.entries(household, context: context, in: month).count == before + 1)
        context.delete(entry)
        try context.save()
        #expect(ReportsStore.entries(household, context: context, in: month).count == before)
    }

    @Test func transactionsAreIndexedByDateFromVersion23() {
        func entry(_ model: NSManagedObjectModel) -> NSEntityDescription? { model.entitiesByName["LedgerEntry"] }
        #expect(entry(TideModel.shared)?.indexes.map(\.name) == ["byDate"])
        let old = TideModel.history.first { $0.versionIdentifiers.contains("22") }
        #expect(old != nil)
        #expect(old.flatMap(entry)?.indexes.isEmpty == true)
        // Different hashes, so an existing store is upgraded and gets the index.
        #expect(old.flatMap(entry)?.versionHash != entry(TideModel.shared)?.versionHash)
    }

    @Test func anImportLooksEachPlaceUpOnce() {
        let (controller, context, household) = household()
        defer { _ = controller }
        var places = PlaceStore.Lookup()
        let first = places.findOrCreate(named: "Corner Bakery", in: household, context: context)
        let again = places.findOrCreate(named: "corner bakery ", in: household, context: context)
        #expect(first != nil)
        #expect(first === again)
        #expect(places.findOrCreate(named: "  ", in: household, context: context) == nil)
        #expect(PlaceStore.all(in: household, context: context).count == 1)
    }

    @Test func backgroundBackupHoldsTheSameData() async throws {
        let (controller, context, household) = household()
        defer { _ = controller }
        household.name = "Ours"
        let here = try BackupService.read(try BackupService.makeBackup(context: context))
        let there = try BackupService.read(try await BackupService.makeBackupInBackground(context: context))
        #expect(SyncFolder.fingerprint(here) == SyncFolder.fingerprint(there))
    }

    @Test func longNetWorthChartsShowQuartersOrYears() {
        let start = MonthKey(year: 2020, month: 1)
        let six = (0..<72).map { start.adding(months: $0) }
        let quarters = NetWorthDetailView.barIndices(six, grouped: true)
        #expect(quarters.count == 24)
        #expect(quarters.last == 71)
        #expect(NetWorthDetailView.barIndices(six, grouped: false).count == 72)
        let twelve = (0..<150).map { start.adding(months: $0) }
        // Twelve Decembers and the newest month.
        #expect(NetWorthDetailView.barIndices(twelve, grouped: true).count == 13)
    }

    @Test func remembersUntilTheKeyChanges() {
        let memo = Memo()
        var runs = 0
        func value(_ key: String) -> Int {
            memo("slot", key) {
                runs += 1
                return runs
            }
        }
        #expect(value("a") == 1)
        #expect(value("a") == 1)
        #expect(value("b") == 2)
    }
}
