import CoreData

/// Tide's Core Data schema, built in code so it's easy to review in diffs.
///
/// CloudKit rules this schema follows (needed for sync and couple sharing):
/// every attribute is optional or has a default, every relationship is
/// optional with an inverse, and there are no unique constraints.
///
/// Everything hangs off `Household`, so sharing a household with a partner
/// shares the whole budget.
///
/// Versions: every schema change adds a new version here instead of editing
/// an old one. `StoreMigrator` upgrades stores from any older version.
/// - v1 (0.1.0): households, members, categories, accounts, entries, budgets, snapshots, goals
/// - v2 (0.1.1): places (shops and vendors) with logos, linked from entries
/// - v3 (0.2.0): recurring items (linked to the entries they create), goal months
/// - v4 (0.3.0): split lines per category, card/account details and default
///   account per person, countries on entries and places, home country
/// - v5 (0.3.1): investments (holdings, trades, daily prices), account owner,
///   automatic place logos and websites, withholding tax on dividends
/// - v6 (0.4.0): automatic logos with their background removed (both
///   versions kept), whether a logo is dark
/// - v7 (0.4.1): names an account goes by in bank exports (for imports)
/// - v8 (0.4.5): currency exchanges (the amount and currency received),
///   original logo photo and its crop
/// - v9 (0.4.6): RevPoints on transactions and redemptions, accounts that
///   collect points, precious metals (metal, weight and fineness on holdings)
/// - v10 (0.4.7): how much of a transaction counts in budgets, reimbursements
///   (status and the refund that settled them), cash corrections on accounts
/// - v11 (0.4.9): saved trips (merged, added, edited, hidden) with bookings,
///   RevPoints with decimals and rates per account, person and place,
///   subscriptions with the charges that belong to them
/// - v12 (0.5.0): receipt photos on transactions
/// - v13 (0.5.6): RevPoints reward shops; whose points a redemption used,
///   and the shop and voucher it was for
/// - v14 (0.5.7): payments made by someone else (who paid), and the list of
///   people outside the household who pay for things
/// - v15 (0.5.8): transactions checked against the real one (verified, and when)
/// - v16 (0.5.10): pockets (sub-accounts inside an account) and the pocket
///   a transaction, or each side of a transfer, belongs to
/// - v17 (0.7.13): cash accounts whose balance transactions don't change
/// - v18 (0.7.15): tags (several per transaction) and organise rules
///   (place contains … → category, new place name, tag), with the rules
///   whose suggestion was skipped for a transaction
/// - v19 (0.7.16): the "Still using this?" answer on a subscription and when
///   it was given
/// - v20 (0.7.18): other assets (a house, a car …) with the values you gave them
/// - v21 (0.7.20): loyalty cards (name, number, code type, color)
/// - v22 (0.8.3): sensitive fields (amounts, names, notes, payees, numbers) are
///   end-to-end encrypted in iCloud
/// - v23 (0.9.x): transactions are indexed by date
/// - v24 (0.20.0): when an account was closed or an asset sold (history keeps
///   them), and balance corrections dated the day you made them
enum TideModel {
    static let currentVersion = 24

    /// The model the app runs on, bound to Tide's managed object classes.
    static let shared: NSManagedObjectModel = build(version: currentVersion, bindClasses: true)

    /// Older versions, newest first, for migrating existing stores. Not bound to
    /// classes, so they never compete with `shared` for the entity classes.
    static let history: [NSManagedObjectModel] = (1..<currentVersion).reversed().map {
        build(version: $0, bindClasses: false)
    }

