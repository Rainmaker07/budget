import CoreData
import TideKit

/// The category tree a new household starts with. Everything can be
/// renamed, hidden or extended later.
enum StarterCategories {
    struct Group {
        let name: String
        let icon: String
        let color: String
        let children: [(String, String)]
    }

    static let tree: [CategoryKind: [Group]] = [
        .income: [
            Group(name: "Salary", icon: "briefcase.fill", color: "green", children: [
                ("Salary", "briefcase.fill"), ("Bonus", "sparkles"),
            ]),
            Group(name: "Side income", icon: "hammer.fill", color: "mint", children: [
                ("Freelance", "laptopcomputer"), ("Selling things", "tag.fill"),
            ]),
            Group(name: "Other income", icon: "gift.fill", color: "teal", children: [
                ("Gifts received", "gift.fill"), ("Refunds", "arrow.uturn.backward"), ("Interest & dividends", "percent"),
            ]),
        ],
        .expense: [
            Group(name: "Home", icon: "house.fill", color: "indigo", children: [
                ("Rent", "key.fill"), ("Utilities", "bolt.fill"), ("Internet & phone", "wifi"),
                ("Insurance", "shield.fill"), ("Maintenance", "wrench.and.screwdriver.fill"),
            ]),
            Group(name: "Food", icon: "fork.knife", color: "orange", children: [
                ("Groceries", "cart.fill"), ("Restaurants", "fork.knife"), ("Food delivery", "tide.delivery"),
                ("Coffee & snacks", "cup.and.saucer.fill"),
            ]),
            Group(name: "Transport", icon: "car.fill", color: "blue", children: [
                ("Fuel & charging", "fuelpump.fill"), ("Public transport", "tram.fill"),
                ("Car costs", "car.fill"), ("Parking", "parkingsign"), ("Taxi & Uber", "tide.taxi"),
            ]),
            Group(name: "Health", icon: "heart.fill", color: "red", children: [
                ("Pharmacy", "pills.fill"), ("Doctor", "stethoscope"), ("Fitness", "figure.run"),
            ]),
            Group(name: "Shopping", icon: "bag.fill", color: "pink", children: [
                ("Clothes", "tshirt.fill"), ("Electronics", "iphone"), ("Household", "sofa.fill"),
                ("Stationery", "tide.stationery"), ("Pet supplies", "tide.pets"),
            ]),
            Group(name: "Fun", icon: "party.popper.fill", color: "purple", children: [
                ("Going out", "music.note"), ("Hobbies", "paintpalette.fill"), ("Subscriptions", "tide.subscriptions"),
            ]),
            Group(name: "Travel", icon: "airplane", color: "cyan", children: [
                ("Flights & trains", "airplane"), ("Stays", "bed.double.fill"), ("Holiday spending", "sun.max.fill"),
            ]),
            Group(name: "Personal", icon: "person.fill", color: "yellow", children: [
                ("Personal care", "scissors"), ("Toiletries", "tide.toiletries"), ("Gifts given", "gift.fill"),
                ("Donations", "tide.donations"), ("Education", "book.fill"),
            ]),
            Group(name: "Other", icon: "ellipsis.circle.fill", color: "gray", children: [
                ("Fees & charges", "doc.text.fill"), ("Official fees", "tide.official"), ("Miscellaneous", "questionmark.circle.fill"),
            ]),
        ],
        .savings: [
            Group(name: "Savings", icon: "banknote.fill", color: "teal", children: [
                ("Emergency fund", "lifepreserver.fill"), ("Travel fund", "airplane"), ("Big purchases", "shippingbox.fill"),
            ]),
        ],
        .investment: [
            Group(name: "Investments", icon: "chart.line.uptrend.xyaxis", color: "green", children: [
                ("Pension", "figure.walk"), ("ETF portfolio", "chart.pie.fill"),
            ]),
        ],
        .debt: [
            Group(name: "Debts", icon: "creditcard.fill", color: "red", children: [
                ("Car loan", "car.fill"), ("Credit card", "creditcard.fill"), ("Student loan", "graduationcap.fill"),
            ]),
        ],
    ]

