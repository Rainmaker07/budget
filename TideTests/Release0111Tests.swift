import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

@MainActor
struct Release0111Tests {
    @Test func aPartnerCantReplaceTheSharedBudget() {
        #expect(!BackupService.canReplace(participant: true, hasSharedStore: true))
        #expect(BackupService.canReplace(participant: false, hasSharedStore: true))
        #expect(BackupService.canReplace(participant: false, hasSharedStore: false))
        #expect(BackupService.canReplace(participant: true, hasSharedStore: false))
    }

    @Test func safetyCopiesDontPushOutWeeklyBackups() {
        func file(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/\(name).tide") }
        let safety = (1...10).map { file("Tides Backup \($0) (before restore)") }
        let weekly = (1...9).map { file("Tides Backup \($0)") }
        // Newest first, the safety copies all newer than the weekly ones.
        let expired = AutoBackup.expired(safety + weekly)
        #expect(Set(expired) == Set([safety[8], safety[9], weekly[8]]))
    }

    @Test func totalsLeaveOutWhatOthersPaid() {
        let context = PersistenceController(inMemory: true).viewContext
        func entry(_ kind: EntryKind, _ amount: Decimal, byOther: Bool = false) -> LedgerEntry {
            let entry = LedgerEntry(context: context)
            entry.kind = kind
            entry.baseAmount = NSDecimalNumber(decimal: amount)
            entry.paidByOther = byOther
            return entry
        }
        let all = [entry(.expense, 10), entry(.expense, 7, byOther: true), entry(.income, 100), entry(.transfer, 5)]
        let totals = ActivityTotals(all)
        #expect(totals.spent == 10)
        #expect(totals.received == 100)
        #expect(totals.moved == 5)
        #expect(totals.byOthers == 7)
        #expect(all.filter { ActivityView.Filter.paidByOthers.matches($0) }.count == 1)
        #expect(all.filter { ActivityView.Filter.kind(.expense).matches($0) }.count == 2)
    }
}
