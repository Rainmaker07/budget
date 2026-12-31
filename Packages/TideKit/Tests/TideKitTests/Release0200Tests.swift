import Foundation
import Testing
@testable import TideKit

/// 0.20.0
@Suite("0.20.0")
struct Release0200KitTests {
    @Test func aStockSplitIsOneEventWithTheChangeInShares() throws {
        let table = try #require(CSVTable.parse("""
        Action,Time,ISIN,Ticker,Name,No. of shares,ID
        Stock split close,2026-03-02 10:00:00,XX0000000001,EXA,Example Corp,3,a1
        Stock split open,2026-03-02 10:00:00,XX0000000001,EXA,Example Corp,12,a2
        """))
        let result = Trading212.parse(table)
        #expect(result.events.count == 1)
        #expect(result.events.first?.kind == .split)
        #expect(result.events.first?.quantity == 9)
        #expect(result.skipped.isEmpty)
    }

    @Test func halfASplitIsLeftToYou() throws {
        let table = try #require(CSVTable.parse("""
        Action,Time,ISIN,No. of shares,ID
        Stock split open,2026-03-02 10:00:00,XX0000000001,12,a2
        """))
        let result = Trading212.parse(table)
        #expect(result.events.isEmpty)
        #expect(result.skipped.count == 1)
    }

    @Test func interestIsChargedOnceAMonth() {
        let first = DebtPlanner.split(payment: 100, balance: 1200, interestRate: 12)
        #expect(first.interest == 12)
        let second = DebtPlanner.split(payment: 100, balance: 1112, interestRate: 12, alreadyCharged: first.interest)
        #expect(second.interest == 0)
        #expect(second.principal == 100)
    }

    @Test func theUnfinishedMonthIsNeitherBestNorAverage() {
        func month(_ number: Int, _ income: Decimal, _ spending: Decimal) -> ReportMath.FlowMonth {
            .init(month: MonthKey(year: 2026, month: number), income: income, spending: spending)
        }
        let months = [month(1, 100, 80), month(2, 100, 60), month(3, 0, 5)]
        let summary = ReportMath.year(months, unfinished: MonthKey(year: 2026, month: 3))
        #expect(summary.spending == 145)
        #expect(summary.averageSpending == 70)
        #expect(summary.worstMonth == MonthKey(year: 2026, month: 1))
    }
}