    /// Creates the starter tree. Returns subcategories keyed by name.
    @discardableResult
    static func install(in household: Household, context: NSManagedObjectContext) -> [String: BudgetCategory] {
        var byName: [String: BudgetCategory] = [:]
        var order: Int16 = 0
        for kind in CategoryKind.allCases {
            for group in tree[kind] ?? [] {
                let parent = BudgetCategory(context: context)
                parent.name = group.name
                parent.kindRaw = kind.rawValue
                parent.icon = group.icon
                parent.colorName = group.color
                parent.sortOrder = order
                parent.household = household
                order += 1
                byName[group.name] = parent

                for (index, child) in group.children.enumerated() {
                    let category = BudgetCategory(context: context)
                    category.name = child.0
                    category.icon = child.1
                    category.kindRaw = kind.rawValue
                    category.colorName = group.color
                    category.sortOrder = Int16(index)
                    category.parent = parent
                    category.household = household
                    // Subcategory names win lookups; "Salary" maps to the leaf.
                    byName[child.0] = category
                }
            }
        }
        return byName
    }
}

extension StarterCategories {
    /// 0.5.0: adds the new starter categories to existing households (only
    /// ones that don't exist yet; nothing is renamed), gives "Uber"/"Taxi"
    /// the taxi symbol and Subscriptions its new symbol. Runs once.
    @MainActor
    static func addNew050(_ household: Household, context: NSManagedObjectContext) {
        let key = SettingsKey.addedCategories050
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let all = household.categoryList
        func existing(_ name: String) -> BudgetCategory? {
            all.first { PlaceName.key($0.displayName) == PlaceName.key(name) }
        }
        let taxi = all.first { ["uber", "taxi", "taxis", "taxi & uber", "taxis & ubers"].contains(PlaceName.key($0.displayName)) }
        if let taxi, taxi.icon == nil || taxi.icon == "car.fill" || taxi.icon == "car.side.fill" { taxi.icon = "tide.taxi" }
        if let subscriptions = existing("Subscriptions"), subscriptions.icon == "play.rectangle.fill" {
            subscriptions.icon = "tide.subscriptions"
        }
        let additions: [(group: String, name: String, icon: String)] = [
            ("Food", "Food delivery", "tide.delivery"),
            ("Transport", "Taxi & Uber", "tide.taxi"), ("Shopping", "Stationery", "tide.stationery"),
            ("Shopping", "Pet supplies", "tide.pets"), ("Personal", "Toiletries", "tide.toiletries"),
            ("Personal", "Donations", "tide.donations"), ("Other", "Official fees", "tide.official"),
        ]
        let tops = household.topCategories(.expense, includeHidden: true)
        for item in additions {
            if item.name == "Taxi & Uber", taxi != nil { continue }
            guard existing(item.name) == nil else { continue }
            let parent = tops.first { PlaceName.key($0.displayName) == PlaceName.key(item.group) }
                ?? tops.first { PlaceName.key($0.displayName) == "other" }
            guard let parent else { continue }
            CategoryStore.create(name: item.name, kind: .expense, icon: item.icon, colorName: parent.colorName ?? "gray",
                                 parent: parent, household: household, context: context)
        }
        if context.hasChanges { context.saveReporting() }
    }
}

enum HouseholdBootstrap {
    /// The household on this device, nil if there is none. Throws when the
    /// data can't be read: that is not the same as having no budget.
    @MainActor
    static func existing(in context: NSManagedObjectContext) throws -> Household? {
        let request = NSFetchRequest<Household>(entityName: "Household")
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        request.fetchLimit = 1
        // A partner's device shows the budget shared with it, even if it once
        // made one of its own.
        if ICloudSync.isParticipant, let shared = PersistenceController.shared.sharedStore,
           context.persistentStoreCoordinator === shared.persistentStoreCoordinator {
            request.affectedStores = [shared]
        }
        return try context.fetch(request).first
    }

    /// Returns the household, creating a fresh one if there is none. The app
    /// asks first (`Launcher`), so a failed read never gets this far.
    @MainActor
    static func ensureHousehold(in context: NSManagedObjectContext) -> Household {
        do {
            if let found = try existing(in: context) { return found }
        } catch {
            fatalError("Tides could not read its data store: \(error)")
        }
        return create(in: context)
    }

    /// A new budget: one person, one account and the starter categories.
    @MainActor
    static func create(in context: NSManagedObjectContext) -> Household {
        let household = Household(context: context)
        household.name = "Our Budget"
        household.baseCurrency = CurrencyCode.eur.rawValue

        let me = Member(context: context)
        me.name = "Me"
        me.colorName = "blue"
        me.household = household

        let account = Account(context: context)
        account.name = "Current account"
        account.kindRaw = AccountKind.current.rawValue
        account.household = household

        StarterCategories.install(in: household, context: context)
        context.saveReporting()
        return household
    }
}
