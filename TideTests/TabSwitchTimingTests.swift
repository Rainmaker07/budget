import CoreData
import Foundation
import Testing
import TideKit
@testable import Tide

/// Times what each tab works out when it appears, on a big household (about
/// 6,000 transactions over four accounts). Printed as "TIMING …" for the CI
/// log; the Mac's drawing time isn't included.
@Suite("Tab switch timing", .serialized)
@MainActor
struct TabSwitchTimingTests {
    @Test func timesWhatEachTabWorksOut() {
        var big: BigHousehold!
        BigHousehold.time("build 6,000 transactions") { big = BigHousehold() }
        let household = big.household
        let context = big.context

        // Spread the transactions over four accounts, as in a real household.
        var accounts: [Account] = [household.accountList.first].compactMap { $0 }
        for (index, kind) in [AccountKind.savings, .creditCard, .current].enumerated() {
            let account = Account(context: context)
            account.name = "Account \(index)"
            account.kind = kind
            account.currencyCode = "EUR"
            account.household = household
            accounts.append(account)
        }
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        for (index, entry) in ((try? context.fetch(request)) ?? []).enumerated() { entry.account = accounts[index % accounts.count] }
        try? context.save()
        let month = MonthKey(date: .now)
        let history = MonthSnapshot.HistoryCache()

        // Home
        BigHousehold.time("HOME month snapshot") { _ = MonthSnapshot.build(for: month, household: household, context: context, history: history) }
        BigHousehold.time("HOME comparison vs last month") {
            _ = ComparisonStore.compare(month, with: .lastMonth, household: household, context: context)
        }

        // Wealth + sidebar
        AccountStore.invalidateCache()
        BigHousehold.time("BALANCE of 4 accounts (cold)") { for account in accounts { _ = AccountStore.balance(of: account) } }
        BigHousehold.time("BALANCE of 4 accounts (cached)") { for account in accounts { _ = AccountStore.balance(of: account) } }
        AccountStore.invalidateCache()
        BigHousehold.time("WEALTH 12-month history, 4 accounts (cold)") {
            for account in accounts { _ = AccountStore.balanceHistory(account, months: 12) }
        }
        BigHousehold.time("WEALTH net worth (cached balances)") { _ = AccountStore.netWorth(household) }
        BigHousehold.time("WEALTH net worth history (12 months)") { _ = AccountStore.netWorthHistory(household) }
        BigHousehold.time("WEALTH savings rates (6 months)") { _ = AccountStore.savingsRates(household, context: context, months: 6) }
        BigHousehold.time("WEALTH account trail (one account)") { _ = AccountStore.balanceTrail(of: accounts[0]) }
        BigHousehold.time("SIDEBAR scope: entries of one account") { _ = AccountStore.entries(for: accounts[0]).map(\.objectID) }

        // Reports hub
        BigHousehold.time("REPORTS daily spending") { _ = ReportsStore.dailySpending(household, context: context, month: month) }
        BigHousehold.time("REPORTS breakdown this month") {
            _ = ReportsStore.breakdown(household, context: context, in: ReportPeriod.thisMonth.interval(), by: .category)
        }
        BigHousehold.time("REPORTS monthly flow (6)") { _ = ReportsStore.monthlyFlow(household, context: context, last: month, count: 6) }
        BigHousehold.time("REPORTS insights") { _ = ReportsStore.insights(household, context: context) }
        BigHousehold.time("REPORTS trips plan") { _ = TripStore.plan(household, context: context) }
        BigHousehold.time("REPORTS visited countries") { _ = ReportsStore.visitedCountries(household, context: context) }
        BigHousehold.time("REPORTS points (6 months)") { _ = PointsStore.months(household, context: context, last: month, count: 6) }
        BigHousehold.time("REPORTS projection (12 months)") {
            _ = ProjectionData.projection(household, context: context, current: AccountStore.netWorth(household).total, months: 12)
        }
        BigHousehold.time("REPORTS budget history (6 months)") { _ = ReportsStore.budgetHistory(household, context: context, last: month, count: 6) }
        BigHousehold.time("REPORTS category totals x2 (movers)") {
            _ = ReportsStore.categoryTotals(household, context: context, in: month.previous.interval())
            _ = ReportsStore.categoryTotals(household, context: context, in: month.previous.previous.interval())
        }

        // Activity table: fetch everything and build the display text per row.
        let all = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        all.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        all.relationshipKeyPathsForPrefetching = ["place", "category", "payer", "account", "toAccount"]
        var fetched: [LedgerEntry] = []
        BigHousehold.time("ACTIVITY fetch all transactions") { fetched = (try? context.fetch(all)) ?? [] }
        BigHousehold.time("ACTIVITY build \(fetched.count) rows") {
            for entry in fetched {
                _ = entry.title
                _ = entry.category?.path ?? entry.typeTitle
                _ = entry.account?.shortLabel
                _ = Money(entry.base, .eur).formatted(signed: true)
            }
        }
    }
}
