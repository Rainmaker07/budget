import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.7.18: other assets in net worth.
@Suite("0.7.18")
@MainActor
struct Release0718Tests {
    private func day(_ offset: Int) -> Date { Date.now.addingTimeInterval(Double(offset) * 86_400) }

    @Test func schemaVersion20AddsAssets() {
        #expect(TideModel.currentVersion >= 20)
        #expect(TideModel.shared.entitiesByName["Asset"] != nil)
        #expect(TideModel.shared.entitiesByName["AssetValue"] != nil)
        let v19 = TideModel.history.first { $0.versionIdentifiers == ["19"] }
        #expect(v19?.entitiesByName["Asset"] == nil)
        #expect(v19?.entitiesByName["Subscription"] != nil)
    }

    @Test func anAssetIsWorthItsLatestValueAsOfADate() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        let asset = AssetStore.add(name: "Flat", icon: "house.fill", colorName: "green", value: 200_000, on: day(-400),
                                   household: household, context: context)
        AssetStore.record(210_000, on: day(-100), for: asset, context: context)
        #expect(AssetStore.value(of: asset, at: day(-500)) == 0)
        #expect(AssetStore.value(of: asset, at: day(-300)) == 200_000)
        #expect(AssetStore.value(of: asset, at: day(-50)) == 210_000)
        #expect(AssetStore.value(of: asset) == 210_000)
        #expect(asset.valueList.count == 2)
    }

    @Test func aSecondValueOnTheSameDayReplacesTheFirst() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        let asset = AssetStore.add(name: "Car", icon: "car.fill", colorName: "blue", value: 15_000, on: day(-1),
                                   household: household, context: context)
        AssetStore.record(14_500, on: day(-1), for: asset, context: context)
        #expect(asset.valueList.count == 1)
        #expect(AssetStore.value(of: asset) == 14_500)
    }

    @Test func assetsCountInNetWorthWithTheirOwnHistory() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        let before = AccountStore.netWorth(household).total
        let asset = AssetStore.add(name: "Flat", icon: "house.fill", colorName: "green", value: 100_000, on: day(-70),
                                   household: household, context: context)
        #expect(AccountStore.netWorth(household).total == before + 100_000)
        AssetStore.record(120_000, on: day(-5), for: asset, context: context)
        #expect(AccountStore.netWorth(household).total == before + 120_000)
        // Two months ago it was still worth the first value.
        #expect(AccountStore.netWorth(household, at: day(-40)).total == before + 100_000)
        // Five months, so the first ends before the asset on any day of a month.
        let history = AccountStore.netWorthHistory(household, months: 5)
        #expect(history.last?.worth.total == before + 120_000)
        #expect(history.first?.worth.total == before)
    }

    @Test func deletingAnAssetCanBeUndone() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        let asset = AssetStore.add(name: "Flat", icon: "house.fill", colorName: "green", value: 100_000, on: day(-3),
                                   household: household, context: context)
        UndoCenter.shared.delete([asset], named: "Delete Asset", context: context)
        #expect(AssetStore.all(household).isEmpty)
        UndoCenter.shared.undoFromToast()
        let back = AssetStore.all(household)
        #expect(back.count == 1)
        #expect(AssetStore.value(of: back[0]) == 100_000)
    }
}
