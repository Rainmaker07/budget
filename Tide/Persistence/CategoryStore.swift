import CoreData
import TideKit

/// Adding, editing, reordering, moving, hiding and deleting categories.
@MainActor
enum CategoryStore {
    /// Creates a category. With a parent it's a subcategory and inherits the
    /// parent's kind and color.
    @discardableResult
    static func create(name: String, kind: CategoryKind, icon: String, colorName: String,
                       parent: BudgetCategory?, household: Household, context: NSManagedObjectContext) -> BudgetCategory {
        let category = BudgetCategory(context: context)
        category.name = PlaceName.clean(name)
        category.kindRaw = (parent?.kind ?? kind).rawValue
        category.icon = icon
        category.colorName = parent?.colorName ?? colorName
        category.parent = parent
        category.household = household
        let siblings = parent?.allChildren ?? household.topCategories(kind, includeHidden: true)
        category.sortOrder = (siblings.filter { $0 != category }.map(\.sortOrder).max() ?? -1) + 1
        context.saveReporting()
        return category
    }

    /// Saves new sort orders for an already-reordered list of siblings.
    static func applyOrder(_ categories: [BudgetCategory], context: NSManagedObjectContext) {
        for (index, category) in categories.enumerated() where category.sortOrder != Int16(index) {
            category.sortOrder = Int16(index)
        }
        context.saveReporting()
    }

    /// Moves a subcategory under another top-level category of the same kind.
    static func move(_ category: BudgetCategory, to newParent: BudgetCategory, context: NSManagedObjectContext) {
        guard category.parent != nil, newParent.parent == nil, newParent.kind == category.kind, newParent != category else { return }
        category.sortOrder = (newParent.allChildren.map(\.sortOrder).max() ?? -1) + 1
        category.parent = newParent
        category.colorName = newParent.colorName
        context.saveReporting()
    }

    /// Recolors a top-level category and its subcategories together.
    static func setColor(_ colorName: String, for category: BudgetCategory, context: NSManagedObjectContext) {
        category.colorName = colorName
        for child in category.allChildren { child.colorName = colorName }
        context.saveReporting()
    }

    static func setHidden(_ hidden: Bool, _ category: BudgetCategory, context: NSManagedObjectContext) {
        category.isHidden = hidden
        context.saveReporting()
    }

    /// Number of transactions filed under the category or its subcategories.
    static func transactionCount(_ category: BudgetCategory) -> Int {
        category.subtree.reduce(0) {
            $0 + (($1.entries as? Set<LedgerEntry>)?.count ?? 0) + (($1.splits as? Set<EntrySplit>)?.count ?? 0)
        }
    }

    /// Categories that transactions from `category` can be moved to before it
    /// is deleted: same kind, not inside the category being deleted.
    static func reassignTargets(for category: BudgetCategory) -> [BudgetCategory] {
        guard let household = category.household else { return [] }
        let excluded = Set(category.subtree.map(\.objectID))
        return household.pickableCategories([category.kind]).filter { !excluded.contains($0.objectID) }
    }

    /// Recurring items, subscriptions, goals, linked accounts and tidy-up
    /// rules of a category.
    private static let linkedRelations = ["recurringRules", "subscriptions", "goals", "accounts", "organiseRules"]

    static func linkedCount(_ category: BudgetCategory) -> Int {
        category.subtree.reduce(0) { total, node in
            total + linkedRelations.reduce(0) { $0 + ((node.value(forKey: $1) as? NSSet)?.count ?? 0) }
        }
    }

