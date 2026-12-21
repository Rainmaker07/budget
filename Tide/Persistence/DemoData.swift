import CoreData
import TideKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// A realistic month for Alex & Sam, used by previews, screenshots and the
/// `-demo YES` launch argument. Never written to the real store.
enum DemoData {
    @MainActor
    static func populate(_ context: NSManagedObjectContext, now: Date = .now, mode: BudgetMode = .limits) {
        let calendar = Calendar.current
        let month = MonthKey(date: now, calendar: calendar)

        let household = Household(context: context)
        household.name = "Alex & Sam"
        household.baseCurrency = "EUR"
        household.budgetMode = mode

        let alex = Member(context: context)
        alex.name = "Alex"
        alex.colorName = "blue"
        alex.sortOrder = 0
        alex.household = household

        let sam = Member(context: context)
        sam.name = "Sam"
        sam.colorName = "pink"
        sam.sortOrder = 1
        sam.household = household

        let categories = StarterCategories.install(in: household, context: context)

        func account(_ name: String, _ kind: AccountKind, _ icon: String, _ color: String, balance: Decimal,
                     category: String? = nil, rate: Decimal = 0, order: Int16) -> Account {
            let account = Account(context: context)
            account.name = name
            account.kindRaw = kind.rawValue
            account.icon = icon
            account.colorName = color
            account.openingBalance = balance.number
            account.interestRate = rate.number
            account.sortOrder = order
            account.household = household
            account.category = category.flatMap { categories[$0] }
            return account
        }

        let joint = account("Joint account", .current, "building.columns.fill", "blue", balance: 2840, order: 0)
        joint.institution = "Sparkasse"
        let samCard = account("Sam's debit card", .debitCard, "creditcard", "pink", balance: 0, order: 1)
        samCard.parentAccount = joint
        samCard.last4 = "1187"
        let alexCard = account("Alex's Visa", .creditCard, "creditcard.fill", "indigo", balance: -320,
                               category: "Credit card", rate: 18.9, order: 2)
        alexCard.last4 = "4821"
        alexCard.institution = "DKB"
        alexCard.minimumPayment = Decimal(50).number
        let savings = account("Savings", .savings, "banknote.fill", "teal", balance: 9450,
                              category: "Emergency fund", rate: 2.5, order: 3)
        let etf = account("ETF portfolio", .investment, "chart.pie.fill", "green", balance: 18_200,
                          category: "ETF portfolio", order: 4)
        let carLoan = account("Car loan", .loan, "car.fill", "red", balance: -8_600, category: "Car loan", rate: 5.4, order: 5)
        carLoan.minimumPayment = Decimal(280).number
        alex.defaultAccount = joint
        sam.defaultAccount = samCard
        alexCard.owner = alex
        samCard.owner = sam

        // An ETF portfolio with two buys per fund and ~200 days of closing prices.
        let funds: [(name: String, isin: String, symbol: String, shares: Decimal, cost: Double, now: Double)] = [
            ("Vanguard FTSE Developed World (Dist)", "IE00BKX55T58", "VGVE.XETRA", 80, 104, 121.34),
            ("Vanguard FTSE Emerging Markets (Dist)", "IE00B3VVMM84", "VFEM.XETRA", 120, 57, 65.30),
            ("Vanguard FTSE Developed Europe (Dist)", "IE00B945VV12", "VGEU.XETRA", 60, 37.5, 43.10),
        ]
        func decimal(_ value: Double) -> Decimal { Decimal(string: String(format: "%.2f", value))! }
        var invested: Decimal = 0
        for (index, fund) in funds.enumerated() {
            let holding = Holding(context: context)
            holding.name = fund.name
            holding.isin = fund.isin
            holding.symbol = fund.symbol
            holding.currencyCode = "EUR"
            holding.sortOrder = Int16(index)
            holding.account = etf
            for (daysAgo, factor) in [(300, 0.95), (150, 1.05)] {
                let trade = Trade(context: context)
                trade.side = .buy
                trade.date = calendar.date(byAdding: .day, value: -daysAgo, to: now)
                let shares = fund.shares / 2
                let price = decimal(fund.cost * factor)
                trade.quantity = shares.number
                trade.price = price.number
                trade.amount = (shares * price).rounded(scale: 2).number
                trade.priceCurrency = "EUR"
                trade.externalID = "demo-\(index)-\(daysAgo)"
                trade.holding = holding
                invested += (shares * price).rounded(scale: 2)
            }
            for daysAgo in (1...200).reversed() {
                guard let day = calendar.date(byAdding: .day, value: -daysAgo, to: now), MarketHours.isTradingDay(day) else { continue }
                let t = Double(200 - daysAgo)
                let close = fund.now * (0.86 + 0.14 * t / 200 + 0.025 * sin(t / 9 + Double(index)))
                let point = PricePoint(context: context)
                point.dayID = day.formatted(.iso8601.year().month().day())
                point.close = decimal(close).number
                point.holding = holding
            }
            holding.lastPrice = decimal(fund.now).number
            holding.lastPriceAt = MarketHours.lastClose(before: now)

            // Quarterly dividends, so the dividend calendar has a rhythm.
            for daysAgo in [40 + index * 3, 131 + index * 3] {
                let dividend = LedgerEntry(context: context)
                dividend.kind = .income
                dividend.date = calendar.date(byAdding: .day, value: -daysAgo, to: now)
                dividend.baseAmount = decimal(fund.shares.doubleValue * 0.42).number
                dividend.originalAmount = dividend.baseAmount
                dividend.originalCurrency = "EUR"
                dividend.category = categories["Interest & dividends"]
                dividend.account = etf
                dividend.holding = holding
                dividend.payee = fund.name
                dividend.payer = sam
                dividend.household = household
            }
        }
        // Positions that were sold: a gain with a dividend, a loss, and gold.
        let soldFunds: [(name: String, isin: String, symbol: String, shares: Decimal, buy: Decimal, sell: Decimal, dividend: Decimal?)] = [
            ("Apple", "US0378331005", "AAPL.US", 3, 420, Decimal(string: "512.40")!, Decimal(string: "4.10")),
            ("Tesla", "US88160R1014", "TSLA.US", 2, 600, Decimal(string: "455.20")!, nil),
            ("iShares Physical Gold", "IE00B4ND3602", "IGLN.LSE", 7, 300, Decimal(string: "342.75")!, nil),
            ("Microsoft", "US5949181045", "MSFT.US", 1, 380, Decimal(string: "401.77")!, Decimal(string: "1.95")),
        ]
        for (index, fund) in soldFunds.enumerated() {
            let holding = Holding(context: context)
            holding.name = fund.name
            holding.isin = fund.isin
            holding.symbol = fund.symbol
            holding.currencyCode = "EUR"
            holding.sortOrder = Int16(funds.count + index)
            holding.account = etf
            for (side, daysAgo, amount) in [(TradeRecord.Side.buy, 280 - index * 20, fund.buy), (TradeRecord.Side.sell, 70 - index * 9, fund.sell)] {
                let trade = Trade(context: context)
                trade.side = side
                trade.date = calendar.date(byAdding: .day, value: -daysAgo, to: now)
                trade.quantity = fund.shares.number
                trade.price = (amount / fund.shares).rounded(scale: 4).number
                trade.amount = amount.number
                trade.priceCurrency = "EUR"
                trade.externalID = "demo-sold-\(index)-\(side.rawValue)"
                trade.holding = holding
            }
            if let amount = fund.dividend {
                let dividend = LedgerEntry(context: context)
                dividend.kind = .income
                dividend.date = calendar.date(byAdding: .day, value: -120 - index * 5, to: now)
                dividend.baseAmount = amount.number
                dividend.originalAmount = amount.number
                dividend.originalCurrency = "EUR"
                dividend.category = categories["Interest & dividends"]
                dividend.account = etf
                dividend.holding = holding
                dividend.payee = fund.name
                dividend.payer = sam
                dividend.household = household
            }
            invested += fund.buy - fund.sell
        }
        // What came in before the months below (each of which adds a 400 € plan).
        etf.openingBalance = (invested - 2000).number
        etf.owner = sam

        // Month-end balances for the last 6 months, so net worth has a history.
        for offset in 1...6 {
            let past = month.adding(months: -offset)
            let step = Decimal(offset)
            let history: [(Account, Decimal)] = [
                (joint, 2840 + (offset % 2 == 0 ? 180 : -120)),
                (alexCard, -320 + (offset % 3 == 0 ? -140 : 60)),
                (savings, 9450 - step * 300),
                (etf, 18_200 - step * 420 + (offset % 2 == 0 ? 250 : -150)),
                (carLoan, -8_600 - step * 240),
            ]
            for (account, balance) in history {
                let snapshot = BalanceSnapshot(context: context)
                snapshot.monthID = past.id
                snapshot.balance = balance.number
                snapshot.account = account
            }
        }

        // Monthly budgets.
        let budgets: [String: Decimal] = [
            "Rent": 1250, "Utilities": 140, "Internet & phone": 60, "Insurance": 90,
            "Groceries": 520, "Restaurants": 200, "Coffee & snacks": 45,
            "Fuel & charging": 120, "Public transport": 60,
            "Pharmacy": 30, "Fitness": 50,
            "Clothes": 100, "Household": 60,
            "Going out": 90, "Hobbies": 60, "Subscriptions": 45,
            "Holiday spending": 150,
            "Personal care": 40, "Gifts given": 50,
            "Emergency fund": 300, "Travel fund": 250,
            "ETF portfolio": 400, "Pension": 200,
            "Car loan": 280, "Credit card": 150,
            "Salary": 6400,
        ]
        for (name, amount) in budgets {
            guard let category = categories[name] else { continue }
            let budget = MonthlyBudget(context: context)
            budget.monthID = month.id
            budget.amount = amount.number
            budget.category = category
            budget.household = household
        }

        // Transactions: (day, kind, category, payee, amount, payer, foreign).
        struct Row {
            let day: Int, kind: EntryKind, category: String, payee: String, amount: String, payer: Member
            var foreign: (amount: String, currency: String)?
        }
        func r(_ day: Int, _ kind: EntryKind, _ category: String, _ payee: String, _ amount: String,
               _ payer: Member, _ foreign: (amount: String, currency: String)? = nil) -> Row {
            Row(day: day, kind: kind, category: category, payee: payee, amount: amount, payer: payer, foreign: foreign)
        }
        let rows: [Row] = [
            r(1, .income, "Salary", "Studio Nord GmbH", "3420.00", alex),
            r(1, .income, "Salary", "City Hospital", "2980.00", sam),
            r(1, .expense, "Rent", "Rent – Lindenstraße", "1250.00", alex),
            r(1, .transfer, "Emergency fund", "Savings", "300.00", alex),
            r(1, .transfer, "ETF portfolio", "Monthly ETF plan", "400.00", sam),
            r(2, .expense, "Subscriptions", "Music streaming", "16.99", sam),
            r(2, .expense, "Groceries", "Rewe", "86.40", sam),
            r(3, .expense, "Subscriptions", "Apple", "2.99", sam),
            r(19, .expense, "Subscriptions", "Apple", "11.99", alex),
            r(3, .expense, "Coffee & snacks", "Café Fleur", "7.80", alex),
            r(4, .expense, "Fitness", "Climbing gym", "49.00", alex),
            r(5, .transfer, "Car loan", "Car loan", "280.00", alex),
            r(5, .expense, "Utilities", "Stadtwerke", "138.00", alex),
            r(6, .expense, "Restaurants", "Trattoria Roma", "64.50", sam),
            r(7, .expense, "Fuel & charging", "Aral", "58.20", alex),
            r(8, .expense, "Groceries", "Edeka", "112.35", alex),
            r(9, .expense, "Internet & phone", "Telekom", "59.95", sam),
            r(10, .expense, "Clothes", "COS", "89.00", sam),
            r(11, .expense, "Going out", "Cinema", "28.00", alex),
            r(12, .expense, "Restaurants", "Dishoom London", "49.38", alex, ("42.10", "GBP")),
            r(12, .expense, "Holiday spending", "Borough Market", "31.65", sam, ("26.98", "GBP")),
            r(14, .expense, "Groceries", "Rewe", "94.10", sam),
            r(15, .income, "Freelance", "Logo project", "450.00", alex),
            r(15, .transfer, "Travel fund", "Japan trip", "250.00", sam),
            r(16, .expense, "Pharmacy", "Apotheke", "18.40", sam),
            r(17, .expense, "Coffee & snacks", "Bakery", "5.60", sam),
            r(18, .expense, "Household", "IKEA", "47.90", alex),
            r(19, .expense, "Restaurants", "Sushi bar", "72.00", alex),
            r(20, .expense, "Groceries", "Markt", "38.75", alex),
            r(21, .expense, "Public transport", "Monthly pass", "58.00", sam),
            r(22, .expense, "Going out", "Concert tickets", "64.00", sam),
            r(22, .expense, "Insurance", "Liability insurance", "88.00", alex),
            r(23, .expense, "Groceries", "Rewe", "102.60", sam),
            r(24, .expense, "Coffee & snacks", "Blue Door Coffee", "6.50", alex),
            r(24, .expense, "Gifts given", "Birthday gift", "35.00", sam),
            r(25, .expense, "Restaurants", "Ramen", "41.00", sam),
            r(27, .expense, "Groceries", "Edeka", "88.20", alex),
        ]

        let today = calendar.component(.day, from: now)
        let isCurrentMonth = MonthKey(date: now, calendar: calendar) == month
        for (index, row) in rows.enumerated() where !isCurrentMonth || row.day <= today {
            guard let category = categories[row.category],
                  let date = calendar.date(from: DateComponents(year: month.year, month: month.month,
                                                                day: row.day, hour: 9 + index % 10, minute: (index * 7) % 60))
            else { continue }
            let entry = LedgerEntry(context: context)
            entry.kind = row.kind
            entry.date = date
            entry.payee = row.payee
            entry.category = category
            entry.account = row.payer == sam ? samCard : (["Sushi bar", "Dishoom London", "Concert tickets"].contains(row.payee) ? alexCard : joint)
            if row.foreign != nil { entry.countryCode = "GB" }
            entry.payer = row.payer
            entry.household = household
            let base = Decimal(string: row.amount)!
            entry.baseAmount = base.number
            if let foreign = row.foreign {
                entry.originalAmount = Decimal(string: foreign.amount)!.number
                entry.originalCurrency = foreign.currency
            } else {
                entry.originalAmount = base.number
                entry.originalCurrency = "EUR"
            }
            if row.kind == .transfer {
                entry.toAccount = ((category.accounts as? Set<Account>) ?? []).first
                entry.account = joint
                AccountStore.splitDebtPayment(entry)
            }
        }

        // Someone outside the household helping out: Mum pays part of the car loan.
        household.otherPeople = "Mum"
        if let loanCategory = categories["Car loan"] {
            let gift = LedgerEntry(context: context)
            gift.household = household
            gift.kind = .transfer
            gift.date = min(now, month.firstDay().addingTimeInterval(8 * 86_400))
            gift.payee = "Car loan"
            gift.note = "Birthday help"
            gift.category = loanCategory
            gift.toAccount = carLoan
            gift.baseAmount = Decimal(200).number
            gift.originalAmount = Decimal(200).number
            gift.originalCurrency = "EUR"
            OtherPayerStore.mark(gift, paidBy: "Mum")
            AccountStore.splitDebtPayment(gift)
        }

        // Five earlier months so reports have history: the usual salaries and
        // bills, groceries and eating out that vary a little, and two trips.
        func addEntry(_ row: Row, on date: Date, country: String? = nil) {
            guard let category = categories[row.category] else { return }
            let entry = LedgerEntry(context: context)
            entry.kind = row.kind
            entry.date = date
            entry.payee = row.payee
            entry.category = category
            entry.account = row.payer == sam ? samCard : joint
            entry.payer = row.payer
            entry.household = household
            let base = Decimal(string: row.amount)!
            entry.baseAmount = base.number
            if let foreign = row.foreign {
                entry.originalAmount = Decimal(string: foreign.amount)!.number
                entry.originalCurrency = foreign.currency
            } else {
                entry.originalAmount = base.number
                entry.originalCurrency = "EUR"
            }
            entry.countryCode = country
            if row.kind == .transfer {
                entry.toAccount = ((category.accounts as? Set<Account>) ?? []).first
                entry.account = joint
            }
        }
        for offset in 1...5 {
            let past = month.adding(months: -offset)
            let history: [Row] = [
                r(1, .income, "Salary", "Studio Nord GmbH", "3420.00", alex),
                r(1, .income, "Salary", "City Hospital", "2980.00", sam),
                r(1, .expense, "Rent", "Rent – Lindenstraße", "1250.00", alex),
                r(1, .transfer, "Emergency fund", "Savings", "300.00", alex),
                r(1, .transfer, "ETF portfolio", "Monthly ETF plan", "400.00", sam),
                r(2, .expense, "Subscriptions", "Music streaming", "16.99", sam),
                r(3, .expense, "Subscriptions", "Apple", "2.99", sam),
                r(6, .expense, "Subscriptions", "Video streaming", "13.99", alex),
                r(19, .expense, "Subscriptions", "Apple", offset > 2 ? "10.99" : "11.99", alex),
                r(4, .expense, "Groceries", "Rewe", "\(78 + offset * 6).40", sam),
                r(5, .expense, "Utilities", "Stadtwerke", "138.00", alex),
                r(7, .expense, "Coffee & snacks", "Blue Door Coffee", "6.50", alex),
                r(9, .expense, "Internet & phone", "Telekom", "59.95", sam),
                r(11, .expense, "Groceries", "Edeka", "\(96 + offset * 4).10", alex),
                r(13, .expense, "Restaurants", "Trattoria Roma", "\(38 + offset * 9).50", sam),
                r(14, .expense, "Coffee & snacks", "Bakery", "5.90", sam),
                r(16, .expense, "Fuel & charging", "Aral", "\(52 + offset * 3).80", alex),
                r(18, .expense, "Groceries", "Rewe", "\(88 + offset * 5).30", sam),
                r(20, .expense, "Coffee & snacks", "Bakery", "6.20", sam),
                r(21, .expense, "Public transport", "Monthly pass", "58.00", sam),
                r(22, .expense, "Clothes", "COS", "\(offset * 23).00", sam),
                r(23, .expense, "Going out", "Cinema", "\(20 + offset * 4).00", alex),
                r(25, .expense, "Groceries", "Edeka", "\(70 + offset * 7).90", alex),
                r(27, .expense, "Restaurants", "Ramen", "\(30 + offset * 6).00", sam),
            ]
            for (index, row) in history.enumerated() {
                guard let date = calendar.date(from: DateComponents(year: past.year, month: past.month, day: row.day,
                                                                    hour: 9 + index % 10, minute: (index * 7) % 60)) else { continue }
                addEntry(row, on: date)
            }
            let trip: [(day: Int, row: Row, country: String)] = switch offset {
            case 2: [
                (8, r(8, .expense, "Holiday spending", "Mercato Centrale", "42.30", sam), "IT"),
                (8, r(8, .expense, "Restaurants", "Osteria del Ponte", "86.00", alex), "IT"),
                (9, r(9, .expense, "Holiday spending", "Uffizi tickets", "50.00", sam), "IT"),
                (10, r(10, .expense, "Restaurants", "Gelateria", "12.40", alex), "IT"),
                (11, r(11, .expense, "Holiday spending", "Hotel Arno", "380.00", alex), "IT"),
            ]
            case 4: [
                (17, r(17, .expense, "Holiday spending", "Hostal Sol", "240.00", sam), "ES"),
                (18, r(18, .expense, "Restaurants", "Tapas bar", "54.20", alex), "ES"),
                (20, r(20, .expense, "Holiday spending", "Pastelaria", "9.80", sam), "PT"),
                (21, r(21, .expense, "Restaurants", "Time Out Market", "47.60", alex), "PT"),
            ]
            default: []
            }
            if offset == 3, let date = calendar.date(from: DateComponents(year: past.year, month: past.month, day: 20, hour: 21)) {
                addEntry(r(20, .expense, "Flights & trains", "Lufthansa", "189.00", alex), on: date)
            }
            for item in trip {
                if let date = calendar.date(from: DateComponents(year: past.year, month: past.month, day: item.day, hour: 13)) {
                    addEntry(item.row, on: date, country: item.country)
                }
            }
            for (name, amount) in budgets {
                guard let category = categories[name] else { continue }
                let budget = MonthlyBudget(context: context)
                budget.monthID = past.id
                budget.amount = amount.number
                budget.category = category
                budget.household = household
            }
        }

        // A work dinner waiting to be reimbursed.
        let sushi = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        sushi.predicate = NSPredicate(format: "payee == %@", "Sushi bar")
        if let dinner = try? context.fetch(sushi).first { dinner.reimbursement = .open }

        // A receipt split across two categories.
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "payee == %@", "IKEA")
        if let ikea = try? context.fetch(request).first, let householdCategory = categories["Household"], let hobbies = categories["Hobbies"] {
            for (index, part) in [(householdCategory, Decimal(string: "32.90")!, "Storage boxes"), (hobbies, Decimal(15), "Picture frames")].enumerated() {
                let split = EntrySplit(context: context)
                split.category = part.0
                split.amount = part.1.number
                split.note = part.2
                split.sortOrder = Int16(index)
                split.entry = ikea
            }
        }

