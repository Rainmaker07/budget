import CoreData
import TideKit

/// Account balances, month-end check-ins, net worth and savings rate.
///
/// A balance is worked out from the most recent month-end check-in (or the
/// opening balance) plus every transaction since. Debts are stored as
/// negative balances (−8.600 € owed on a loan) and shown as "owed".
@MainActor
enum AccountStore {
    /// Signed change to `account`'s balance from one transaction.
    static func flow(of entry: LedgerEntry, for account: Account) -> Decimal {
        // A cash account set not to follow its transactions (0.7.13).
        guard !entry.isPending, account.transactionsChangeBalance else { return 0 }
        var change: Decimal = 0
        // Paid by someone else: nothing left your account, only what it paid into counts.
        if !entry.paidByOther, entry.account?.balanceAccount == account {
            let amount = value(of: entry, in: account)
            switch entry.kind {
            case .income: change += amount
            case .expense, .transfer: change -= amount
            }
        }
        if entry.kind == .transfer, entry.toAccount?.balanceAccount == account {
            // Paying down a debt only reduces it by the principal part.
            if account.kind.isLiability, let principal = entry.principalAmount?.decimalValue {
                change += principal
            } else {
                change += value(of: entry, in: account)
            }
        }
        return change
    }

    /// The transaction's amount in the account's currency.
    static func value(of entry: LedgerEntry, in account: Account) -> Decimal {
        if entry.original.currency == account.currency { return entry.original.amount }
        if account.currency == (entry.household?.currency ?? .eur) { return entry.base }
        let rate = ExchangeRateService.shared.rate(from: entry.household?.currency ?? .eur, to: account.currency,
                                                           on: entry.date ?? .now)
        return rate.map { $0.convert(Money(entry.base, $0.from)).amount } ?? entry.base
    }

