import CoreData
import TideKit

/// Holdings, portfolio values and the Trading 212 import.
@MainActor
enum InvestmentStore {
    static func holdings(_ household: Household) -> [Holding] {
        household.accountList.flatMap(\.holdingList)
    }

    /// The price to value a holding with: latest quote, else latest close,
    /// else the last trade price.
    static func price(of holding: Holding, at date: Date? = nil) -> Decimal? {
        if let date {
            let day = date.formatted(.iso8601.year().month().day())
            if let point = holding.priceList.last(where: { ($0.dayID ?? "") <= day }), let close = point.close?.decimalValue {
                return close
            }
            return holding.tradeList.last(where: { ($0.date ?? .distantFuture) <= date })?.price?.decimalValue
        }
        return holding.price ?? holding.priceList.last?.close?.decimalValue ?? holding.tradeList.last?.price?.decimalValue
    }

    static func value(of holding: Holding, at date: Date? = nil) -> Decimal {
        if holding.isMetal { return metalValue(of: holding, at: date) }
        let quantity = date.map { Position.quantity(of: holding.records, at: $0) } ?? holding.position.quantity
        guard quantity > 0, let price = price(of: holding, at: date) else { return 0 }
        return (quantity * price).rounded(scale: 2)
    }

    // MARK: Precious metals

    /// Price per gram in euros for a metal item (never its purchase price).
    static func pricePerGram(of holding: Holding, at date: Date? = nil) -> Decimal? {
        if let date {
            let day = date.formatted(.iso8601.year().month().day())
            // Before the first price Tide fetched, the earliest one is the
            // best estimate (better than a value of 0).
            return (holding.priceList.last(where: { ($0.dayID ?? "") <= day }) ?? holding.priceList.first)?.close?.decimalValue
                ?? holding.price
        }
        return holding.price ?? holding.priceList.last?.close?.decimalValue
    }

    static func metalValue(of holding: Holding, at date: Date? = nil) -> Decimal {
        let pieces = date.map { Position.quantity(of: holding.records, at: $0) } ?? holding.position.quantity
        guard pieces > 0, let price = pricePerGram(of: holding, at: date) else { return 0 }
        return (Metal.pureGrams(unitGrams: holding.unitGrams?.decimalValue ?? 0,
                                fineness: holding.fineness?.decimalValue ?? 0, pieces: pieces) * price).rounded(scale: 2)
    }

    /// Adds a metal item: one buy of `pieces` for what it cost (0 if unknown).
    @discardableResult
    static func addMetal(_ metal: Metal, name: String, unitGrams: Decimal, fineness: Decimal, pieces: Decimal,
                         boughtFor: Decimal, on date: Date, to account: Account, context: NSManagedObjectContext) -> Holding {
        let holding = Holding(context: context)
        holding.name = name
        holding.metalRaw = metal.rawValue
        holding.unitGrams = unitGrams.number
        holding.fineness = fineness.number
        holding.currencyCode = account.currency.rawValue
        holding.sortOrder = Int16(account.holdingList.count)
        holding.account = account
        // Share today's price with items of the same metal.
        if let other = account.holdingList.first(where: { $0 != holding && $0.metal == metal && $0.lastPrice != nil }) {
            holding.lastPrice = other.lastPrice
            holding.lastPriceAt = other.lastPriceAt
            holding.manualPrice = other.manualPrice
        }
        let trade = Trade(context: context)
        trade.side = .buy
        trade.date = date
        trade.quantity = pieces.number
        trade.price = (pieces > 0 ? (boughtFor / pieces).rounded(scale: 4) : 0).number
        trade.priceCurrency = account.currency.rawValue
        trade.amount = boughtFor.number
        trade.holding = holding
        context.saveReporting()
        return holding
    }

    /// Sets the price per gram for every item of `metal` (manual price).
    static func setMetalPrice(_ price: Decimal, for metal: Metal, in household: Household, manual: Bool,
                              at time: Date = .now, context: NSManagedObjectContext) {
        let day = time.formatted(.iso8601.year().month().day())
        for holding in holdings(household) where holding.metal == metal {
            holding.lastPrice = price.number
            holding.lastPriceAt = time
            holding.manualPrice = manual
            if let point = holding.priceList.first(where: { $0.dayID == day }) {
                point.close = price.number
            } else {
                let point = PricePoint(context: context)
                point.dayID = day
                point.close = price.number
                point.holding = holding
            }
        }
        context.saveReporting()
    }

    /// Cash held in an investment account: its ledger flows minus buys plus sells.
    static func tradeCashFlow(_ account: Account, until date: Date) -> Decimal {
        account.holdingList.flatMap(\.tradeList).reduce(Decimal(0)) { total, trade in
            guard let when = trade.date, when <= date else { return total }
            let amount = trade.amount?.decimalValue ?? 0
            return total + (trade.side == .sell ? amount : -amount)
        }
    }

