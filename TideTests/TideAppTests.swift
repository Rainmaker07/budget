import CoreData
import Foundation
import Testing
import TideKit
import UIKit
@testable import Tide

/// An in-memory household with the starter categories.
@MainActor
private struct Fixture {
    let controller = PersistenceController(inMemory: true)
    var context: NSManagedObjectContext { controller.viewContext }
    let household: Household

    init() {
        household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
    }

    func category(_ name: String) -> BudgetCategory {
        household.categoryList.first { $0.name == name }!
    }

    @discardableResult
    func entry(_ amount: Decimal, place: String? = nil, category: String, kind: EntryKind = .expense,
               date: Date = .now) -> LedgerEntry {
        let entry = LedgerEntry(context: context)
        entry.kind = kind
        entry.date = date
        entry.baseAmount = amount.number
        entry.originalAmount = amount.number
        entry.category = self.category(category)
        entry.household = household
        if let place {
            entry.place = PlaceStore.findOrCreate(named: place, in: household, context: context)
            entry.payee = entry.place?.name
        }
        try? context.save()
        return entry
    }
}

@Suite("Store migration")
@MainActor
struct MigrationTests {
    @Test func upgradesVersion1StoreAndLinksPlaces() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Tide.sqlite")

        // Write a store the way Tide 0.1.0 did.
        let version1 = try #require(TideModel.history.last)
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: version1)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url,
                                           options: StoreMigrator.storeOptions)
        let oldContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        oldContext.persistentStoreCoordinator = coordinator
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: oldContext)
        household.setValue("Old budget", forKey: "name")
        for payee in ["Rewe", "REWE ", "Bakery"] {
            let entry = NSEntityDescription.insertNewObject(forEntityName: "LedgerEntry", into: oldContext)
            entry.setValue(payee, forKey: "payee")
            entry.setValue(NSDecimalNumber(string: "12.50"), forKey: "baseAmount")
            entry.setValue(Date.now, forKey: "date")
            entry.setValue(household, forKey: "household")
        }
        try oldContext.save()
        for store in coordinator.persistentStores { try coordinator.remove(store) }

        #expect(try StoreMigrator.migrateIfNeeded(storeAt: url))
        #expect(try StoreMigrator.migrateIfNeeded(storeAt: url) == false)

        let controller = PersistenceController(storeURL: url)
        let context = controller.viewContext
        let households = try context.fetch(NSFetchRequest<Household>(entityName: "Household"))
        #expect(households.count == 1)
        #expect(households.first?.name == "Old budget")

        PlaceStore.backfill(households[0], context: context)
        let places = PlaceStore.all(in: households[0], context: context)
        #expect(Set(places.map(\.displayName)) == ["Rewe", "Bakery"])
        let rewe = try #require(places.first { $0.displayName == "Rewe" })
        #expect(rewe.entryList.count == 2)

        // Close the store before the temporary folder is deleted.
        let storeCoordinator = controller.container.persistentStoreCoordinator
        for store in storeCoordinator.persistentStores { try storeCoordinator.remove(store) }
    }
}

@Suite("Store migration v2")
@MainActor
struct MigrationV2Tests {
    @Test func upgradesVersion2StoreKeepingPlaces() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Tide.sqlite")

        let version2 = try #require(TideModel.history.first { $0.entitiesByName["Place"] != nil && $0.entitiesByName["RecurringRule"] == nil })
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: version2)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url,
                                           options: StoreMigrator.storeOptions)
        let oldContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        oldContext.persistentStoreCoordinator = coordinator
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: oldContext)
        let place = NSEntityDescription.insertNewObject(forEntityName: "Place", into: oldContext)
        place.setValue("Rewe", forKey: "name")
        place.setValue(household, forKey: "household")
        let goal = NSEntityDescription.insertNewObject(forEntityName: "SavingsGoal", into: oldContext)
        goal.setValue("Trip", forKey: "name")
        goal.setValue(household, forKey: "household")
        try oldContext.save()
        for store in coordinator.persistentStores { try coordinator.remove(store) }

        #expect(try StoreMigrator.migrateIfNeeded(storeAt: url))
        let controller = PersistenceController(storeURL: url)
        let context = controller.viewContext
        let places = try context.fetch(NSFetchRequest<Place>(entityName: "Place"))
        #expect(places.first?.name == "Rewe")
        let goals = try context.fetch(NSFetchRequest<SavingsGoal>(entityName: "SavingsGoal"))
        #expect(goals.first?.targetMonths == 0)
        #expect(try context.fetch(NSFetchRequest<RecurringRule>(entityName: "RecurringRule")).isEmpty)

        let storeCoordinator = controller.container.persistentStoreCoordinator
        for store in storeCoordinator.persistentStores { try storeCoordinator.remove(store) }
    }
}

@Suite("Categories")
@MainActor
struct CategoryTests {
    @Test func createsSubcategoryWithParentColorAndOrder() {
        let f = Fixture()
        let food = f.category("Food")
        let sub = CategoryStore.create(name: "  Bakery ", kind: .expense, icon: "birthday.cake.fill", colorName: "blue",
                                       parent: food, household: f.household, context: f.context)
        #expect(sub.name == "Bakery")
        #expect(sub.colorName == food.colorName)
        #expect(food.childList.last == sub)
    }

    @Test func movesSubcategoryToAnotherCategory() {
        let f = Fixture()
        let coffee = f.category("Coffee & snacks")
        let fun = f.category("Fun")
        f.entry(4, category: "Coffee & snacks")
        CategoryStore.move(coffee, to: fun, context: f.context)
        #expect(coffee.parent == fun)
        #expect(coffee.colorName == fun.colorName)
        #expect(CategoryStore.transactionCount(fun) == 1)
    }

    @Test func deletingMovesTransactionsFirst() {
        let f = Fixture()
        let food = f.category("Food")
        let groceries = f.category("Groceries")
        let entry = f.entry(30, category: "Restaurants")
        let target = f.category("Going out")
        #expect(!CategoryStore.reassignTargets(for: food).contains(groceries))
        CategoryStore.delete(food, movingTransactionsTo: target, context: f.context)
        #expect(entry.category == target)
        #expect(groceries.isDeleted || groceries.managedObjectContext == nil)
        #expect(!f.household.topCategories(.expense).contains { $0.name == "Food" })
    }

    @Test func hiddenCategoriesLeavePickersButKeepHistory() {
        let f = Fixture()
        let coffee = f.category("Coffee & snacks")
        f.entry(5, category: "Coffee & snacks")
        CategoryStore.setHidden(true, coffee, context: f.context)
        #expect(!f.household.pickableCategories([.expense]).contains(coffee))
        let snapshot = MonthSnapshot.build(for: MonthKey(date: .now), household: f.household, context: f.context)
        #expect(snapshot.summary.expenseSpent == 5)
    }

    @Test func reorderSavesSortOrder() {
        let f = Fixture()
        var tops = f.household.topCategories(.expense)
        let first = tops.removeFirst()
        tops.append(first)
        CategoryStore.applyOrder(tops, context: f.context)
        #expect(f.household.topCategories(.expense).last == first)
    }
}

@Suite("Places")
@MainActor
struct PlaceTests {
    @Test func matchesNamesIgnoringCase() {
        let f = Fixture()
        let a = PlaceStore.findOrCreate(named: "Rewe", in: f.household, context: f.context)
        let b = PlaceStore.findOrCreate(named: " rewe ", in: f.household, context: f.context)
        #expect(a == b)
        #expect(PlaceStore.findOrCreate(named: "   ", in: f.household, context: f.context) == nil)
    }

    @Test func remembersUsualCategory() {
        let f = Fixture()
        f.entry(20, place: "Rewe", category: "Restaurants", date: .now.addingTimeInterval(-86_400))
        f.entry(40, place: "Rewe", category: "Groceries")
        let rewe = try! #require(PlaceStore.find(named: "Rewe", in: f.household, context: f.context))
        #expect(PlaceStore.usualCategory(for: rewe, kind: .expense)?.name == "Groceries")
        #expect(PlaceStore.usualCategory(for: rewe, kind: .income) == nil)
    }

    @Test func totalsPerPlace() {
        let f = Fixture()
        f.entry(20, place: "Rewe", category: "Groceries")
        f.entry(40, place: "Rewe", category: "Groceries")
        f.entry(5, place: "Rewe", category: "Refunds", kind: .income)
        let rewe = try! #require(PlaceStore.find(named: "Rewe", in: f.household, context: f.context))
        let stats = PlaceStore.stats(for: rewe, period: .month)
        #expect(stats.total == 55)
        #expect(stats.visits == 3)
    }

    @Test func renameCollisionOffersMerge() {
        let f = Fixture()
        f.entry(10, place: "REWE City", category: "Groceries")
        f.entry(20, place: "Rewe", category: "Groceries")
        let city = try! #require(PlaceStore.find(named: "REWE City", in: f.household, context: f.context))
        let rewe = try! #require(PlaceStore.find(named: "Rewe", in: f.household, context: f.context))
        #expect(PlaceStore.rename(city, to: "rewe", context: f.context) == rewe)
        PlaceStore.merge(city, into: rewe, context: f.context)
        #expect(rewe.entryList.count == 2)
        #expect(PlaceStore.all(in: f.household, context: f.context).count == 1)
    }

    @Test func renameUpdatesEntries() {
        let f = Fixture()
        let entry = f.entry(10, place: "Edka", category: "Groceries")
        let place = try! #require(entry.place)
        #expect(PlaceStore.rename(place, to: "Edeka", context: f.context) == nil)
        #expect(entry.title == "Edeka")
        #expect(entry.payee == "Edeka")
    }
}

@Suite("Budget summary")
@MainActor
struct SummaryTests {
    @Test func noBudgetsIsCalm() {
        let f = Fixture()
        f.entry(80, category: "Groceries")
        let snapshot = MonthSnapshot.build(for: MonthKey(date: .now), household: f.household, context: f.context)
        #expect(snapshot.summary.health == .calm)
        #expect(snapshot.summary.headlineTitle == "Spent this month")
        #expect(snapshot.summary.headline == 80)
    }
}

@Suite("Budgets")
@MainActor
struct BudgetTests {
    let month = MonthKey(date: .now)

    @Test func setCopyAndMove() {
        let f = Fixture()
        let groceries = f.category("Groceries")
        let dining = f.category("Restaurants")
        BudgetStore.setBudget(400, rollsOver: false, for: groceries, month: month.previous, context: f.context)
        BudgetStore.setBudget(150, rollsOver: true, for: dining, month: month.previous, context: f.context)
        #expect(BudgetStore.copyPreviousMonth(into: month, household: f.household, context: f.context) == 2)
        #expect(BudgetStore.copyPreviousMonth(into: month, household: f.household, context: f.context) == 0)
        #expect(BudgetStore.budget(for: dining, month: month, context: f.context)?.rollsOver == true)

        BudgetStore.move(50, from: groceries, to: dining, month: month, context: f.context)
        #expect(BudgetStore.budget(for: groceries, month: month, context: f.context)?.value == 350)
        #expect(BudgetStore.budget(for: dining, month: month, context: f.context)?.value == 200)

        BudgetStore.setBudget(0, rollsOver: false, for: groceries, month: month, context: f.context)
        #expect(BudgetStore.budget(for: groceries, month: month, context: f.context) == nil)
    }

    @Test func rolloverCarriesIntoThisMonth() {
        let f = Fixture()
        let dining = f.category("Restaurants")
        BudgetStore.setBudget(150, rollsOver: true, for: dining, month: month.previous, context: f.context)
        BudgetStore.setBudget(150, rollsOver: true, for: dining, month: month, context: f.context)
        f.entry(100, category: "Restaurants", date: month.previous.firstDay().addingTimeInterval(86_400 * 3))
        let snapshot = MonthSnapshot.build(for: month, household: f.household, context: f.context)
        let line = snapshot.lines[dining.objectID]
        #expect(line?.carryover == 50)
        #expect(line?.available == 200)
    }

    @Test func everyEuroCarriesUnassignedIncome() {
        let f = Fixture()
        f.household.budgetMode = .everyDollar
        f.entry(3000, category: "Salary", kind: .income, date: month.previous.firstDay().addingTimeInterval(3600))
        BudgetStore.setBudget(2500, rollsOver: false, for: f.category("Rent"), month: month.previous, context: f.context)
        BudgetStore.setBudget(300, rollsOver: false, for: f.category("Groceries"), month: month, context: f.context)
        let snapshot = MonthSnapshot.build(for: month, household: f.household, context: f.context)
        #expect(snapshot.summary.headline == 200) // 3000 - 2500 carried in, 300 assigned this month, no income yet
    }

    @Test func averagesFromHistory() {
        let f = Fixture()
        f.entry(90, category: "Groceries", date: month.adding(months: -1).firstDay().addingTimeInterval(3600))
        f.entry(120, category: "Groceries", date: month.adding(months: -2).firstDay().addingTimeInterval(3600))
        #expect(BudgetStore.fillWithAverages(month, household: f.household, context: f.context) == 1)
        #expect(BudgetStore.budget(for: f.category("Groceries"), month: month, context: f.context)?.value == 105) // two months of records, not three
    }
}