    static func build(version: Int, bindClasses: Bool) -> NSManagedObjectModel {
        func entity<T: NSManagedObject>(_ name: String, _ managedClass: T.Type) -> NSEntityDescription {
            NSEntityDescription(name: name, className: bindClasses ? NSStringFromClass(managedClass) : "NSManagedObject")
        }

        let household = entity("Household", Household.self)
        household.attributes(common + [
            .string("name", default: "Our Budget"),
            .string("baseCurrency", default: "EUR"),
            .string("budgetModeRaw", default: "limits"),
        ])

        let member = entity("Member", Member.self)
        member.attributes(common + [
            .string("name", default: ""),
            .string("colorName", default: "blue"),
            .int16("sortOrder"),
        ])

        let category = entity("BudgetCategory", BudgetCategory.self)
        category.attributes(common + [
            .string("name", default: ""),
            .string("kindRaw", default: "expense"),
            .string("icon", default: "circle.fill"),
            .string("colorName", default: "blue"),
            .int16("sortOrder"),
            .bool("isHidden"),
            .bool("isPersonal"),
        ])

        let account = entity("Account", Account.self)
        account.attributes(common + [
            .string("name", default: ""),
            .string("kindRaw", default: "current"),
            .string("currencyCode", default: "EUR"),
            .string("icon", default: "building.columns.fill"),
            .string("colorName", default: "blue"),
            .decimal("openingBalance"),
            .decimal("interestRate"),
            .decimal("minimumPayment"),
            .int16("dueDay"),
            .int16("sortOrder"),
            .bool("isArchived"),
        ])

        let entry = entity("LedgerEntry", LedgerEntry.self)
        entry.attributes(common + [
            .string("kindRaw", default: "expense"),
            .date("date"),
            .string("payee"),
            .string("note"),
            .decimal("originalAmount"),
            .string("originalCurrency", default: "EUR"),
            .decimal("baseAmount"),
            .decimal("principalAmount", optionalNoDefault: true),
            .decimal("interestAmount", optionalNoDefault: true),
            .string("sourceRaw", default: "manual"),
            .string("externalID"),
            .bool("isPending"),
        ])

        let budget = entity("MonthlyBudget", MonthlyBudget.self)
        budget.attributes(common + [
            .string("monthID", default: ""),
            .decimal("amount"),
            .bool("rollsOver"),
        ])

        let snapshot = entity("BalanceSnapshot", BalanceSnapshot.self)
        snapshot.attributes(common + [
            .string("monthID", default: ""),
            .decimal("balance"),
        ])

        let goal = entity("SavingsGoal", SavingsGoal.self)
        goal.attributes(common + [
            .string("name", default: ""),
            .string("kindRaw", default: "save"),
            .string("icon", default: "star.fill"),
            .string("colorName", default: "teal"),
            .decimal("targetAmount"),
            .decimal("savedAmount"),
            .date("targetDate"),
            .int16("sortOrder"),
        ])

        // Household owns everything (cascade), so deleting or sharing it covers the whole budget.
        relate(household, "members", .toMany, .cascadeDeleteRule, member, "household", .toOne, .nullifyDeleteRule)
        relate(household, "categories", .toMany, .cascadeDeleteRule, category, "household", .toOne, .nullifyDeleteRule)
        relate(household, "accounts", .toMany, .cascadeDeleteRule, account, "household", .toOne, .nullifyDeleteRule)
        relate(household, "entries", .toMany, .cascadeDeleteRule, entry, "household", .toOne, .nullifyDeleteRule)
        relate(household, "budgets", .toMany, .cascadeDeleteRule, budget, "household", .toOne, .nullifyDeleteRule)
        relate(household, "goals", .toMany, .cascadeDeleteRule, goal, "household", .toOne, .nullifyDeleteRule)

        relate(category, "children", .toMany, .cascadeDeleteRule, category, "parent", .toOne, .nullifyDeleteRule)
        relate(category, "entries", .toMany, .nullifyDeleteRule, entry, "category", .toOne, .nullifyDeleteRule)
        relate(category, "budgets", .toMany, .cascadeDeleteRule, budget, "category", .toOne, .nullifyDeleteRule)
        relate(category, "goals", .toMany, .nullifyDeleteRule, goal, "category", .toOne, .nullifyDeleteRule)
        relate(category, "accounts", .toMany, .nullifyDeleteRule, account, "category", .toOne, .nullifyDeleteRule)

        relate(account, "entries", .toMany, .nullifyDeleteRule, entry, "account", .toOne, .nullifyDeleteRule)
        relate(account, "incomingTransfers", .toMany, .nullifyDeleteRule, entry, "toAccount", .toOne, .nullifyDeleteRule)
        relate(account, "snapshots", .toMany, .cascadeDeleteRule, snapshot, "account", .toOne, .nullifyDeleteRule)
        relate(account, "goals", .toMany, .nullifyDeleteRule, goal, "account", .toOne, .nullifyDeleteRule)

        relate(member, "paidEntries", .toMany, .nullifyDeleteRule, entry, "payer", .toOne, .nullifyDeleteRule)

        var entities = [household, member, category, account, entry, budget, snapshot, goal]

        if version >= 2 {
            let place = entity("Place", Place.self)
            place.attributes(common + [
                .string("name", default: ""),
                .string("colorName"),
                .string("emoji"),
                .string("symbol"),
                .binary("logoData"),
            ])
            relate(household, "places", .toMany, .cascadeDeleteRule, place, "household", .toOne, .nullifyDeleteRule)
            relate(place, "entries", .toMany, .nullifyDeleteRule, entry, "place", .toOne, .nullifyDeleteRule)
            entities.append(place)
        }

        if version >= 3 {
            // Emergency-fund goals: how many months of expenses to keep.
            goal.properties += [AttributeSpec.int16("targetMonths")].map(makeAttribute)

            let rule = entity("RecurringRule", RecurringRule.self)
            rule.attributes(common + [
                .string("name", default: ""),
                .string("kindRaw", default: "expense"),
                .decimal("amount"),
                .string("currencyCode", default: "EUR"),
                .string("cadenceRaw", default: "monthly"),
                .int16("interval"),
                .date("startDate"),
                .date("nextDate"),
                .date("endDate"),
                .bool("autoPost"),
                .bool("isPaused"),
                .string("note"),
            ])
            relate(household, "recurringRules", .toMany, .cascadeDeleteRule, rule, "household", .toOne, .nullifyDeleteRule)
            relate(category, "recurringRules", .toMany, .nullifyDeleteRule, rule, "category", .toOne, .nullifyDeleteRule)
            relate(account, "recurringRules", .toMany, .nullifyDeleteRule, rule, "account", .toOne, .nullifyDeleteRule)
            relate(member, "recurringRules", .toMany, .nullifyDeleteRule, rule, "payer", .toOne, .nullifyDeleteRule)
            relate(rule, "entries", .toMany, .nullifyDeleteRule, entry, "recurringRule", .toOne, .nullifyDeleteRule)
            if let place = entities.first(where: { $0.name == "Place" }) {
                relate(place, "recurringRules", .toMany, .nullifyDeleteRule, rule, "place", .toOne, .nullifyDeleteRule)
            }
            entities.append(rule)
        }

        if version >= 4 {
            household.properties += [AttributeSpec.string("homeCountry", default: "DE")].map(makeAttribute)
            account.properties += [
                AttributeSpec.string("institution"),
                AttributeSpec.string("last4"),
            ].map(makeAttribute)
            entry.properties += [AttributeSpec.string("countryCode")].map(makeAttribute)
            if let place = entities.first(where: { $0.name == "Place" }) {
                place.properties += [AttributeSpec.string("countryCode")].map(makeAttribute)
            }
            // A debit card belongs to its current account.
            relate(account, "cards", .toMany, .nullifyDeleteRule, account, "parentAccount", .toOne, .nullifyDeleteRule)
            relate(account, "defaultForMembers", .toMany, .nullifyDeleteRule, member, "defaultAccount", .toOne, .nullifyDeleteRule)

            let split = entity("EntrySplit", EntrySplit.self)
            split.attributes(common + [
                .decimal("amount"),
                .string("note"),
                .int16("sortOrder"),
            ])
            relate(entry, "splits", .toMany, .cascadeDeleteRule, split, "entry", .toOne, .nullifyDeleteRule)
            relate(category, "splits", .toMany, .nullifyDeleteRule, split, "category", .toOne, .nullifyDeleteRule)
            entities.append(split)
        }

        if version >= 5 {
            relate(member, "ownedAccounts", .toMany, .nullifyDeleteRule, account, "owner", .toOne, .nullifyDeleteRule)
            entry.properties += [AttributeSpec.decimal("taxAmount", optionalNoDefault: true)].map(makeAttribute)
            if let place = entities.first(where: { $0.name == "Place" }) {
                place.properties += [
                    AttributeSpec.string("website"),
                    AttributeSpec.binary("autoLogoData"),
                    AttributeSpec.date("autoLogoChecked"),
                    AttributeSpec.bool("autoLogoDisabled"),
                ].map(makeAttribute)
            }

            let holding = entity("Holding", Holding.self)
            holding.attributes(common + [
                .string("name", default: ""),
                .string("isin"),
                .string("symbol"),
                .string("currencyCode", default: "EUR"),
                .decimal("lastPrice", optionalNoDefault: true),
                .date("lastPriceAt"),
                .bool("manualPrice"),
                .int16("sortOrder"),
            ])
            let trade = entity("Trade", Trade.self)
            trade.attributes(common + [
                .string("sideRaw", default: "buy"),
                .date("date"),
                .decimal("quantity"),
                .decimal("price"),
                .string("priceCurrency", default: "EUR"),
                .decimal("amount"),
                .string("externalID"),
                .string("note"),
            ])
            let price = entity("PricePoint", PricePoint.self)
            price.attributes(common + [
                .string("dayID", default: ""),
                .decimal("close"),
            ])
            relate(account, "holdings", .toMany, .cascadeDeleteRule, holding, "account", .toOne, .nullifyDeleteRule)
            relate(holding, "trades", .toMany, .cascadeDeleteRule, trade, "holding", .toOne, .nullifyDeleteRule)
            relate(holding, "prices", .toMany, .cascadeDeleteRule, price, "holding", .toOne, .nullifyDeleteRule)
            relate(holding, "incomeEntries", .toMany, .nullifyDeleteRule, entry, "holding", .toOne, .nullifyDeleteRule)
            entities += [holding, trade, price]
        }

        if version >= 6, let place = entities.first(where: { $0.name == "Place" }) {
            place.properties += [
                AttributeSpec.binary("autoLogoClearData"),
                AttributeSpec.bool("autoLogoProcessed"),
                AttributeSpec.bool("autoLogoUseOriginal"),
                AttributeSpec.bool("autoLogoDark"),
            ].map(makeAttribute)
        }

        if version >= 7 {
            account.properties += [AttributeSpec.string("importNames")].map(makeAttribute)
        }

        if version >= 8 {
            entry.properties += [
                AttributeSpec.decimal("exchangeAmount", optionalNoDefault: true),
                AttributeSpec.string("exchangeCurrency"),
            ].map(makeAttribute)
            if let place = entities.first(where: { $0.name == "Place" }) {
                place.properties += [
                    AttributeSpec.binary("logoOriginalData"),
                    AttributeSpec.string("logoCrop"),
                ].map(makeAttribute)
            }
        }

        if version >= 9 {
            entry.properties += [AttributeSpec.int32("rewardPoints")].map(makeAttribute)
            account.properties += [AttributeSpec.bool("collectsPoints")].map(makeAttribute)
            if let holding = entities.first(where: { $0.name == "Holding" }) {
                holding.properties += [
                    AttributeSpec.string("metalRaw"),
                    AttributeSpec.decimal("unitGrams"),
                    AttributeSpec.decimal("fineness"),
                ].map(makeAttribute)
            }
            let redemption = entity("PointsRedemption", PointsRedemption.self)
            redemption.attributes(common + [
                .date("date"),
                .int32("points"),
                .string("note"),
            ])
            relate(household, "pointsRedemptions", .toMany, .cascadeDeleteRule, redemption, "household", .toOne, .nullifyDeleteRule)
            entities.append(redemption)
        }

        if version >= 10 {
            entry.properties += [
                AttributeSpec.decimal("countedAmount", optionalNoDefault: true),
                AttributeSpec.string("reimbursementRaw"),
            ].map(makeAttribute)
            account.properties += [AttributeSpec.decimal("cashAdjustment")].map(makeAttribute)
            // A refund settles one or more expenses.
            relate(entry, "settles", .toMany, .nullifyDeleteRule, entry, "settledBy", .toOne, .nullifyDeleteRule)
        }

        if version >= 11 {
            entry.properties += [
                AttributeSpec.decimal("pointsEarned"),
                AttributeSpec.bool("pointsManual"),
                AttributeSpec.bool("subscriptionChecked"),
            ].map(makeAttribute)
            account.properties += [AttributeSpec.decimal("pointsPerEuro")].map(makeAttribute)
            if let redemption = entities.first(where: { $0.name == "PointsRedemption" }) {
                redemption.properties += [AttributeSpec.decimal("pointsSpent")].map(makeAttribute)
            }

            let trip = entity("Trip", Trip.self)
            trip.attributes(common + [
                .string("name"),
                .date("start"),
                .date("end"),
                .string("countries"),
                .bool("includesHome"),
                .bool("isHidden"),
            ])
            relate(household, "trips", .toMany, .cascadeDeleteRule, trip, "household", .toOne, .nullifyDeleteRule)
            relate(trip, "bookings", .toMany, .nullifyDeleteRule, entry, "trip", .toOne, .nullifyDeleteRule)

            let rate = entity("PointsRate", PointsRate.self)
            rate.attributes(common + [.decimal("pointsPerEuro")])
            relate(account, "pointsRates", .toMany, .cascadeDeleteRule, rate, "account", .toOne, .nullifyDeleteRule)
            relate(member, "pointsRates", .toMany, .cascadeDeleteRule, rate, "member", .toOne, .nullifyDeleteRule)

            let subscription = entity("Subscription", Subscription.self)
            subscription.attributes(common + [
                .string("name"),
                .decimal("amount"),
                .string("cadenceRaw", default: "monthly"),
                .int16("interval"),
                .date("renewsOn"),
                .bool("keepsDay"),
                .bool("isCancelled"),
                .date("cancelledOn"),
                .date("endsOn"),
                .string("note"),
            ])
            relate(household, "subscriptions", .toMany, .cascadeDeleteRule, subscription, "household", .toOne, .nullifyDeleteRule)
            relate(subscription, "entries", .toMany, .nullifyDeleteRule, entry, "subscription", .toOne, .nullifyDeleteRule)
            relate(category, "subscriptions", .toMany, .nullifyDeleteRule, subscription, "category", .toOne, .nullifyDeleteRule)
            relate(account, "subscriptions", .toMany, .nullifyDeleteRule, subscription, "account", .toOne, .nullifyDeleteRule)
            relate(member, "subscriptions", .toMany, .nullifyDeleteRule, subscription, "payer", .toOne, .nullifyDeleteRule)
            if let place = entities.first(where: { $0.name == "Place" }) {
                relate(place, "pointsRates", .toMany, .cascadeDeleteRule, rate, "place", .toOne, .nullifyDeleteRule)
                relate(place, "subscriptions", .toMany, .nullifyDeleteRule, subscription, "place", .toOne, .nullifyDeleteRule)
            }
            entities += [trip, rate, subscription]
        }

        if version >= 12 {
            entry.properties += [AttributeSpec.binary("receiptData")].map(makeAttribute)
        }

        if version >= 13, let redemption = entities.first(where: { $0.name == "PointsRedemption" }) {
            let shop = entity("RewardShop", RewardShop.self)
            shop.attributes(common + [
                .string("name"),
                .decimal("pointsPerEuro"),
                .string("amounts"),
                .int16("sortOrder"),
            ])
            relate(household, "rewardShops", .toMany, .cascadeDeleteRule, shop, "household", .toOne, .nullifyDeleteRule)
            relate(shop, "redemptions", .toMany, .nullifyDeleteRule, redemption, "shop", .toOne, .nullifyDeleteRule)
            relate(member, "pointsRedemptions", .toMany, .nullifyDeleteRule, redemption, "member", .toOne, .nullifyDeleteRule)
            redemption.properties += [AttributeSpec.decimal("voucher", optionalNoDefault: true)].map(makeAttribute)
            entities.append(shop)
        }

        if version >= 14 {
            entry.properties += [
                AttributeSpec.bool("paidByOther"),
                AttributeSpec.string("otherPayer"),
            ].map(makeAttribute)
            household.properties += [AttributeSpec.string("otherPeople")].map(makeAttribute)
        }

        if version >= 15 {
            entry.properties += [
                AttributeSpec.bool("verified"),
                AttributeSpec.date("verifiedAt"),
            ].map(makeAttribute)
        }

        if version >= 16 {
            let pocket = entity("Pocket", Pocket.self)
            pocket.attributes(common + [
                .string("name", default: ""),
                .string("icon", default: "tray.fill"),
                .string("colorName", default: "teal"),
                .decimal("openingBalance"),
                .int16("sortOrder"),
                .bool("isArchived"),
                .string("importNames"),
            ])
            relate(account, "pockets", .toMany, .cascadeDeleteRule, pocket, "account", .toOne, .nullifyDeleteRule)
            relate(pocket, "entries", .toMany, .nullifyDeleteRule, entry, "pocket", .toOne, .nullifyDeleteRule)
            relate(pocket, "incomingTransfers", .toMany, .nullifyDeleteRule, entry, "toPocket", .toOne, .nullifyDeleteRule)
            entities.append(pocket)
        }

        if version >= 17 {
            account.properties += [AttributeSpec.bool("balanceIgnoresTransactions")].map(makeAttribute)
        }

        if version >= 18 {
            let tag = entity("Tag", Tag.self)
            tag.attributes(common + [
                .string("name", default: ""),
                .string("colorName", default: "teal"),
                .int16("sortOrder"),
            ])
            let organise = entity("OrganiseRule", OrganiseRule.self)
            organise.attributes(common + [
                .string("matchText", default: ""),
                .string("renameTo"),
                .bool("isPaused"),
                .int16("sortOrder"),
            ])
            entry.properties += [AttributeSpec.string("skippedRules")].map(makeAttribute)
            relate(household, "tags", .toMany, .cascadeDeleteRule, tag, "household", .toOne, .nullifyDeleteRule)
            relate(household, "organiseRules", .toMany, .cascadeDeleteRule, organise, "household", .toOne, .nullifyDeleteRule)
            relate(tag, "entries", .toMany, .nullifyDeleteRule, entry, "tags", .toMany, .nullifyDeleteRule)
            relate(category, "organiseRules", .toMany, .nullifyDeleteRule, organise, "category", .toOne, .nullifyDeleteRule)
            relate(tag, "organiseRules", .toMany, .nullifyDeleteRule, organise, "tag", .toOne, .nullifyDeleteRule)
            entities.append(contentsOf: [tag, organise])
        }

        if version >= 19 {
            entities.first { $0.name == "Subscription" }?.properties += [
                AttributeSpec.string("checkInAnswerRaw"),
                AttributeSpec.date("checkedInAt"),
            ].map(makeAttribute)
        }

        if version >= 20 {
            let asset = entity("Asset", Asset.self)
            asset.attributes(common + [
                .string("name", default: ""),
                .string("icon", default: "house.fill"),
                .string("colorName", default: "green"),
                .string("note"),
                .int16("sortOrder"),
                .bool("isArchived"),
            ])
            let value = entity("AssetValue", AssetValue.self)
            value.attributes(common + [
                .date("date"),
                .decimal("amount"),
            ])
            relate(household, "assets", .toMany, .cascadeDeleteRule, asset, "household", .toOne, .nullifyDeleteRule)
            relate(asset, "values", .toMany, .cascadeDeleteRule, value, "asset", .toOne, .nullifyDeleteRule)
            entities.append(contentsOf: [asset, value])
        }

        if version >= 21 {
            let card = entity("LoyaltyCard", LoyaltyCard.self)
            card.attributes(common + [
                .string("name", default: ""),
                .string("number", default: ""),
                .string("codeTypeRaw", default: "qr"),
                .string("colorName", default: "blue"),
                .string("note"),
                .int16("sortOrder"),
            ])
            relate(household, "loyaltyCards", .toMany, .cascadeDeleteRule, card, "household", .toOne, .nullifyDeleteRule)
            entities.append(card)
        }

        if version >= 24 {
            account.properties += [AttributeSpec.date("closedAt")].map(makeAttribute)
            entities.first { $0.name == "Asset" }?.properties += [AttributeSpec.date("closedAt")].map(makeAttribute)
            let adjustment = entity("BalanceAdjustment", BalanceAdjustment.self)
            adjustment.attributes(common + [
                .date("date"),
                .decimal("amount"),
            ])
            relate(account, "adjustments", .toMany, .cascadeDeleteRule, adjustment, "account", .toOne, .nullifyDeleteRule)
            entities.append(adjustment)
        }

        if version >= 22 {
            // Encrypted end to end in iCloud (CloudKit encrypted fields): every
            // amount and the free-text fields that say who, where or what.
            let encryptedStrings: Set<String> = ["name", "payee", "note", "number", "institution", "last4", "otherPayer",
                                                 "otherPeople", "importNames", "matchText", "renameTo", "isin", "website"]
            for entity in entities {
                for case let attribute as NSAttributeDescription in entity.properties {
                    let sensitive = attribute.attributeType == .decimalAttributeType
                        || (attribute.attributeType == .stringAttributeType && encryptedStrings.contains(attribute.name))
                    if sensitive { attribute.allowsCloudEncryption = true }
                }
            }
        }

        let model = NSManagedObjectModel()
        model.entities = entities
        // 23: transactions are found by date constantly. The modifier makes
        // Core Data upgrade existing stores so they get the index.
        if version >= 23, let entry = entities.first(where: { $0.name == "LedgerEntry" }),
           let date = entry.attributesByName["date"] {
            entry.indexes = [NSFetchIndexDescription(name: "byDate",
                                                     elements: [NSFetchIndexElementDescription(property: date, collationType: .binary)])]
            entry.versionHashModifier = "date-index"
        }
        model.versionIdentifiers = ["\(version)"]
        return model
    }