    struct Summary {
        var value: Decimal = 0
        var costBasis: Decimal = 0
        var netInvested: Decimal = 0
        var realized: Decimal = 0
        var dividends: Decimal = 0
        var unrealized: Decimal { value - costBasis }
        var totalReturn: Decimal { unrealized + realized + dividends }
        /// Market growth: value minus what you put in (net of sales).
        var growth: Decimal { value - netInvested }
    }

    /// The account's money: holdings, cash, what you put in and every part of
    /// the return. Deposits and withdrawals are what you put in; dividends and
    /// interest are earnings (reinvested or not, they count once).
    static func portfolio(_ account: Account, until date: Date = .now) -> PortfolioSummary {
        let account = account.balanceAccount
        var result = PortfolioSummary()
        // A cash correction (to match the broker) changes cash, not returns.
        result.putIn = account.opening + (account.cashAdjustment?.decimalValue ?? 0)
        for entry in AccountStore.entries(for: account) {
            guard let when = entry.date, when <= date else { continue }
            let flow = AccountStore.flow(of: entry, for: account)
            switch entry.kind {
            case .transfer:
                result.putIn += flow
                if entry.paidByOther { result.fromOthers += flow }
            case .income where entry.holding != nil: result.dividends += flow
            case .income: result.interest += flow
            case .expense: result.other += flow
            }
        }
        result.netTraded = -InvestmentStore.tradeCashFlow(account, until: date)
        let isNow = abs(date.timeIntervalSinceNow) < 60
        for holding in account.holdingList {
            let position = Position.from(holding.records.filter { $0.date <= date })
            result.holdingsValue += value(of: holding, at: isNow ? nil : date)
            result.costBasis += position.costBasis
            result.realized += position.realizedGain
        }
        return result
    }

    /// Cash movements in an investment account, newest first: deposits,
    /// withdrawals, dividends, interest, buys and sells.
    struct CashMovement: Identifiable {
        var id: NSManagedObjectID
        var date: Date
        var title: String
        var detail: String
        var amount: Decimal
        var symbol: String
    }

    static func cashMovements(_ account: Account) -> [CashMovement] {
        let account = account.balanceAccount
        var items: [CashMovement] = []
        for entry in AccountStore.entries(for: account) {
            guard let date = entry.date else { continue }
            let flow = AccountStore.flow(of: entry, for: account)
            guard flow != 0 else { continue }
            let (title, symbol): (String, String) = switch entry.kind {
            case .transfer where entry.paidByOther: ("From \(entry.paidByName ?? "someone else")", "gift")
            case .transfer: flow > 0 ? ("Deposit", "arrow.down.to.line") : ("Withdrawal", "arrow.up.to.line")
            case .income where entry.holding != nil: ("Dividend", "leaf")
            case .income: ("Interest", "percent")
            case .expense: ("Fee", "minus.circle")
            }
            let detail = entry.holding.map { $0.ticker.isEmpty ? $0.displayName : $0.ticker } ?? entry.payee ?? ""
            items.append(CashMovement(id: entry.objectID, date: date, title: title, detail: detail, amount: flow, symbol: symbol))
        }
        for holding in account.holdingList {
            for trade in holding.tradeList {
                guard let date = trade.date else { continue }
                let amount = trade.amount?.decimalValue ?? 0
                guard trade.side != .split else { continue }
                let isBuy = trade.side == .buy
                items.append(CashMovement(id: trade.objectID, date: date, title: isBuy ? "Buy" : "Sell",
                                          detail: holding.ticker.isEmpty ? holding.displayName : holding.ticker,
                                          amount: isBuy ? -amount : amount, symbol: isBuy ? "cart" : "banknote"))
            }
        }
        return items.sorted { $0.date > $1.date }
    }

    static func summary(_ holdings: [Holding]) -> Summary {
        var summary = Summary()
        for holding in holdings {
            let position = holding.position
            summary.value += value(of: holding)
            summary.costBasis += position.costBasis
            summary.netInvested += position.netInvested
            summary.realized += position.realizedGain
            summary.dividends += holding.dividends
        }
        return summary
    }

    static func storeCloses(_ rows: [(day: String, close: Decimal)], for holding: Holding, context: NSManagedObjectContext) {
        let existing = Set(holding.priceList.compactMap(\.dayID))
        for row in rows where !existing.contains(row.day) {
            let point = PricePoint(context: context)
            point.dayID = row.day
            point.close = row.close.number
            point.holding = holding
        }
        if let last = rows.last, holding.lastPriceAt == nil || (holding.lastPriceAt.map { $0.formatted(.iso8601.year().month().day()) < last.day } ?? true) {
            holding.lastPrice = last.close.number
            holding.lastPriceAt = ISO8601DateFormatter.day.date(from: last.day).map { MarketHours.lastClose(before: $0.addingTimeInterval(86_399)) }
        }
    }

