import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.5.8: verified transactions and income by month.
@Suite("0.5.8")
@MainActor
struct Release058Tests {
    private func makeEntry(_ context: NSManagedObjectContext, household: Household, amount: Decimal = 10) -> LedgerEntry {
        let entry = LedgerEntry(context: context)
        entry.kind = .expense
        entry.date = .now
        entry.baseAmount = amount.number
        entry.originalAmount = amount.number
        entry.originalCurrency = "EUR"
        entry.household = household
        try? context.save()
        return entry
    }

    @Test func schemaVersion15AddsVerified() {
        #expect(TideModel.currentVersion >= 15)
        let entry = TideModel.shared.entitiesByName["LedgerEntry"]
        #expect(entry?.attributesByName["verified"] != nil)
        #expect(entry?.attributesByName["verifiedAt"]?.isOptional == true)
        let v14 = TideModel.history.first { $0.versionIdentifiers == ["14"] }
        #expect(v14?.entitiesByName["LedgerEntry"]?.attributesByName["verified"] == nil)
    }

    @Test func verifyingSetsAndClearsTheDate() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        let entry = makeEntry(context, household: household)
        #expect(!entry.verified)
        entry.setVerified(true)
        try? context.save()
        #expect(entry.verified && entry.verifiedAt != nil)
        entry.setVerified(false)
        try? context.save()
        #expect(!entry.verified && entry.verifiedAt == nil)
    }

    @Test func changingTheAmountClearsVerification() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        let entry = makeEntry(context, household: household)
        entry.setVerified(true)
        try? context.save()
        entry.note = "lunch"
        try? context.save()
        #expect(entry.verified) // notes keep it
        entry.baseAmount = Decimal(10).number // same value again
        try? context.save()
        #expect(entry.verified)
        entry.baseAmount = Decimal(12).number
        try? context.save()
        #expect(!entry.verified && entry.verifiedAt == nil)
    }

    @Test func upcomingIncomeCountsOnlyIncome() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        let month = MonthKey(date: .now)
        #expect(RecurringStore.upcomingIncome(in: month, household: household, context: context) == 0)
    }
}
