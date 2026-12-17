import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.8.3: sensitive fields are encrypted end to end in iCloud (schema v22).
@Suite("0.8.3")
@MainActor
struct Release083Tests {
    private func attribute(_ model: NSManagedObjectModel, _ entity: String, _ name: String) -> NSAttributeDescription? {
        model.entitiesByName[entity]?.attributesByName[name]
    }

    @Test func schemaVersion22MarksTheSensitiveFields() {
        #expect(TideModel.currentVersion >= 22)
        let model = TideModel.shared
        #expect(attribute(model, "LedgerEntry", "baseAmount")?.allowsCloudEncryption == true)
        #expect(attribute(model, "LedgerEntry", "originalAmount")?.allowsCloudEncryption == true)
        #expect(attribute(model, "LedgerEntry", "payee")?.allowsCloudEncryption == true)
        #expect(attribute(model, "LedgerEntry", "note")?.allowsCloudEncryption == true)
        #expect(attribute(model, "Account", "name")?.allowsCloudEncryption == true)
        #expect(attribute(model, "Account", "openingBalance")?.allowsCloudEncryption == true)
        #expect(attribute(model, "LoyaltyCard", "number")?.allowsCloudEncryption == true)
    }

    @Test func datesAndFlagsStayReadable() {
        let model = TideModel.shared
        #expect(attribute(model, "LedgerEntry", "date")?.allowsCloudEncryption == false)
        #expect(attribute(model, "LedgerEntry", "verified")?.allowsCloudEncryption == false)
        #expect(attribute(model, "Account", "kindRaw")?.allowsCloudEncryption == false)
    }

    @Test func nothingInOlderVersionsIsChanged() {
        let v21 = TideModel.history.first { $0.versionIdentifiers == ["21"] }
        #expect(v21 != nil)
        #expect(v21?.entitiesByName["LedgerEntry"]?.attributesByName["baseAmount"]?.allowsCloudEncryption == false)
    }

    @Test func everyEncryptedFieldIsADecimalOrAString() {
        for entity in TideModel.shared.entities {
            for attribute in entity.attributesByName.values where attribute.allowsCloudEncryption {
                #expect([.decimalAttributeType, .stringAttributeType].contains(attribute.attributeType))
            }
        }
    }

    @Test func dataStillOpensAndSavesWithTheNewModel() {
        let controller = PersistenceController(inMemory: true)
        let household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
        #expect(household.name == "Our Budget")
        #expect((try? controller.viewContext.save()) != nil)
    }
}