@Suite("Recurring")
@MainActor
struct RecurringTests {
    private func rule(_ f: Fixture, start: Date, autoPost: Bool, cadence: Cadence = .weekly) -> RecurringRule {
        let rule = RecurringRule(context: f.context)
        rule.name = "Cleaning"
        rule.kind = .expense
        rule.amount = Decimal(45).number
        rule.cadence = cadence
        rule.interval = 1
        rule.startDate = start
        rule.autoPost = autoPost
        rule.category = f.category("Household")
        rule.household = f.household
        try? f.context.save()
        return rule
    }

    @Test func postsDueOccurrencesOnce() {
        let f = Fixture()
        let now = Date.now
        let created = rule(f, start: now.addingTimeInterval(-15 * 86_400), autoPost: true)
        #expect(RecurringStore.postDue(in: f.household, context: f.context, now: now) == 3) // -15, -8, -1 days
        #expect(RecurringStore.postDue(in: f.household, context: f.context, now: now) == 0)
        #expect((created.entries as? Set<LedgerEntry>)?.count == 3)
        #expect(created.nextDate.map { $0 > now } == true)
    }

    @Test func confirmationFlow() {
        let f = Fixture()
        let now = Date.now
        _ = rule(f, start: now.addingTimeInterval(-86_400), autoPost: false)
        RecurringStore.postDue(in: f.household, context: f.context, now: now)
        let pending = RecurringStore.pending(in: f.household, context: f.context)
        #expect(pending.count == 1)
        let before = MonthSnapshot.build(for: MonthKey(date: now), household: f.household, context: f.context)
        #expect(before.summary.expenseSpent == 0)
        RecurringStore.confirm(pending[0], context: f.context)
        #expect(RecurringStore.pending(in: f.household, context: f.context).isEmpty)
    }

    @Test func upcomingCountsFutureOccurrencesThisMonth() {
        let f = Fixture()
        let calendar = Calendar.current
        let month = MonthKey(date: .now)
        let first = month.firstDay()
        let now = calendar.date(byAdding: .hour, value: 12, to: first)! // the 1st, midday
        let monthly = rule(f, start: calendar.date(byAdding: .day, value: 14, to: first)!, autoPost: true, cadence: .monthly)
        monthly.amount = Decimal(100).number
        #expect(RecurringStore.upcomingExpenses(in: month, household: f.household, context: f.context, now: now) == 100)
    }
}

@Suite("Migration v3 → v4")
@MainActor
struct MigrationV3Tests {
    @Test func upgradesVersion3Store() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Tide.sqlite")

        let version3 = try #require(TideModel.history.first { $0.entitiesByName["RecurringRule"] != nil && $0.entitiesByName["EntrySplit"] == nil })
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: version3)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url,
                                           options: StoreMigrator.storeOptions)
        let oldContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        oldContext.persistentStoreCoordinator = coordinator
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: oldContext)
        let entry = NSEntityDescription.insertNewObject(forEntityName: "LedgerEntry", into: oldContext)
        entry.setValue(household, forKey: "household")
        entry.setValue(NSDecimalNumber(string: "9.99"), forKey: "baseAmount")
        try oldContext.save()
        for store in coordinator.persistentStores { try coordinator.remove(store) }

        #expect(try StoreMigrator.migrateIfNeeded(storeAt: url))
        let controller = PersistenceController(storeURL: url)
        let migrated = try controller.viewContext.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))
        #expect(migrated.count == 1)
        #expect(migrated.first?.isSplit == false)
        #expect(migrated.first?.household?.home == "DE")
        let storeCoordinator = controller.container.persistentStoreCoordinator
        for store in storeCoordinator.persistentStores { try storeCoordinator.remove(store) }
    }
}

@Suite("Accounts")
@MainActor
struct AccountTests {
    private func account(_ f: Fixture, _ name: String, _ kind: AccountKind, opening: Decimal = 0, rate: Decimal = 0) -> Account {
        let account = Account(context: f.context)
        account.name = name
        account.kind = kind
        account.openingBalance = opening.number
        account.interestRate = rate.number
        account.household = f.household
        try? f.context.save()
        return account
    }

    @Test func debitCardSpendsFromItsAccount() {
        let f = Fixture()
        let current = account(f, "Giro", .current, opening: 1000)
        let card = account(f, "Debit", .debitCard)
        card.parentAccount = current
        let entry = f.entry(40, category: "Groceries")
        entry.account = card
        let salary = f.entry(500, category: "Freelance", kind: .income)
        salary.account = current
        #expect(AccountStore.balance(of: current) == 1460)
        #expect(AccountStore.balance(of: card) == 1460) // a debit card shows its account's balance
    }

    @Test func debtPaymentReducesByPrincipal() {
        let f = Fixture()
        let current = account(f, "Giro", .current, opening: 2000)
        let loan = account(f, "Loan", .loan, opening: -8600, rate: Decimal(string: "5.4")!)
        let payment = f.entry(280, category: "Car loan", kind: .transfer)
        payment.account = current
        payment.toAccount = loan
        AccountStore.splitDebtPayment(payment)
        #expect(payment.interestAmount?.decimalValue == Decimal(string: "38.70"))
        #expect(AccountStore.balance(of: loan) == Decimal(string: "-8358.70"))
        #expect(AccountStore.balance(of: current) == 1720)
        let worth = AccountStore.netWorth(f.household)
        #expect(worth.debts == Decimal(string: "8358.70"))
    }

    @Test func checkInOverridesCalculatedBalance() {
        let f = Fixture()
        let current = account(f, "Giro", .current, opening: 100)
        let lastMonth = MonthKey(date: .now).previous
        let early = f.entry(30, category: "Groceries", date: lastMonth.firstDay().addingTimeInterval(86_400))
        early.account = current
        AccountStore.confirm(500, for: current, month: lastMonth, context: f.context)
        let recent = f.entry(20, category: "Groceries")
        recent.account = current
        #expect(AccountStore.balance(of: current) == 480)
    }

    @Test func splitPartsCountInTheirCategories() {
        let f = Fixture()
        let entry = f.entry(120, place: "Rewe", category: "Groceries")
        for (index, part) in [("Groceries", Decimal(85)), ("Household", Decimal(25)), ("Pharmacy", Decimal(10))].enumerated() {
            let split = EntrySplit(context: f.context)
            split.category = f.category(part.0)
            split.amount = part.1.number
            split.sortOrder = Int16(index)
            split.entry = entry
        }
        try? f.context.save()
        let snapshot = MonthSnapshot.build(for: MonthKey(date: .now), household: f.household, context: f.context)
        #expect(snapshot.lines[f.category("Groceries").objectID]?.actual == 85)
        #expect(snapshot.lines[f.category("Pharmacy").objectID]?.actual == 10)
        #expect(snapshot.summary.expenseSpent == 120)
        #expect(CategoryStore.transactionCount(f.category("Household")) == 1)
    }
}

@Suite("Backup & CSV")
@MainActor
struct BackupTests {
    @Test func backupRoundTripAndMerge() throws {
        let f = Fixture()
        f.entry(12, place: "Rewe", category: "Groceries")
        f.entry(30, place: "Cinema", category: "Going out")
        let data = try BackupService.makeBackup(context: f.context)
        let root = try BackupService.read(data)
        #expect(BackupService.summary(of: root).transactions == 2)

        let other = Fixture()
        try BackupService.restore(root, mode: .replace, context: other.context)
        let restored = try other.context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))
        #expect(restored.count == 2)
        #expect(Set(restored.compactMap(\.placeName)) == ["Rewe", "Cinema"])
        let check1 = restored.allSatisfy { $0.category != nil && $0.household != nil }
        #expect(check1)

        // Merging the same backup again adds nothing new.
        #expect(try BackupService.restore(root, mode: .merge, context: other.context) == 0)

        // Merging into a different household combines categories by name.
        let third = Fixture()
        let categoriesBefore = third.household.categoryList.count
        try BackupService.restore(root, mode: .merge, context: third.context)
        #expect(third.household.categoryList.count == categoriesBefore)
        let merged = try third.context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))
        #expect(merged.count == 2)
        let check2 = merged.allSatisfy { $0.household == third.household }
        #expect(check2)
    }

    @Test func rejectsOtherFiles() {
        #expect(throws: BackupService.BackupError.self) { try BackupService.read(Data("{}".utf8)) }
    }

    @Test func csvExportImportSkipsDuplicates() throws {
        let f = Fixture()
        f.entry(12, place: "Rewe", category: "Groceries")
        let csv = CSVService.export(f.household, context: f.context)
        let table = try #require(CSVTable.parse(csv))
        #expect(CSVService.isTideExport(table))
        let rows = CSVService.rows(table, mapping: CSVService.guessMapping(table), household: f.household, context: f.context)
        #expect(rows.count == 1)
        #expect(rows.first?.isDuplicate == true)
    }

    @Test func bankCSVWithGermanFormats() throws {
        let f = Fixture()
        let table = try #require(CSVTable.parse("Buchungstag;Empfänger;Betrag\n02.06.2026;REWE Markt;-44,39\n03.06.2026;Arbeitgeber GmbH;2.500,00\n"))
        let mapping = CSVService.guessMapping(table)
        #expect(mapping.isComplete)
        let rows = CSVService.rows(table, mapping: mapping, household: f.household, context: f.context)
        #expect(rows.map(\.amount) == [Decimal(string: "44.39")!, 2500])
        #expect(rows.map(\.kind) == [.expense, .income])
        #expect(CSVService.importRows(rows, into: nil, household: f.household, context: f.context) == 2)
        let again = CSVService.rows(table, mapping: mapping, household: f.household, context: f.context)
        let check3 = again.allSatisfy(\.isDuplicate)
        #expect(check3)
    }
}

@Suite("Remembered date")
struct RememberedDateTests {
    @Test func remembersForAFewMinutes() {
        let defaults = UserDefaults.standard
        let old = defaults.object(forKey: "settings.rememberDateMinutes")
        defer { defaults.set(old, forKey: "settings.rememberDateMinutes") }
        defaults.set(5, forKey: "settings.rememberDateMinutes")
        let now = Date.now
        let june = Calendar.current.date(byAdding: .day, value: -20, to: now)!
        AppSettings.rememberDate(june, now: now)
        #expect(AppSettings.startDate(now: now.addingTimeInterval(60)).date == june)
        #expect(AppSettings.startDate(now: now.addingTimeInterval(60)).remembered)
        #expect(AppSettings.startDate(now: now.addingTimeInterval(6 * 60)).remembered == false)
    }
}

@Suite("Migration v4 → v5")
@MainActor
struct MigrationV4Tests {
    @Test func upgradesVersion4Store() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Tide.sqlite")

        let version4 = try #require(TideModel.history.first { $0.entitiesByName["EntrySplit"] != nil && $0.entitiesByName["Holding"] == nil })
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: version4)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url,
                                           options: StoreMigrator.storeOptions)
        let oldContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        oldContext.persistentStoreCoordinator = coordinator
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: oldContext)
        let account = NSEntityDescription.insertNewObject(forEntityName: "Account", into: oldContext)
        account.setValue("ETFs", forKey: "name")
        account.setValue("investment", forKey: "kindRaw")
        account.setValue(household, forKey: "household")
        try oldContext.save()
        for store in coordinator.persistentStores { try coordinator.remove(store) }

        #expect(try StoreMigrator.migrateIfNeeded(storeAt: url))
        let controller = PersistenceController(storeURL: url)
        let accounts = try controller.viewContext.fetch(NSFetchRequest<Account>(entityName: "Account"))
        #expect(accounts.first?.owner == nil)
        #expect(accounts.first?.ownerLabel == "Joint")
        #expect(accounts.first?.holdingList.isEmpty == true)
        let storeCoordinator = controller.container.persistentStoreCoordinator
        for store in storeCoordinator.persistentStores { try storeCoordinator.remove(store) }
    }
}

@Suite("Investments")
@MainActor
struct InvestmentTests {
    let csv = """
    Action,Time (UTC),ISIN,Ticker,Name,Notes,ID,No. of shares,Price / share,Currency (Price / share),Exchange rate,Gross Total,Currency (Gross Total),Taxes,Currency (Taxes),Net Total,Currency (Net Total)
    Deposit,2026-01-02 08:00:00+00:00,,,,,DEP1,,,,,100.00,"EUR",,,,
    Market buy,2026-01-02 13:25:52+00:00,IE00TEST0001,AAAA,"Example World (Dist)",,EOF1,0.5000000000,100.0000000000,EUR,1.00000000,50.00,"EUR",,,,
    Market buy,2026-01-03 13:25:52+00:00,IE00TEST0002,BBBB,"Example Markets (Dist)",,EOF2,1.0000000000,20.0000000000,EUR,1.00000000,20.00,"EUR",,,,
    Dividend (Dividend),2026-03-25 06:00:00+00:00,IE00TEST0001,AAAA,"Example World (Dist)",,DIV1,0.5000000000,0.5000000000,USD,0.92,0.30,"EUR",0.05,"EUR",0.25,"EUR"
    """

    private func investmentAccount(_ f: Fixture) -> Account {
        let account = Account(context: f.context)
        account.name = "Trading 212"
        account.kind = .investment
        account.household = f.household
        try? f.context.save()
        return account
    }

