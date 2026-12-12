import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.7.15: tags and organise rules (suggest only; you Apply or Skip).
@Suite("0.7.15")
@MainActor
struct Release0715Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household
        let groceries: BudgetCategory
        let other: BudgetCategory

        init() {
            let context = controller.viewContext
            household = HouseholdBootstrap.ensureHousehold(in: context)
            groceries = Self.category("Groceries", household, context)
            other = Self.category("Misc", household, context)
        }

        static func category(_ name: String, _ household: Household, _ context: NSManagedObjectContext) -> BudgetCategory {
            let category = BudgetCategory(context: context)
            category.name = name
            category.kindRaw = CategoryKind.expense.rawValue
            category.household = household
            try? context.save()
            return category
        }

        @discardableResult
        func entry(_ amount: Decimal, place: String, category: BudgetCategory? = nil) -> LedgerEntry {
            let entry = LedgerEntry(context: context)
            entry.kind = .expense
            entry.date = .now.addingTimeInterval(-3600)
            entry.baseAmount = amount.number
            entry.originalAmount = amount.number
            entry.originalCurrency = "EUR"
            entry.household = household
            entry.place = PlaceStore.findOrCreate(named: place, in: household, context: context)
            entry.payee = place
            entry.category = category
            try? context.save()
            return entry
        }

        func rule(_ text: String, category: BudgetCategory? = nil, rename: String? = nil, tag: Tide.Tag? = nil) -> OrganiseRule {
            let rule = OrganiseRule(context: context)
            rule.matchText = text
            rule.category = category
            rule.renameTo = rename
            rule.tag = tag
            rule.household = household
            try? context.save()
            return rule
        }
    }

    @Test func schemaVersion18AddsTagsAndRules() {
        #expect(TideModel.currentVersion >= 18)
        #expect(TideModel.shared.entitiesByName["Tag"] != nil)
        #expect(TideModel.shared.entitiesByName["OrganiseRule"] != nil)
        let v17 = TideModel.history.first { $0.versionIdentifiers == ["17"] }
        #expect(v17?.entitiesByName["Tag"] == nil)
        #expect(v17?.entitiesByName["Account"] != nil)
    }

    @Test func aRuleSuggestsButChangesNothingByItself() {
        let s = Setup()
        let entry = s.entry(20, place: "REWE Markt")
        _ = s.rule("rewe", category: s.groceries)
        let suggestions = OrganiseStore.suggestions(in: s.household, context: s.context)
        #expect(suggestions.count == 1)
        #expect(suggestions.first?.newCategory == s.groceries)
        #expect(entry.category == nil)
    }

    @Test func applyingChangesTheTransaction() {
        let s = Setup()
        let entry = s.entry(20, place: "REWE Markt")
        let tag = OrganiseStore.findOrCreateTag(named: "Food", in: s.household, context: s.context)
        _ = s.rule("rewe", category: s.groceries, rename: "Rewe", tag: tag)
        let suggestions = OrganiseStore.suggestions(in: s.household, context: s.context)
        OrganiseStore.apply(suggestions, in: s.household, context: s.context)
        #expect(entry.category == s.groceries)
        #expect(entry.placeName == "Rewe")
        #expect(entry.tagList.map(\.displayName) == ["Food"])
        // Nothing left to suggest.
        #expect(OrganiseStore.suggestions(in: s.household, context: s.context).isEmpty)
    }

    @Test func skippedSuggestionsStaySkipped() {
        let s = Setup()
        s.entry(20, place: "REWE Markt")
        _ = s.rule("rewe", category: s.groceries)
        OrganiseStore.skip(OrganiseStore.suggestions(in: s.household, context: s.context), context: s.context)
        #expect(OrganiseStore.suggestions(in: s.household, context: s.context).isEmpty)
    }

    @Test func alreadyOrganisedTransactionsAreNotSuggested() {
        let s = Setup()
        s.entry(20, place: "REWE Markt", category: s.groceries)
        s.entry(5, place: "Bakery", category: s.other)
        _ = s.rule("rewe", category: s.groceries)
        #expect(OrganiseStore.suggestions(in: s.household, context: s.context).isEmpty)
    }

    @Test func pausedRulesSuggestNothing() {
        let s = Setup()
        s.entry(20, place: "REWE Markt")
        let rule = s.rule("rewe", category: s.groceries)
        rule.isPaused = true
        try? s.context.save()
        #expect(OrganiseStore.suggestions(in: s.household, context: s.context).isEmpty)
    }

    @Test func tagTotalsAndExport() {
        let s = Setup()
        let tag = OrganiseStore.findOrCreateTag(named: "Holiday 2026", in: s.household, context: s.context)!
        let a = s.entry(30, place: "Hotel")
        s.entry(99, place: "Elsewhere")
        a.tags = [tag]
        try? s.context.save()
        let totals = OrganiseStore.totals(for: tag)
        #expect(totals.spent == 30)
        #expect(totals.count == 1)
        let csv = CSVService.export(s.household, tag: tag, context: s.context)
        #expect(csv.contains("Hotel"))
        #expect(!csv.contains("Elsewhere"))
    }

    @Test func tagsAreFoundByNameIgnoringCase() {
        let s = Setup()
        let first = OrganiseStore.findOrCreateTag(named: "Tax", in: s.household, context: s.context)
        let second = OrganiseStore.findOrCreateTag(named: " tax ", in: s.household, context: s.context)
        #expect(first === second)
    }

    @Test func deletingATagCanBeUndone() {
        let s = Setup()
        let tag = OrganiseStore.findOrCreateTag(named: "Tax", in: s.household, context: s.context)!
        let entry = s.entry(10, place: "Office")
        entry.tags = [tag]
        try? s.context.save()
        UndoCenter.shared.delete([tag], named: "Delete Tag", context: s.context)
        #expect(entry.tagList.isEmpty)
        UndoCenter.shared.undoFromToast()
        #expect(entry.tagList.map(\.displayName) == ["Tax"])
    }
}
