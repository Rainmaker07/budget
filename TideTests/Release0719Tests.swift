import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.7.19: search by asking.
@Suite("0.7.19")
@MainActor
struct Release0719Tests {
    private func entry(_ amount: Decimal, place: String, category: BudgetCategory?, daysAgo: Int,
                       household: Household, context: NSManagedObjectContext) -> LedgerEntry {
        let entry = LedgerEntry(context: context)
        entry.kind = .expense
        entry.date = .now.addingTimeInterval(-Double(daysAgo) * 86_400)
        entry.baseAmount = amount.number
        entry.originalAmount = amount.number
        entry.originalCurrency = "EUR"
        entry.household = household
        entry.place = PlaceStore.findOrCreate(named: place, in: household, context: context)
        entry.payee = place
        entry.category = category
        return entry
    }

    @Test func aQuestionFiltersByCategoryAndAmount() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        let groceries = BudgetCategory(context: context)
        groceries.name = "Groceries"
        groceries.kindRaw = CategoryKind.expense.rawValue
        groceries.household = household
        let big = entry(80, place: "Marktplatz", category: groceries, daysAgo: 1, household: household, context: context)
        let small = entry(8, place: "Marktplatz", category: groceries, daysAgo: 1, household: household, context: context)
        let other = entry(90, place: "Kino", category: nil, daysAgo: 1, household: household, context: context)
        try? context.save()

        let asked = AskedSearch.read("groceries over 50 euros", ignored: [], context: context)
        #expect(asked.isStructured)
        #expect(asked.matches(big))
        #expect(!asked.matches(small))
        #expect(!asked.matches(other))
        #expect(asked.text == "")
    }

    @Test func aSingleWordStaysAPlainSearch() {
        let controller = PersistenceController(inMemory: true)
        let asked = AskedSearch.read("groceries", ignored: [], context: controller.viewContext)
        #expect(!asked.isStructured)
        #expect(asked.text == "groceries")
    }

    @Test func switchedOffChipsAreNotApplied() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let first = AskedSearch.read("spent last month", ignored: [], context: context)
        #expect(first.parsed.interval != nil)
        let id = first.chips.first { $0.kind == .date }!.id
        let second = AskedSearch.read("spent last month", ignored: [id], context: context)
        #expect(second.parsed.interval == nil)
    }
}