    /// Every transaction that touches the account (including its cards').
    static func entries(for account: Account) -> [LedgerEntry] {
        var all = Set((account.entries as? Set<LedgerEntry>) ?? [])
        all.formUnion((account.incomingTransfers as? Set<LedgerEntry>) ?? [])
        for card in (account.cards as? Set<Account>) ?? [] {
            all.formUnion((card.entries as? Set<LedgerEntry>) ?? [])
            all.formUnion((card.incomingTransfers as? Set<LedgerEntry>) ?? [])
        }
        return all.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// One transaction and the balance right after it.
    struct TrailPoint: Identifiable {
        let id: NSManagedObjectID
        let date: Date
        let title: String
        let balance: Decimal
        /// What the transaction added to (or took from) the account.
        let change: Decimal
    }

    /// The balance after every transaction up to `now`, oldest first. It is
    /// worked out backwards from today's balance, so the last point always
    /// equals the balance shown for the account.
    static func balanceTrail(of account: Account, now: Date = .now) -> [TrailPoint] {
        let base = account.balanceAccount
        var running = balance(of: account, at: now)
        let limit = cutoff(now)
        var points: [TrailPoint] = []
        var corrections = base.adjustmentList.filter { ($0.date ?? .distantFuture) <= limit }
        /// Passing a "Set balance" going back: the balance before it is what
        /// the account came to then, without it.
        func pass(_ correction: BalanceAdjustment) {
            guard let date = correction.date else { return }
            let before = computeBalance(of: base, at: date.addingTimeInterval(-0.001))
            points.append(TrailPoint(id: correction.objectID, date: date, title: "Balance set by you",
                                     balance: correction.value, change: correction.value - before))
            running = before
        }
        // `entries(for:)` is newest first.
        for entry in entries(for: account) {
            guard let date = entry.date, date <= limit else { continue }
            while let last = corrections.last, (last.date ?? .distantPast) >= date { pass(corrections.removeLast()) }
            let change = flow(of: entry, for: base)
            points.append(TrailPoint(id: entry.objectID, date: date, title: entry.title, balance: running, change: change))
            running -= change
        }
        while !corrections.isEmpty { pass(corrections.removeLast()) }
        return points.reversed()
    }

    static func snapshots(for account: Account) -> [BalanceSnapshot] {
        ((account.snapshots as? Set<BalanceSnapshot>) ?? []).sorted { ($0.monthID ?? "") < ($1.monthID ?? "") }
    }

    // MARK: - Cache of current balances

    /// Current balances and month-end histories, worked out once and reused
    /// until any data changes (or a minute passes, for prices and exchange
    /// rates). Every screen asks for the same balances many times while it
    /// draws; going through all of an account's transactions each time made
    /// switching screens slow.
    private static var cache: [ObjectCacheKey: Any] = [:]
    private static var cacheStarted = Date.distantPast
    private static var observers: [NSObjectProtocol] = []

    /// Forgets every cached balance (called on any Core Data change).
    static func invalidateCache() {
        cache.removeAll()
    }

    private static func startObserving() {
        guard observers.isEmpty else { return }
        let handler: @Sendable (Notification) -> Void = { _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { AccountStore.invalidateCache() }
            } else {
                Task { @MainActor in AccountStore.invalidateCache() }
            }
        }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .NSManagedObjectContextObjectsDidChange, object: nil, queue: nil, using: handler),
            center.addObserver(forName: .NSManagedObjectContextDidSave, object: nil, queue: nil, using: handler),
        ]
    }

    /// The cached value for `key` and `account`, worked out when missing.
    /// Unsaved changes skip the cache, so a balance is never out of date.
    private static func cached<Value>(_ key: String, for account: NSManagedObject, compute: () -> Value) -> Value {
        startObserving()
        guard let context = account.managedObjectContext, !context.hasChanges, !account.objectID.isTemporaryID else {
            return compute()
        }
        if Date.now.timeIntervalSince(cacheStarted) > 60 {
            cache.removeAll()
            cacheStarted = .now
        }
        let fullKey = ObjectCacheKey(name: key, object: account.objectID)
        if let hit = cache[fullKey] as? Value { return hit }
        let value = compute()
        cache[fullKey] = value
        return value
    }

    /// A balance "now" includes everything dated today, also what's entered
    /// for later in the day, as budgets and reports count it already.
    static func cutoff(_ date: Date) -> Date {
        guard abs(date.timeIntervalSinceNow) < 1,
              let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: date)) else { return date }
        return tomorrow.addingTimeInterval(-1)
    }

    /// The balance at `date` (end of that moment). The current balance is
    /// cached until data changes.
    static func balance(of account: Account, at date: Date = .now) -> Decimal {
        if abs(date.timeIntervalSinceNow) < 1 {
            return cached("balance", for: account) { computeBalance(of: account, at: date) }
        }
        return computeBalance(of: account, at: date)
    }

    /// What each transaction did to an account, with its date.
    struct Flow {
        let date: Date
        let change: Decimal
    }

    /// Every dated transaction's effect on `account` (a balance account),
    /// worked out once so a history of many dates only adds them up.
    static func flows(for account: Account) -> [Flow] {
        entries(for: account).compactMap { entry in
            entry.date.map { Flow(date: $0, change: flow(of: entry, for: account)) }
        }
    }

    /// `preloaded` are the account's transactions (see `entries(for:)`), so a
    /// history of many dates loads and sorts them once instead of per date.
    private static func computeBalance(of account: Account, at date: Date, preloaded: [Flow]? = nil) -> Decimal {
        let account = account.balanceAccount
        // Precious metals: what the metal is worth (buying it isn't cash here).
        if account.kind == .metals {
            let isNow = abs(date.timeIntervalSinceNow) < 60
            return account.holdingList.reduce(account.opening) { $0 + InvestmentStore.value(of: $1, at: isNow ? nil : date) }
        }
        let limit = cutoff(date)
        // Investment accounts with holdings: cash (deposits, income, trades)
        // plus the market value of what's held. No check-ins needed.
        if !account.holdingList.isEmpty {
            let cash = (preloaded ?? flows(for: account)).reduce(account.opening + (account.cashAdjustment?.decimalValue ?? 0)) { total, item in
                guard item.date <= limit else { return total }
                return total + item.change
            } + InvestmentStore.tradeCashFlow(account, until: limit)
            let isNow = abs(date.timeIntervalSinceNow) < 60
            let market = account.holdingList.reduce(Decimal(0)) {
                $0 + InvestmentStore.value(of: $1, at: isNow ? nil : date)
            }
            return cash + market
        }
        // Start from the latest check-in whose month ended before `date`.
        var start = account.opening
        var since = Date.distantPast
        for snapshot in snapshots(for: account).reversed() {
            guard let monthID = snapshot.monthID, let month = MonthKey(id: monthID) else { continue }
            let end = month.next.firstDay()
            if end <= limit {
                start = snapshot.balance?.decimalValue ?? 0
                since = end
                break
            }
        }
        // A balance you set later than that is what counts from its moment on.
        var includesSince = true
        if let set = account.adjustmentList.last(where: { ($0.date ?? .distantFuture) <= limit }),
           let moment = set.date, moment >= since {
            start = set.value
            since = moment
            includesSince = false
        }
        return (preloaded ?? flows(for: account)).reduce(start) { total, item in
            guard item.date > since || (includesSince && item.date == since), item.date <= limit else { return total }
            return total + item.change
        }
    }

    static func ownBalanceAccounts(_ household: Household) -> [Account] {
        household.accountList.filter { $0.kind.hasOwnBalance }
    }

    /// Every account that ever had a balance, closed ones included: history
    /// counts a closed account up to the day it was closed.
    static func historyAccounts(_ household: Household) -> [Account] {
        (household.accounts as? Set<Account> ?? []).filter { $0.kind.hasOwnBalance }.inStableOrder(\.sortOrder)
    }

    /// When a closed account stopped counting; nil while it's open. Accounts
    /// archived before the date was kept stop at their last data.
    static func closedDate(_ account: Account) -> Date? {
        guard account.isArchived else { return nil }
        if let closed = account.closedAt { return closed }
        var dates = flows(for: account).map(\.date)
        dates += account.adjustmentList.compactMap(\.date)
        dates += snapshots(for: account).compactMap { $0.monthID.flatMap(MonthKey.init(id:))?.next.firstDay() }
        return dates.max() ?? .distantPast
    }

    /// Whether an account closed on `closed` (nil: open) is part of net worth at `date`.
    static func counts(closed: Date?, at date: Date) -> Bool {
        guard let closed else { return true }
        return date < closed && date.timeIntervalSinceNow < -60
    }

    /// Value in the household's currency (ECB rate for that day if needed).
    static func inBase(_ amount: Decimal, account: Account, on date: Date) -> Decimal {
        let base = account.household?.currency ?? .eur
        guard account.currency != base else { return amount }
        guard let rate = ExchangeRateService.shared.rate(from: account.currency, to: base, on: date) else { return amount }
        return (amount * rate.rate).rounded(scale: 2)
    }

    struct NetWorth: Hashable {
        var assets: Decimal
        var debts: Decimal
        var total: Decimal { assets - debts }
    }

    static func netWorth(_ household: Household, at date: Date = .now) -> NetWorth {
        var worth = NetWorth(assets: 0, debts: 0)
        for account in historyAccounts(household) where counts(closed: closedDate(account), at: date) {
            let value = inBase(balance(of: account, at: date), account: account, on: date)
            if value >= 0 { worth.assets += value } else { worth.debts += -value }
        }
        worth.assets += AssetStore.total(household, at: date)
        return worth
    }

    /// Net worth at the end of each of the last `months` months (the current
    /// month as of now), oldest first.
    static func netWorthHistory(_ household: Household, months: Int = 12, now: Date = .now) -> [(month: MonthKey, worth: NetWorth)] {
        if abs(now.timeIntervalSinceNow) < 1 {
            return cached("worthHistory\(months)", for: household) { computeNetWorthHistory(household, months: months, now: now) }
        }
        return computeNetWorthHistory(household, months: months, now: now)
    }

    private static func computeNetWorthHistory(_ household: Household, months: Int, now: Date) -> [(month: MonthKey, worth: NetWorth)] {
        let current = MonthKey(date: now)
        let accounts = historyAccounts(household)
        let closed = Dictionary(uniqueKeysWithValues: accounts.map { ($0.objectID, closedDate($0)) })
        // Each account's transactions are loaded and sorted once, not once
        // per month.
        let lists = Dictionary(uniqueKeysWithValues: accounts.map { ($0.objectID, flows(for: $0.balanceAccount)) })
        return (0..<months).reversed().map { offset in
            let month = current.adding(months: -offset)
            let date = offset == 0 ? now : month.next.firstDay().addingTimeInterval(-1)
            var worth = NetWorth(assets: 0, debts: 0)
            for account in accounts where counts(closed: closed[account.objectID] ?? nil, at: date) {
                let balance = monthEndBalance(account, month: month, current: current, now: now, preloaded: lists[account.objectID]).balance
                let value = inBase(balance, account: account, on: date)
                if value >= 0 { worth.assets += value } else { worth.debts += -value }
            }
            worth.assets += AssetStore.total(household, at: date)
            return (month, worth)
        }
    }

    /// Balance of one account at the end of each month, oldest first.
    static func balanceHistory(_ account: Account, months: Int = 12, now: Date = .now) -> [(month: MonthKey, balance: Decimal)] {
        if abs(now.timeIntervalSinceNow) < 1 {
            return cached("history\(months)", for: account) { computeBalanceHistory(account, months: months, now: now) }
        }
        return computeBalanceHistory(account, months: months, now: now)
    }

    private static func computeBalanceHistory(_ account: Account, months: Int, now: Date) -> [(month: MonthKey, balance: Decimal)] {
        let current = MonthKey(date: now)
        let list = flows(for: account.balanceAccount)
        return (0..<months).reversed().map { offset in
            let month = current.adding(months: -offset)
            return (month, monthEndBalance(account, month: month, current: current, now: now, preloaded: list).balance)
        }
    }

    /// The balance at the end of `month` (now, for the current month). A
    /// balance you entered for a finished month is used as it is; otherwise
    /// it is worked out from the latest earlier one plus the transactions.
    static func monthEndBalance(_ account: Account, month: MonthKey, current: MonthKey, now: Date,
                                preloaded: [Flow]?) -> (balance: Decimal, entered: Bool) {
        if month < current, usesEnteredBalances(account),
           let value = snapshot(for: account, month: month)?.balance?.decimalValue {
            return (value, true)
        }
        let date = month == current ? now : month.next.firstDay().addingTimeInterval(-1)
        return (computeBalance(of: account, at: date, preloaded: preloaded), false)
    }

    /// Metals and investments with holdings are valued by the market, not by entered balances.
    static func usesEnteredBalances(_ account: Account) -> Bool {
        let base = account.balanceAccount
        return base.kind != .metals && base.holdingList.isEmpty
    }

    // MARK: - Net worth in detail

    /// One account's month-end balances (in the household currency).
    struct AccountSeries: Identifiable {
        let account: Account
        /// Oldest first, matching `NetWorthBreakdown.months`.
        let values: [Decimal]
        /// Which months hold a balance you entered.
        let entered: [Bool]
        /// Which months are only carried over (no transactions, nothing entered).
        let gaps: Set<MonthKey>
        var id: NSManagedObjectID { account.objectID }
    }

    struct NetWorthBreakdown {
        let months: [MonthKey]
        let series: [AccountSeries]
        /// Other assets per month.
        let assets: [Decimal]
        /// Net worth per month: all accounts plus other assets.
        let totals: [Decimal]
    }

    /// The first month with a transaction or an entered balance, across all accounts.
    static func firstDataMonth(_ household: Household) -> MonthKey? {
        var first: MonthKey?
        for account in historyAccounts(household) {
            let base = account.balanceAccount
            var dates = flows(for: base).map(\.date)
            dates += snapshots(for: base).compactMap { $0.monthID.flatMap(MonthKey.init(id:))?.firstDay() }
            if let earliest = dates.min() {
                let month = MonthKey(date: earliest)
                first = first.map { min($0, month) } ?? month
            }
        }
        return first
    }

    /// Month-end net worth for `months` months, split by account, with the
    /// months an account has no data for marked.
    static func netWorthBreakdown(_ household: Household, months: Int, now: Date = .now) -> NetWorthBreakdown {
        let current = MonthKey(date: now)
        let keys = (0..<months).reversed().map { current.adding(months: -$0) }
        var series: [AccountSeries] = []
        for account in historyAccounts(household) {
            let closed = closedDate(account)
            let list = flows(for: account.balanceAccount)
            var values: [Decimal] = []
            var entered: [Bool] = []
            for month in keys {
                let result = monthEndBalance(account, month: month, current: current, now: now, preloaded: list)
                let date = month == current ? now : month.next.firstDay().addingTimeInterval(-1)
                let open = counts(closed: closed, at: date)
                values.append(open ? inBase(result.balance, account: account, on: date) : 0)
                entered.append(open && result.entered)
            }
            // A closed account with nothing in this stretch isn't listed.
            if closed != nil, values.allSatisfy({ $0 == 0 }) { continue }
            series.append(AccountSeries(account: account, values: values, entered: entered,
                                        gaps: Set(gaps(for: account, through: current.previous, flows: list))))
        }
        let assets = keys.map { month in
            AssetStore.total(household, at: month == current ? now : month.next.firstDay().addingTimeInterval(-1))
        }
        let totals = keys.indices.map { i in series.reduce(assets[i]) { $0 + $1.values[i] } }
        return NetWorthBreakdown(months: keys, series: series, assets: assets, totals: totals)
    }

    /// Months of the account that have no transactions and no entered
    /// balance, from its first data to the month before `through`'s end (a
    /// closed account stops at its last data).
    static func gaps(for account: Account, through: MonthKey, flows list: [Flow]? = nil) -> [MonthKey] {
        guard usesEnteredBalances(account) else { return [] }
        let base = account.balanceAccount
        let active = Set((list ?? flows(for: base)).map { MonthKey(date: $0.date) })
        let entered = Set(snapshots(for: base).compactMap { $0.monthID.flatMap(MonthKey.init(id:)) })
        return BalanceGaps.missing(activeMonths: active, enteredMonths: entered, through: through,
                                   closed: account.isArchived)
    }

    /// Every account month that still needs a balance.
    static func allGaps(_ household: Household, now: Date = .now) -> [(account: Account, month: MonthKey)] {
        let through = MonthKey(date: now).previous
        return ownBalanceAccounts(household).flatMap { account in
            gaps(for: account, through: through).map { (account, $0) }
        }
    }

    // MARK: - Month-end check-in

    /// The month to check in for: the current month in its last 3 days, the
    /// previous month in the first 10 days of a month, otherwise none.
    static func checkInMonth(now: Date = .now) -> MonthKey? {
        let month = MonthKey(date: now)
        let day = month.dayIndex(of: now)
        if day >= month.numberOfDays() - 2 { return month }
        if day <= 10 { return month.previous }
        return nil
    }

    static func snapshot(for account: Account, month: MonthKey) -> BalanceSnapshot? {
        snapshots(for: account).first { $0.monthID == month.id }
    }

    /// Accounts without a confirmed balance for the check-in month.
    static func pendingCheckIns(_ household: Household, now: Date = .now) -> [Account] {
        guard let month = checkInMonth(now: now) else { return [] }
        return ownBalanceAccounts(household).filter { usesEnteredBalances($0) && snapshot(for: $0, month: month) == nil }
    }

    /// Makes the account's balance `target` right now. It is kept as the
    /// balance from this moment on; earlier days and confirmed months stay as
    /// they were, and no transaction is invented. Returns false for accounts
    /// that can't be set this way (metals, investments with holdings).
    @discardableResult
    static func setBalance(_ target: Decimal, for account: Account, context: NSManagedObjectContext, now: Date = .now) -> Bool {
        let base = account.balanceAccount
        guard base.kind != .metals, base.holdingList.isEmpty else { return false }
        guard target != balance(of: base, at: now) else { return true }
        // Setting it again the same day replaces the earlier one.
        let adjustment = base.adjustmentList.first { $0.date.map { Calendar.current.isDate($0, inSameDayAs: now) } ?? false }
            ?? BalanceAdjustment(context: context)
        adjustment.date = now
        adjustment.amount = target.number
        adjustment.account = base
        context.saveReporting()
        invalidateCache()
        return true
    }

    /// An amount typed for an account as the balance Tide keeps: debts are
    /// typed as what's owed and kept as a negative balance.
    static func signed(_ typed: Decimal, for account: Account) -> Decimal {
        account.kind.isLiability ? -typed : typed
    }

    /// Confirms (or corrects) an account's balance at the end of `month`.
    static func confirm(_ balance: Decimal, for account: Account, month: MonthKey, context: NSManagedObjectContext) {
        let snapshot = self.snapshot(for: account, month: month) ?? BalanceSnapshot(context: context)
        snapshot.monthID = month.id
        snapshot.balance = balance.number
        snapshot.account = account
        context.saveReporting()
    }

    // MARK: - Savings rate

    /// Share of income not spent, per month: (income − expenses) / income.
    static func savingsRates(_ household: Household, context: NSManagedObjectContext, months: Int = 12,
                             now: Date = .now) -> [(month: MonthKey, income: Decimal, expenses: Decimal, rate: Double?)] {
        let current = MonthKey(date: now)
        return (0..<months).reversed().map { offset in
            let month = current.adding(months: -offset)
            let totals = MonthTotalsCache.shared.totals(for: month, household: household, context: context)
            let i = totals.income
            let e = totals.spending
            return (month, i, e, i > 0 ? ((i - e) / i).doubleValue : nil)
        }
    }

    // MARK: - Debts

    static func debts(_ household: Household) -> [DebtPlanner.Debt] {
        ownBalanceAccounts(household)
            .filter { $0.kind.isLiability }
            .map { account in
                DebtPlanner.Debt(id: account.objectID.uriRepresentation().absoluteString, name: account.displayName,
                                 balance: max(0, -balance(of: account)), interestRate: account.rate,
                                 minimumPayment: account.minimum)
            }
            .filter { $0.balance > 0 }
    }

    /// Fills in the interest/principal split for a payment to a debt account.
    static func splitDebtPayment(_ entry: LedgerEntry) {
        guard entry.kind == .transfer, let debt = entry.toAccount?.balanceAccount, debt.kind.isLiability else {
            entry.principalAmount = nil
            entry.interestAmount = nil
            return
        }
        let owed = max(0, -balance(of: debt, at: (entry.date ?? .now).addingTimeInterval(-1)))
        // One month of interest a month: what earlier payments this month
        // covered isn't charged again.
        var charged: Decimal = 0
        if let date = entry.date {
            let month = Calendar.current.dateInterval(of: .month, for: date)
            for other in entries(for: debt) where other != entry && other.kind == .transfer && other.toAccount?.balanceAccount == debt {
                if let day = other.date, day <= date, month?.contains(day) == true {
                    charged += other.interestAmount?.decimalValue ?? 0
                }
            }
        }
        let split = DebtPlanner.split(payment: entry.base, balance: owed, interestRate: debt.rate, alreadyCharged: charged)
        entry.interestAmount = split.interest.number
        entry.principalAmount = split.principal.number
    }
}