    /// Sets a price by hand (also used when there's no price feed).
    static func setManualPrice(_ price: Decimal, for holding: Holding, context: NSManagedObjectContext) {
        holding.lastPrice = price.number
        holding.lastPriceAt = .now
        let day = Date.now.formatted(.iso8601.year().month().day())
        if let today = holding.priceList.first(where: { $0.dayID == day }) {
            today.close = price.number
        } else {
            let point = PricePoint(context: context)
            point.dayID = day
            point.close = price.number
            point.holding = holding
        }
        context.saveReporting()
    }

    @discardableResult
    static func addTrade(_ side: TradeRecord.Side, quantity: Decimal, price: Decimal, fees: Decimal, date: Date,
                         value: Decimal? = nil, holding: Holding, context: NSManagedObjectContext) -> Trade {
        let trade = Trade(context: context)
        trade.side = side
        trade.date = date
        trade.quantity = quantity.number
        trade.price = price.number
        trade.priceCurrency = holding.currencyCode
        // In the account's currency; fees are already in it.
        let gross = value ?? (quantity * price).rounded(scale: 2)
        trade.amount = (side == .buy ? gross + fees : gross - fees).number
        trade.holding = holding
        context.saveReporting()
        return trade
    }

    // MARK: - Trading 212

    struct ImportPlan {
        var events: [Trading212.Event]
        var duplicates: Set<String>
        var skipped: [Trading212.Skipped]
        var newHoldings: [String]
        /// Deposits and withdrawals that look like a transfer already there
        /// (from a bank import): each needs your answer.
        var doubles: [String: NSManagedObjectID] = [:]

        func count(_ kind: Trading212.EventKind) -> Int {
            events.filter { $0.kind == kind && !duplicates.contains($0.id) }.count
        }
        var importable: Int { events.filter { !duplicates.contains($0.id) }.count }
    }

    static func plan(_ table: CSVTable, into account: Account, context: NSManagedObjectContext) -> ImportPlan {
        let result = Trading212.parse(table)
        let known = existingIDs(account, context: context)
        let isins = Set(account.holdingList.compactMap(\.isin))
        let newNames = Dictionary(grouping: result.events.filter { ($0.kind == .buy || $0.kind == .sell) && !isins.contains($0.isin ?? "") },
                                  by: { $0.isin ?? $0.ticker ?? "?" })
            .compactMap { $0.value.first?.name ?? $0.value.first?.ticker }
            .sorted()
        let duplicates = Set(result.events.map(\.id).filter { known.contains($0) })
        var plan = ImportPlan(events: result.events, duplicates: duplicates, skipped: result.skipped, newHoldings: newNames)
        // Transfers already on this account that didn't come from this broker's file.
        var free = AccountStore.entries(for: account).filter { $0.kind == .transfer && !$0.paidByOther }
        for event in result.events where (event.kind == .deposit || event.kind == .withdrawal) && !duplicates.contains(event.id) {
            let ownSide = account.balanceAccount
            if let index = free.firstIndex(where: { entry in
                guard let date = entry.date, abs(date.timeIntervalSince(event.date)) <= 4 * 86_400,
                      entry.original.amount == event.total, entry.original.currency == event.currency else { return false }
                let side = event.kind == .deposit ? entry.toAccount : entry.account
                return side?.balanceAccount == ownSide
            }) {
                plan.doubles[event.id] = free.remove(at: index).objectID
            }
        }
        return plan
    }

    private static func existingIDs(_ account: Account, context: NSManagedObjectContext) -> Set<String> {
        var ids = Set(account.holdingList.flatMap(\.tradeList).compactMap(\.externalID))
        for entry in AccountStore.entries(for: account) {
            // A transfer both a bank and a broker know keeps both IDs.
            if let id = entry.externalID { ids.formUnion(id.components(separatedBy: " & ")) }
        }
        return ids
    }

