import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.7.10: lists sorted by a stored position keep ties in one order.
@Suite("0.7.10")
@MainActor
struct Release0710Tests {
    @Test func accountsWithTheSamePositionKeepTheirOrder() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        for index in 0..<8 {
            let account = Account(context: context)
            account.name = "Account \(index)"
            account.kind = .current
            account.currencyCode = "EUR"
            account.sortOrder = 0
            account.household = household
        }
        try context.save()

        let first = household.accountList.map(\.objectID)
        #expect(first.count >= 8)
        for _ in 0..<20 {
            context.refreshAllObjects()
            #expect(household.accountList.map(\.objectID) == first)
        }
    }

    @Test func positionsComeFirst() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        for (name, position) in [("B", 2), ("A", 1), ("C", 0)] {
            let account = Account(context: context)
            account.name = name
            account.kind = .current
            account.currencyCode = "EUR"
            account.sortOrder = Int16(position)
            account.household = household
        }
        try context.save()
        let names = household.accountList.compactMap(\.name).filter { ["A", "B", "C"].contains($0) }
        #expect(names == ["C", "A", "B"])
    }
}
