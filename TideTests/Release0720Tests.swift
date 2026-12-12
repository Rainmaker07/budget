import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.7.20: loyalty cards and the Apple Wallet pass.
@Suite("0.7.20")
@MainActor
struct Release0720Tests {
    @Test func schemaVersion21AddsLoyaltyCards() {
        #expect(TideModel.currentVersion >= 21)
        #expect(TideModel.shared.entitiesByName["LoyaltyCard"] != nil)
        let v20 = TideModel.history.first { $0.versionIdentifiers == ["20"] }
        #expect(v20?.entitiesByName["LoyaltyCard"] == nil)
        #expect(v20?.entitiesByName["Asset"] != nil)
    }

    @Test func cardsKeepTheirOrderAndCode() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        let first = LoyaltyStore.add(name: "Coffee Club", number: "4006381333931", codeType: .ean13, colorName: "brown",
                                     note: nil, household: household, context: context)
        LoyaltyStore.add(name: "Gym", number: "M-1234", codeType: .qr, colorName: "red", note: "Front desk",
                         household: household, context: context)
        let all = LoyaltyStore.all(household)
        #expect(all.map(\.displayName) == ["Coffee Club", "Gym"])
        #expect(first.codeType == .ean13)
        #expect(all[1].note == "Front desk")
    }

    @Test func noPassWithoutASetup() {
        WalletSetup.reset()
        #expect(WalletSetup.current == nil)
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        let card = LoyaltyStore.add(name: "Gym", number: "123", codeType: .qr, colorName: "red", note: nil,
                                    household: household, context: context)
        #expect(LoyaltyStore.passInfo(for: card) == nil)
        #expect(throws: (any Error).self) { try WalletSetup.makePass(WalletPassInfo(passTypeIdentifier: "p", teamIdentifier: "t", serialNumber: "s", name: "n", number: "1", codeType: .qr)) }
    }

    @Test func passColorsAreRGBStrings() {
        #expect(PassColor.rgb("red") == "rgb(255, 59, 48)")
        #expect(PassColor.rgb("nonsense") == "rgb(0, 122, 255)")
    }

    @Test func aCodeImageIsDrawnForEveryType() {
        #expect(CardCodeView.image(type: .qr, value: "hello") != nil)
        #expect(CardCodeView.image(type: .code128, value: "ABC-123") != nil)
        #expect(CardCodeView.image(type: .aztec, value: "hello") != nil)
        #expect(CardCodeView.image(type: .qr, value: "") == nil)
    }
}