    /// Creates holdings, trades and income/transfer transactions.
    @discardableResult
    static func importTrading212(_ plan: ImportPlan, into account: Account, household: Household,
                                 context: NSManagedObjectContext, leftOut: Set<String> = [],
                                 rates: [CurrencyCode: Decimal] = [:]) -> Int {
        // You said these are already there: the existing transfer remembers
        // the broker's ID, so it isn't asked again.
        for (event, object) in plan.doubles where leftOut.contains(event) {
            guard let entry = try? context.existingObject(with: object) as? LedgerEntry else { continue }
            entry.externalID = [entry.externalID, event].compactMap { $0 }.joined(separator: " & ")
        }
        let home = household.currency
        func value(_ event: Trading212.Event) -> Decimal? {
            ExchangeRateService.shared.convert(event.total, from: event.currency, to: home, on: event.date, typed: rates, home: home)
        }
        var holdingsByKey: [String: Holding] = [:]
        for holding in account.holdingList {
            if let isin = holding.isin { holdingsByKey[isin] = holding }
        }
        // Rows without an ISIN are found again by their symbol.
        let withoutISIN = account.holdingList.filter { ($0.isin ?? "").isEmpty }
        func findHolding(for event: Trading212.Event) -> Holding? {
            let key = event.isin ?? event.ticker ?? ""
            guard !key.isEmpty else { return nil }
            if let existing = holdingsByKey[key] { return existing }
            if event.isin == nil, let symbol = Trading212.symbol(ticker: event.ticker, isin: nil, priceCurrency: event.priceCurrency),
               let existing = withoutISIN.first(where: { $0.symbol == symbol }) {
                holdingsByKey[key] = existing
                return existing
            }
            let holding = Holding(context: context)
            holding.name = event.name ?? event.ticker
            holding.isin = event.isin
            holding.symbol = Trading212.symbol(ticker: event.ticker, isin: event.isin, priceCurrency: event.priceCurrency)
            holding.currencyCode = (event.priceCurrency ?? event.currency).rawValue
            holding.sortOrder = Int16(holdingsByKey.count)
            holding.account = account
            holdingsByKey[key] = holding
            return holding
        }

        let incomeCategory = household.categoryList.first { $0.displayName == "Interest & dividends" && $0.kind == .income }
            ?? household.pickableCategories([.income]).first
        let investCategory = (account.category?.kind == .investment ? account.category : nil)
            ?? household.pickableCategories([.investment]).first
        let trading212 = PlaceStore.findOrCreate(named: "Trading 212", in: household, context: context)

        var count = 0
        // Oldest first, so a split finds the shares bought before it.
        for event in plan.events.sorted(by: { $0.date < $1.date }) where !plan.duplicates.contains(event.id) && !leftOut.contains(event.id) {
            switch event.kind {
            case .split:
                guard let holding = findHolding(for: event), let quantity = event.quantity else { continue }
                let trade = Trade(context: context)
                trade.side = .split
                trade.date = event.date
                trade.quantity = quantity.number
                trade.price = 0
                trade.priceCurrency = holding.currencyCode
                trade.amount = 0
                trade.externalID = event.id
                trade.holding = holding
            case .buy, .sell:
                guard let holding = findHolding(for: event), let quantity = event.quantity, quantity != 0 else { continue }
                let trade = Trade(context: context)
                trade.side = event.kind == .buy ? .buy : .sell
                trade.date = event.date
                trade.quantity = quantity.number
                trade.price = (event.pricePerShare ?? (event.total / quantity).rounded(scale: 4)).number
                trade.priceCurrency = (event.priceCurrency ?? event.currency).rawValue
                trade.amount = event.total.number
                trade.externalID = event.id
                trade.holding = holding
            case .dividend, .interest:
                guard let amount = value(event) else { continue }
                let entry = LedgerEntry(context: context)
                entry.kind = .income
                entry.date = event.date
                entry.baseAmount = amount.number
                entry.originalAmount = event.total.number
                entry.originalCurrency = event.currency.rawValue
                entry.category = incomeCategory
                entry.account = account
                entry.externalID = event.id
                entry.sourceRaw = EntrySource.bankImport.rawValue
                entry.household = household
                entry.payer = account.owner ?? household.memberList.first
                if event.kind == .dividend {
                    entry.holding = findHolding(for: event)
                    entry.payee = event.name ?? event.ticker
                    entry.taxAmount = event.taxes?.number
                    entry.note = event.taxes.map { "Withholding tax \(Money($0, event.currency).formatted())" }
                } else {
                    entry.place = trading212
                    entry.payee = trading212?.name
                    entry.note = "Interest on cash"
                }
            case .deposit, .withdrawal:
                guard let amount = value(event) else { continue }
                let entry = LedgerEntry(context: context)
                entry.kind = .transfer
                entry.date = event.date
                entry.baseAmount = amount.number
                entry.originalAmount = event.total.number
                entry.originalCurrency = event.currency.rawValue
                entry.category = investCategory
                if event.kind == .deposit { entry.toAccount = account } else { entry.account = account }
                entry.externalID = event.id
                entry.sourceRaw = EntrySource.bankImport.rawValue
                entry.household = household
                entry.payer = account.owner ?? household.memberList.first
                entry.place = trading212
                entry.payee = trading212?.name
                entry.note = event.kind == .deposit ? "Deposit to Trading 212" : "Withdrawal from Trading 212"
            }
            count += 1
        }
        context.saveReporting()
        return count
    }
}