    @Test func importsTrading212AndValuesPortfolio() throws {
        let f = Fixture()
        let account = investmentAccount(f)
        let table = try #require(CSVTable.parse(csv))
        let plan = InvestmentStore.plan(table, into: account, context: f.context)
        #expect(plan.importable == 4)
        #expect(plan.newHoldings.count == 2)
        #expect(InvestmentStore.importTrading212(plan, into: account, household: f.household, context: f.context) == 4)

        let holdings = account.holdingList
        #expect(holdings.count == 2)
        let world = try #require(holdings.first { $0.isin == "IE00TEST0001" })
        #expect(world.symbol == "AAAA.XETRA")
        #expect(world.dividends == Decimal(string: "0.25"))
        InvestmentStore.setManualPrice(120, for: world, context: f.context)

        // Cash: 100 deposit + 0.25 dividend − 70 bought; holdings: 0.5 × 120 + 1 × 20 (last trade price).
        #expect(AccountStore.balance(of: account) == Decimal(string: "110.25"))
        let summary = InvestmentStore.summary(holdings)
        #expect(summary.value == 80)
        #expect(summary.netInvested == 70)
        #expect(summary.unrealized == 10)

        // Importing the same file again adds nothing.
        let again = InvestmentStore.plan(table, into: account, context: f.context)
        #expect(again.importable == 0)
        #expect(AccountStore.pendingCheckIns(f.household).contains(account) == false)
    }

    @Test func tradesUpdatePosition() {
        let f = Fixture()
        let account = investmentAccount(f)
        let holding = Holding(context: f.context)
        holding.name = "Test"
        holding.account = account
        InvestmentStore.addTrade(.buy, quantity: 10, price: 10, fees: 1, date: .now.addingTimeInterval(-86_400), holding: holding, context: f.context)
        InvestmentStore.addTrade(.sell, quantity: 5, price: 12, fees: 1, date: .now, holding: holding, context: f.context)
        let position = holding.position
        #expect(position.quantity == 5)
        #expect(position.realizedGain == Decimal(string: "8.5")) // 59 − (101 × 5/10)
    }
}

@Suite("Logos & owners")
@MainActor
struct LogoAndOwnerTests {
    @Test func ownLogoBeatsAutomaticLogo() {
        let f = Fixture()
        let place = PlaceStore.findOrCreate(named: "Rewe", in: f.household, context: f.context)!
        place.autoLogoData = Data([1, 2, 3])
        #expect(LogoAppearance(place: place).autoImageData != nil)
        place.autoLogoDisabled = true
        #expect(LogoAppearance(place: place).autoImageData == nil)
        #expect(LogoService.cleanDomain("https://www.KoRo.de/shop") == "koro.de")
    }
}

@Suite("Migration v5 → v6")
@MainActor
struct MigrationV5Tests {
    @Test func upgradesVersion5StoreAndKeepsLogos() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Tide.sqlite")

        let version5 = try #require(TideModel.history.first {
            $0.entitiesByName["Holding"] != nil && $0.entitiesByName["Place"]?.attributesByName["autoLogoClearData"] == nil
        })
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: version5)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url,
                                           options: StoreMigrator.storeOptions)
        let oldContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        oldContext.persistentStoreCoordinator = coordinator
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: oldContext)
        let place = NSEntityDescription.insertNewObject(forEntityName: "Place", into: oldContext)
        place.setValue("Rewe", forKey: "name")
        place.setValue(Data([1, 2, 3]), forKey: "autoLogoData")
        place.setValue(household, forKey: "household")
        try oldContext.save()
        for store in coordinator.persistentStores { try coordinator.remove(store) }

        #expect(try StoreMigrator.migrateIfNeeded(storeAt: url))
        let controller = PersistenceController(storeURL: url)
        let places = try controller.viewContext.fetch(NSFetchRequest<Place>(entityName: "Place"))
        #expect(places.first?.autoLogoData == Data([1, 2, 3]))
        #expect(places.first?.autoLogoProcessed == false)
        #expect(places.first?.autoLogoClearData == nil)
        let storeCoordinator = controller.container.persistentStoreCoordinator
        for store in storeCoordinator.persistentStores { try storeCoordinator.remove(store) }
    }
}

@Suite("Transparent logos")
@MainActor
struct TransparentLogoTests {
    @Test func removesWhiteBackgroundAndRemembersBothVersions() throws {
        let f = Fixture()
        let place = try #require(PlaceStore.findOrCreate(named: "Rewe", in: f.household, context: f.context))
        place.autoLogoData = DemoData.demoLogo("REWE", color: .systemRed, boxed: true)
        LogoService.processExisting(f.household, context: f.context)
        #expect(place.autoLogoProcessed)
        let clear = try #require(place.autoLogoClearData)
        #expect(LogoAppearance(place: place).autoIsClear)
        #expect(LogoAppearance(place: place).autoImageData == clear)

        place.autoLogoUseOriginal = true
        #expect(LogoAppearance(place: place).autoIsClear == false)
        #expect(LogoAppearance(place: place).autoImageData == place.autoLogoData)

        let dark = try #require(PlaceStore.findOrCreate(named: "COS", in: f.household, context: f.context))
        dark.autoLogoData = DemoData.demoLogo("COS", color: .black, boxed: false)
        LogoImage.process(dark)
        #expect(dark.autoLogoDark)
        #expect(dark.autoLogoClearData != nil)
    }
}

@Suite("Investment accounts")
@MainActor
struct InvestmentAccountTests {
    private func setUp(_ f: Fixture) -> (account: Account, holding: Holding, current: Account) {
        let current = Account(context: f.context)
        current.name = "Current"
        current.kind = .current
        current.household = f.household
        let account = Account(context: f.context)
        account.name = "Broker"
        account.kind = .investment
        account.household = f.household
        let holding = Holding(context: f.context)
        holding.name = "World"
        holding.symbol = "WRLD.XETRA"
        holding.account = account
        return (account, holding, current)
    }

    private func transfer(_ f: Fixture, _ amount: Decimal, from: Account, to: Account, daysAgo: Int) {
        let entry = f.entry(amount, category: "ETF portfolio", kind: .transfer, date: .now.addingTimeInterval(-86_400 * Double(daysAgo)))
        entry.account = from
        entry.toAccount = to
    }

    private func dividend(_ f: Fixture, _ amount: Decimal, account: Account, holding: Holding?, daysAgo: Int) {
        let entry = f.entry(amount, category: "Interest & dividends", kind: .income, date: .now.addingTimeInterval(-86_400 * Double(daysAgo)))
        entry.account = account
        entry.holding = holding
    }

    @Test func reinvestedDividendIsNotCountedTwice() {
        let f = Fixture()
        let (account, holding, current) = setUp(f)
        transfer(f, 1000, from: current, to: account, daysAgo: 10)
        InvestmentStore.addTrade(.buy, quantity: 10, price: 100, fees: 0, date: .now.addingTimeInterval(-86_400 * 9), holding: holding, context: f.context)
        dividend(f, 20, account: account, holding: holding, daysAgo: 5)
        InvestmentStore.addTrade(.buy, quantity: Decimal(string: "0.2")!, price: 100, fees: 0, date: .now.addingTimeInterval(-86_400 * 4), holding: holding, context: f.context)
        dividend(f, Decimal(string: "0.5")!, account: account, holding: nil, daysAgo: 2) // interest
        InvestmentStore.setManualPrice(105, for: holding, context: f.context)

        let summary = InvestmentStore.portfolio(account)
        #expect(summary.putIn == 1000)
        #expect(summary.dividends == 20)
        #expect(summary.interest == Decimal(string: "0.5"))
        #expect(summary.cash == Decimal(string: "0.5"))
        #expect(summary.holdingsValue == 1071) // 10.2 × 105
        #expect(summary.totalReturn == Decimal(string: "71.5"))
        #expect(summary.unrealized + summary.realized + summary.dividends + summary.interest + summary.other == summary.totalReturn)
        #expect(AccountStore.balance(of: account) == summary.total)

        let movements = InvestmentStore.cashMovements(account)
        #expect(movements.count == 5)
        #expect(movements.reduce(Decimal(0)) { $0 + $1.amount } == summary.cash)
    }

    @Test func investmentIncomeStaysInsideTheAccount() throws {
        let f = Fixture()
        let (account, holding, current) = setUp(f)
        transfer(f, 500, from: current, to: account, daysAgo: 1)
        dividend(f, 12, account: account, holding: holding, daysAgo: 1)
        dividend(f, Decimal(string: "0.01")!, account: account, holding: nil, daysAgo: 1)
        f.entry(3000, category: "Salary", kind: .income)
        try f.context.save()

        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = LedgerEntry.notInvestmentInternal
        let visible = try f.context.fetch(request)
        #expect(visible.count == 2) // the transfer and the salary
        let noneInternal = visible.allSatisfy { !$0.isInvestmentInternal }
        #expect(noneInternal)

        let snapshot = MonthSnapshot.build(for: MonthKey(date: .now), household: f.household, context: f.context)
        #expect(snapshot.summary.incomeReceived == 3000)
        #expect(AccountStore.entries(for: account).count == 3)
    }

    @Test func soldChartItems() throws {
        let f = Fixture()
        let (_, holding, _) = setUp(f)
        InvestmentStore.addTrade(.buy, quantity: 2, price: 50, fees: 0, date: .now.addingTimeInterval(-86_400 * 9), holding: holding, context: f.context)
        InvestmentStore.addTrade(.sell, quantity: 2, price: 60, fees: 0, date: .now.addingTimeInterval(-86_400), holding: holding, context: f.context)
        dividend(f, 5, account: holding.account!, holding: holding, daysAgo: 3)
        let item = try #require(SoldPerformanceChart.items([holding]).first)
        #expect(item.label == "WRLD")
        #expect(item.total == 25)
        #expect(abs((item.rate ?? 0) - 0.25) < 1e-9)
    }
}

@Suite("Reports")
@MainActor
struct ReportsTests {
    @Test func breakdownUpcomingAndTrips() throws {
        let f = Fixture()
        let calendar = Calendar.current
        let month = MonthKey(date: .now)
        let day = { (d: Int) in calendar.date(from: DateComponents(year: month.year, month: month.month, day: d, hour: 12))! }
        f.entry(50, place: "Rewe", category: "Groceries", date: day(1))
        f.entry(30, place: "Rewe", category: "Groceries", date: day(1))
        f.entry(20, place: "Bistro", category: "Restaurants", date: day(1))
        let abroad = f.entry(40, place: "Trattoria", category: "Restaurants", date: day(1))
        abroad.countryCode = "IT"
        try f.context.save()

        let byPlace = ReportsStore.breakdown(f.household, context: f.context, in: month.interval(), by: .place)
        #expect(byPlace.first?.label == "Rewe")
        #expect(byPlace.first?.amount == 80)
        let byCategory = ReportsStore.breakdown(f.household, context: f.context, in: month.interval(), by: .category)
        #expect(byCategory.reduce(Decimal(0)) { $0 + $1.amount } == 140)
        let daily = ReportsStore.dailySpending(f.household, context: f.context, month: month)
        #expect(daily[0] == 140)

        let trips = TripStore.plan(f.household, context: f.context).visible
        #expect(trips.count == 1)
        #expect(trips.first?.countries == ["IT"])
        #expect(ReportsStore.visitedCountries(f.household, context: f.context) == ["IT", f.household.home])

        let rule = RecurringRule(context: f.context)
        rule.name = "Gym"
        rule.kind = .expense
        rule.amount = Decimal(30).number
        rule.cadence = .monthly
        rule.interval = 1
        rule.startDate = .now.addingTimeInterval(86_400)
        rule.nextDate = rule.startDate
        rule.household = f.household
        try f.context.save()
        let upcoming = ReportsStore.upcoming(f.household, context: f.context, months: 12)
        #expect(upcoming.count >= 11)
        let allGym = upcoming.allSatisfy { $0.name == "Gym" }
        #expect(allGym)
    }

    @Test func pdfAndCSVExport() throws {
        let document = ReportDocument(title: "Test", subtitle: "Now", tables: [
            .init(title: "Rows", header: ["Name", "Amount"], rows: [["A", "1"], ["B, with comma", "2"]]),
        ])
        let csv = try String(contentsOf: document.csvFile(), encoding: .utf8)
        #expect(csv.contains("\"B, with comma\""))
        let pdf = try Data(contentsOf: document.pdfFile())
        #expect(pdf.starts(with: Array("%PDF".utf8)))
    }
}

@Suite("0.4.1: bulk edit, Revolut, expiry")
@MainActor
struct BulkAndRevolutTests {
    @Test func bulkEditAndUnusedPlaces() throws {
        let f = Fixture()
        let a = f.entry(10, place: "Test Shop", category: "Groceries")
        let b = f.entry(20, place: "Test Shop", category: "Restaurants")
        let salary = f.entry(1000, place: "Employer", category: "Salary", kind: .income)
        let account = Account(context: f.context)
        account.name = "Revolut"
        account.household = f.household
        BulkEdit.apply(to: [a, b, salary], category: f.category("Pharmacy"), account: account, payer: nil, country: "IT")
        #expect(a.category == f.category("Pharmacy"))
        #expect(b.category == f.category("Pharmacy"))
        #expect(salary.category == f.category("Salary")) // an expense category doesn't apply to income
        #expect(salary.account == account)
        #expect(a.countryCode == "IT")

        for entry in [a, b, salary] { f.context.delete(entry) }
        try f.context.save()
        let unused = PlaceStore.unused(in: f.household, context: f.context).map(\.displayName).sorted()
        #expect(unused == ["Employer", "Test Shop"])
        #expect(PlaceStore.removeUnused(in: f.household, context: f.context) == 2)
        #expect(PlaceStore.all(in: f.household, context: f.context).isEmpty)
    }