        // Places: link entries to Place records, and give a few their own logos.
        PlaceStore.backfill(household, context: context)
        for (name, emoji) in [("Blue Door Coffee", "☕️"), ("Café Fleur", "🥐"), ("Climbing gym", "🧗"), ("Japan trip", "🗾")] {
            PlaceStore.find(named: name, in: household, context: context)?.emoji = emoji
        }
        PlaceStore.find(named: "Rewe", in: household, context: context)?.colorName = "red"
        PlaceStore.find(named: "Dishoom London", in: household, context: context)?.countryCode = "GB"
        PlaceStore.find(named: "Borough Market", in: household, context: context)?.countryCode = "GB"
        PlaceStore.find(named: "Edeka", in: household, context: context)?.colorName = "yellow"
        // Precious metals: two Krugerrands and a silver bar.
        let metals = account("Gold & silver", .metals, AccountKind.metals.defaultIcon, "yellow", balance: 0, order: 6)
        metals.owner = alex
        InvestmentStore.addMetal(.gold, name: "Krugerrand 1 oz", unitGrams: Metal.Unit.troyOunce.grams(1 / Decimal(string: "0.9167")!),
                                 fineness: Decimal(string: "0.9167")!, pieces: 2, boughtFor: 5200,
                                 on: calendar.date(byAdding: .month, value: -14, to: now) ?? now, to: metals, context: context)
        InvestmentStore.addMetal(.silver, name: "Silver bar 100 g", unitGrams: 100, fineness: Decimal(string: "0.999")!, pieces: 1,
                                 boughtFor: 95, on: calendar.date(byAdding: .month, value: -8, to: now) ?? now, to: metals, context: context)
        for (daysAgo, gold, silver) in [(60, "112.40", "1.05"), (30, "117.90", "1.12"), (0, "121.35", "1.18")] {
            let time = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
            InvestmentStore.setMetalPrice(Decimal(string: gold)!, for: .gold, in: household, manual: false, at: time, context: context)
            InvestmentStore.setMetalPrice(Decimal(string: silver)!, for: .silver, in: household, manual: false, at: time, context: context)
        }

