import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.5.10: pockets inside accounts, and the comdirect import.
@Suite("0.5.10")
@MainActor
struct Release0510Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household

        init() {
            household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
        }

        func category(_ name: String) -> BudgetCategory {
            let matches = household.categoryList.filter { $0.name == name }
            return matches.first { $0.parent != nil } ?? matches.first!
        }

        func account(_ name: String, _ kind: AccountKind = .current, opening: Decimal = 0) -> Account {
            let account = Account(context: context)
            account.name = name
            account.kind = kind
            account.currencyCode = "EUR"
            account.openingBalance = opening.number
            account.household = household
            try? context.save()
            return account
        }

        @discardableResult
        func entry(_ amount: Decimal, _ kind: EntryKind, from: Account? = nil, to: Account? = nil, pocket: Pocket? = nil,
                   toPocket: Pocket? = nil, category: String? = nil, date: Date = .now) -> LedgerEntry {
            let entry = LedgerEntry(context: context)
            entry.kind = kind
            entry.date = date
            entry.baseAmount = amount.number
            entry.originalAmount = amount.number
            entry.originalCurrency = "EUR"
            entry.category = category.map { self.category($0) }
            entry.household = household
            entry.account = from
            entry.toAccount = to
            entry.pocket = pocket
            entry.toPocket = toPocket
            try? context.save()
            return entry
        }
    }

    // MARK: - Schema

    @Test func schemaVersion16AddsPockets() {
        #expect(TideModel.currentVersion >= 16)
        let model = TideModel.shared
        #expect(model.entitiesByName["Pocket"] != nil)
        #expect(model.entitiesByName["LedgerEntry"]?.relationshipsByName["pocket"] != nil)
        #expect(model.entitiesByName["LedgerEntry"]?.relationshipsByName["toPocket"] != nil)
        #expect(model.entitiesByName["Account"]?.relationshipsByName["pockets"]?.deleteRule == .cascadeDeleteRule)
        let v15 = TideModel.history.first { $0.versionIdentifiers == ["15"] }
        #expect(v15?.entitiesByName["Pocket"] == nil) // v15 stays as it was
        #expect(v15?.entitiesByName["LedgerEntry"]?.attributesByName["verified"] != nil)
    }

    // MARK: - Balances

    @Test func pocketBalanceAndUnassigned() {
        let s = Setup()
        let main = s.account("Main", opening: 1000)
        let holiday = PocketStore.create(name: "Holiday", opening: 100, in: main, context: s.context)
        s.entry(30, .expense, from: main, pocket: holiday, category: "Groceries")
        s.entry(50, .income, from: main, pocket: holiday, category: "Salary")
        s.entry(20, .expense, from: main, category: "Groceries") // no pocket

        #expect(PocketStore.balance(of: holiday) == 120)          // 100 − 30 + 50
        #expect(AccountStore.balance(of: main) == 1000)           // 1000 − 30 + 50 − 20
        #expect(PocketStore.unassigned(main) == 880)
        #expect(PocketStore.canHavePockets(main))
        #expect(!PocketStore.canHavePockets(s.account("Visa", .creditCard)))
    }

    @Test func movingBetweenPocketsKeepsTheAccountBalance() {
        let s = Setup()
        let main = s.account("Main", opening: 500)
        let rent = PocketStore.create(name: "Rent", opening: 200, in: main, context: s.context)
        let fun = PocketStore.create(name: "Fun", in: main, context: s.context)

        let move = PocketStore.move(75, from: rent, to: fun, in: main, context: s.context)
        #expect(move != nil)
        #expect(PocketStore.isPocketMove(move!))
        #expect(move?.category == nil)
        #expect(PocketStore.balance(of: rent) == 125)
        #expect(PocketStore.balance(of: fun) == 75)
        #expect(AccountStore.balance(of: main) == 500)
        #expect(PocketStore.unassigned(main) == 300)
        #expect(PocketStore.label(for: move!) == "Rent → Fun")

        // From the unassigned part into a pocket.
        PocketStore.move(100, from: nil, to: fun, in: main, context: s.context)
        #expect(PocketStore.balance(of: fun) == 175)
        #expect(PocketStore.unassigned(main) == 200)
        #expect(PocketStore.move(0, from: rent, to: fun, in: main, context: s.context) == nil)
        #expect(PocketStore.move(10, from: rent, to: rent, in: main, context: s.context) == nil)
    }

    @Test func overdrawingIsAllowedButFlagged() {
        let s = Setup()
        let main = s.account("Main", opening: 100)
        let small = PocketStore.create(name: "Small", opening: 40, in: main, context: s.context)
        #expect(!PocketStore.wouldOverdraw(small, in: main, taking: 40))
        #expect(PocketStore.wouldOverdraw(small, in: main, taking: 41))
        #expect(PocketStore.wouldOverdraw(nil, in: main, taking: 61)) // unassigned is 60
        let move = PocketStore.move(90, from: small, to: nil, in: main, context: s.context)
        #expect(move != nil)
        #expect(PocketStore.balance(of: small) == -50)
    }

    @Test func movesDontCountAsSavingOrSpending() {
        let s = Setup()
        let main = s.account("Main", opening: 500)
        let a = PocketStore.create(name: "A", opening: 100, in: main, context: s.context)
        let b = PocketStore.create(name: "B", in: main, context: s.context)
        PocketStore.move(50, from: a, to: b, in: main, context: s.context)
        let snapshot = MonthSnapshot.build(for: MonthKey(date: .now), household: s.household, context: s.context)
        #expect(snapshot.summary.totalTransferred == 0)
        #expect(snapshot.summary.expenseSpent == 0)
        #expect(snapshot.summary.incomeReceived == 0)
    }

    @Test func deletingAPocketReturnsItsMoney() {
        let s = Setup()
        let main = s.account("Main", opening: 500)
        let trip = PocketStore.create(name: "Trip", opening: 100, in: main, context: s.context)
        let other = PocketStore.create(name: "Other", in: main, context: s.context)
        let spend = s.entry(30, .expense, from: main, pocket: trip, category: "Groceries")
        let toNothing = PocketStore.move(40, from: trip, to: nil, in: main, context: s.context)!
        let toOther = PocketStore.move(10, from: trip, to: other, in: main, context: s.context)!

        PocketStore.delete(trip, context: s.context)
        #expect(spend.pocket == nil)                       // the expense stays, untagged
        #expect(toNothing.isDeleted || toNothing.managedObjectContext == nil)                     // nothing left on either side
        #expect(toOther.managedObjectContext != nil && toOther.pocket == nil && toOther.toPocket == other)
        #expect(main.pocketList == [other])
        #expect(AccountStore.balance(of: main) == 470)     // 500 − 30
    }

    // MARK: - Account → pocket

    @Test func anAccountBecomesAPocketWithoutChangingNetWorth() {
        let s = Setup()
        let main = s.account("Main", opening: 1000)
        let savings = s.account("Savings", .savings, opening: 200)
        savings.importNameList = ["Instant Access"]
        s.entry(300, .transfer, from: main, to: savings)      // into savings
        s.entry(50, .expense, from: savings, category: "Groceries")
        s.entry(20, .transfer, from: savings, to: main)       // back out
        let worth = AccountStore.netWorth(s.household).total
        let savingsBefore = AccountStore.balance(of: savings)   // 200 + 300 − 50 − 20 = 430
        #expect(savingsBefore == 430)
        #expect(PocketStore.problem(savings, into: main) == nil)
        #expect(PocketStore.preview(savings, into: main).movesBetween == 2)

        let pocket = PocketStore.convert(savings, into: main, context: s.context)
        #expect(pocket != nil)
        #expect(!s.household.accountList.contains(savings))
        #expect(AccountStore.netWorth(s.household).total == worth)
        #expect(PocketStore.balance(of: pocket!) == savingsBefore)
        #expect(AccountStore.balance(of: main) == worth)
        #expect(PocketStore.unassigned(main) == worth - savingsBefore)
        #expect(pocket!.importNameList.contains("Instant Access"))

        let moves = AccountStore.entries(for: main).filter(PocketStore.isPocketMove)
        #expect(moves.count == 2)
        #expect(moves.allSatisfy { $0.category == nil })
        #expect(moves.contains { $0.pocket == nil && $0.toPocket == pocket })
        #expect(moves.contains { $0.pocket == pocket && $0.toPocket == nil })
    }

    @Test func accountsThatCantBecomePockets() {
        let s = Setup()
        let main = s.account("Main")
        let usd = s.account("Dollars")
        usd.currencyCode = "USD"
        let card = s.account("Visa", .creditCard)
        let withCard = s.account("Current")
        let debit = s.account("Debit", .debitCard)
        debit.parentAccount = withCard
        try? s.context.save()
        #expect(PocketStore.problem(main, into: main) != nil)
        #expect(PocketStore.problem(usd, into: main) != nil)
        #expect(PocketStore.problem(card, into: main) != nil)
        #expect(PocketStore.problem(withCard, into: main) != nil) // has a card
        #expect(PocketStore.convert(card, into: main, context: s.context) == nil)
    }

    // MARK: - Bulk edit

    @Test func bulkTaggingWithAPocket() {
        let s = Setup()
        let main = s.account("Main")
        let other = s.account("Other")
        let holiday = PocketStore.create(name: "Holiday", in: main, context: s.context)
        let one = s.entry(10, .expense, from: main, category: "Groceries")
        let two = s.entry(20, .expense, from: other, category: "Groceries")
        let into = s.entry(30, .transfer, from: other, to: main)

        BulkEdit.applyPocket(.pocket(holiday), to: [one, two, into])
        #expect(one.pocket == holiday)
        #expect(two.pocket == nil)                // another account's: left alone
        #expect(into.toPocket == holiday && into.pocket == nil)
        BulkEdit.applyPocket(.noPocket, to: [one, into])
        #expect(one.pocket == nil && into.toPocket == nil)

        // Moving a transaction to another account drops a pocket it can't be in.
        BulkEdit.applyPocket(.pocket(holiday), to: [one])
        BulkEdit.apply(to: [one], category: nil, account: other, payer: nil, country: nil)
        #expect(one.pocket == nil)
    }

    // MARK: - Backup

    @Test func pocketsSurviveABackup() throws {
        let s = Setup()
        let main = s.account("Main", opening: 100)
        let pocket = PocketStore.create(name: "Holiday", opening: 25, in: main, context: s.context)
        s.entry(10, .expense, from: main, pocket: pocket, category: "Groceries")
        let root = try BackupService.read(try BackupService.makeBackup(context: s.context))

        let other = Setup()
        try BackupService.restore(root, mode: .replace, context: other.context)
        let pockets = try other.context.fetch(NSFetchRequest<Pocket>(entityName: "Pocket"))
        #expect(pockets.count == 1)
        #expect(pockets.first?.account?.displayName == "Main")
        #expect(pockets.first.map { PocketStore.balance(of: $0) } == 15)
    }

    // MARK: - comdirect import

    private static let comdirectCSV = """
    ;
    "Umsätze Girokonto";"Zeitraum: 01.05.2026 - 06.12.2026";
    "Neuer Kontostand";"100,00 EUR";

    "Buchungstag";"Wertstellung (Valuta)";"Vorgang";"Buchungstext";"Umsatz in EUR";
    "06.11.2026";"06.11.2026";"Übertrag / Überweisung";"Auftraggeber: Max Muster Buchungstext: Taschengeld Ref. AAA111/1";"25,00";
    "02.11.2026";"02.11.2026";"Kartenverfügung";" Buchungstext: SHOPCO, DUBLIN IE Karte Nr. 1234 56XX XXXX 7890 Kartenzahlung comdirect Visa-Debitkarte 2026-10-29 00:00:00 Ref. BBB222/2";"-10,00";
    "14.05.2026";"14.05.2026";"Auszahlung GAA";"Auftraggeber: COMDIRECT Buchungstext: Bank, 650 DE Karte Nr. 1234 56XX XXXX 7890 Bargeldauszahlung Ref. DDD444/3";"-20,00";

    "Alter Kontostand";"546,29 EUR";
    """

    @Test func importsComdirectRows() throws {
        let s = Setup()
        let giro = s.account("Giro", opening: 0)
        let wallet = s.account("Wallet", .cash)
        let table = try #require(CSVTable.parse(Self.comdirectCSV))
        let rows = Comdirect.parse(table).rows
        let items = Comdirect.plan(rows, accountForSection: ["Girokonto": RevolutImport.key(giro)],
                                   accountForName: [Revolut.nameKey(Comdirect.cashName): RevolutImport.key(wallet)],
                                   incoming: [Revolut.nameKey("Max Muster"): .paidBy("Max")])
        #expect(RevolutImport.importItems(items, household: s.household, context: s.context) == 3)

        let all = try s.context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))
        let gift = try #require(all.first { $0.paidByOther })
        #expect(gift.kind == .transfer && gift.toAccount == giro && gift.account == nil && gift.otherPayer == "Max")
        let card = try #require(all.first { $0.placeName == "Shopco" })
        #expect(card.kind == .expense && card.account == giro)
        #expect(Calendar.current.component(.day, from: card.date ?? .now) == 29) // card day
        let cash = try #require(all.first { $0.kind == .transfer && !$0.paidByOther })
        #expect(cash.account == giro && cash.toAccount == wallet)
        #expect(abs(AccountStore.balance(of: giro) - (-5)) < 0.005)
        #expect(abs(AccountStore.balance(of: wallet) - 20) < 0.005)

        // Importing the same file again finds every row already in Tide.
        let known = RevolutImport.importedRowIDs(s.household, context: s.context)
        #expect(items.allSatisfy { $0.rowIDs.allSatisfy(known.contains) })
        #expect(RevolutImport.bankName(for: rows[0].id) == "comdirect")
    }

    @Test func revolutPocketsAreTransfersBetweenPockets() throws {
        let s = Setup()
        let main = s.account("Revolut", opening: 0)
        let holiday = PocketStore.create(name: "Holiday", in: main, context: s.context)
        let csv = """
        Type,Product,Started Date,Completed Date,Description,Amount,Fee,Currency,State,Balance
        TRANSFER,Current,2026-05-01 10:00:00,2026-05-01 10:00:01,To Holiday,-40.00,0.00,EUR,COMPLETED,60.00
        TRANSFER,Savings,2026-05-01 10:00:00,2026-05-01 10:00:01,From Current,40.00,0.00,EUR,COMPLETED,40.00
        CARD_PAYMENT,Savings,2026-05-02 12:00:00,2026-05-02 12:00:01,Hotel,-15.00,0.00,EUR,COMPLETED,25.00
        """
        let rows = Revolut.parse(try #require(CSVTable.parse(csv))).rows
        let items = Revolut.plan(rows, accountForProduct: ["Current": RevolutImport.key(main), "Savings": RevolutImport.key(main)],
                                 accountForName: [:], pocketForProduct: ["Savings": RevolutImport.key(holiday)])
        let move = try #require(items.first { $0.kind == .transfer })
        #expect(move.account == move.toAccount)
        #expect(move.pocket == nil && move.toPocket == RevolutImport.key(holiday))
        let hotel = try #require(items.first { $0.kind == .expense })
        #expect(hotel.pocket == RevolutImport.key(holiday))

        #expect(RevolutImport.importItems(items, household: s.household, context: s.context) == 2)
        #expect(PocketStore.balance(of: holiday) == 25)     // +40 − 15
        #expect(AccountStore.balance(of: main) == -15)      // only the hotel left the account
        // The same move listed again is a duplicate, pockets included.
        #expect(items.filter { RevolutImport.hasMatchingTransfer($0, household: s.household, context: s.context) }.count == 1)
    }
}
