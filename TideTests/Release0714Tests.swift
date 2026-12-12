import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.7.14: undo after deleting, duplicate checks on import, hide amounts.
@Suite("0.7.14")
@MainActor
struct Release0714Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household

        init() {
            household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
        }

        func account(_ name: String) -> Account {
            let account = Account(context: context)
            account.name = name
            account.kind = .current
            account.currencyCode = "EUR"
            account.openingBalance = Decimal(0).number
            account.household = household
            try? context.save()
            return account
        }

        @discardableResult
        func entry(_ amount: Decimal, place: String, on date: Date = .now.addingTimeInterval(-3600),
                   in account: Account, source: EntrySource = .manual) -> LedgerEntry {
            let entry = LedgerEntry(context: context)
            entry.kind = .expense
            entry.date = date
            entry.baseAmount = amount.number
            entry.originalAmount = amount.number
            entry.originalCurrency = "EUR"
            entry.place = PlaceStore.findOrCreate(named: place, in: household, context: context)
            entry.payee = place
            entry.household = household
            entry.account = account
            entry.sourceRaw = source.rawValue
            try? context.save()
            return entry
        }

        func count() -> Int {
            ((try? context.count(for: NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))) ?? 0)
        }
    }

    @Test func undoBringsBackADeletedTransaction() {
        let s = Setup()
        let account = s.account("Main")
        let entry = s.entry(12, place: "Rewe", in: account)
        let id = entry.id
        UndoCenter.shared.delete([entry], named: "Delete Transaction", context: s.context)
        #expect(s.count() == 0)
        UndoCenter.shared.undoFromToast()
        #expect(s.count() == 1)
        let back = try? s.context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")).first
        #expect(back?.id == id)
        #expect(back?.placeName == "Rewe")
        #expect(back?.account == account)
        #expect(back?.base == 12)
    }

    @Test func undoWorksThroughTheWindowUndoManager() {
        let s = Setup()
        let account = s.account("Main")
        let entry = s.entry(5, place: "Bakery", in: account)
        let manager = UndoManager()
        UndoCenter.shared.undoManager = manager
        UndoCenter.shared.delete([entry], named: "Delete Transaction", context: s.context)
        #expect(manager.canUndo)
        #expect(s.count() == 0)
        manager.undo()
        #expect(s.count() == 1)
        #expect(manager.canRedo)
        manager.redo()
        #expect(s.count() == 0)
        manager.undo()
        #expect(s.count() == 1)
        UndoCenter.shared.undoManager = nil
        UndoCenter.shared.dismissToast()
    }

    @Test func importedRowsMatchOnDayAmountAndPlace() throws {
        let s = Setup()
        let account = s.account("Main")
        let csv = "Buchungstag;Empfänger;Betrag\n02.06.2026;REWE Markt;-44,39\n02.06.2026;REWE Markt;-44,39\n03.06.2026;Bäckerei;-3,20\n"
        let table = try #require(CSVTable.parse(csv))
        let mapping = CSVService.guessMapping(table)
        var rows = CSVService.rows(table, mapping: mapping, household: s.household, context: s.context)
        #expect(rows.map(\.isDuplicate) == [false, false, false])
        _ = CSVService.importRows(Array(rows.prefix(1)), into: account, household: s.household, context: s.context)
        rows = CSVService.rows(table, mapping: mapping, household: s.household, context: s.context)
        // One of the two identical purchases is already in Tide, the other is new.
        #expect(rows.map(\.isDuplicate) == [true, false, false])
    }

    @Test func aKeptDuplicateIsImportedAnyway() throws {
        let s = Setup()
        let account = s.account("Main")
        let table = try #require(CSVTable.parse("Buchungstag;Empfänger;Betrag\n02.06.2026;REWE Markt;-44,39\n"))
        let mapping = CSVService.guessMapping(table)
        var rows = CSVService.rows(table, mapping: mapping, household: s.household, context: s.context)
        _ = CSVService.importRows(rows, into: account, household: s.household, context: s.context)
        rows = CSVService.rows(table, mapping: mapping, household: s.household, context: s.context)
        #expect(rows.first?.isDuplicate == true)
        #expect(CSVService.importRows(rows, into: account, household: s.household, context: s.context) == 0)
        rows[0].keepDuplicate = true
        #expect(CSVService.importRows(rows, into: account, household: s.household, context: s.context) == 1)
    }
}
