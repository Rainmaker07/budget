import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// 0.8.7: data safety fixes and "Check my data".
@Suite("0.8.7")
@MainActor
struct Release087Tests {
    @MainActor
    private struct Setup {
        let controller = PersistenceController(inMemory: true)
        var context: NSManagedObjectContext { controller.viewContext }
        let household: Household

        init() {
            household = HouseholdBootstrap.ensureHousehold(in: controller.viewContext)
        }

        func account(_ name: String, kind: AccountKind = .current, opening: Decimal = 0) -> Account {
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
        func entry(_ amount: Decimal, in account: Account, date: Date = .now.addingTimeInterval(-3600)) -> LedgerEntry {
            let entry = LedgerEntry(context: context)
            entry.kind = .expense
            entry.date = date
            entry.baseAmount = amount.number
            entry.originalAmount = amount.number
            entry.originalCurrency = "EUR"
            entry.household = household
            entry.account = account
            try? context.save()
            return entry
        }
    }

    private func decimal(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))! }

    @Test func amountsKeepSignAndPrecision() {
        #expect(AmountParser.signed("-50") == -50)
        #expect(AmountParser.signed("1.234,56") == decimal("1234.56"))
        #expect(AmountParser.parse("1.234") == 1234)
        #expect(AmountParser.parse("103.375", precise: true) == decimal("103.375"))
        #expect(AmountParser.parse("0,125", precise: true) == decimal("0.125"))
    }

    @Test func backupKeepsTags() throws {
        let s = Setup()
        let entry = s.entry(5, in: s.account("Main"))
        let tag = Tide.Tag(context: s.context)
        tag.name = "Holiday"
        tag.household = s.household
        entry.mutableSetValue(forKey: "tags").add(tag)
        try s.context.save()

        let data = try BackupService.makeBackup(context: s.context)
        let root = try BackupService.read(data)
        try BackupService.restore(root, mode: .replace, context: s.context)

        let restored = try #require(try s.context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")).first)
        #expect((restored.value(forKey: "tags") as? Set<NSManagedObject>)?.first?.value(forKey: "name") as? String == "Holiday")
    }

    @Test func checkFindsAPositiveDebtAndADuplicate() throws {
        let s = Setup()
        DataCheck.ignored = []
        let loan = s.account("Loan", kind: .loan, opening: 500)
        let main = s.account("Main")
        let date = Date.now.addingTimeInterval(-7200)
        s.entry(9, in: main, date: date)
        s.entry(9, in: main, date: date)

        let issues = DataCheck.issues(s.household, context: s.context)
        #expect(issues.contains { $0.section == .signs })
        #expect(issues.filter { $0.section == .transactions }.count == 1)
        // Looking changes nothing.
        #expect(loan.openingBalance?.decimalValue == 500)

        let sign = try #require(issues.first { $0.section == .signs })
        sign.fixes.first?.apply()
        #expect(loan.openingBalance?.decimalValue == -500)
    }

    @Test func mergeKeepsMonthEndTotals() throws {
        let s = Setup()
        let a = s.account("A", opening: 100)
        let b = s.account("B", opening: 50)
        let month = MonthKey(date: .now).previous
        AccountStore.confirm(120, for: a, month: month, context: s.context)
        AccountMerge.merge(a, into: b, context: s.context)
        let snapshot = try #require(AccountStore.snapshots(for: b).first { $0.monthID == month.id })
        #expect(snapshot.balance?.decimalValue == 170)
    }
}
