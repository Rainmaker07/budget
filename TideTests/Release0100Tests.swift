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
        // Each result opens the page the setting is on.
        #expect(SettingsItem.search("cents").first?.page == .entry)
        #expect(SettingsItem.search("partner invite").first?.page == .icloud)
        #expect(SettingsGroup.allCases.map(\.title) == ["Budget", "Adding transactions", "Alerts",
                                                       "Privacy & security", "Appearance", "Data"])
        #expect(Set(SettingsItem.all.map(\.id)).count == SettingsItem.all.count)
    }

    // MARK: Recaps

    @Test func aMonthsRecapComesFromItsTransactions() {
        let (controller, context, household) = household()
        defer { _ = controller }
        let month = MonthKey(year: 2026, month: 5)
        for day in [2, 9, 16] { _ = entry(10, at: "Corner Cafe", on: month.date(ofDay: day), in: household, context) }
        _ = entry(70, at: "Sofa House", on: month.date(ofDay: 20), in: household, context)
        _ = entry(60, on: month.previous.date(ofDay: 5), in: household, context)
        context.saveReporting()
        let facts = RecapStore.facts(.month(month), household, context: context, now: month.next.next.firstDay())
        #expect(facts.spent == 100)
        #expect(facts.spentBefore == 60)
        #expect(facts.biggest?.name == "Sofa House")
        #expect(facts.places.first { $0.name == "Corner Cafe" }?.count == 3)
        #expect(facts.daysWithoutSpending == 27)
        #expect(facts.categories.reduce(Decimal(0)) { $0 + $1.amount } == 100)
        #expect(RecapStore.hasData(.year(2026), household, context: context))
        #expect(!RecapStore.hasData(.year(2019), household, context: context))
    }

    @Test func recapsAreAnnouncedOnTheFirstMorning() {
        func at(_ y: Int, _ m: Int, _ d: Int) -> Date {
            Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
        }
        #expect(NotificationService.recapsAhead(now: at(2026, 5, 10)).map(\.id) == ["tide.recap.2026-05"])
        let december = NotificationService.recapsAhead(now: at(2026, 12, 20))
        #expect(december.map(\.id) == ["tide.recap.2026-12", "tide.recap.2026"])
        #expect(december.allSatisfy { Calendar.current.component(.hour, from: $0.date) == 10 })
    }

    // MARK: Partner activity

    @Test func partnerNewsNamesOnlyOthers() {
        let (controller, context, household) = household()
        defer { _ = controller }
        let item = entry(10, at: "Corner Cafe", in: household, context)
        func change(_ who: String, _ verb: PartnerActivity.Verb, mine: Bool = false) -> PartnerActivity.Change {
            .init(id: item.objectID, date: .now, verb: verb, isMine: mine, who: who, title: "", detail: "", symbol: "")
        }
        #expect(PartnerActivity.summary([change("You", .added, mine: true)]) == nil)
        #expect(PartnerActivity.summary([change("Sam", .added), change("Sam", .added), change("Sam", .changed), change("You", .changed, mine: true)])
                == "Sam added 2 and changed 1")
        #expect(PartnerActivity.words(for: item)?.title == "Corner Cafe")
        let start = Date(timeIntervalSince1970: 0)
        #expect(PartnerActivity.verb(created: start, changed: start.addingTimeInterval(5)) == .added)
        #expect(PartnerActivity.verb(created: start, changed: start.addingTimeInterval(5000)) == .changed)
    }

    // MARK: Widgets

    @Test func widgetsLeaveOutPastBillsAndSurviveSaving() throws {
        let day = { (offset: Double) in Date.now.addingTimeInterval(offset * 86_400) }
        var snapshot = WidgetSnapshot.sample
        snapshot.bills = [.init(name: "Old", symbol: "", date: day(-2), amount: ""), .init(name: "Next", symbol: "", date: day(2), amount: "")]
        #expect(snapshot.bills(from: .now).map(\.name) == ["Next"])
        let copy = try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(copy.bills.count == 2 && copy.title == snapshot.title)
    }

    @Test func widgetsShowTheSameNumberAsHome() {
        let (controller, context, household) = household()
        defer { _ = controller }
        if let category = household.pickableCategories([.expense]).first {
            BudgetStore.setBudget(500, rollsOver: false, for: category, month: MonthKey(date: .now), context: context)
        }
        _ = entry(120, in: household, context)
        context.saveReporting()
        let model = AppModel(context: context)
        let widget = WidgetFeed.snapshot(model)
        #expect(widget.title == model.snapshot.summary.headlineTitle)
        if WidgetFeed.showsAmounts, !PrivacyMode.shared.isOn {
            #expect(widget.amount == model.money(model.snapshot.summary.headline).formatted(cents: false))
        }
        #expect(widget.spent != nil)
    }
}