        // RevPoints on Sam's card (one point per 10 €), and one redemption.
        joint.collectsPoints = true
        joint.pointsPerEuro = NSDecimalNumber(decimal: Decimal(string: "0.1")!)
        let spending = (try? context.fetch(NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry"))) ?? []
        for entry in spending where entry.kind == .expense && entry.account == samCard {
            entry.points = RevPoints.points(for: entry.base, rate: Decimal(string: "0.1")!)
        }
        PointsStore.redeem(30, note: "Hotel discount", on: calendar.date(byAdding: .month, value: -1, to: now) ?? now,
                           member: sam, household: household, context: context)

        // Automatic logos (drawn here, as demo mode never downloads): plain
        // backgrounds get removed like real ones.
        for (name, text, color) in [("Rewe", "REWE", UIColor.systemRed), ("Aral", "Aral", UIColor.systemBlue),
                                    ("COS", "COS", UIColor.black)] {
            guard let place = PlaceStore.find(named: name, in: household, context: context) else { continue }
            place.autoLogoData = demoLogo(text, color: color, boxed: color != .black)
            place.autoLogoChecked = now
            LogoImage.process(place)
        }

        // Recurring items: monthly ones already posted this month start next
        // month; a weekly one waits for confirmation on Home.
        func recurring(_ name: String, _ kind: EntryKind, _ amount: Decimal, category: String, place: String?,
                       cadence: Cadence = .monthly, day: Int = 1, autoPost: Bool = true, payer: Member,
                       start: Date? = nil) {
            let rule = RecurringRule(context: context)
            rule.name = name
            rule.kind = kind
            rule.amount = amount.number
            rule.currencyCode = "EUR"
            rule.cadence = cadence
            rule.interval = 1
            rule.startDate = start ?? calendar.date(from: DateComponents(year: month.year, month: month.month, day: day, hour: 9))
            rule.autoPost = autoPost
            rule.category = categories[category]
            rule.place = place.flatMap { PlaceStore.findOrCreate(named: $0, in: household, context: context) }
            rule.payer = payer
            rule.account = joint
            rule.household = household
            if start == nil, let recurrence = rule.recurrence {
                rule.nextDate = recurrence.next(after: month.next.firstDay(calendar: calendar).addingTimeInterval(-1))
            }
        }
        recurring("Rent", .expense, 1250, category: "Rent", place: "Rent – Lindenstraße", payer: alex)
        recurring("Alex's salary", .income, 3420, category: "Salary", place: "Studio Nord GmbH", payer: alex)
        recurring("Sam's salary", .income, 2980, category: "Salary", place: "City Hospital", payer: sam)
        recurring("ETF savings plan", .transfer, 400, category: "ETF portfolio", place: "Monthly ETF plan", payer: sam)
        recurring("Music streaming", .expense, Decimal(string: "16.99")!, category: "Subscriptions", place: "Music streaming", day: 2, payer: sam)
        recurring("Electricity", .expense, 138, category: "Utilities", place: "Stadtwerke", day: 5, autoPost: false, payer: alex)
        recurring("Cleaning help", .expense, 45, category: "Household", place: "Cleaning help", cadence: .weekly,
                  autoPost: false, payer: sam, start: calendar.date(byAdding: .day, value: -3, to: now))

        // Goals.
        let japan = SavingsGoal(context: context)
        japan.name = "Japan trip"
        japan.icon = "airplane"
        japan.colorName = "pink"
        japan.targetAmount = Decimal(6000).number
        japan.savedAmount = Decimal(2350).number
        japan.targetDate = calendar.date(byAdding: .month, value: 10, to: month.firstDay(calendar: calendar))
        japan.category = categories["Travel fund"]
        japan.sortOrder = 0
        japan.household = household

        let emergency = SavingsGoal(context: context)
        emergency.name = "Emergency fund"
        emergency.icon = "lifepreserver.fill"
        emergency.colorName = "teal"
        emergency.targetAmount = Decimal(12_000).number
        emergency.savedAmount = Decimal(9450).number
        emergency.targetDate = calendar.date(byAdding: .month, value: 8, to: month.firstDay(calendar: calendar))
        emergency.category = categories["Emergency fund"]
        emergency.account = savings
        emergency.sortOrder = 1
        emergency.household = household

        let car = SavingsGoal(context: context)
        car.name = "Car paid off"
        car.kindRaw = "payOff"
        car.icon = "car.fill"
        car.colorName = "orange"
        car.targetAmount = Decimal(14_000).number
        car.savedAmount = Decimal(5_400).number
        car.targetDate = calendar.date(byAdding: .month, value: 30, to: month.firstDay(calendar: calendar))
        car.category = categories["Car loan"]
        car.sortOrder = 2
        car.household = household
        context.saveReporting()

        // Subscriptions: Apple's two separated by amount (Music's price went
        // up), and a cancelled one that still runs for a few days.
        PlaceStore.backfill(household, context: context)
        if let apple = PlaceStore.find(named: "Apple", in: household, context: context) {
            for group in SubscriptionStore.groups(at: apple) where group.charges.count >= 2 {
                SubscriptionStore.create(from: group, at: apple, name: group.amount < 5 ? "iCloud+" : "Apple Music",
                                         household: household, context: context)
            }
        }
        if let video = PlaceStore.find(named: "Video streaming", in: household, context: context),
           let group = SubscriptionStore.groups(at: video).first {
            let subscription = SubscriptionStore.create(from: group, at: video, name: nil, household: household, context: context)
            SubscriptionStore.cancel(subscription, endsOn: calendar.date(byAdding: .day, value: 5, to: now), context: context)
        }

        // The flight to Italy, booked weeks before the trip.
        let plan = TripStore.plan(household, context: context)
        if let italy = plan.visible.first(where: { $0.countries == ["IT"] }),
           let flight = plan.entries.values.first(where: { $0.payee == "Lufthansa" }) {
            TripStore.addBookings([flight], to: italy, plan: plan, household: household, context: context)
        }
        context.saveReporting()
    }

    /// A simple logo on a white square, like the ones logo.dev returns.
    static func demoLogo(_ text: String, color: UIColor, boxed: Bool) -> Data? {
        let side: CGFloat = 128
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            if boxed {
                color.setFill()
                let box = CGRect(x: 12, y: 36, width: side - 24, height: 56)
                #if os(iOS)
                UIBezierPath(roundedRect: box, cornerRadius: 14).fill()
                #else
                NSBezierPath(roundedRect: box, xRadius: 14, yRadius: 14).fill()
                #endif
            }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: boxed ? 28 : 40, weight: .heavy),
                .foregroundColor: boxed ? UIColor.white : color,
            ]
            let size = (text as NSString).size(withAttributes: attributes)
            (text as NSString).draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2), withAttributes: attributes)
        }
        return image.pngData()
    }
}