    private static let common: [AttributeSpec] = [
        .uuid("id"),
        .date("createdAt"),
    ]

    private enum Cardinality { case toOne, toMany }

    private static func relate(
        _ source: NSEntityDescription, _ name: String, _ cardinality: Cardinality, _ rule: NSDeleteRule,
        _ destination: NSEntityDescription, _ inverseName: String, _ inverseCardinality: Cardinality, _ inverseRule: NSDeleteRule
    ) {
        let forward = NSRelationshipDescription()
        forward.name = name
        forward.destinationEntity = destination
        forward.minCount = 0
        forward.maxCount = cardinality == .toMany ? 0 : 1
        forward.isOptional = true
        forward.deleteRule = rule

        let inverse = NSRelationshipDescription()
        inverse.name = inverseName
        inverse.destinationEntity = source
        inverse.minCount = 0
        inverse.maxCount = inverseCardinality == .toMany ? 0 : 1
        inverse.isOptional = true
        inverse.deleteRule = inverseRule

        forward.inverseRelationship = inverse
        inverse.inverseRelationship = forward
        source.properties.append(forward)
        destination.properties.append(inverse)
    }
}

/// A compact way to declare CloudKit-friendly attributes.
struct AttributeSpec {
    let name: String
    let type: NSAttributeType
    let defaultValue: Any?

