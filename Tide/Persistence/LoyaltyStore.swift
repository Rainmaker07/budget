import CoreData
import Foundation
import TideKit

@MainActor
enum LoyaltyStore {
    static func all(_ household: Household) -> [LoyaltyCard] {
        (household.loyaltyCards as? Set<LoyaltyCard> ?? [])
            .sorted { ($0.sortOrder, $0.displayName) < ($1.sortOrder, $1.displayName) }
    }

    @discardableResult
    static func add(name: String, number: String, codeType: CardCodeType, colorName: String, note: String?,
                    household: Household, context: NSManagedObjectContext) -> LoyaltyCard {
        let card = LoyaltyCard(context: context)
        card.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        card.number = number.trimmingCharacters(in: .whitespacesAndNewlines)
        card.codeType = codeType
        card.colorName = colorName
        card.note = note?.isEmpty == true ? nil : note
        card.sortOrder = Int16(min(all(household).count, Int(Int16.max)))
        card.household = household
        context.saveReporting()
        return card
    }

    /// The pass info for Apple Wallet (nil until a Pass Type ID is set up).
    static func passInfo(for card: LoyaltyCard) -> WalletPassInfo? {
        guard let setup = WalletSetup.current else { return nil }
        return WalletPassInfo(passTypeIdentifier: setup.passTypeIdentifier, teamIdentifier: setup.teamIdentifier,
                              serialNumber: card.objectID.uriRepresentation().lastPathComponent,
                              name: card.displayName, number: card.cardNumber, codeType: card.codeType,
                              backgroundColor: PassColor.rgb(card.colorName))
    }
}

enum PassColor {
    /// "rgb(r, g, b)" for a palette name, as Wallet wants it.
    static func rgb(_ name: String?) -> String {
        let values: [String: (Int, Int, Int)] = [
            "blue": (0, 122, 255), "indigo": (88, 86, 214), "purple": (175, 82, 222), "pink": (255, 45, 85),
            "red": (255, 59, 48), "orange": (255, 149, 0), "yellow": (200, 160, 0), "green": (40, 160, 70),
            "mint": (0, 170, 150), "teal": (48, 140, 160), "cyan": (50, 150, 200), "brown": (140, 100, 60), "gray": (110, 110, 120),
        ]
        let (r, g, b) = values[name ?? ""] ?? values["blue"]!
        return "rgb(\(r), \(g), \(b))"
    }
}
