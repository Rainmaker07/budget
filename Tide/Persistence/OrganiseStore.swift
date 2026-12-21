import CoreData
import Foundation
import TideKit

/// Tags and organise rules. Rules only ever *suggest*: nothing changes until
/// you Apply a suggestion, and Skip is remembered per transaction.
@MainActor
enum OrganiseStore {
    // MARK: Tags

    static func tags(in household: Household) -> [Tag] {
        (household.tags as? Set<Tag> ?? []).sorted {
            ($0.name ?? "").localizedCaseInsensitiveCompare($1.name ?? "") == .orderedAscending
        }
    }

    @discardableResult
    static func findOrCreateTag(named name: String, in household: Household, context: NSManagedObjectContext) -> Tag? {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if let existing = tags(in: household).first(where: {
            ($0.name ?? "").compare(cleaned, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }) { return existing }
        let tag = Tag(context: context)
        tag.name = cleaned
        tag.colorName = TidePalette.names[tags(in: household).count % TidePalette.names.count]
        tag.household = household
        return tag
    }

    /// What was spent and earned with a tag (budget amounts, not transfers).
    static func totals(for tag: Tag) -> (spent: Decimal, income: Decimal, count: Int) {
        var spent: Decimal = 0, income: Decimal = 0
        for entry in tag.entryList {
            switch entry.kind {
            case .expense: spent += entry.base
            case .income: income += entry.base
            default: break
            }
        }
        return (spent, income, tag.entryList.count)
    }

    // MARK: Rules

    static func rules(in household: Household) -> [OrganiseRule] {
        (household.organiseRules as? Set<OrganiseRule> ?? []).inStableOrder(\.sortOrder)
    }

    /// One proposed change: a rule and a transaction it would change.
    struct Suggestion: Identifiable {
        let entry: LedgerEntry
        let rule: OrganiseRule
        let newPlace: String?
        let newCategory: BudgetCategory?
        let newTag: Tag?

        var id: String { "\(entry.objectID.uriRepresentation().absoluteString)|\(rule.objectID.uriRepresentation().absoluteString)" }
    }

    /// The first active rule that would change each transaction and wasn't
    /// skipped for it. Transfers and exchanges are left alone.
    static func suggestions(in household: Household, context: NSManagedObjectContext) -> [Suggestion] {
        let rules = rules(in: household).filter { !$0.isPaused && !($0.matchText ?? "").isEmpty }
        guard !rules.isEmpty else { return [] }
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@", household)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        var result: [Suggestion] = []
        for entry in (try? context.fetch(request)) ?? [] where entry.kind == .expense || entry.kind == .income {
            guard let place = entry.placeName, !place.isEmpty else { continue }
            let skipped = entry.skippedRuleIDs
            for rule in rules {
                guard let ruleID = rule.id?.uuidString, !skipped.contains(ruleID),
                      RuleMatching.matches(place: place, pattern: rule.matchText ?? "") else { continue }
                if let suggestion = change(of: rule, for: entry, place: place) {
                    result.append(suggestion)
                    break
                }
            }
        }
        return result
    }

    private static func change(of rule: OrganiseRule, for entry: LedgerEntry, place: String) -> Suggestion? {
        var newPlace: String?
        if let target = rule.renameTo?.trimmingCharacters(in: .whitespaces), !target.isEmpty,
           PlaceName.key(target) != PlaceName.key(place), !entry.verified {
            newPlace = target
        }
        var newCategory: BudgetCategory?
        if let category = rule.category, entry.category != category, entry.splitList.isEmpty,
           category.kind == (entry.kind == .income ? .income : .expense) {
            newCategory = category
        }
        var newTag: Tag?
        if let tag = rule.tag, !(entry.tags as? Set<Tag> ?? []).contains(tag) { newTag = tag }
        guard newPlace != nil || newCategory != nil || newTag != nil else { return nil }
        return Suggestion(entry: entry, rule: rule, newPlace: newPlace, newCategory: newCategory, newTag: newTag)
    }

    static func apply(_ suggestions: [Suggestion], in household: Household, context: NSManagedObjectContext) {
        for suggestion in suggestions {
            let entry = suggestion.entry
            if let name = suggestion.newPlace,
               let place = PlaceStore.findOrCreate(named: name, in: household, context: context) {
                entry.place = place
                entry.payee = place.name
            }
            if let category = suggestion.newCategory { entry.category = category }
            if let tag = suggestion.newTag { entry.mutableSetValue(forKey: "tags").add(tag) }
        }
        context.saveReporting()
    }

    static func skip(_ suggestions: [Suggestion], context: NSManagedObjectContext) {
        for suggestion in suggestions {
            guard let id = suggestion.rule.id?.uuidString else { continue }
            var ids = suggestion.entry.skippedRuleIDs
            ids.insert(id)
            suggestion.entry.skippedRuleIDs = ids
        }
        context.saveReporting()
    }
}
