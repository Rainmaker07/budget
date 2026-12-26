import CoreData
import Foundation
import SwiftUI
import Testing
import TideKit
@testable import Tide

/// 0.10.0
@Suite("0.10.0")
@MainActor
struct Release0100Tests {
    private func household() -> (PersistenceController, NSManagedObjectContext, Household) {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        return (controller, context, HouseholdBootstrap.ensureHousehold(in: context))
    }

    private func entry(_ amount: Int, at place: String? = nil, on date: Date = .now, in household: Household,
                       _ context: NSManagedObjectContext) -> LedgerEntry {
        let entry = LedgerEntry(context: context)
        entry.kind = .expense
        entry.date = date
        entry.baseAmount = NSDecimalNumber(value: amount)
        entry.originalAmount = NSDecimalNumber(value: amount)
        entry.originalCurrency = household.currency.rawValue
        entry.household = household
        entry.category = household.pickableCategories([.expense]).first
        if let place { entry.place = PlaceStore.findOrCreate(named: place, in: household, context: context) }
        return entry
    }

    // MARK: Starting

    @Test func readingNeverCreatesABudget() throws {
        let controller = PersistenceController(inMemory: true)
        #expect(try HouseholdBootstrap.existing(in: controller.viewContext) == nil)
        let made = HouseholdBootstrap.create(in: controller.viewContext)
        #expect(try HouseholdBootstrap.existing(in: controller.viewContext) == made)
    }

    @Test func damagedFilesAreKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["Tide.sqlite", "Tide.sqlite-wal"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        try PersistenceController.moveAside([folder.appendingPathComponent("Tide.sqlite")])
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(left.count == 2)
        #expect(left.allSatisfy { $0.hasPrefix("Tide kept ") })
    }

    // MARK: Welcome

    @Test func theSetupStepsCanBeRepeated() {
        let (controller, context, household) = household()
        defer { _ = controller }
        WelcomeSetup.savePeople(name: "Alex", partner: "Sam", currency: .eur, household: household, context: context)
        WelcomeSetup.savePeople(name: "Alex", partner: "Robin", currency: .eur, household: household, context: context)
        #expect(household.memberList.map(\.displayName) == ["Alex", "Robin"])

        var drafts = WelcomeSetup.suggestedAccounts
        drafts[0].balance = 500
        drafts[3].isOn = true
        drafts[3].balance = 80
        WelcomeSetup.saveAccounts(&drafts, currency: .eur, household: household, context: context)
        WelcomeSetup.saveAccounts(&drafts, currency: .eur, household: household, context: context)
        #expect(household.accountList.count == 2)
        #expect(household.accountList.first { $0.kind == .current }?.opening == 500)
        #expect(household.accountList.first { $0.kind == .creditCard }?.opening == -80)

        drafts[3].isOn = false
        WelcomeSetup.saveAccounts(&drafts, currency: .eur, household: household, context: context)
        #expect(household.accountList.count == 1)
    }

    @Test func theSetupBudgetsAreMonthlyBudgets() {
        let (controller, context, household) = household()
        defer { _ = controller }
        var budgets = WelcomeSetup.suggestedBudgets(household)
        #expect(budgets.contains { $0.name == "Groceries" })
        budgets[0].amount = 900
        let month = MonthKey(date: .now)
        WelcomeSetup.saveBudgets(budgets, month: month, household: household, context: context)
        #expect(BudgetStore.budgets(for: month, in: household, context: context).map(\.value) == [900])
    }

    // MARK: Added twice

    @Test func recurringItemsAddedTwiceAreFoundNotRemoved() {
        let (controller, context, household) = household()
        defer { _ = controller }
        let rule = RecurringRule(context: context)
        rule.id = UUID()
        rule.kind = .expense
        rule.name = "Rent"
        rule.household = household
        let first = entry(900, in: household, context)
        let second = entry(900, in: household, context)
        first.recurringRule = rule
        second.recurringRule = rule
        let found = RecurringStore.doubled(in: household, context: context)
        #expect(found.count == 1)
        #expect(Set(found.first?.entries ?? []) == [first, second])
        #expect(!first.isDeleted && !second.isDeleted)
        if let id = found.first?.id {
            DataCheck.ignored.insert(id)
            #expect(RecurringStore.doubled(in: household, context: context).isEmpty)
            DataCheck.ignored.remove(id)
        }
    }

    // MARK: Adding

    @Test func addAgainOffersRepeatedPurchases() {
        let (controller, context, household) = household()
        defer { _ = controller }
        for days in 1...3 { _ = entry(3, at: "Corner Cafe", on: .now.addingTimeInterval(Double(-days) * 86_400), in: household, context) }
        _ = entry(400, at: "Sofa House", on: .now.addingTimeInterval(-86_400), in: household, context)
        let offered = AddAgainRow.candidates(household, context: context)
        #expect(offered.count == 1)
        #expect(offered.first?.placeName == "Corner Cafe")
    }

    // MARK: Settings

    @Test func settingsAreFoundByNameAndByOtherWords() {
        #expect(SettingsItem.search("hide").contains { $0.title == "Hide amounts" })
        #expect(SettingsItem.search("spotlight").map(\.title) == ["Find in system search"])
        #expect(SettingsItem.search("partner").contains { $0.title == "iCloud sync" })
        #expect(SettingsItem.search("   ").isEmpty)
        #expect(SettingsItem.search("xyzzy").isEmpty)
        #expect(Set(SettingsItem.all.map(\.id)).count == SettingsItem.all.count)
    }
}