    @Test func importsRevolutWithLabeledAccounts() throws {
        let f = Fixture()
        func account(_ name: String, _ kind: AccountKind, names: [String] = []) -> Account {
            let account = Account(context: f.context)
            account.name = name
            account.kind = kind
            account.household = f.household
            account.importNameList = names
            return account
        }
        let main = account("Revolut", .current)
        let pot = account("Revolut Savings", .savings, names: ["Rainy Day Pot"])
        let other = account("Other bank", .current, names: ["Robin Example"])
        try f.context.save()
        #expect(other.importNameList == ["Robin Example"])
        #expect(RevolutImport.labeledNames(f.household)[Revolut.nameKey("rainy day pot")] == RevolutImport.key(pot))

        let csv = """
        Type,Product,Started Date,Completed Date,Description,Amount,Fee,Currency,State,Balance
        Transfer,Current,2026-03-01 05:10:49,2026-03-01 05:10:50,From Rainy Day Pot,500.00,0.00,EUR,COMPLETED,520.00
        Transfer,Current,2026-03-02 09:00:00,2026-03-02 09:00:01,Transfer to Robin Example,-300.00,0.00,EUR,COMPLETED,220.00
        Card Payment,Current,2026-03-03 12:00:00,2026-03-04 08:00:00,Bakery,-4.50,0.00,EUR,COMPLETED,215.50
        Interest,Savings,2026-03-11 04:36:57,2026-03-11 04:36:57,Net Interest Paid to 'Rainy Day Pot' for Mar 11 2026,0.46,0.00,EUR,COMPLETED,1250.46
        """
        let table = try #require(CSVTable.parse(csv))
        let rows = Revolut.parse(table).rows
        let items = Revolut.plan(rows, accountForProduct: ["Current": RevolutImport.key(main), "Savings": RevolutImport.key(pot)],
                                 accountForName: RevolutImport.labeledNames(f.household))
        #expect(RevolutImport.importItems(items, household: f.household, context: f.context) == 4)

        let transfers = try f.context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")).filter { $0.kind == .transfer }
        #expect(transfers.count == 2)
        #expect(transfers.contains { $0.account == pot && $0.toAccount == main && $0.base == 500 })
        #expect(transfers.contains { $0.account == main && $0.toAccount == other && $0.base == 300 })
        let interest = try f.context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")).first { $0.account == pot && $0.kind == .income }
        #expect(interest?.category?.displayName == "Interest & dividends")

        // Importing the same file again finds every row.
        let imported = RevolutImport.importedRowIDs(f.household, context: f.context)
        let again = items.filter { !$0.rowIDs.contains(where: imported.contains) }
        #expect(again.isEmpty)
        #expect(RevolutImport.hasMatchingTransfer(items.first { $0.kind == .transfer }!, household: f.household, context: f.context))
    }

