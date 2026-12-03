import CoreData
import Foundation
import SwiftUI
import Testing
import TideKit
@testable import Tide

/// 0.5.6: RevPoints for each person, rewards, merging accounts, tappable
/// reports, month swipes and steady menus.
@Suite("0.5.6")
@MainActor
struct Release056Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household
        let alex: Member
        let sam: Member

        init() {
            let context = controller.viewContext
            household = HouseholdBootstrap.ensureHousehold(in: context)
            for member in household.memberList { context.delete(member) }
            alex = Member(context: context)
            alex.name = "Alex"
            alex.sortOrder = 0
            alex.household = household
            sam = Member(context: context)
            sam.name = "Sam"
            sam.sortOrder = 1
            sam.household = household
            try? context.save()
        }

        func account(_ name: String, owner: Member? = nil, kind: AccountKind = .current, currency: String = "EUR",
                     opening: Decimal = 0) -> Account {
            let account = Account(context: context)
            account.name = name
            account.kind = kind
            account.currencyCode = currency
            account.owner = owner
            account.household = household
            account.openingBalance = NSDecimalNumber(decimal: opening)
            return account
        }

        @discardableResult
        func entry(_ amount: Decimal, on account: Account?, payer: Member? = nil, points: Decimal = 0, place: String? = nil,
                   kind: EntryKind = .expense, to: Account? = nil, date: Date = .now) -> LedgerEntry {
            let entry = LedgerEntry(context: context)
            entry.kind = kind
            entry.date = date
            entry.baseAmount = amount.number
            entry.originalAmount = amount.number
            entry.category = household.pickableCategories([.expense]).first
            entry.account = account
            entry.toAccount = to
            entry.payer = payer
            entry.household = household
            if points != 0 { entry.points = points }
            if let place { entry.place = PlaceStore.findOrCreate(named: place, in: household, context: context) }
            try? context.save()
            return entry
        }
    }

    // MARK: - RevPoints for each person

    @Test func pointsAreCountedForWhoeverPaid() throws {
        let s = Setup()
        let joint = s.account("Joint")
        joint.collectsPoints = true
        let card = s.account("Alex's card", owner: s.alex, kind: .debitCard)
        card.parentAccount = joint
        let samsOwn = s.account("Sam's account", owner: s.sam)
        samsOwn.collectsPoints = true
        s.entry(100, on: joint, payer: s.alex, points: 10)
        s.entry(50, on: joint, points: 5) // joint, nobody paid
        s.entry(30, on: samsOwn, points: 3) // Sam's own account
        s.entry(20, on: card, points: 2) // Alex's card on the joint account

        func balance(_ scope: PointsStore.Scope) -> Decimal { PointsStore.balance(s.household, context: s.context, scope: scope) }
        #expect(balance(.person(s.alex)) == 12)
        #expect(balance(.person(s.sam)) == 3)
        #expect(balance(.unassigned) == 5)
        #expect(balance(.both) == 20)

        PointsStore.redeem(4, note: nil, on: .now, member: s.alex, household: s.household, context: s.context)
        PointsStore.redeem(1, note: nil, on: .now, household: s.household, context: s.context) // nobody said
        #expect(balance(.person(s.alex)) == 8)
        #expect(balance(.person(s.sam)) == 3)
        #expect(balance(.both) == 15)
        #expect(PointsStore.redemptionsWithoutPerson(s.household, context: s.context).count == 1)

        let unassigned = PointsStore.unassigned(s.household, context: s.context)
        #expect(unassigned.count == 1)
        PointsStore.assign(unassigned, to: s.sam, context: s.context)
        #expect(balance(.person(s.sam)) == 8)
        #expect(PointsStore.unassigned(s.household, context: s.context).isEmpty)

        let alexEntries = PointsStore.earningEntries(s.household, context: s.context).filter { PointsStore.matches($0, .person(s.alex)) }
        let byAccount = PointsStore.byAccount(alexEntries)
        #expect(byAccount.map(\.points) == [12]) // the card counts for its account
        #expect(byAccount.first?.name == "Joint")
    }

    @Test func pointsPerHundredUsesTheLastMonthWithPoints() {
        let month = MonthKey(date: .now)
        let months = [
            PointsStore.Month(month: month.previous, earned: 5, redeemed: 0, spent: 100),
            PointsStore.Month(month: month, earned: 0, redeemed: 0, spent: 80), // spending, no points yet
        ]
        #expect(PointsStore.latestRate(months)?.month == month.previous)
        #expect(PointsStore.latestRate(months)?.perHundred == 5)
    }

    // MARK: - Rewards

    @Test func rewardShopsAreSeededOnceAndRedeemForAPerson() throws {
        let s = Setup()
        UserDefaults.standard.removeObject(forKey: "rewards.seeded.\(s.household.id?.uuidString ?? "default")")
        let shops = RewardStore.seedIfNeeded(s.household, context: s.context)
        #expect(shops.map(\.displayName) == ["Amazon", "Apple Store Online"])
        #expect(shops[0].amountList == [5, 10, 15, 25, 50, 100])
        #expect(shops[0].rate == 140)

        let joint = s.account("Joint")
        s.entry(100, on: joint, payer: s.alex, points: 1500)
        let vouchers = RevRewards.vouchers(amounts: shops[0].amountList, pointsPerEuro: shops[0].rate,
                                           balance: PointsStore.balance(s.household, context: s.context, scope: .person(s.alex)))
        let best = try #require(RevRewards.best(vouchers))
        #expect(best.amount == 10)
        let redemption = RewardStore.redeem(best, at: shops[0], member: s.alex, household: s.household, context: s.context)
        #expect(redemption.spent == 1400)
        #expect(redemption.member == s.alex)
        #expect(redemption.shop == shops[0])
        #expect(redemption.voucher?.decimalValue == 10)
        #expect(PointsStore.balance(s.household, context: s.context, scope: .person(s.alex)) == 100)

        // Removed shops don't come back.
        for shop in shops { s.context.delete(shop) }
        try s.context.save()
        #expect(RewardStore.seedIfNeeded(s.household, context: s.context).isEmpty)

        let custom = RewardStore.save(nil, name: " Zalando ", pointsPerEuro: 150, amounts: [20, 10, 10],
                                      household: s.household, context: s.context)
        #expect(custom.displayName == "Zalando")
        #expect(custom.amountList == [10, 20])
    }

    @Test func schemaVersion13HasRewardShops() {
        #expect(TideModel.currentVersion >= 13)
        let model = TideModel.shared
        #expect(model.entitiesByName["RewardShop"] != nil)
        let redemption = model.entitiesByName["PointsRedemption"]
        #expect(redemption?.relationshipsByName["member"] != nil)
        #expect(redemption?.relationshipsByName["shop"] != nil)
        let v12 = TideModel.history.first { $0.versionIdentifiers.contains("12") }
        #expect(v12 != nil)
        #expect(v12?.entitiesByName["RewardShop"] == nil) // v12 stays as it was
    }

    // MARK: - Merging accounts

    @Test func mergingMovesEverythingAndDropsTransfersBetween() throws {
        let s = Setup()
        let keep = s.account("Main", opening: 100)
        let old = s.account("Old bank", opening: 50)
        old.importNameList = ["OLD BANK GIRO"]
        let card = s.account("Old card", kind: .debitCard)
        card.parentAccount = old
        let euroElsewhere = s.account("Dollars", currency: "USD")

        let spend = s.entry(20, on: old)
        let cardSpend = s.entry(5, on: card)
        s.entry(200, on: old, kind: .transfer, to: keep) // between the two: removed
        s.entry(30, on: card, kind: .transfer, to: keep) // from the old card too
        let elsewhere = s.entry(10, on: old, kind: .transfer, to: euroElsewhere)

        let month = MonthKey(date: .now).previous.id
        for (account, amount) in [(keep, Decimal(400)), (old, Decimal(60))] {
            let snapshot = BalanceSnapshot(context: s.context)
            snapshot.monthID = month
            snapshot.balance = NSDecimalNumber(decimal: amount)
            snapshot.account = account
        }
        try s.context.save()

        #expect(AccountMerge.problem(old, euroElsewhere) != nil) // different currency
        #expect(!AccountMerge.targets(for: old, in: s.household).contains(euroElsewhere))
        let preview = AccountMerge.preview(old, into: keep)
        #expect(preview.transfersRemoved == 2)
        #expect(preview.transactions == 3)
        #expect(preview.cards == 1)

        AccountMerge.merge(old, into: keep, context: s.context)
        #expect(old.isDeleted || old.managedObjectContext == nil)
        #expect(spend.account == keep)
        #expect(cardSpend.account == card && card.parentAccount == keep)
        #expect(elsewhere.account == keep)
        #expect(AccountMerge.transfersBetween(keep, keep).isEmpty)
        #expect(AccountStore.entries(for: keep).filter { $0.kind == .transfer }.count == 1)
        #expect(keep.opening == 150)
        let snapshots = AccountStore.snapshots(for: keep)
        #expect(snapshots.count == 1)
        #expect(snapshots.first?.balance?.decimalValue == 460)
        #expect(keep.importNameList.contains("OLD BANK GIRO"))
        #expect(keep.importNameList.contains("Old bank"))
    }

    // MARK: - Place menu

    @Test func placeRatesCanBeSetForOnePerson() {
        let s = Setup()
        let joint = s.account("Joint")
        joint.collectsPoints = true
        joint.pointsPerEuro = NSDecimalNumber(string: "0.1")
        let uber = PlaceStore.findOrCreate(named: "Uber", in: s.household, context: s.context)
        PointsStore.setRate(5, on: joint, member: nil, place: uber, context: s.context)
        PointsStore.setRate(Decimal(string: "0.5")!, on: joint, member: s.alex, place: uber, context: s.context)
        #expect(PointsStore.rate(account: joint, member: s.alex, place: uber) == Decimal(string: "0.5"))
        #expect(PointsStore.rate(account: joint, member: s.sam, place: uber) == 5)
        #expect(PointsStore.rate(account: joint, member: s.sam, place: nil) == Decimal(string: "0.1"))
    }

    @Test func placeMenuOnlyRedrawsWhenWhatItShowsChanges() {
        let state = PlaceOptionsMenu.State(rateLines: [.init(account: "a", member: nil, title: "Joint · Everyone: account rate")],
                                           website: nil, showsOriginalToggle: false, usesOriginal: false,
                                           removesAutoLogo: true, findsLogo: false, country: "🇩🇪 Germany")
        let first = PlaceOptionsMenu(state: state) { _ in }
        let again = PlaceOptionsMenu(state: state) { _ in }
        #expect(first == again) // a page redraw with the same values
        var changed = state
        changed.website = "uber.com"
        #expect(first != PlaceOptionsMenu(state: changed) { _ in })
        #expect(StableMenu(key: 3, accessibilityLabel: "x") { EmptyView() } == StableMenu(key: 3, accessibilityLabel: "x") { EmptyView() })
        #expect(StableMenu(key: 3, accessibilityLabel: "x") { EmptyView() } != StableMenu(key: 4, accessibilityLabel: "x") { EmptyView() })
    }

    // MARK: - Reports and months

    @Test func reportSlicesOpenTheirTransactions() throws {
        let s = Setup()
        let joint = s.account("Joint")
        s.entry(12, on: joint, place: "Bakery")
        s.entry(8, on: joint, place: "Bakery")
        s.entry(30, on: joint, place: "Kiosk")
        let interval = MonthKey(date: .now).interval()
        for grouping in [ReportGrouping.place, .category, .account] {
            for slice in ReportsStore.breakdown(s.household, context: s.context, in: interval, by: grouping) {
                let entries = ReportsStore.entries(forSlice: slice.key, s.household, context: s.context, in: interval, by: grouping)
                #expect(entries.reduce(Decimal(0)) { $0 + $1.base } == slice.amount)
            }
        }
        let category = try #require(s.household.pickableCategories([.expense]).first)
        #expect(ReportsStore.entries(in: category, s.household, context: s.context, in: interval).count == 3)
    }

    @Test func swipesStopAtTheLatestMonth() {
        let now = MonthKey(date: .now)
        #expect(MonthSwipeRule.target(from: now, swipe: 80, latest: now) == now.previous)
        #expect(MonthSwipeRule.target(from: now, swipe: -80, latest: now) == nil)
        #expect(MonthSwipeRule.target(from: now.previous, swipe: -80, latest: now) == now)
        #expect(MonthSwipeRule.target(from: now, swipe: -80, latest: nil) == now.next)
    }
}