    static func string(_ name: String, default value: String? = nil) -> AttributeSpec {
        AttributeSpec(name: name, type: .stringAttributeType, defaultValue: value)
    }
    static func uuid(_ name: String) -> AttributeSpec {
        AttributeSpec(name: name, type: .UUIDAttributeType, defaultValue: nil)
    }
    static func date(_ name: String) -> AttributeSpec {
        AttributeSpec(name: name, type: .dateAttributeType, defaultValue: nil)
    }
    static func decimal(_ name: String, optionalNoDefault: Bool = false) -> AttributeSpec {
        AttributeSpec(name: name, type: .decimalAttributeType,
                      defaultValue: optionalNoDefault ? nil : NSDecimalNumber.zero)
    }
    static func int32(_ name: String) -> AttributeSpec {
        AttributeSpec(name: name, type: .integer32AttributeType, defaultValue: NSNumber(value: 0))
    }
    static func int16(_ name: String) -> AttributeSpec {
        AttributeSpec(name: name, type: .integer16AttributeType, defaultValue: NSNumber(value: 0))
    }
    static func bool(_ name: String) -> AttributeSpec {
        AttributeSpec(name: name, type: .booleanAttributeType, defaultValue: NSNumber(value: false))
    }
    /// Binary data stored outside the database when large (photos).
    static func binary(_ name: String) -> AttributeSpec {
        AttributeSpec(name: name, type: .binaryDataAttributeType, defaultValue: nil)
    }
}

private extension NSEntityDescription {
    convenience init(name: String, className: String) {
        self.init()
        self.name = name
        self.managedObjectClassName = className
    }

    func attributes(_ specs: [AttributeSpec]) {
        properties += specs.map(makeAttribute)
    }
}

private func makeAttribute(_ spec: AttributeSpec) -> NSAttributeDescription {
    let attribute = NSAttributeDescription()
    attribute.name = spec.name
    attribute.attributeType = spec.type
    attribute.isOptional = true
    attribute.defaultValue = spec.defaultValue
    if spec.type == .binaryDataAttributeType {
        attribute.allowsExternalBinaryDataStorage = true
    }
    return attribute
}