    @Test func readsExpiryFromProfile() throws {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>ExpirationDate</key><date>2026-12-06T13:18:00Z</date><key>Name</key><string>Test</string></dict></plist>
        """
        var data = Data([0x30, 0x82, 0x01, 0x02, 0x06, 0x09])
        data.append(Data(plist.utf8))
        data.append(Data([0xA0, 0x82, 0x00]))
        let date = try #require(AppExpiry.expiration(inProfile: data))
        #expect(date == ISO8601DateFormatter().date(from: "2026-12-06T13:18:00Z"))
        #expect(AppExpiry.expiration(inProfile: Data("not a profile".utf8)) == nil)

        let reminders = AppExpiry.reminderTimes(for: date, now: date.addingTimeInterval(-3 * 86_400))
        #expect(reminders.map(\.date) == [date.addingTimeInterval(-86_400), date.addingTimeInterval(-3 * 3_600)])
        #expect(AppExpiry.reminderTimes(for: date, now: date.addingTimeInterval(-3_600)).isEmpty)
    }
}

@Suite("0.4.4: cached history")
@MainActor
struct CachedHistoryTests {
    let month = MonthKey(date: .now)

    @Test func cachedHistoryMatchesFreshAndClears() {
        let f = Fixture()
        f.household.budgetMode = .everyDollar
        let dining = f.category("Restaurants")
        f.entry(3000, category: "Salary", kind: .income, date: month.previous.firstDay().addingTimeInterval(3600))
        BudgetStore.setBudget(150, rollsOver: true, for: dining, month: month.previous, context: f.context)
        BudgetStore.setBudget(150, rollsOver: true, for: dining, month: month, context: f.context)
        f.entry(100, category: "Restaurants", date: month.previous.firstDay().addingTimeInterval(86_400 * 3))

        let cache = MonthSnapshot.HistoryCache()
        let fresh = MonthSnapshot.build(for: month, household: f.household, context: f.context)
        let first = MonthSnapshot.build(for: month, household: f.household, context: f.context, history: cache)
        let cached = MonthSnapshot.build(for: month, household: f.household, context: f.context, history: cache)
        #expect(cache.carryovers[month] != nil)
        #expect(cache.unassigned[month] != nil)
        for snapshot in [first, cached] {
            #expect(snapshot.lines[dining.objectID]?.carryover == fresh.lines[dining.objectID]?.carryover)
            #expect(snapshot.summary.headline == fresh.summary.headline)
        }
        #expect(fresh.lines[dining.objectID]?.carryover == 50)

        cache.clear()
        #expect(cache.carryovers.isEmpty && cache.unassigned.isEmpty)
    }

    @Test func modelRebuildsOnceAfterABurstOfChanges() async {
        let f = Fixture()
        let model = AppModel(context: f.context)
        let version = model.dataVersion
        for amount in [10, 20, 30] as [Decimal] {
            f.entry(amount, category: "Groceries")
        }
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.dataVersion > version)
        #expect(model.snapshot.summary.expenseSpent == 60)

        model.month = month.previous
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.snapshot.month == month.previous)
    }
}

@Suite("0.4.5: exchanges, dates, places, comparison, crop")
@MainActor
struct ExchangeAndMoreTests {
    private func account(_ f: Fixture, _ name: String = "Revolut") -> Account {
        let account = Account(context: f.context)
        account.name = name
        account.kind = .current
        account.household = f.household
        return account
    }

    @Test func exchangeKeepsBalanceAndIsNotSpendingOrIncome() throws {
        let f = Fixture()
        let revolut = account(f)
        let salary = f.entry(1000, category: "Salary", kind: .income)
        salary.account = revolut
        // Imported wrongly as income: +5,73 € paid as 6,65 US$.
        let usd = f.entry(Decimal(string: "5.73")!, place: "USD", category: "Refunds", kind: .income)
        usd.account = revolut
        usd.originalAmount = Decimal(string: "6.65")!.number
        usd.originalCurrency = "USD"
        try f.context.save()

        let suggestion = ExchangeStore.suggestion(for: usd)
        #expect(suggestion.from == Money(Decimal(string: "5.73")!, .eur))
        #expect(suggestion.to == Money(Decimal(string: "6.65")!, .usd))
        ExchangeStore.makeExchange(usd, from: suggestion.from, to: suggestion.to)
        try f.context.save()

        #expect(usd.isExchange)
        #expect(usd.title == "EUR → USD")
        #expect(usd.place == nil)
        #expect(AccountStore.balance(of: revolut) == 1000) // the exchange itself doesn't change it
        let snapshot = MonthSnapshot.build(for: MonthKey(date: .now), household: f.household, context: f.context)
        #expect(snapshot.summary.incomeReceived == 1000)
        #expect(snapshot.summary.expenseSpent == 0)

        ExchangeStore.setKind(.expense, for: usd)
        #expect(!usd.isExchange)
        #expect(usd.exchangeCurrency == nil)
    }

    @Test func revolutExchangeImportAndStartedDates() throws {
        let f = Fixture()
        let revolut = account(f)
        let csv = """
        Type,Product,Started Date,Completed Date,Description,Amount,Fee,Currency,State,Balance
        Exchange,Current,2026-03-06 10:00:00,2026-03-06 10:00:01,Exchanged to USD,-5.73,0.02,EUR,COMPLETED,94.25
        Exchange,Current,2026-03-06 10:00:00,2026-03-06 10:00:01,Exchanged to USD,6.65,0.00,USD,COMPLETED,6.65
        """
        let rows = Revolut.parse(try #require(CSVTable.parse(csv))).rows
        let items = Revolut.plan(rows, accountForProduct: ["Current": RevolutImport.key(revolut)], accountForName: [:])
        #expect(RevolutImport.importItems(items, household: f.household, context: f.context) == 1)
        let all = try f.context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))
        let exchange = try #require(all.first { $0.isExchange })
        #expect(exchange.original == Money(Decimal(string: "5.73")!, .eur))
        #expect(exchange.exchangeReceived == Money(Decimal(string: "6.65")!, .usd))
        let fee = try #require(all.first { $0.externalID?.hasSuffix("#fee") == true })
        #expect(fee.kind == .expense && fee.base == Decimal(string: "0.02"))

        // An entry imported before 0.4.5, dated by Completed Date.
        let old = f.entry(40, category: "Restaurants", date: CSVValue.date("2026-03-05 08:00:00")!)
        old.externalID = "revolut|Current|2026-03-03 21:15:00|-40.00|Late Dinner"
        let manual = f.entry(12, category: "Restaurants", date: CSVValue.date("2026-04-01 12:00:00")!)
        manual.externalID = "revolut|Current|2026-03-03 21:15:00|-12.00|Moved by hand"
        try f.context.save()
        #expect(RevolutImport.fixStartedDates(f.household, context: f.context) == 1)
        #expect(old.date == CSVValue.date("2026-03-03 21:15:00"))
        #expect(manual.date == CSVValue.date("2026-04-01 12:00:00")) // more than 14 days later: left alone
    }

    @Test func placesCountSpendingAndIncomeSeparately() {
        let f = Fixture()
        f.entry(30, place: "Revolut", category: "Groceries")
        f.entry(Decimal(string: "0.46")!, place: "Revolut", category: "Interest & dividends", kind: .income)
        f.entry(Decimal(string: "0.17")!, place: "Revolut", category: "Interest & dividends", kind: .income)
        let place = PlaceStore.find(named: "Revolut", in: f.household, context: f.context)!
        #expect(PlaceStore.stats(for: place, kind: .expense, period: .all).total == 30)
        let received = PlaceStore.stats(for: place, kind: .income, period: .all)
        #expect(received.total == Decimal(string: "0.63"))
        #expect(received.visits == 2)
        #expect(PlaceStore.incomeWord(for: place) == "received")
        f.entry(3000, place: "Employer", category: "Salary", kind: .income)
        #expect(PlaceStore.incomeWord(for: PlaceStore.find(named: "Employer", in: f.household, context: f.context)!) == "earned")
    }

    @Test func comparisonByCategory() {
        let f = Fixture()
        let month = MonthKey(date: .now)
        let first = month.firstDay().addingTimeInterval(3600)
        let lastMonth = month.previous.firstDay().addingTimeInterval(3600)
        f.entry(100, category: "Rent", date: first)
        f.entry(50, category: "Groceries", date: first)
        f.entry(20, category: "Restaurants", date: first)
        f.entry(30, category: "Groceries", date: lastMonth)
        let lines = ComparisonStore.byCategory(month, baseline: .lastMonth, within: nil, day: 1,
                                               household: f.household, context: f.context)
        #expect(lines.map(\.current) == [100, 70])
        #expect(lines.last?.before == 30)
        let food = f.category("Groceries").parent!
        let inside = ComparisonStore.byCategory(month, baseline: .lastMonth, within: food, day: 1,
                                                household: f.household, context: f.context)
        #expect(inside.map(\.category.displayName) == ["Groceries", "Restaurants"])
    }

    @Test func rendersCroppedLogo() throws {
        let data = try #require(DemoData.demoLogo("COS", color: .black, boxed: false))
        let image = try #require(UIImage(data: data))
        let png = try #require(LogoImage.render(image, crop: LogoCrop(scale: 0.8, background: .clear)))
        let rendered = try #require(UIImage(data: png))
        #expect(rendered.size == CGSize(width: 512, height: 512))
    }
}

@Suite("Migration v7 → v8")
@MainActor
struct MigrationV7Tests {
    @Test func upgradesVersion7Store() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Tide.sqlite")
        let version7 = try #require(TideModel.history.first {
            $0.entitiesByName["Account"]?.attributesByName["importNames"] != nil
                && $0.entitiesByName["LedgerEntry"]?.attributesByName["exchangeCurrency"] == nil
        })
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: version7)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url, options: StoreMigrator.storeOptions)
        let old = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        old.persistentStoreCoordinator = coordinator
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: old)
        let entry = NSEntityDescription.insertNewObject(forEntityName: "LedgerEntry", into: old)
        entry.setValue(household, forKey: "household")
        entry.setValue(NSDecimalNumber(string: "5.73"), forKey: "baseAmount")
        try old.save()
        for store in coordinator.persistentStores { try coordinator.remove(store) }

        #expect(try StoreMigrator.migrateIfNeeded(storeAt: url))
        let controller = PersistenceController(storeURL: url)
        let entries = try controller.viewContext.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))
        #expect(entries.first?.base == Decimal(string: "5.73"))
        #expect(entries.first?.isExchange == false)
        let storeCoordinator = controller.container.persistentStoreCoordinator
        for store in storeCoordinator.persistentStores { try storeCoordinator.remove(store) }
    }
}

@Suite("0.4.6: metals, RevPoints, trips, category page")
@MainActor
struct MetalsPointsTripsTests {
    @Test func metalsAreValuedByPureWeight() {
        let f = Fixture()
        let metals = Account(context: f.context)
        metals.name = "Gold"
        metals.kind = .metals
        metals.household = f.household
        let coin = InvestmentStore.addMetal(.gold, name: "1 oz bar", unitGrams: Metal.gramsPerTroyOunce, fineness: Decimal(string: "0.9999")!,
                                            pieces: 2, boughtFor: 6000, on: .now.addingTimeInterval(-86_400), to: metals, context: f.context)
        #expect(InvestmentStore.value(of: coin) == 0) // no price yet
        InvestmentStore.setMetalPrice(100, for: .gold, in: f.household, manual: false, context: f.context)
        let expected = (Metal.gramsPerTroyOunce * Decimal(string: "0.9999")! * 2 * 100).rounded(scale: 2)
        #expect(InvestmentStore.value(of: coin) == expected)
        #expect(AccountStore.balance(of: metals) == expected) // buying metal isn't cash
        #expect(coin.position.costBasis == 6000)
        let worth = AccountStore.netWorth(f.household)
        #expect(worth.assets >= expected)
    }

    @Test func revPointsSuggestionTotalsAndBalance() {
        let f = Fixture()
        AppSettings.suggestsPoints = true
        AppSettings.eurosPerPoint = 10
        defer { AppSettings.suggestsPoints = false }
        let account = Account(context: f.context)
        account.name = "Revolut"
        account.household = f.household
        account.collectsPoints = true
        #expect(PointsStore.suggested(amount: Decimal(string: "49.90")!, account: account, member: nil, place: nil) == Decimal(string: "4.99"))
        let entry = f.entry(50, category: "Groceries")
        entry.points = 5
        let other = f.entry(25, category: "Restaurants")
        other.points = Decimal(string: "2.5")!
        PointsStore.redeem(3, note: "Test", on: .now, household: f.household, context: f.context)
        let totals = PointsStore.totals(f.household, context: f.context)
        #expect(totals.earned == Decimal(string: "7.5") && totals.redeemed == 3)
        let month = PointsStore.months(f.household, context: f.context, last: MonthKey(date: .now), count: 1).first
        #expect(month?.earned == Decimal(string: "7.5") && month?.redeemed == 3)
        AppSettings.suggestsPoints = false
        #expect(PointsStore.suggested(amount: 100, account: account, member: nil, place: nil) == 0)
    }

    @Test func tripTransactionsAndLocalCurrency() throws {
        let f = Fixture()
        let london = f.entry(Decimal(string: "49.38")!, place: "Dishoom", category: "Restaurants")
        london.countryCode = "GB"
        let home = f.entry(20, place: "Bakery", category: "Groceries")
        try f.context.save()
        let plan = TripStore.plan(f.household, context: f.context)
        let trip = try #require(plan.visible.first)
        let entries = plan.allEntries(of: trip)
        #expect(entries == [london])
        #expect(!entries.contains(home))
        #expect(TripStore.localCurrency(for: "GB") == .gbp)
        #expect(TripStore.localCurrency(for: "IN") == "INR")
        #expect(TripStore.byCategory(entries).first?.value.1 == Decimal(string: "49.38"))
    }

    @Test func categoryPageAddsUpWithSplits() {
        let f = Fixture()
        let month = MonthKey(date: .now)
        let food = f.category("Groceries").parent!
        f.entry(40, category: "Groceries")
        let split = f.entry(30, category: "Household")
        let part = EntrySplit(context: f.context)
        part.amount = Decimal(12).number
        part.category = f.category("Restaurants")
        part.entry = split
        let rest = EntrySplit(context: f.context)
        rest.amount = Decimal(18).number
        rest.category = f.category("Household")
        rest.sortOrder = 1
        rest.entry = split
        try? f.context.save()
        let parts = CategoryMonth.parts(of: food, in: month, household: f.household, context: f.context)
        #expect(parts.reduce(Decimal(0)) { $0 + $1.amount } == 52)
        let snapshot = MonthSnapshot.build(for: month, household: f.household, context: f.context)
        #expect(CategoryMonth.line(for: food, in: snapshot).actual == 52)
        let history = CategoryMonth.history(of: food, ending: month, household: f.household, context: f.context)
        #expect(history.count == 6)
    }
}

@Suite("Migration v8 → v9")
@MainActor
struct MigrationV8Tests {
    @Test func upgradesVersion8Store() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Tide.sqlite")
        let version8 = try #require(TideModel.history.first {
            $0.entitiesByName["LedgerEntry"]?.attributesByName["exchangeCurrency"] != nil && $0.entitiesByName["PointsRedemption"] == nil
        })
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: version8)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url, options: StoreMigrator.storeOptions)
        let old = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        old.persistentStoreCoordinator = coordinator
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: old)
        let entry = NSEntityDescription.insertNewObject(forEntityName: "LedgerEntry", into: old)
        entry.setValue(household, forKey: "household")
        entry.setValue(NSDecimalNumber(string: "12"), forKey: "baseAmount")
        try old.save()
        for store in coordinator.persistentStores { try coordinator.remove(store) }

        #expect(try StoreMigrator.migrateIfNeeded(storeAt: url))
        let controller = PersistenceController(storeURL: url)
        let entries = try controller.viewContext.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))
        #expect(entries.first?.rewardPoints == 0)
        #expect(entries.first?.base == 12)
        let storeCoordinator = controller.container.persistentStoreCoordinator
        for store in storeCoordinator.persistentStores { try storeCoordinator.remove(store) }
    }
}

@Suite("0.4.7: counting, reimbursements, investments")
@MainActor
struct CountingAndInvestmentTests {
    @Test func partlyAndNotCountedLeaveBudgetsButNotBalances() {
        let f = Fixture()
        let account = Account(context: f.context)
        account.name = "Current"
        account.kind = .current
        account.household = f.household
        let shared = f.entry(120, category: "Restaurants")
        shared.account = account
        ReimbursementStore.set(.partly(ReimbursementStore.parsePart("30 %", of: 120)!), for: shared)
        let excluded = f.entry(50, category: "Groceries")
        excluded.account = account
        ReimbursementStore.set(.notAtAll, for: excluded)
        try? f.context.save()
        #expect(shared.counted == 36)
        let snapshot = MonthSnapshot.build(for: MonthKey(date: .now), household: f.household, context: f.context)
        #expect(snapshot.summary.expenseSpent == 36)
        #expect(AccountStore.balance(of: account) == -170) // the money still left the account
        ReimbursementStore.set(.fully, for: excluded)
        #expect(excluded.counted == 50)
    }

    @Test func settlingReimbursements() {
        let f = Fixture()
        let lunch = f.entry(85, category: "Restaurants", date: .now.addingTimeInterval(-86_400 * 10))
        let taxi = f.entry(40, category: "Restaurants", date: .now.addingTimeInterval(-86_400 * 9))
        ReimbursementStore.set(.reimbursed, for: lunch)
        ReimbursementStore.set(.reimbursed, for: taxi)
        #expect(ReimbursementStore.owed(f.household, context: f.context) == 125)
        let refund = f.entry(85, category: "Refunds", kind: .income)
        try? f.context.save()
        let suggestions = ReimbursementStore.suggestions(f.household, context: f.context)
        #expect(suggestions.first?.expenses == [lunch])
        ReimbursementStore.settle([lunch], with: refund)
        #expect(lunch.counted == 0 && refund.counted == 0)
        #expect(lunch.reimbursement == .settled && refund.settles?.count == 1)

        // Only 30 € back for the 40 € taxi: 10 € counts as spending.
        let partial = f.entry(30, category: "Refunds", kind: .income)
        ReimbursementStore.settle([taxi], with: partial)
        #expect(taxi.counted == 10)
        #expect(ReimbursementStore.owed(f.household, context: f.context) == 0)

        ReimbursementStore.unsettle(partial)
        #expect(taxi.reimbursement == .open && partial.counted == 30)
    }

    @Test func splitPartsScaleWhenPartlyCounted() {
        let f = Fixture()
        let entry = f.entry(100, category: "Groceries")
        let a = EntrySplit(context: f.context)
        a.amount = Decimal(60).number
        a.category = f.category("Groceries")
        a.entry = entry
        let b = EntrySplit(context: f.context)
        b.amount = Decimal(40).number
        b.category = f.category("Restaurants")
        b.sortOrder = 1
        b.entry = entry
        ReimbursementStore.set(.partly(50), for: entry)
        #expect(entry.allocations.map(\.amount) == [30, 20])
    }

    @Test func changeCategoryForAllAtAPlace() {
        let f = Fixture()
        f.entry(10, place: "Kiosk", category: "Groceries")
        f.entry(12, place: "Kiosk", category: "Restaurants")
        let place = PlaceStore.find(named: "Kiosk", in: f.household, context: f.context)!
        #expect(PlaceStore.setCategory(f.category("Coffee & snacks"), forAllAt: place) == 2)
        let allCoffee = place.entryList.allSatisfy { $0.category == f.category("Coffee & snacks") }
        #expect(allCoffee)
        #expect(PlaceStore.usualCategory(for: place, kind: .expense) == f.category("Coffee & snacks"))
    }

    @Test func periodReturnAndCashCorrection() {
        let f = Fixture()
        let current = Account(context: f.context)
        current.name = "Current"
        current.household = f.household
        let broker = Account(context: f.context)
        broker.name = "Broker"
        broker.kind = .investment
        broker.household = f.household
        let holding = Holding(context: f.context)
        holding.name = "World"
        holding.account = broker
        let deposit = f.entry(1000, category: "ETF portfolio", kind: .transfer, date: .now.addingTimeInterval(-86_400 * 20))
        deposit.account = current
        deposit.toAccount = broker
        InvestmentStore.addTrade(.buy, quantity: 10, price: 100, fees: 0, date: .now.addingTimeInterval(-86_400 * 19), holding: holding, context: f.context)
        InvestmentStore.setManualPrice(110, for: holding, context: f.context)

        let summary = InvestmentHistory.summarySync(for: broker, range: .month)
        #expect(summary.gain == 100) // the deposit isn't a gain
        #expect((summary.rate ?? 0) > 0.09)

        let before = InvestmentStore.portfolio(broker)
        broker.cashAdjustment = Decimal(-20).number
        let after = InvestmentStore.portfolio(broker)
        #expect(after.cash == before.cash - 20)
        #expect(after.totalReturn == before.totalReturn)
        #expect(AccountStore.balance(of: broker) == after.total)
    }

    @Test func upcomingDividendsFromHistory() {
        let f = Fixture()
        let broker = Account(context: f.context)
        broker.name = "Broker"
        broker.kind = .investment
        broker.household = f.household
        let holding = Holding(context: f.context)
        holding.name = "World"
        holding.symbol = "WRLD.XETRA"
        holding.account = broker
        InvestmentStore.addTrade(.buy, quantity: 20, price: 100, fees: 0, date: .now.addingTimeInterval(-86_400 * 300), holding: holding, context: f.context)
        for daysAgo in [190, 100] {
            let dividend = f.entry(10, category: "Interest & dividends", kind: .income, date: .now.addingTimeInterval(-86_400 * Double(daysAgo)))
            dividend.account = broker
            dividend.holding = holding
        }
        let upcoming = DividendStore.upcoming(broker)
        #expect(!upcoming.isEmpty)
        #expect(upcoming.first?.payment.amount == 10)
    }
}

@Suite("Migration v9 → v10")
@MainActor
struct MigrationV9Tests {
    @Test func upgradesVersion9Store() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Tide.sqlite")
        let version9 = try #require(TideModel.history.first {
            $0.entitiesByName["PointsRedemption"] != nil && $0.entitiesByName["LedgerEntry"]?.attributesByName["countedAmount"] == nil
        })
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: version9)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url, options: StoreMigrator.storeOptions)
        let old = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        old.persistentStoreCoordinator = coordinator
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: old)
        let entry = NSEntityDescription.insertNewObject(forEntityName: "LedgerEntry", into: old)
        entry.setValue(household, forKey: "household")
        entry.setValue(NSDecimalNumber(string: "42"), forKey: "baseAmount")
        try old.save()
        for store in coordinator.persistentStores { try coordinator.remove(store) }

        #expect(try StoreMigrator.migrateIfNeeded(storeAt: url))
        let controller = PersistenceController(storeURL: url)
        let entries = try controller.viewContext.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))
        #expect(entries.first?.counted == 42)
        #expect(entries.first?.countsFully == true)
        let storeCoordinator = controller.container.persistentStoreCoordinator
        for store in storeCoordinator.persistentStores { try storeCoordinator.remove(store) }
    }
}

@Suite("0.4.8: fast series and caches")
@MainActor
struct FastSeriesAndCacheTests {
    private func portfolio(_ f: Fixture, holdings count: Int) -> Account {
        let current = Account(context: f.context)
        current.name = "Current"
        current.household = f.household
        let broker = Account(context: f.context)
        broker.name = "Broker"
        broker.kind = .investment
        broker.household = f.household
        let deposit = f.entry(Decimal(1000 * count), category: "ETF portfolio", kind: .transfer, date: .now.addingTimeInterval(-86_400 * 400))
        deposit.account = current
        deposit.toAccount = broker
        for index in 0..<count {
            let holding = Holding(context: f.context)
            holding.name = "Fund \(index)"
            holding.account = broker
            InvestmentStore.addTrade(.buy, quantity: 10, price: 90, fees: 0, date: .now.addingTimeInterval(-86_400 * Double(380 - index)), holding: holding, context: f.context)
            if index % 3 == 0 {
                InvestmentStore.addTrade(.sell, quantity: 4, price: 95, fees: 1, date: .now.addingTimeInterval(-86_400 * 100), holding: holding, context: f.context)
            }
            for daysAgo in stride(from: 370, through: 1, by: -1) {
                let point = PricePoint(context: f.context)
                point.dayID = Date.now.addingTimeInterval(-86_400 * Double(daysAgo)).formatted(.iso8601.year().month().day())
                point.close = (Decimal(90) + Decimal(daysAgo % 17)).number
                point.holding = holding
            }
            let dividend = f.entry(5, category: "Interest & dividends", kind: .income, date: .now.addingTimeInterval(-86_400 * 50))
            dividend.account = broker
            dividend.holding = holding
        }
        try? f.context.save()
        return broker
    }

    @Test func onePassMatchesTheOldCalculation() {
        let f = Fixture()
        let broker = portfolio(f, holdings: 4)
        let start = Date.now.addingTimeInterval(-86_400 * 120)
        let fast = InvestmentHistory.series(broker, from: start, now: .now).dropLast()
        let reference = InvestmentHistory.referenceSeries(broker, from: start, now: .now)
        #expect(fast.count == reference.count)
        let mismatches = zip(fast, reference).filter { $0.value != $1.value || $0.putIn != $1.putIn }
        #expect(mismatches.isEmpty)
    }

    @Test func threeYearsOfFortyHoldingsIsQuick() {
        let f = Fixture()
        let broker = portfolio(f, holdings: 40)
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            _ = InvestmentHistory.series(broker, from: Date.now.addingTimeInterval(-86_400 * 1095), now: .now)
        }
        #expect(elapsed < .seconds(2))
    }

    @Test func monthTotalsAreCachedAndClearedPerMonth() throws {
        let f = Fixture()
        let month = MonthKey(date: .now).previous
        f.entry(40, category: "Groceries", date: month.firstDay().addingTimeInterval(86_400))
        let first = MonthTotalsCache.shared.totals(for: month, household: f.household, context: f.context)
        #expect(first.spending == 40)
        f.entry(10, category: "Groceries", date: month.firstDay().addingTimeInterval(86_400 * 2))
        let updated = MonthTotalsCache.shared.totals(for: month, household: f.household, context: f.context)
        #expect(updated.spending == 50)
        let actuals = BudgetStore.monthlyActuals(before: month.next, months: 1, household: f.household, context: f.context)
        #expect(actuals[month]?[f.category("Groceries").objectID] == 50)
        DiskCache.clearAll()
        #expect(MonthTotalsCache.shared.totals(for: month, household: f.household, context: f.context).spending == 50)
    }
}

@Suite("0.4.9: trips, countries, RevPoints rates, subscriptions")
@MainActor
struct TripsPointsSubscriptionsTests {
    private func day(_ month: Int, _ day: Int, hour: Int = 12) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    @discardableResult
    private func spend(_ f: Fixture, _ amount: Decimal, _ place: String, country: String?, on date: Date,
                       category: String = "Restaurants") -> LedgerEntry {
        let entry = f.entry(amount, place: place, category: category, date: date)
        entry.countryCode = country
        try? f.context.save()
        return entry
    }

    @Test func tripsJoinWithinSevenDaysAndMerge() throws {
        let f = Fixture()
        TripStore.maxGap = 7
        spend(f, 20, "Chai stall", country: "IN", on: day(11, 2))
        spend(f, 30, "Thali", country: "IN", on: day(11, 6))
        spend(f, 25, "Dosa", country: "IN", on: day(11, 11))
        spend(f, 40, "Momo", country: "NP", on: day(11, 30))
        var plan = TripStore.plan(f.household, context: f.context)
        // 6 → 11 Nov is four days without spending: one trip. Nepal on the 30th is another.
        #expect(plan.visible.count == 2)
        let india = try #require(plan.visible.first { $0.countries == ["IN"] })
        #expect(india.total == 75)
        #expect(india.name == Country.name("IN"))

        let id = try #require(TripStore.merge(plan.visible, plan: plan, household: f.household, context: f.context))
        plan = TripStore.plan(f.household, context: f.context)
        #expect(plan.visible.count == 1)
        let merged = try #require(plan.trip(id))
        #expect(merged.total == 115)
        #expect(merged.countries == ["IN", "NP"])
        #expect(merged.name == "\(Country.name("IN")) & \(Country.name("NP"))")
        #expect(merged.customName == nil)

        // New spending abroad on its dates joins the saved trip.
        spend(f, 10, "Tea", country: "IN", on: day(11, 20))
        plan = TripStore.plan(f.household, context: f.context)
        #expect(plan.trip(id)?.total == 125)
        #expect(plan.visible.count == 1)

        // Renaming keeps the trip; the automatic name comes back when cleared.
        let renamed = TripStore.update(merged, name: "Himalaya", start: merged.start, end: merged.end, countries: merged.countries,
                                       includesHome: false, plan: plan, household: f.household, context: f.context)
        #expect(TripStore.plan(f.household, context: f.context).trip(renamed)?.name == "Himalaya")
        TripStore.maxGap = 7
    }

    @Test func addedTripHomeSpendingBookingsSplitAndHide() throws {
        let f = Fixture()
        let home = f.household.home
        let id = TripStore.add(name: "Baltic weekend", start: day(6, 5), end: day(6, 8), countries: [],
                               includesHome: false, household: f.household, context: f.context)
        var plan = TripStore.plan(f.household, context: f.context)
        // A trip with no spending yet.
        #expect(plan.trip(id)?.total == 0)
        #expect(plan.trip(id)?.name == "Baltic weekend")

        spend(f, 18, "Fischbude", country: home, on: day(6, 6))
        plan = TripStore.plan(f.household, context: f.context)
        #expect(plan.trip(id)?.total == 0) // home spending doesn't count…
        let trip = try #require(plan.trip(id))
        _ = TripStore.update(trip, name: "Baltic weekend", start: trip.start, end: trip.end, countries: [], includesHome: true,
                             plan: plan, household: f.household, context: f.context)
        plan = TripStore.plan(f.household, context: f.context)
        #expect(plan.trip(id)?.total == 18) // …until the trip includes it

        // A train ticket booked a month before, at home: added by hand.
        let ticket = spend(f, 59, "Deutsche Bahn", country: nil, on: day(5, 2), category: "Flights & trains")
        plan = TripStore.plan(f.household, context: f.context)
        let candidates = TripStore.candidates(for: try #require(plan.trip(id)), plan: plan)
        #expect(candidates.first == ticket) // travel first
        TripStore.addBookings([ticket], to: try #require(plan.trip(id)), plan: plan, household: f.household, context: f.context)
        plan = TripStore.plan(f.household, context: f.context)
        #expect(plan.trip(id)?.total == 77)
        #expect(plan.trip(id)?.bookingIDs == [TripStore.key(ticket)])
        #expect(ticket.countryCode == nil) // its country stays
        #expect(TripStore.trip(containing: ticket, plan: plan)?.id == id)

        // Split: bookings stay with the first part.
        spend(f, 12, "Ice cream", country: home, on: day(6, 8))
        plan = TripStore.plan(f.household, context: f.context)
        let whole = try #require(plan.trip(id))
        let ids = try #require(TripStore.split(whole, at: day(6, 8), plan: plan,
                                               household: f.household, context: f.context))
        plan = TripStore.plan(f.household, context: f.context)
        #expect(plan.trip(ids.0)?.total == 77)
        #expect(plan.trip(ids.1)?.total == 12)

        // Hidden trips stay hidden, also after more spending.
        TripStore.setHidden(true, try #require(plan.trip(ids.1)), plan: plan, household: f.household, context: f.context)
        plan = TripStore.plan(f.household, context: f.context)
        #expect(plan.hidden.count == 1)
        #expect(plan.visible.count == 1)
    }

    @Test func hiddenDetectedTripDoesNotComeBack() throws {
        let f = Fixture()
        spend(f, 9, "Bar", country: "AT", on: day(3, 1))
        var plan = TripStore.plan(f.household, context: f.context)
        TripStore.setHidden(true, try #require(plan.visible.first), plan: plan, household: f.household, context: f.context)
        spend(f, 7, "Bakery", country: "AT", on: day(3, 1, hour: 18))
        plan = TripStore.plan(f.household, context: f.context)
        #expect(plan.visible.isEmpty)
        #expect(plan.hidden.first?.total == 16)
    }

    @Test func recentCountriesNewestFirst() {
        let f = Fixture()
        spend(f, 5, "A", country: "FR", on: day(1, 1))
        spend(f, 5, "B", country: "IT", on: day(2, 1))
        spend(f, 5, "C", country: f.household.home, on: day(3, 1))
        spend(f, 5, "D", country: "FR", on: day(4, 1))
        #expect(TripStore.recentCountries(f.household, context: f.context) == ["FR", "IT"])
    }

    @Test func pointsRatesPerPersonAndPlaceWithDecimals() throws {
        let f = Fixture()
        AppSettings.suggestsPoints = true
        defer { AppSettings.suggestsPoints = false }
        let joint = Account(context: f.context)
        joint.name = "Joint"
        joint.household = f.household
        joint.collectsPoints = true
        joint.pointsPerEuro = NSDecimalNumber(string: "0.1")
        let alex = Member(context: f.context)
        alex.name = "Alex"
        alex.household = f.household
        let sam = Member(context: f.context)
        sam.name = "Sam"
        sam.household = f.household
        let hotel = try #require(PlaceStore.findOrCreate(named: "Hotels.com", in: f.household, context: f.context))
        PointsStore.setRate(Decimal(string: "0.25")!, on: joint, member: sam, place: nil, context: f.context)
        PointsStore.setRate(3, on: joint, member: nil, place: hotel, context: f.context)
        PointsStore.setRate(5, on: joint, member: sam, place: hotel, context: f.context)

        #expect(PointsStore.suggested(amount: Decimal(string: "19.90")!, account: joint, member: alex, place: nil) == Decimal(string: "1.99"))
        #expect(PointsStore.suggested(amount: 20, account: joint, member: sam, place: nil) == 5)
        #expect(PointsStore.suggested(amount: 20, account: joint, member: alex, place: hotel) == 60)
        #expect(PointsStore.suggested(amount: 20, account: joint, member: sam, place: hotel) == 100)

        // Points on an account that doesn't collect them still count in the overview.
        let other = Account(context: f.context)
        other.name = "Other bank"
        other.household = f.household
        let entry = f.entry(10, category: "Groceries")
        entry.account = other
        entry.points = Decimal(string: "0.75")!
        try f.context.save()
        #expect(PointsStore.totals(f.household, context: f.context).earned == Decimal(string: "0.75"))
    }

    @Test func recalculateKeepsTypedPointsAndUpgradeMovesWholePoints() throws {
        let f = Fixture()
        AppSettings.suggestsPoints = true
        AppSettings.eurosPerPoint = 10
        defer { AppSettings.suggestsPoints = false }
        let card = Account(context: f.context)
        card.name = "Card"
        card.household = f.household
        card.collectsPoints = true
        // From 0.4.8: whole points, one suggested (49,90 € → 4) and one typed (7).
        let suggested = f.entry(Decimal(string: "49.90")!, category: "Groceries")
        suggested.account = card
        suggested.rewardPoints = 4
        let typed = f.entry(30, category: "Groceries")
        typed.account = card
        typed.rewardPoints = 7
        let redemption = PointsRedemption(context: f.context)
        redemption.points = 3
        redemption.household = f.household
        try f.context.save()

        PointsStore.upgrade(f.household, context: f.context)
        #expect(suggested.points == 4 && suggested.rewardPoints == 0 && !suggested.pointsManual)
        #expect(typed.points == 7 && typed.pointsManual)
        #expect(redemption.spent == 3)
        #expect(card.pointsPerEuro?.decimalValue == Decimal(string: "0.1"))

        card.pointsPerEuro = NSDecimalNumber(string: "0.2")
        let recalculation = PointsStore.recalculation(f.household, context: f.context)
        #expect(recalculation.changes.count == 1)
        #expect(recalculation.before == 4 && recalculation.after == Decimal(string: "9.98"))
        PointsStore.apply(recalculation, context: f.context)
        #expect(suggested.points == Decimal(string: "9.98"))
        #expect(typed.points == 7)
    }

    @Test func subscriptionsSeparateAssignAndCancel() throws {
        let f = Fixture()
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .month, value: -4, to: calendar.startOfDay(for: .now))!
        func month(_ offset: Int, day: Int) -> Date {
            let first = calendar.date(byAdding: .month, value: offset, to: start)!
            return calendar.date(bySetting: .day, value: day, of: first) ?? first
        }
        for offset in 0..<4 {
            f.entry(Decimal(string: "2.99")!, place: "Apple", category: "Groceries", date: month(offset, day: 3).addingTimeInterval(36_000))
            f.entry(Decimal(string: "10.99")!, place: "Apple", category: "Groceries", date: month(offset, day: 19).addingTimeInterval(36_000))
        }
        let apple = try #require(PlaceStore.find(named: "Apple", in: f.household, context: f.context))
        let before = ReportsStore.breakdown(f.household, context: f.context, in: ReportPeriod.allTime.interval(), by: .category)
            .reduce(Decimal(0)) { $0 + $1.amount }

        let suggestions = SubscriptionStore.suggestions(f.household, context: f.context)
        #expect(suggestions.count == 2)
        let groups = SubscriptionStore.groups(at: apple)
        #expect(groups.map(\.amount).sorted() == [Decimal(string: "2.99")!, Decimal(string: "10.99")!])
        #expect(groups.allSatisfy { $0.cadence == .monthly && $0.charges.count == 4 })
        let icloud = SubscriptionStore.create(from: try #require(groups.first { $0.amount < 5 }), at: apple, name: "iCloud+",
                                              household: f.household, context: f.context)
        let music = SubscriptionStore.create(from: try #require(groups.first { $0.amount > 5 }), at: apple, name: "Apple Music",
                                             household: f.household, context: f.context)
        #expect(icloud.charges.count == 4 && music.charges.count == 4)
        #expect(SubscriptionStore.suggestions(f.household, context: f.context).isEmpty)

        // Nothing counts twice: charges are still the same transactions.
        let after = ReportsStore.breakdown(f.household, context: f.context, in: ReportPeriod.allTime.interval(), by: .category)
            .reduce(Decimal(0)) { $0 + $1.amount }
        #expect(after == before)
        #expect(SubscriptionStore.totals([icloud, music]).monthly == Decimal(string: "13.98"))

        // A new, slightly dearer Music charge joins Music and moves its renewal on.
        let renewal = try #require(music.renewsOn)
        let charge = f.entry(Decimal(string: "11.99")!, place: "Apple", category: "Groceries", date: renewal.addingTimeInterval(3_600))
        #expect(SubscriptionStore.assignNew(f.household, context: f.context) == 1)
        #expect(charge.subscription == music)
        #expect(music.price == Decimal(string: "11.99"))
        let renewed = try #require(music.renewsOn)
        #expect(renewed > renewal)
        #expect(SubscriptionStore.flags(music).contains(.priceChanged(from: Decimal(string: "10.99")!)))

        // Taken off, it stays off.
        SubscriptionStore.remove(charge, context: f.context)
        #expect(SubscriptionStore.assignNew(f.household, context: f.context) == 0)
        #expect(charge.subscription == nil)

        // Cancelled: runs until it ends, no longer active, flagged when charged again.
        SubscriptionStore.cancel(icloud, endsOn: .now.addingTimeInterval(5 * 86_400), context: f.context)
        if case .ending = icloud.status() {} else { Issue.record("should still be running") }
        #expect(SubscriptionStore.totals([icloud, music]).active == 1)
        let late = f.entry(Decimal(string: "2.99")!, place: "Apple", category: "Groceries", date: .now.addingTimeInterval(3 * 86_400))
        SubscriptionStore.assignNew(f.household, context: f.context)
        #expect(late.subscription == icloud)
        #expect(SubscriptionStore.chargedAfterCancelling(late))

        // Reminders: 3 days before Music renews and before iCloud+ ends.
        let reminders = SubscriptionStore.reminders([icloud, music], now: .now.addingTimeInterval(-10 * 86_400))
        #expect(reminders.contains { $0.title.contains("Apple Music renews") })
        #expect(reminders.contains { $0.title.contains("iCloud+ ends") })
    }

    @Test func renewalDateSetByHandKeepsItsDay() throws {
        let f = Fixture()
        let subscription = SubscriptionStore.add(name: "Newspaper", place: PlaceStore.findOrCreate(named: "Zeitung", in: f.household, context: f.context),
                                                 amount: 9, cadence: .monthly, interval: 1, renewsOn: day(3, 15, hour: 0),
                                                 category: nil, account: nil, payer: nil, household: f.household, context: f.context)
        #expect(subscription.keepsDay)
        let entry = f.entry(9, place: "Zeitung", category: "Groceries", date: day(3, 14))
        SubscriptionStore.link(entry, to: subscription)
        let renews = try #require(subscription.renewsOn)
        #expect(Calendar.current.component(.day, from: renews) == 15)
        #expect(Calendar.current.component(.month, from: renews) == 4)
    }
}

@Suite("Migration v10 → v11")
@MainActor
struct MigrationV10Tests {
    @Test func upgradesVersion10Store() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Tide.sqlite")
        let version10 = try #require(TideModel.history.first {
            $0.entitiesByName["LedgerEntry"]?.attributesByName["countedAmount"] != nil && $0.entitiesByName["Trip"] == nil
        })
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: version10)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url, options: StoreMigrator.storeOptions)
        let old = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        old.persistentStoreCoordinator = coordinator
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: old)
        let entry = NSEntityDescription.insertNewObject(forEntityName: "LedgerEntry", into: old)
        entry.setValue(household, forKey: "household")
        entry.setValue(NSDecimalNumber(string: "42"), forKey: "baseAmount")
        entry.setValue(NSNumber(value: 6), forKey: "rewardPoints")
        try old.save()
        for store in coordinator.persistentStores { try coordinator.remove(store) }

        #expect(try StoreMigrator.migrateIfNeeded(storeAt: url))
        let controller = PersistenceController(storeURL: url)
        let context = controller.viewContext
        let entries = try context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))
        let migrated = try #require(entries.first)
        #expect(migrated.points == 0 && migrated.rewardPoints == 6)
        #expect(migrated.trip == nil && migrated.subscription == nil)
        let home = try #require(migrated.household)
        PointsStore.upgrade(home, context: context)
        #expect(migrated.points == 6)
        #expect(try context.fetch(NSFetchRequest<Trip>(entityName: "Trip")).isEmpty)
        let storeCoordinator = controller.container.persistentStoreCoordinator
        for store in storeCoordinator.persistentStores { try storeCoordinator.remove(store) }
    }
}

@Suite("0.5.0: symbols, icons, monthly results, receipts, links")
@MainActor
struct Version050Tests {
    @Test func newCategoriesAndSymbols() throws {
        let f = Fixture()
        // New households get the new categories with Tide's symbols.
        let names = Set(f.household.categoryList.map(\.displayName))
        for name in ["Food delivery", "Taxi & Uber", "Toiletries", "Stationery", "Pet supplies", "Donations", "Official fees"] {
            #expect(names.contains(name))
        }
        #expect(f.category("Food delivery").icon == "tide.delivery")
        #expect(f.category("Subscriptions").icon == "tide.subscriptions")
        #expect(f.category("Toiletries").parent?.displayName == "Personal")
        #expect(CategoryStore.iconChoices.prefix(CategorySymbols.all.count).allSatisfy(CategorySymbols.isCustom))
        #expect(CategorySymbols.assetName("tide.taxi") == "Symbol-taxi")
        #expect(UIImage(named: "Symbol-taxi") != nil)
        #expect(UIImage(named: "Symbol-puzzles") != nil)
        #expect(UIImage(named: "Symbol-delivery") != nil)
    }

    @Test func existingHouseholdsGetNewCategoriesOnce() throws {
        let f = Fixture()
        // Like a household from before 0.5.0: no new categories, a custom "Uber".
        for name in ["Food delivery", "Taxi & Uber", "Toiletries", "Stationery", "Pet supplies", "Donations", "Official fees"] {
            f.context.delete(f.category(name))
        }
        let transport = f.category("Public transport").parent!
        let uber = CategoryStore.create(name: "Uber", kind: .expense, icon: "car.fill", colorName: "blue", parent: transport,
                                        household: f.household, context: f.context)
        f.category("Subscriptions").icon = "play.rectangle.fill"
        try f.context.save()
        UserDefaults.standard.removeObject(forKey: "fix.categories050")
        StarterCategories.addNew050(f.household, context: f.context)
        let names = f.household.categoryList.map(\.displayName)
        #expect(uber.icon == "tide.taxi")
        #expect(!names.contains("Taxi & Uber")) // Uber already covers it
        #expect(names.filter { $0 == "Toiletries" }.count == 1)
        #expect(names.contains("Official fees"))
        #expect(names.contains("Food delivery"))
        #expect(f.category("Subscriptions").icon == "tide.subscriptions")
        let count = f.household.categoryList.count
        StarterCategories.addNew050(f.household, context: f.context)
        #expect(f.household.categoryList.count == count) // only once
    }

    @Test func appIconsExist() {
        #expect(AppIconChoice.allCases.count == 8)
        for choice in AppIconChoice.allCases {
            #expect(UIImage(named: choice.preview) != nil)
        }
        #expect(AppIconChoice.standard.iconName == nil)
        #expect(AppIconChoice.ripple.iconName == "AppIcon-Ripple")
    }

    @Test func monthlyResultsLeaveOutDeposits() throws {
        let f = Fixture()
        let calendar = Calendar.current
        let thisMonth = MonthKey(date: .now)
        let start = thisMonth.adding(months: -2).firstDay()
        func day(_ monthOffset: Int, _ d: Int) -> Date {
            calendar.date(byAdding: DateComponents(month: monthOffset, day: d - 1, hour: 12), to: start)!
        }
        let current = Account(context: f.context)
        current.name = "Current"
        current.household = f.household
        let broker = Account(context: f.context)
        broker.name = "Broker"
        broker.kind = .investment
        broker.household = f.household
        let deposit = f.entry(1000, category: "ETF portfolio", kind: .transfer, date: day(0, 2))
        deposit.account = current
        deposit.toAccount = broker
        let holding = Holding(context: f.context)
        holding.name = "World ETF"
        holding.account = broker
        InvestmentStore.addTrade(.buy, quantity: 10, price: 100, fees: 0, date: day(0, 3), holding: holding, context: f.context)
        for (offset, close) in [(0, 100), (1, 110)] {
            let point = PricePoint(context: f.context)
            point.dayID = day(offset, 20).formatted(.iso8601.year().month().day())
            point.close = Decimal(close).number
            point.holding = holding
        }
        try f.context.save()
        let result = MonthlyResultsStore.result(f.household)
        #expect(result.months.count == 3)
        #expect(result.months[0].profit == 0) // the deposit isn't profit
        #expect(result.months[1].profit == 100)
        #expect(result.holdings[result.months[1].id]?.first?.name == "World ETF")
        #expect(result.total == 100)
    }

    @Test func receiptPhotoIsKeptAndLinksOpenQuickAdd() throws {
        let f = Fixture()
        let entry = f.entry(12, category: "Groceries")
        entry.receiptData = Data([1, 2, 3])
        try f.context.save()
        f.context.refresh(entry, mergeChanges: false)
        #expect(entry.receiptData == Data([1, 2, 3]))

        let model = AppModel(context: f.context)
        model.open(URL(string: "tide://scan")!)
        #expect(model.showsQuickAdd && model.startsWithScan)
        model.showsQuickAdd = false
        model.startsWithScan = false
        model.open(URL(string: "tide://add")!)
        #expect(model.showsQuickAdd && !model.startsWithScan)
        model.showsQuickAdd = false
        model.open(URL(string: "https://example.com")!)
        #expect(!model.showsQuickAdd)
    }
}

@Suite("Migration v11 → v12")
@MainActor
struct MigrationV11Tests {
    @Test func upgradesVersion11Store() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Tide.sqlite")
        let version11 = try #require(TideModel.history.first {
            $0.entitiesByName["Trip"] != nil && $0.entitiesByName["LedgerEntry"]?.attributesByName["receiptData"] == nil
        })
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: version11)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url, options: StoreMigrator.storeOptions)
        let old = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        old.persistentStoreCoordinator = coordinator
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: old)
        let entry = NSEntityDescription.insertNewObject(forEntityName: "LedgerEntry", into: old)
        entry.setValue(household, forKey: "household")
        entry.setValue(NSDecimalNumber(string: "7"), forKey: "baseAmount")
        let trip = NSEntityDescription.insertNewObject(forEntityName: "Trip", into: old)
        trip.setValue(household, forKey: "household")
        trip.setValue("Rome", forKey: "name")
        entry.setValue(trip, forKey: "trip")
        try old.save()
        for store in coordinator.persistentStores { try coordinator.remove(store) }

        #expect(try StoreMigrator.migrateIfNeeded(storeAt: url))
        let controller = PersistenceController(storeURL: url)
        let entries = try controller.viewContext.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))
        #expect(entries.first?.receiptData == nil)
        #expect(entries.first?.trip?.name == "Rome")
        let storeCoordinator = controller.container.persistentStoreCoordinator
        for store in storeCoordinator.persistentStores { try storeCoordinator.remove(store) }
    }
}

@Suite("0.5.2: Sparkasse import, goal page, tappable cards")
@MainActor
struct Version052Tests {
    let csv = """
    "Ordering account";"Booking";"Value date";"Booking text";"Reference";"Creditor ID";"Mandate reference";"Customer reference (end-to-end)";"Collector reference";"Debit original amount";"Returned payment fee reimbursement";"Beneficiary/Payer";"Account number/IBAN";"BIC (SWIFT code)";"Amount";"Currency";"Info";"Category"
    "DE00111111111111111111";"11.11.26";"11.11.26";"ECHTZEIT-UEBERWEISUNG";"12345 DATUM 11.11.2026, 09.58 UHR";"";"";"";"";"";"";"Broker Example GmbH";"DE00222222222222222222";"TESTDEFFXXX";"-11000";"EUR";"Transaction booked";""
    "DE00111111111111111111";"05.11.26";"05.11.26";"FOLGELASTSCHRIFT";"HAUSRAT 0001 05.11.2026";"DE99ZZZ0001";"MANDATE-1";"";"";"";"";"Example Versicherung AG";"DE00333333333333333333";"TESTDEFFXXX";"-1351";"EUR";"Transaction booked";""
    "DE00111111111111111111";"02.11.26";"01.11.26";"ECHTZEIT-GUTSCHRIFT";"Rent";"";"";"";"";"";"";"Sam Example";"DE00444444444444444444";"TESTDEFFXXX";"198000";"EUR";"Transaction booked";""
    "DE00111111111111111111";"02.11.26";"01.11.26";"ENTGELTABSCHLUSS";"Entgeltabrechnung";"";"";"";"";"";"";"";"";"";"-495";"EUR";"Transaction booked";""
    """

    @Test func importsSparkasseWithTransfersFeesAndNoDuplicates() throws {
        let f = Fixture()
        let giro = Account(context: f.context)
        giro.name = "Sparkasse"
        giro.household = f.household
        let broker = Account(context: f.context)
        broker.name = "Trading212"
        broker.kind = .investment
        broker.household = f.household
        broker.importNameList = ["Broker Example GmbH"]
        let revolut = Account(context: f.context)
        revolut.name = "Revolut"
        revolut.household = f.household
        revolut.importNameList = ["DE00444444444444444444"]
        try f.context.save()

        let table = try #require(CSVTable.parse(csv))
        let rows = Sparkasse.parse(table).rows
        let plan = Sparkasse.plan(rows, accountForIBAN: ["DE00111111111111111111": RevolutImport.key(giro)],
                                  accountForName: RevolutImport.labeledNames(f.household))
        #expect(RevolutImport.importItems(plan, household: f.household, context: f.context) == 4)

        let entries = try f.context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))
        let toBroker = try #require(entries.first { $0.toAccount == broker })
        #expect(toBroker.kind == .transfer && toBroker.base == 110 && toBroker.account == giro)
        let fromRevolut = try #require(entries.first { $0.account == revolut })
        #expect(fromRevolut.kind == .transfer && fromRevolut.toAccount == giro && fromRevolut.base == 1980)
        let fee = try #require(entries.first { $0.payee == "Sparkasse" })
        #expect(fee.category?.displayName == "Fees & charges")
        let insurance = try #require(entries.first { $0.payee == "Example Versicherung" })
        #expect(insurance.kind == .expense && insurance.base == Decimal(string: "13.51"))
        #expect(SubscriptionStore.mandate(in: insurance.note) == "MANDATE-1")

        // Importing the same file again finds everything.
        let imported = RevolutImport.importedRowIDs(f.household, context: f.context)
        #expect(plan.allSatisfy { $0.rowIDs.allSatisfy(imported.contains) })
        // The Revolut side of the same transfer, a day later in Revolut's file, is a duplicate.
        var revolutSide = plan[2]
        revolutSide.rowIDs = ["revolut|Current|2026-11-01 05:13:00|-1980|To Sparkasse"]
        revolutSide.date = revolutSide.date.addingTimeInterval(-86_400)
        #expect(RevolutImport.hasMatchingTransfer(revolutSide, household: f.household, context: f.context))
    }

    @Test func manualEntriesAreNotImportedTwice() throws {
        let f = Fixture()
        let giro = Account(context: f.context)
        giro.name = "Sparkasse"
        giro.household = f.household
        let typed = f.entry(Decimal(string: "13.51")!, place: "Example Versicherung", category: "Insurance",
                            date: Sparkasse.date("05.11.26")!.addingTimeInterval(36_000))
        typed.account = giro
        try f.context.save()
        let table = try #require(CSVTable.parse(csv))
        let plan = Sparkasse.plan(Sparkasse.parse(table).rows, accountForIBAN: ["DE00111111111111111111": RevolutImport.key(giro)],
                                  accountForName: [:])
        let insurance = try #require(plan.first { $0.mandate == "MANDATE-1" })
        #expect(RevolutImport.matchesManualEntry(insurance, household: f.household, context: f.context))
        #expect(!RevolutImport.matchesManualEntry(plan[3], household: f.household, context: f.context))
    }

    @Test func goalPaymentsAndActivityRequests() throws {
        let f = Fixture()
        let goal = SavingsGoal(context: f.context)
        goal.name = "UK Trip"
        goal.targetAmount = Decimal(2000).number
        goal.category = f.category("Travel fund")
        goal.household = f.household
        goal.createdAt = .now.addingTimeInterval(-86_400 * 30)
        f.entry(150, category: "Travel fund", kind: .transfer, date: .now.addingTimeInterval(-86_400 * 3))
        f.entry(100, category: "Travel fund", kind: .transfer, date: .now.addingTimeInterval(-86_400))
        f.entry(80, category: "Travel fund", kind: .transfer, date: .now.addingTimeInterval(-86_400 * 60)) // before the goal
        try f.context.save()
        let payments = GoalStore.payments(for: goal)
        #expect(payments.map(\.amount) == [100, 150])
        #expect(GoalStore.progress(for: goal).saved == 250)

        let model = AppModel(context: f.context)
        model.activityRequest = .reimbursements
        #expect(model.activityRequest == .reimbursements)
        #expect(ActivityRequest.month(MonthKey(date: .now)) != .reimbursements)
    }
}

@Suite("0.5.2: Control Center actions, removing a logo photo")
@MainActor
struct ControlAndLogoTests {
    @Test func controlButtonsOpenQuickAddAndScanner() async throws {
        // The intents announce what they want (any running Tide picks it up)…
        var heard: [String] = []
        let observer = NotificationCenter.default.addObserver(forName: .tideControlAction, object: nil, queue: nil) { note in
            if let action = note.userInfo?["action"] as? String { heard.append(action) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        _ = try await ScanReceiptIntent().perform()
        _ = try await AddTransactionIntent().perform()
        #expect(heard == ["scan", "add"])
        #expect(AddTransactionIntent.openAppWhenRun && ScanReceiptIntent.openAppWhenRun)

        // …and the app opens the right screen.
        let f = Fixture()
        let model = AppModel(context: f.context)
        model.handleControlAction(.scan)
        #expect(model.showsQuickAdd && model.startsWithScan)
        model.showsQuickAdd = false
        model.startsWithScan = false
        model.handleControlAction(.add)
        #expect(model.showsQuickAdd && !model.startsWithScan)
        // A request left while Tide was closed is picked up when it becomes active.
        model.showsQuickAdd = false
        UserDefaults.standard.set("scan", forKey: PendingControlAction.key)
        model.handleControlAction()
        #expect(model.showsQuickAdd && model.startsWithScan)
    }

    @Test func removingAPhotoBringsBackTheAutomaticLogo() throws {
        let f = Fixture()
        let place = try #require(PlaceStore.findOrCreate(named: "Amazon", in: f.household, context: f.context))
        place.autoLogoData = Data([9])
        place.logoData = Data([1])
        place.logoOriginalData = Data([2])
        place.logoCrop = LogoCrop(scale: 2).encoded
        PlaceStore.removePhoto(place)
        #expect(place.logoData == nil && place.logoOriginalData == nil && place.logoCrop == nil)
        #expect(LogoAppearance(place: place).autoImageData == Data([9]))
    }
}

@Suite("0.5.4: fill in missing RevPoints")
@MainActor
struct FillPointsTests {
    @Test func fillsPurchasesFromADateAtTheirRate() throws {
        let f = Fixture()
        let joint = Account(context: f.context)
        joint.name = "Joint"
        joint.household = f.household
        joint.collectsPoints = true
        joint.pointsPerEuro = NSDecimalNumber(string: "0.1")
        let partner = Member(context: f.context)
        partner.name = "Partner"
        partner.household = f.household
        PointsStore.setRate(Decimal(string: "0.25")!, on: joint, member: partner, place: nil, context: f.context)
        let other = Account(context: f.context)
        other.name = "Other bank"
        other.household = f.household
        let start = Date.now.addingTimeInterval(-86_400 * 30)

        let old = f.entry(50, category: "Groceries", date: .now.addingTimeInterval(-86_400 * 60)) // before the date
        let mine = f.entry(Decimal(string: "19.90")!, category: "Groceries", date: .now.addingTimeInterval(-86_400 * 10))
        let theirs = f.entry(20, category: "Restaurants", date: .now.addingTimeInterval(-86_400 * 5))
        theirs.payer = partner
        let typed = f.entry(30, category: "Groceries", date: .now.addingTimeInterval(-86_400 * 3))
        typed.pointsManual = true // a 0 typed on purpose
        let fee = f.entry(5, category: "Fees & charges", date: .now.addingTimeInterval(-86_400 * 2))
        let elsewhere = f.entry(40, category: "Groceries", date: .now.addingTimeInterval(-86_400 * 2))
        elsewhere.account = other
        for entry in [old, mine, theirs, typed, fee] { entry.account = joint }
        try f.context.save()

        let preview = PointsStore.missingPoints(f.household, context: f.context, from: start)
        #expect(preview.changes.count == 2)
        #expect(preview.after == Decimal(string: "6.99")) // 1,99 + 5,00
        PointsStore.apply(preview, context: f.context)
        #expect(mine.points == Decimal(string: "1.99"))
        #expect(theirs.points == 5)
        #expect(old.points == 0 && typed.points == 0 && fee.points == 0 && elsewhere.points == 0)
        // Nothing left to fill.
        #expect(PointsStore.missingPoints(f.household, context: f.context, from: start).changes.isEmpty)

        // Bulk Edit "from rate" only fills what's missing.
        mine.points = 9
        mine.pointsManual = true
        #expect(BulkEdit.fillPointsFromRate([old, mine, typed]) == 1)
        #expect(old.points == 5 && mine.points == 9 && typed.points == 0)
    }
}

@Suite("0.5.4: transfers without a payer")
@MainActor
struct TransferPayerTests {
    @Test func importedTransfersFromAJointAccountHaveNoPayer() throws {
        let f = Fixture()
        let joint = Account(context: f.context)
        joint.name = "Joint"
        joint.household = f.household
        let broker = Account(context: f.context)
        broker.name = "Broker"
        broker.kind = .investment
        broker.household = f.household
        broker.importNameList = ["Broker Example GmbH"]
        try f.context.save()
        let csv = """
        "Ordering account";"Booking";"Value date";"Booking text";"Reference";"Creditor ID";"Mandate reference";"Customer reference (end-to-end)";"Collector reference";"Debit original amount";"Returned payment fee reimbursement";"Beneficiary/Payer";"Account number/IBAN";"BIC (SWIFT code)";"Amount";"Currency";"Info";"Category"
        "DE00111111111111111111";"11.11.26";"11.11.26";"ECHTZEIT-UEBERWEISUNG";"12345";"";"";"";"";"";"";"Broker Example GmbH";"DE00222222222222222222";"TESTDEFFXXX";"-11000";"EUR";"Transaction booked";""
        "DE00111111111111111111";"12.11.26";"12.11.26";"KARTENZAHLUNG";"Shop";"";"";"";"";"";"";"Shop";"";"";"-1000";"EUR";"Transaction booked";""
        """
        let table = try #require(CSVTable.parse(csv))
        let plan = Sparkasse.plan(Sparkasse.parse(table).rows, accountForIBAN: ["DE00111111111111111111": RevolutImport.key(joint)],
                                  accountForName: RevolutImport.labeledNames(f.household))
        RevolutImport.importItems(plan, household: f.household, context: f.context)
        let entries = try f.context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))
        let transfer = try #require(entries.first { $0.kind == .transfer })
        #expect(transfer.payer == nil)
        let purchase = try #require(entries.first { $0.kind == .expense })
        #expect(purchase.payer != nil)
    }
}

@Suite("0.5.5: RevPoints rounded down")
@MainActor
struct PointsRoundingTests {
    @Test func oldRoundedSuggestionsAreCorrectedOnce() throws {
        let f = Fixture()
        let joint = Account(context: f.context)
        joint.name = "Joint"
        joint.household = f.household
        joint.collectsPoints = true
        joint.pointsPerEuro = NSDecimalNumber(string: "0.5")
        let suggested = f.entry(Decimal(string: "15.45")!, category: "Groceries")
        suggested.account = joint
        suggested.points = Decimal(string: "7.73")! // rounded up before 0.5.5
        let typed = f.entry(Decimal(string: "15.45")!, category: "Groceries")
        typed.account = joint
        typed.points = Decimal(string: "7.73")!
        typed.pointsManual = true
        let exact = f.entry(10, category: "Groceries")
        exact.account = joint
        exact.points = 5
        try f.context.save()
        UserDefaults.standard.removeObject(forKey: "fix.points055")
        #expect(PointsStore.fixRounding055(f.household, context: f.context) == 1)
        #expect(suggested.points == Decimal(string: "7.72"))
        #expect(typed.points == Decimal(string: "7.73"))
        #expect(exact.points == 5)
        #expect(PointsStore.fixRounding055(f.household, context: f.context) == 0) // only once
        #expect(CategorySymbols.all.contains { $0.id == "tide.glasses" })
        #expect(UIImage(named: "Symbol-glasses") != nil)
    }
}