    /// Deletes a category and its subcategories. Their transactions and what
    /// is linked to them move to `target` first; their budgets are added to
    /// the target's when merging two categories, else deleted with them.
    static func delete(_ category: BudgetCategory, movingTransactionsTo target: BudgetCategory?, mergingBudgets: Bool = false,
                       context: NSManagedObjectContext) {
        // What Undo has to take back from the target.
        var added: [MonthlyBudget] = []
        var amounts: [(budget: MonthlyBudget, amount: NSDecimalNumber?)] = []
        UndoCenter.shared.delete([category], named: "Delete Category", context: context, revert: {
            for (budget, amount) in amounts where !budget.isDeleted { budget.amount = amount }
            for budget in added where !budget.isDeleted { context.delete(budget) }
        }, work: {
            if mergingBudgets, let target {
                var existing: [String: MonthlyBudget] = [:]
                for budget in (target.budgets as? Set<MonthlyBudget>) ?? [] {
                    if let month = budget.monthID { existing[month] = budget }
                }
                for node in category.subtree {
                    for budget in (node.budgets as? Set<MonthlyBudget>) ?? [] {
                        guard let month = budget.monthID else { continue }
                        if let held = existing[month] {
                            amounts.append((held, held.amount))
                            held.amount = (held.value + budget.value).number
                        } else {
                            let copy = MonthlyBudget(context: context)
                            copy.monthID = month
                            copy.amount = budget.amount
                            copy.rollsOver = budget.rollsOver
                            copy.category = target
                            copy.household = target.household
                            existing[month] = copy
                            added.append(copy)
                        }
                    }
                }
            }
            removeCategory(category, movingTransactionsTo: target, context: context)
        })
    }

    private static func removeCategory(_ category: BudgetCategory, movingTransactionsTo target: BudgetCategory?, context: NSManagedObjectContext) {
        let tree = category.subtree
        if let target {
            for node in tree {
                for entry in (node.entries as? Set<LedgerEntry>) ?? [] {
                    entry.category = target
                }
                for split in (node.splits as? Set<EntrySplit>) ?? [] {
                    split.category = target
                }
                for name in linkedRelations {
                    for object in (node.value(forKey: name) as? Set<NSManagedObject>) ?? [] {
                        object.setValue(target, forKey: "category")
                    }
                }
            }
        }
        let siblingsParent = category.parent
        context.delete(category) // cascades to subcategories and their budgets
        if let siblingsParent {
            applyOrder(siblingsParent.allChildren.filter { $0 != category }, context: context)
        }
    }

    /// A curated set of SF Symbols for category and place icons.
    static let iconChoices: [String] = CategorySymbols.all.map(\.id) + [
        "cart.fill", "basket.fill", "fork.knife", "cup.and.saucer.fill", "wineglass.fill", "birthday.cake.fill",
        "house.fill", "key.fill", "bolt.fill", "drop.fill", "flame.fill", "wifi",
        "phone.fill", "tv.fill", "shield.fill", "wrench.and.screwdriver.fill", "sofa.fill", "lightbulb.fill",
        "car.fill", "fuelpump.fill", "tram.fill", "bus.fill", "bicycle", "parkingsign",
        "airplane", "bed.double.fill", "suitcase.fill", "sun.max.fill", "beach.umbrella.fill", "map.fill",
        "heart.fill", "pills.fill", "stethoscope", "cross.case.fill", "figure.run", "dumbbell.fill",
        "bag.fill", "tshirt.fill", "shoe.fill", "iphone", "laptopcomputer", "headphones",
        "party.popper.fill", "music.note", "gamecontroller.fill", "film.fill", "book.fill", "paintpalette.fill",
        "play.rectangle.fill", "ticket.fill", "camera.fill", "scissors", "gift.fill", "graduationcap.fill",
        "pawprint.fill", "leaf.fill", "figure.and.child.holdinghands", "stroller.fill", "teddybear.fill", "hammer.fill",
        "briefcase.fill", "laptopcomputer.and.iphone", "tag.fill", "sparkles", "percent", "arrow.uturn.backward",
        "banknote.fill", "creditcard.fill", "chart.line.uptrend.xyaxis", "chart.pie.fill", "building.columns.fill", "lifepreserver.fill",
        "shippingbox.fill", "doc.text.fill", "ellipsis.circle.fill", "questionmark.circle.fill", "star.fill", "flag.fill",
    ]
}
