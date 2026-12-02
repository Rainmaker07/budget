import Foundation
import Testing
@testable import TideKit

@Suite struct MoneyTests {
    @Test func addsAndRounds() {
        let total = Money(Decimal(string: "10.105")!, .eur) + Money(Decimal(string: "0.10")!, .eur)
        #expect(total.rounded.amount == Decimal(string: "10.21"))
    }

    @Test func fractionDigits() {
        #expect(CurrencyCode.eur.fractionDigits == 2)
        #expect(CurrencyCode("jpy").fractionDigits == 0)
        #expect(CurrencyCode("KWD").fractionDigits == 3)
        #expect(CurrencyCode("gbp") == .gbp)
    }

    @Test func formatsInEuro() {
        let text = Money(Decimal(string: "1240.5")!, .eur).formatted(locale: Locale(identifier: "en_IE"))
        #expect(text == "€1,240.50")
    }
}

@Suite struct ExchangeRateTests {
    @Test func impliedRateFromBankCharge() throws {
        let rate = try #require(ExchangeRate.implied(original: Money(Decimal(string: "42.10")!, .gbp),
                                                     converted: Money(Decimal(string: "49.38")!, .eur)))
        #expect(rate.from == .gbp)
        #expect(rate.to == .eur)
        #expect(rate.convert(Money(Decimal(string: "42.10")!, .gbp)).amount == Decimal(string: "49.38"))
    }

    @Test func convertsToZeroDecimalCurrency() {
        let rate = ExchangeRate(from: .eur, to: "JPY", rate: Decimal(string: "162.37")!)
        #expect(rate.convert(Money(10, .eur)).amount == 1624)
    }

    @Test func rejectsZeroAmounts() {
        #expect(ExchangeRate.implied(original: .zero(.gbp), converted: Money(5, .eur)) == nil)
    }
}

@Suite struct MonthKeyTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    @Test func idRoundTrip() {
        let key = MonthKey(year: 2026, month: 11)
        #expect(key.id == "2026-11")
        #expect(MonthKey(id: "2026-11") == key)
        #expect(MonthKey(id: "2026-13") == nil)
    }

    @Test func wrapsYears() {
        #expect(MonthKey(year: 2026, month: 12).next == MonthKey(year: 2027, month: 1))
        #expect(MonthKey(year: 2026, month: 1).previous == MonthKey(year: 2025, month: 12))
        #expect(MonthKey(year: 2026, month: 3).adding(months: -15) == MonthKey(year: 2024, month: 12))
    }

    @Test func daysRemainingAndProgress() {
        let key = MonthKey(year: 2026, month: 11)
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 12))!
        #expect(key.numberOfDays(calendar: calendar) == 30)
        #expect(key.daysRemaining(from: date, calendar: calendar) == 7)
        #expect(abs(key.progress(at: date, calendar: calendar) - 23.5 / 30) < 0.001)
    }
}

@Suite struct BudgetEngineTests {
    let lines = [
        CategoryBudgetLine(kind: .expense, budgeted: 400, actual: 210),
        CategoryBudgetLine(kind: .expense, budgeted: 150, actual: 90),
        CategoryBudgetLine(kind: .savings, budgeted: 300, actual: 300),
        CategoryBudgetLine(kind: .debt, budgeted: 200, actual: 200),
    ]

    @Test func limitsModeSafeToSpend() {
        let summary = BudgetEngine.summarize(mode: .limits, lines: lines, incomeReceived: 3000,
                                             upcomingBills: 50, monthProgress: 0.5, daysRemaining: 10)
        #expect(summary.headline == 200) // 550 budget - 300 spent - 50 bills
        #expect(summary.dailyAllowance == 20)
        #expect(summary.totalTransferred == 500)
        #expect(summary.health == .calm)
        #expect(summary.headlineTitle == "Safe to spend")
    }

    @Test func limitsModeTurnsAmberWhenSpendingAheadOfTime() {
        let summary = BudgetEngine.summarize(mode: .limits, lines: lines, incomeReceived: 0,
                                             monthProgress: 0.3, daysRemaining: 20)
        #expect(summary.health == .watch) // 55% spent, 30% of month gone
    }

    @Test func everyDollarModeReadyToAssign() {
        let summary = BudgetEngine.summarize(mode: .everyDollar, lines: lines, incomeReceived: 1000,
                                             unassignedCarryIn: 100, monthProgress: 0.5, daysRemaining: 10)
        #expect(summary.headline == 50) // 1100 - 1050 assigned
        #expect(summary.headlineTitle == "Ready to assign")
        #expect(summary.dailyAllowance == nil)
    }

    @Test func overAssignedIsCoral() {
        let summary = BudgetEngine.summarize(mode: .everyDollar, lines: lines, incomeReceived: 500,
                                             monthProgress: 0.5, daysRemaining: 10)
        #expect(summary.headline == -550)
        #expect(summary.health == .over)
        #expect(summary.headlineTitle == "Over-assigned")
    }

    @Test func lineStatus() {
        #expect(CategoryBudgetLine(kind: .expense, budgeted: 100, actual: 50).status == .onTrack)
        #expect(CategoryBudgetLine(kind: .expense, budgeted: 100, actual: 90).status == .nearLimit)
        #expect(CategoryBudgetLine(kind: .expense, budgeted: 100, actual: 101).status == .over)
        #expect(CategoryBudgetLine(kind: .expense, budgeted: 100, actual: 110, carryover: 20).status == .nearLimit)
        #expect(CategoryBudgetLine(kind: .expense, budgeted: 0, actual: 0).progress == 0)
        #expect(CategoryBudgetLine(kind: .expense, budgeted: 0, actual: 25).status == .unbudgeted)
        #expect(CategoryBudgetLine(kind: .expense, budgeted: 0, actual: 25).progress == 0)
    }

    @Test func unbudgetedSpendingDoesNotTurnAmber() {
        let lines = [
            CategoryBudgetLine(kind: .expense, budgeted: 400, actual: 100),
            CategoryBudgetLine(kind: .expense, budgeted: 0, actual: 60),
        ]
        let summary = BudgetEngine.summarize(mode: .everyDollar, lines: lines, incomeReceived: 1000,
                                             monthProgress: 0.5, daysRemaining: 15)
        #expect(summary.health == .calm)
    }

    @Test func limitsWithoutBudgetsShowsSpending() {
        let lines = [CategoryBudgetLine(kind: .expense, budgeted: 0, actual: 42)]
        let summary = BudgetEngine.summarize(mode: .limits, lines: lines, incomeReceived: 0,
                                             monthProgress: 0.8, daysRemaining: 5)
        #expect(summary.headline == 42)
        #expect(summary.health == .calm)
        #expect(summary.hasExpenseBudget == false)
        #expect(summary.headlineTitle == "Spent this month")
        #expect(summary.dailyAllowance == nil)
    }
}

@Suite struct AmountInputTests {
    @Test func typesAnAmount() {
        var input = AmountInput(currency: .eur)
        for key: AmountInput.Key in [.digit(4), .digit(2), .separator, .digit(1), .digit(0), .digit(9)] {
            input.press(key)
        }
        #expect(input.value == Decimal(string: "42.10"))
        #expect(input.displayText(locale: Locale(identifier: "de_DE")) == "42,10")
    }

    @Test func leadingZerosAndDelete() {
        var input = AmountInput(currency: .eur)
        input.press(.digit(0))
        input.press(.digit(0))
        input.press(.digit(7))
        #expect(input.displayText(locale: Locale(identifier: "en_US")) == "7")
        input.press(.separator)
        input.press(.delete)
        input.press(.delete)
        #expect(input.isEmpty)
    }

    @Test func noDecimalsForYen() {
        var input = AmountInput(currency: "JPY")
        input.press(.digit(5))
        input.press(.separator)
        input.press(.digit(5))
        #expect(input.value == 55)
    }

    @Test func groupsThousands() {
        var input = AmountInput(currency: .eur)
        for digit in [1, 2, 4, 0, 0, 0, 0] { input.press(.digit(digit)) }
        #expect(input.displayText(locale: Locale(identifier: "en_US")) == "1,240,000")
    }

    @Test func startsFromExistingAmount() {
        let input = AmountInput(value: Decimal(string: "42.1")!, currency: .eur)
        #expect(input.value == Decimal(string: "42.10"))
        #expect(input.displayText(locale: Locale(identifier: "en_US")) == "42.10")
        #expect(AmountInput(value: 1250, currency: .eur).displayText(locale: Locale(identifier: "en_US")) == "1,250")
        #expect(AmountInput(value: 0, currency: .eur).isEmpty)
        #expect(AmountInput(value: Decimal(string: "980")!, currency: "JPY").value == 980)
    }

    @Test func switchingToYenTrimsCents() {
        var input = AmountInput(currency: .eur)
        for key: AmountInput.Key in [.digit(3), .separator, .digit(5)] { input.press(key) }
        input.setMaxFractionDigits(0)
        #expect(input.value == 3)
    }
}

@Suite struct PlaceTests {
    @Test func cleansAndMatchesNames() {
        #expect(PlaceName.clean("  Rewe   City ") == "Rewe City")
        #expect(PlaceName.key("REWE") == PlaceName.key(" rewe"))
        #expect(PlaceName.key("Réwe") == PlaceName.key("rewe"))
        #expect(PlaceName.initial(" blue door") == "B")
        #expect(PlaceName.initial("") == "?")
    }

    @Test func stableColor() {
        let a = PlaceName.colorIndex("Rewe", paletteSize: 12)
        #expect(a == PlaceName.colorIndex("REWE ", paletteSize: 12))
        #expect((0..<12).contains(a))
    }

    @Test func suggestionsRankPrefixFirst() {
        let names = ["Edeka", "Rewe City", "Brewery", "Rewe", "Café Rewe"]
        #expect(PlaceName.suggestions(for: "rew", in: names) == ["Rewe City", "Rewe", "Café Rewe", "Brewery"])
        #expect(PlaceName.suggestions(for: "", in: names, limit: 2) == ["Edeka", "Rewe City"])
    }

    @Test func statsAndMonthly() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        func day(_ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: m, day: d))! }
        let visits = [
            PlaceStats.Visit(date: day(10, 3), amount: 40),
            PlaceStats.Visit(date: day(11, 2), amount: 50),
            PlaceStats.Visit(date: day(11, 20), amount: 30),
        ]
        let all = PlaceStats.compute(visits)
        #expect(all.total == 120)
        #expect(all.visits == 3)
        #expect(all.average == 40)
        #expect(all.lastVisit == day(11, 20))

        let november = PlaceStats.compute(visits, in: MonthKey(year: 2026, month: 11).interval(calendar: calendar))
        #expect(november.total == 80)
        #expect(november.visits == 2)

        let monthly = PlaceStats.monthly(visits, last: MonthKey(year: 2026, month: 11), count: 3, calendar: calendar)
        #expect(monthly.map(\.total) == [0, 40, 80])
        #expect(monthly.first?.month == MonthKey(year: 2026, month: 9))
    }
}

@Suite struct RecurrenceTests {
    var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 9))!
    }

    @Test func monthlyOnThe31stClampsToMonthEnd() {
        let rent = Recurrence(cadence: .monthly, start: day(2026, 1, 31))
        let dates = rent.occurrences(from: day(2026, 1, 1), through: day(2026, 4, 30), calendar: calendar)
        #expect(dates == [day(2026, 1, 31), day(2026, 2, 28), day(2026, 3, 31), day(2026, 4, 30)])
    }

    @Test func everyTwoWeeks() {
        let rule = Recurrence(cadence: .weekly, interval: 2, start: day(2026, 11, 2))
        #expect(rule.next(after: day(2026, 11, 2), calendar: calendar) == day(2026, 11, 16))
        #expect(rule.occurrences(from: day(2026, 11, 10), through: day(2026, 12, 1), calendar: calendar).count == 2)
    }

    @Test func quarterlyAndYearlyWithEnd() {
        let quarterly = Recurrence(cadence: .monthly, interval: 3, start: day(2026, 1, 15))
        #expect(quarterly.next(after: day(2026, 2, 1), calendar: calendar) == day(2026, 4, 15))
        let yearly = Recurrence(cadence: .yearly, start: day(2024, 2, 29), end: day(2026, 12, 31))
        #expect(yearly.occurrences(from: day(2024, 1, 1), through: day(2030, 1, 1), calendar: calendar)
                == [day(2024, 2, 29), day(2025, 2, 28), day(2026, 2, 28)])
        #expect(yearly.next(after: day(2026, 3, 1), calendar: calendar) == nil)
    }
}

@Suite struct BudgetingTests {
    @Test func rolloverCarriesLeftoverAndOverspending() {
        #expect(Rollover.carryover(after: []) == 0)
        #expect(Rollover.carryover(after: [MonthFlow(budgeted: 100, actual: 70, rollsOver: true)]) == 30)
        let chain = [
            MonthFlow(budgeted: 100, actual: 70, rollsOver: true),  // +30
            MonthFlow(budgeted: 100, actual: 150, rollsOver: true), // 30 + 100 - 150 = -20
        ]
        #expect(Rollover.carryover(after: chain) == -20)
        let reset = chain + [MonthFlow(budgeted: 100, actual: 10, rollsOver: false)]
        #expect(Rollover.carryover(after: reset) == 0)
    }

    @Test func unassignedCarry() {
        #expect(EveryEuro.unassignedCarryIn(incomeBefore: 6000, assignedBefore: 5800) == 200)
    }

    @Test func averageSuggestion() {
        #expect(BudgetSuggestion.average([100, 0, 51]) == 51)
        #expect(BudgetSuggestion.average([]) == 0)
    }

    @Test func goalPace() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let deadline = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31))!
        let mid = calendar.date(from: DateComponents(year: 2026, month: 7, day: 2))!
        let goal = GoalProgress(target: 1200, saved: 300, start: start, deadline: deadline)
        #expect(goal.pace(at: mid) == .behind)
        #expect(goal.monthsLeft(from: mid, calendar: calendar) == 6)
        #expect(goal.monthlyNeeded(from: mid, calendar: calendar) == 150)
        #expect(GoalProgress(target: 1200, saved: 700, start: start, deadline: deadline).pace(at: mid) == .ahead)
        #expect(GoalProgress(target: 100, saved: 100, start: start, deadline: nil).pace(at: mid) == .done)
    }
}

@Suite struct ECBRatesTests {
    let xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <gesmes:Envelope xmlns:gesmes="http://www.gesmes.org/xml/2002-08-01" xmlns="http://www.ecb.int/vocabulary/2002-08-01/eurofxref">
      <gesmes:subject>Reference rates</gesmes:subject>
      <Cube>
        <Cube time="2026-11-24">
          <Cube currency="USD" rate="1.1612"/>
          <Cube currency="GBP" rate="0.8526"/>
        </Cube>
        <Cube time="2026-11-23">
          <Cube currency="USD" rate="1.1580"/>
          <Cube currency="GBP" rate="0.8500"/>
        </Cube>
      </Cube>
    </gesmes:Envelope>
    """

    @Test func parsesAndConverts() throws {
        let rates = try #require(ECBRates.parse(Data(xml.utf8)))
        #expect(rates.days.count == 2)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let monday = utc.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 20))!
        let gbpToEur = try #require(rates.rate(from: .gbp, to: .eur, on: monday))
        #expect(gbpToEur.convert(Money(Decimal(string: "42.50")!, .gbp)).amount == 50)
        let later = utc.date(from: DateComponents(year: 2026, month: 11, day: 30))!
        #expect(rates.rate(from: .eur, to: .usd, on: later)?.rate == Decimal(string: "1.1612"))
        #expect(rates.rate(from: "XYZ", to: .eur, on: later) == nil)
        #expect(ECBRates.parse(Data("nonsense".utf8)) == nil)
    }
}

@Suite struct CentsFirstTests {
    @Test func digitsPushInFromTheRight() {
        var input = AmountInput(currency: .eur, centsFirst: true)
        input.press(.digit(8))
        #expect(input.value == Decimal(string: "0.08"))
        #expect(input.displayText(locale: Locale(identifier: "de_DE")) == "0,08")
        input.press(.digit(5))
        input.press(.digit(0))
        #expect(input.value == Decimal(string: "8.50"))
        input.press(.separator) // ignored
        for digit in [1, 2] { input.press(.digit(digit)) }
        #expect(input.displayText(locale: Locale(identifier: "de_DE")) == "850,12")
        input.press(.delete)
        #expect(input.value == Decimal(string: "85.01"))
        #expect(!input.showsSeparatorKey)
    }

    @Test func leadingZerosIgnoredAndEditing() {
        var input = AmountInput(currency: .eur, centsFirst: true)
        input.press(.digit(0))
        #expect(input.isEmpty)
        let editing = AmountInput(value: Decimal(string: "123.45")!, currency: .eur, centsFirst: true)
        #expect(editing.displayText(locale: Locale(identifier: "en_US")) == "123.45")
        #expect(AmountInput(currency: "JPY", centsFirst: true).showsSeparatorKey == false)
        var yen = AmountInput(currency: "JPY", centsFirst: true)
        yen.press(.digit(5))
        #expect(yen.value == 5) // no cents in yen: whole numbers
    }
}

@Suite struct DebtPlannerTests {
    let debts = [
        DebtPlanner.Debt(id: "card", name: "Card", balance: 1000, interestRate: 20, minimumPayment: 50),
        DebtPlanner.Debt(id: "car", name: "Car", balance: 3000, interestRate: 5, minimumPayment: 150),
    ]

    @Test func avalanchePaysLessInterestThanSnowballOrMinimums() {
        let avalanche = DebtPlanner.plan(debts, strategy: .avalanche, extra: 200)
        let minimums = DebtPlanner.plan(debts, strategy: .avalanche, extra: 0)
        #expect(avalanche.isPayable)
        #expect(avalanche.totalInterest < minimums.totalInterest)
        #expect(avalanche.months.count < minimums.months.count)
        #expect((avalanche.payoffMonth["card"] ?? 999) < (avalanche.payoffMonth["car"] ?? 0))
        #expect(avalanche.months.last?.totalBalance == 0)
    }

    @Test func snowballTargetsSmallestBalance() {
        let small = [
            DebtPlanner.Debt(id: "big", name: "Big", balance: 5000, interestRate: 20, minimumPayment: 100),
            DebtPlanner.Debt(id: "small", name: "Small", balance: 300, interestRate: 3, minimumPayment: 20),
        ]
        let plan = DebtPlanner.plan(small, strategy: .snowball, extra: 200)
        #expect((plan.payoffMonth["small"] ?? 999) <= 2)
    }

    @Test func unpayableWhenInterestOutrunsPayments() {
        let plan = DebtPlanner.plan([DebtPlanner.Debt(id: "x", name: "X", balance: 10_000, interestRate: 30, minimumPayment: 100)],
                                    strategy: .avalanche, extra: 0)
        #expect(!plan.isPayable)
    }

    @Test func splitsPaymentIntoInterestAndPrincipal() {
        let split = DebtPlanner.split(payment: 280, balance: 8600, interestRate: Decimal(string: "5.4")!)
        #expect(split.interest == Decimal(string: "38.70"))
        #expect(split.principal == Decimal(string: "241.30"))
    }
}

@Suite struct CSVTests {
    @Test func parsesQuotedTrading212Style() throws {
        let text = #"""
        Action,Time (UTC),ISIN,Ticker,Name,Notes,ID,No. of shares,Price / share
        Market buy,2026-11-23 13:25:52+00:00,IE00BKX55T58,VGVE,"Vanguard FTSE Developed World (Dist)",,EOF1,0.2000000000,121.34
        Interest on cash,2026-11-23 02:25:32+00:00,,,,"Interest, on ""cash""",a-1,,
        """#
        let table = try #require(CSVTable.parse(text))
        #expect(table.rows.count == 2)
        #expect(table.column("time (utc)") == 1)
        #expect(table.value(table.rows[0], table.column("Name")) == "Vanguard FTSE Developed World (Dist)")
        #expect(table.value(table.rows[1], table.column("Notes")) == "Interest, on \"cash\"")
        #expect(table.value(table.rows[1], table.column("ISIN")) == nil)
    }

    @Test func semicolonsAndRoundTrip() throws {
        let table = try #require(CSVTable.parse("Datum;Betrag;Text\r\n02.06.2026;-44,39;REWE\r\n"))
        #expect(table.header == ["Datum", "Betrag", "Text"])
        #expect(table.rows == [["02.06.2026", "-44,39", "REWE"]])
        let written = CSVTable.write(header: ["a", "b"], rows: [["x,y", "say \"hi\""]])
        #expect(written == "a,b\n\"x,y\",\"say \"\"hi\"\"\"\n")
        #expect(CSVTable.parse(written)?.rows.first == ["x,y", "say \"hi\""])
    }

    @Test func amountsAndDates() {
        #expect(CSVValue.amount("-44,39") == Decimal(string: "-44.39"))
        #expect(CSVValue.amount("1.234,56 €") == Decimal(string: "1234.56"))
        #expect(CSVValue.amount("1,234.56") == Decimal(string: "1234.56"))
        #expect(CSVValue.amount("(12.50)") == Decimal(string: "-12.50"))
        #expect(CSVValue.amount("1.234") == 1234)
        #expect(CSVValue.amount("0.2000000000") == Decimal(string: "0.2"))
        #expect(CSVValue.amount("abc") == nil)
        #expect(CSVValue.detectDateFormat(["02.06.2026", "17.06.2026"]) == "dd.MM.yyyy")
        let utc = TimeZone(identifier: "UTC")!
        #expect(CSVValue.date("2026-11-23 13:25:52+00:00", timeZone: utc) != nil)
    }
}

@Suite struct CountryTests {
    @Test func flagsAndSuggestions() {
        #expect(Country.flag("de") == "🇩🇪")
        #expect(Country.forCurrency("INR") == "IN")
        #expect(Country.forCurrency(.eur) == nil)
        #expect(Country.suggest(placeCountry: nil, currency: "INR", home: "DE", homeCurrency: .eur, lastUsed: nil) == "IN")
        #expect(Country.suggest(placeCountry: "FR", currency: .eur, home: "DE", homeCurrency: .eur, lastUsed: nil) == "FR")
        #expect(Country.suggest(placeCountry: nil, currency: .eur, home: "DE", homeCurrency: .eur, lastUsed: "IT") == "DE")
    }

    @Test func detectsTrips() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func day(_ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: m, day: d))! }
        let trips = DetectedTrip.detect([
            (day(3, 1), "IN", 10), (day(3, 3), "IN", 20), (day(3, 5), "NP", 5),
            (day(3, 20), "DE", 50),
            (day(6, 10), "GB", 40),
        ], home: "DE", calendar: calendar)
        #expect(trips.count == 2)
        #expect(trips[0].countries == ["IN", "NP"])
        #expect(trips[0].total == 35)
        #expect(trips[1].countries == ["GB"])
    }
}

@Suite struct ComparisonTests {
    @Test func cumulativeAndSameDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let november = MonthKey(year: 2026, month: 11)
        func day(_ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: d, hour: 12))! }
        let series = SpendingComparison.cumulative([(day(1), 10), (day(1), 5), (day(3), 20)], month: november, calendar: calendar)
        #expect(series.count == 30)
        #expect(series[0] == 15)
        #expect(series[1] == 15)
        #expect(series[29] == 35)
        #expect(SpendingComparison.total(series, onDay: 31) == 35)
        #expect(SpendingComparison.average([[10, 20], [30, 40, 50]], days: 3) == [20, 30, 35])
    }
}

@Suite struct PortfolioTests {
    func day(_ d: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: 2026, month: 3, day: d, hour: 12))!
    }

    @Test func averageCostAndRealizedGain() {
        let trades = [
            TradeRecord(date: day(1), side: .buy, quantity: 10, amount: 1000),
            TradeRecord(date: day(2), side: .buy, quantity: 10, amount: 1200),
            TradeRecord(date: day(3), side: .sell, quantity: 5, amount: 650),
        ]
        let position = Position.from(trades)
        #expect(position.quantity == 15)
        #expect(position.averageCost == 110)
        #expect(position.costBasis == 1650)
        #expect(position.realizedGain == 100) // 650 - 5 × 110
        #expect(position.netInvested == 1550)
        #expect(position.value(at: 120) == 1800)
        #expect(position.unrealizedGain(at: 120) == 150)
        #expect(Position.quantity(of: trades, at: day(2)) == 20)
    }

    @Test func fullySoldPositionCloses() {
        let position = Position.from([
            TradeRecord(date: day(1), side: .buy, quantity: Decimal(string: "0.25")!, amount: Decimal(string: "16.33")!),
            TradeRecord(date: day(9), side: .sell, quantity: Decimal(string: "0.25")!, amount: 18),
        ])
        #expect(position.isClosed)
        #expect(position.costBasis == 0)
        #expect(position.realizedGain == Decimal(string: "1.67"))
    }
}

@Suite struct MarketHoursTests {
    func berlin(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketHours.timeZone
        return calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    @Test func openOnWeekdaysDuringTrading() {
        #expect(MarketHours.isOpen(at: berlin(2026, 11, 27, 10)))       // Friday
        #expect(!MarketHours.isOpen(at: berlin(2026, 11, 27, 17, 45)))
        #expect(!MarketHours.isOpen(at: berlin(2026, 11, 28, 12)))      // Saturday
        #expect(MarketHours.lastClose(before: berlin(2026, 11, 29, 12)) == berlin(2026, 11, 27, 17, 30))
    }

    @Test func refreshRules() {
        let hour: TimeInterval = 3600
        let friday = berlin(2026, 11, 27, 14)
        #expect(MarketHours.shouldRefresh(priceTime: friday.addingTimeInterval(-hour - 1), now: friday, refreshInterval: hour))
        #expect(!MarketHours.shouldRefresh(priceTime: friday.addingTimeInterval(-600), now: friday, refreshInterval: hour))
        let sunday = berlin(2026, 11, 29, 12)
        #expect(!MarketHours.shouldRefresh(priceTime: berlin(2026, 11, 27, 17, 30), now: sunday, refreshInterval: hour))
        #expect(MarketHours.shouldRefresh(priceTime: berlin(2026, 11, 27, 15), now: sunday, refreshInterval: hour))
        #expect(!MarketHours.isStale(priceTime: berlin(2026, 11, 27, 17, 30), now: sunday, refreshInterval: hour))
        #expect(MarketHours.isStale(priceTime: berlin(2026, 11, 25, 17, 30), now: sunday, refreshInterval: hour))
        #expect(MarketHours.shouldRefresh(priceTime: nil, now: sunday, refreshInterval: hour))
    }
}

@Suite struct Trading212Tests {
    // Made-up rows in the same format as a real export.
    let csv = """
    Action,Time (UTC),ISIN,Ticker,Name,Notes,ID,No. of shares,Price / share,Currency (Price / share),Exchange rate,Gross Total,Currency (Gross Total),Taxes,Currency (Taxes),Net Total,Currency (Net Total)
    Deposit,2026-01-02 08:00:00+00:00,,,,,DEP1,,,,,500.00,"EUR",,,,
    Market buy,2026-01-02 13:25:52+00:00,IE00TEST0001,AAAA,"Example World (Dist)",,EOF1,0.2000000000,121.3400000000,EUR,1.00000000,24.27,"EUR",,,,
    Limit sell,2026-02-10 10:00:00+00:00,IE00TEST0001,AAAA,"Example World (Dist)",,EOF2,0.1000000000,130.0000000000,EUR,1.00000000,13.00,"EUR",,,,
    Dividend (Dividend),2026-03-25 06:00:00+00:00,IE00TEST0001,AAAA,"Example World (Dist)",,DIV1,0.1000000000,0.5000000000,USD,0.92,0.05,"EUR",0.01,"EUR",0.04,"EUR"
    Interest on cash,2026-03-26 02:25:32+00:00,,,,"Interest on cash",INT1,,,,,0.01,"EUR",0.00,"EUR",0.01,"EUR"
    Currency conversion,2026-03-27 02:25:32+00:00,,,,,CC1,,,,,1.00,"EUR",,,,
    """

    @Test func parsesEventsAndSkips() throws {
        let table = try #require(CSVTable.parse(csv))
        #expect(Trading212.isExport(table))
        let result = Trading212.parse(table)
        #expect(result.events.map(\.kind) == [.deposit, .buy, .sell, .dividend, .interest])
        #expect(result.skipped.count == 1)
        let buy = result.events[1]
        #expect(buy.quantity == Decimal(string: "0.2"))
        #expect(buy.total == Decimal(string: "24.27"))
        #expect(buy.isin == "IE00TEST0001")
        let dividend = result.events[3]
        #expect(dividend.total == Decimal(string: "0.04"))
        #expect(dividend.taxes == Decimal(string: "0.01"))
        #expect(Trading212.symbol(ticker: "VGVE", isin: "IE00BKX55T58", priceCurrency: .eur) == "VGVE.XETRA")
        #expect(Trading212.symbol(ticker: "AAPL", isin: "US0378331005", priceCurrency: .usd) == "AAPL.US")
    }
}

@Suite struct ReturnsTests {
    @Test func realizedReturnOnPartialSales() {
        let start = Date(timeIntervalSince1970: 1_767_225_600)
        let position = Position.from([
            TradeRecord(date: start, side: .buy, quantity: 10, amount: 100),
            TradeRecord(date: start.addingTimeInterval(86_400), side: .sell, quantity: 4, amount: 48),
            TradeRecord(date: start.addingTimeInterval(172_800), side: .sell, quantity: 6, amount: 66),
        ])
        #expect(position.isClosed)
        #expect(position.costOfSold == 100)
        #expect(position.realizedGain == 14)
        #expect(abs((position.realizedReturn() ?? 0) - 0.14) < 1e-9)
        // Dividends received while holding count too: (14 + 2) / 100.
        #expect(abs((position.realizedReturn(income: 2) ?? 0) - 0.16) < 1e-9)
        #expect(Position().realizedReturn() == nil)
    }

    @Test func reinvestedDividendCountsOnce() {
        // Deposit 1000, buy 1000, dividend 20 reinvested (buy 20), shares now worth 1050.
        var summary = PortfolioSummary()
        summary.putIn = 1000
        summary.dividends = 20
        summary.netTraded = 1020
        summary.costBasis = 1020
        summary.holdingsValue = 1050
        #expect(summary.cash == 0)
        #expect(summary.total == 1050)
        #expect(summary.totalReturn == 50)
        #expect(summary.unrealized + summary.realized + summary.dividends + summary.interest + summary.other == summary.totalReturn)
        #expect(abs((summary.totalReturnRate ?? 0) - 0.05) < 1e-9)
    }

    @Test func paidOutDividendStaysInCash() {
        var summary = PortfolioSummary()
        summary.putIn = 1000
        summary.dividends = 20
        summary.interest = 1
        summary.netTraded = 1000
        summary.costBasis = 1000
        summary.holdingsValue = 1030
        #expect(summary.cash == 21)
        #expect(summary.totalReturn == 51)
        #expect(summary.unrealized + summary.realized + summary.dividends + summary.interest + summary.other == summary.totalReturn)
    }
}

@Suite struct LogoCutoutTests {
    /// A 10×10 white square with a red 4×4 block in the middle and a white dot inside it.
    func logo(background: (UInt8, UInt8, UInt8) = (255, 255, 255)) -> [UInt8] {
        var pixels: [UInt8] = []
        for y in 0..<10 {
            for x in 0..<10 {
                let inBlock = (3...6).contains(x) && (3...6).contains(y)
                let isDot = x == 4 && y == 4
                if inBlock && !isDot {
                    pixels += [255, 160, 0, 255]
                } else if isDot {
                    pixels += [255, 255, 255, 255]
                } else {
                    pixels += [background.0, background.1, background.2, 255]
                }
            }
        }
        return pixels
    }

    @Test func removesPlainBackgroundButKeepsInnerWhite() {
        let result = LogoCutout.process(pixels: logo(), width: 10, height: 10)
        #expect(result.outcome == .removed)
        #expect(result.pixels[3] == 0) // corner is transparent
        #expect(result.pixels[(4 * 10 + 4) * 4 + 3] == 255) // white dot inside stays
        #expect(result.pixels[(5 * 10 + 5) * 4 + 3] == 255) // red block stays
        #expect(result.isDark == false)
    }

    @Test func keepsLogosWithBusyEdges() {
        var pixels = logo()
        for x in 0..<10 where x % 2 == 0 { pixels[x * 4] = 0; pixels[x * 4 + 1] = 0; pixels[x * 4 + 2] = 0 }
        for y in 0..<10 where y % 2 == 0 { pixels[(y * 10) * 4] = 0; pixels[(y * 10) * 4 + 1] = 0; pixels[(y * 10) * 4 + 2] = 0 }
        let result = LogoCutout.process(pixels: pixels, width: 10, height: 10)
        #expect(result.outcome == .notApplicable)
        #expect(result.pixels == pixels)
    }

    @Test func detectsDarkAndTransparentLogos() {
        var pixels = [UInt8](repeating: 0, count: 10 * 10 * 4)
        for y in 3...6 { for x in 3...6 { pixels[(y * 10 + x) * 4 + 3] = 255 } } // black block, clear edges
        let result = LogoCutout.process(pixels: pixels, width: 10, height: 10)
        #expect(result.outcome == .alreadyTransparent)
        #expect(result.isDark)
    }
}

@Suite struct ReportMathTests {
    @Test func heatLevels() {
        #expect(ReportMath.heatLevels([0, 1, 4, 16, 100]) == [0, 1, 1, 2, 4])
        #expect(ReportMath.heatLevels([0, 0]) == [0, 0])
    }

    @Test func dailyTotals() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let month = MonthKey(year: 2026, month: 2)
        let d3 = calendar.date(from: DateComponents(year: 2026, month: 2, day: 3, hour: 10))!
        let march = calendar.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 10))!
        let days = ReportMath.daily([(d3, 10), (d3, 5), (march, 99)], month: month, calendar: calendar)
        #expect(days.count == 28)
        #expect(days[2] == 15)
        #expect(days.reduce(0, +) == 15)
    }

    @Test func movers() {
        let result = ReportMath.movers(current: ["Food": 300, "Fun": 50, "New": 40],
                                       previous: ["Food": 200, "Fun": 120, "Gone": 30], limit: 2)
        #expect(result.up.map(\.key) == ["Food", "New"])
        #expect(result.down.map(\.key) == ["Fun", "Gone"])
        #expect(result.up.first?.rate == 0.5)
        #expect(result.up.last?.rate == nil)
    }

    @Test func forecastAddsScheduledToAverageOfTheRest() {
        let jan = MonthKey(year: 2026, month: 1)
        let history = [
            ReportMath.FlowMonth(month: jan, income: 3000, spending: 2000),
            ReportMath.FlowMonth(month: jan.next, income: 3000, spending: 2300),
            ReportMath.FlowMonth(month: jan.next.next, income: 3300, spending: 2600),
        ]
        let recurring: [MonthKey: (income: Decimal, spending: Decimal)] = [
            jan: (3000, 1000), jan.next: (3000, 1000), jan.next.next: (3000, 1000),
        ]
        let scheduled: [MonthKey: (income: Decimal, spending: Decimal)] = [jan.adding(months: 3): (3000, 1100)]
        let forecast = ReportMath.forecast(history: history, historyRecurring: recurring, scheduled: scheduled,
                                           after: jan.next.next, months: 2)
        #expect(forecast.count == 2)
        #expect(forecast[0].income == 3100) // 3000 scheduled + 100 average other income
        #expect(forecast[0].spending == 2300) // 1100 + 1200 average other spending (above a typical 1100 of bills)
        #expect(forecast[1].income == 100)

        // Recurring items entered by hand (not linked) aren't counted twice.
        let unlinked = ReportMath.forecast(history: history, historyRecurring: [:], scheduled: scheduled,
                                           after: jan.next.next, months: 1)
        #expect(unlinked[0].income == 3100)
        let allForecast = forecast.allSatisfy(\.isForecast)
        #expect(allForecast)
    }

    @Test func yearSummary() {
        let jan = MonthKey(year: 2026, month: 1)
        let summary = ReportMath.year([
            ReportMath.FlowMonth(month: jan, income: 3000, spending: 2000),
            ReportMath.FlowMonth(month: jan.next, income: 3000, spending: 3500),
            ReportMath.FlowMonth(month: jan.next.next, income: 0, spending: 0),
        ])
        #expect(summary.income == 6000)
        #expect(summary.saved == 500)
        #expect(summary.bestMonth == jan)
        #expect(summary.worstMonth == jan.next)
        #expect(summary.averageSpending == 2750)
        let within = ReportMath.withinBudget([.init(budgeted: 100, actual: 90), .init(budgeted: 100, actual: 120),
                                              .init(budgeted: 0, actual: 50)])
        #expect(within.budgeted == 2)
        #expect(within.within == 1)
    }

    @Test func flowLayoutIsProportional() {
        let layout = ReportMath.flow(sources: [("Salary", 3000), ("Side", 1000)],
                                     targets: [("Home", 2000), ("Food", 1000)], height: 400, gap: 0)
        #expect(layout.sources.count == 2)
        #expect(layout.links.count == 4)
        let total = layout.links.reduce(Decimal(0)) { $0 + $1.amount }
        #expect(total == 3000) // only what was spent flows; 1000 is left over
        let salaryToHome = layout.links.first { $0.from == "Salary" && $0.to == "Home" }
        #expect(salaryToHome?.amount == 1500)
        #expect(abs(layout.sources[0].height - 300) < 1e-6)
        let roomy = ReportMath.flow(sources: [("Salary", 3000)], targets: [("Big", 2990), ("Tiny", 10)], height: 200, gap: 0, minNode: 20)
        #expect((roomy.targets.last?.height ?? 0) >= 20)
        #expect(abs((roomy.links.last?.toThickness ?? 0) - (roomy.targets.last?.height ?? 0)) < 1e-6)
    }

    @Test func insights() {
        let tips = Insights.generate(Insights.Input(
            categories: [
                Insights.CategoryTrend(name: "Restaurants", last: 300, average: 200),
                Insights.CategoryTrend(name: "Groceries", last: 400, average: 380, budget: 350, monthsBudgeted: 4, monthsOver: 3),
                Insights.CategoryTrend(name: "Car", last: 150, average: 150),
            ],
            subscriptions: [("Netflix", 13), ("Gym", 30), ("Phone", 20)],
            savingsRate: 0.05,
            places: [("Bakery", 12, 60)]
        ), format: { "€\($0)" })
        let kinds = Set(tips.map(\.kind))
        #expect(kinds.contains(.spendingUp))
        #expect(kinds.contains(.overBudget))
        #expect(kinds.contains(.subscriptions))
        #expect(kinds.contains(.savingsRate))
        #expect(kinds.contains(.frequentPlace))
        #expect(kinds.contains(.unbudgeted)) // Car: 150 a month, no budget
        #expect(tips.first?.amount == tips.compactMap(\.amount).max()) // biggest first
    }
}

@Suite struct RevolutTests {
    // Synthetic rows in Revolut's statement format.
    let csv = """
    Type,Product,Started Date,Completed Date,Description,Amount,Fee,Currency,State,Balance
    Transfer,Current,2026-03-01 05:10:49,2026-03-01 05:10:50,From Rainy Day Pot,500.00,0.00,EUR,COMPLETED,520.00
    Transfer,Savings,2026-03-01 05:10:49,2026-03-01 05:10:50,To Current,-500.00,0.00,EUR,COMPLETED,1000.00
    Transfer,Current,2026-03-02 09:00:00,2026-03-02 09:00:01,Transfer to Robin Example,-300.00,0.00,EUR,COMPLETED,220.00
    Card Payment,Current,2026-03-03 12:00:00,2026-03-04 08:00:00,Bakery,-4.50,0.00,EUR,COMPLETED,215.50
    CARD_PAYMENT,Current,2026-03-05 18:30:00,2026-03-06 02:00:00,Corner Shop London,-12.00,0.35,GBP,COMPLETED,203.15
    Card Refund,Current,2026-03-07 10:00:00,2026-03-07 10:00:00,Bakery,4.50,0.00,EUR,COMPLETED,207.65
    Exchange,Current,2026-03-08 10:00:00,2026-03-08 10:00:00,Exchanged to GBP,-50.00,0.00,EUR,COMPLETED,157.65
    Card Payment,Current,2026-03-09 10:00:00,,Pending Cafe,-3.00,0.00,EUR,PENDING,
    Transfer,Savings,2026-03-10 10:44:38,2026-03-10 10:44:39,To Rainy Day Pot,250.00,0.00,EUR,COMPLETED,1250.00
    Interest,Savings,2026-03-11 04:36:57,2026-03-11 04:36:57,Net Interest Paid to 'Rainy Day Pot' for Mar 11 2026,0.46,0.00,EUR,COMPLETED,1250.46
    Topup,Current,2026-03-12 08:00:00,2026-03-12 08:00:00,Top-Up by *1234,100.00,0.00,EUR,COMPLETED,257.65
    """

    @Test func parsesAndPlans() throws {
        let table = try #require(CSVTable.parse(csv))
        #expect(Revolut.isExport(table))
        let parsed = Revolut.parse(table)
        #expect(parsed.rows.count == 11)
        #expect(Revolut.products(in: parsed.rows) == ["Current", "Savings"])
        #expect(Revolut.counterparty("Transfer to Robin Example") == "Robin Example")
        #expect(Revolut.counterparty("Net Interest Paid to 'Rainy Day Pot' for Mar 11") == "Rainy Day Pot")
        #expect(Revolut.counterparty("Top-Up by *1234") == "*1234")
        #expect(Revolut.counterparty("Bakery") == nil)
        let names = Revolut.names(in: parsed.rows)
        #expect(names.contains("Rainy Day Pot"))
        #expect(names.contains("Robin Example"))

        let items = Revolut.plan(parsed.rows,
                                 accountForProduct: ["Current": "main", "Savings": "pot"],
                                 accountForName: [Revolut.nameKey("rainy day pot"): "pot",
                                                  Revolut.nameKey("Robin  Example"): "other-bank"])
        let byDescription = Dictionary(items.map { ($0.description, $0) }, uniquingKeysWith: { first, _ in first })

        // Both sides of the pot → current move are one transfer.
        let fromPot = items.filter { $0.kind == .transfer && $0.account == "pot" && $0.toAccount == "main" }
        #expect(fromPot.count == 1)
        #expect(fromPot.first?.rowIDs.count == 2)
        #expect(fromPot.first?.amount == 500)

        let toOwn = try #require(byDescription["Transfer to Robin Example"])
        #expect(toOwn.kind == .transfer)
        #expect(toOwn.account == "main")
        #expect(toOwn.toAccount == "other-bank")

        #expect(byDescription["Bakery"]?.kind == .expense)
        #expect(byDescription["Corner Shop London"]?.amount == Decimal(string: "12.35")) // fee included
        #expect(byDescription["Corner Shop London"]?.currency == "GBP")
        let exchange = try #require(byDescription["Exchanged to GBP"])
        #expect(exchange.kind == .exchange)
        #expect(exchange.amount == 50)
        #expect(exchange.currency == "EUR")
        #expect(exchange.toCurrency == "GBP")
        #expect(exchange.toAmount == 0) // only one side in the file: from the rate
        #expect(exchange.account == "main" && exchange.toAccount == "main")
        #expect(byDescription["Pending Cafe"]?.kind == .skip)
        let refund = items.first { $0.kind == .income && $0.description == "Bakery" }
        #expect(refund?.amount == Decimal(string: "4.50"))

        // A pot naming itself: money came from the main account.
        let intoPot = try #require(byDescription["To Rainy Day Pot"])
        #expect(intoPot.kind == .transfer)
        #expect(intoPot.account == "main")
        #expect(intoPot.toAccount == "pot")

        let interest = try #require(items.first { $0.isInterest })
        #expect(interest.kind == .income)
        #expect(interest.account == "pot")

        // Unlabeled top-up card: income until the card is labeled.
        #expect(byDescription["Top-Up by *1234"]?.kind == .income)
    }

    @Test func unmappedProductIsFlagged() throws {
        let table = try #require(CSVTable.parse(csv))
        let items = Revolut.plan(Revolut.parse(table).rows, accountForProduct: ["Current": "main"], accountForName: [:])
        let savings = items.filter { $0.account == nil && $0.kind != .skip }
        #expect(!savings.isEmpty)
        let flagged = savings.allSatisfy { $0.note?.contains("Savings") == true }
        #expect(flagged)
    }
}

@Suite struct RevolutDatesAndExchangeTests {
    let csv = """
    Type,Product,Started Date,Completed Date,Description,Amount,Fee,Currency,State,Balance
    Card Payment,Current,2026-03-03 21:15:00,2026-03-05 08:00:00,Late Dinner,-40.00,0.00,EUR,COMPLETED,100.00
    Exchange,Current,2026-03-06 10:00:00,2026-03-06 10:00:01,Exchanged to USD,-5.73,0.02,EUR,COMPLETED,94.25
    Exchange,Current,2026-03-06 10:00:00,2026-03-06 10:00:01,Exchanged to USD,6.65,0.00,USD,COMPLETED,6.65
    Topup,Current,2026-03-07 10:00:00,2026-03-07 10:00:00,USD,10.00,0.00,USD,COMPLETED,16.65
    Transfer,Current,2026-03-08 10:00:00,2026-03-08 10:00:00,To Bob,-5.00,0.00,EUR,COMPLETED,89.25
    """

    @Test func usesStartedDateAndPairsExchanges() throws {
        let table = try #require(CSVTable.parse(csv))
        let utc = TimeZone(identifier: "UTC")!
        let rows = Revolut.parse(table, timeZone: utc).rows
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let dinner = try #require(rows.first { $0.description == "Late Dinner" })
        #expect(calendar.component(.day, from: dinner.date) == 3)
        #expect(calendar.component(.hour, from: dinner.date) == 21)
        #expect(Revolut.startedDate(fromImportID: dinner.id, timeZone: utc) == dinner.date)

        #expect(Revolut.exchangeCurrency(in: "Exchanged to USD") == "USD")
        #expect(Revolut.exchangeCurrency(in: "To Bob") == nil)
        #expect(Revolut.exchangeCurrency(in: "Bakery") == nil)

        let items = Revolut.plan(rows, accountForProduct: ["Current": "main"], accountForName: [:])
        let exchanges = items.filter { $0.kind == .exchange }
        #expect(exchanges.count == 2)
        let paired = try #require(exchanges.first { $0.rowIDs.count == 2 })
        #expect(paired.amount == Decimal(string: "5.73"))
        #expect(paired.currency == "EUR")
        #expect(paired.toAmount == Decimal(string: "6.65"))
        #expect(paired.toCurrency == "USD")
        #expect(paired.fee == Decimal(string: "0.02"))
        // A USD top-up described only as "USD": filled from euros.
        let single = try #require(exchanges.first { $0.rowIDs.count == 1 })
        #expect(single.currency == "EUR")
        #expect(single.amount == 0)
        #expect(single.toAmount == 10)
        #expect(items.first { $0.description == "To Bob" }?.kind == .expense)
        #expect(Revolut.names(in: rows) == ["Bob"])
    }
}

@Suite struct LogoCropTests {
    @Test func placesImageInSquare() {
        // A 200×100 logo in a 100-point square: fits at 100×50, centered.
        let fit = LogoCrop().rect(imageWidth: 200, imageHeight: 100, side: 100)
        #expect(fit.width == 100 && fit.height == 50)
        #expect(fit.x == 0 && fit.y == 25)
        // Filling the square needs 2× and crops the sides.
        #expect(LogoCrop.fillScale(width: 200, height: 100) == 2)
        let fill = LogoCrop(scale: 2).rect(imageWidth: 200, imageHeight: 100, side: 100)
        #expect(fill.height == 100 && fill.x == -50)
        // Moving right by a tenth of the square.
        let moved = LogoCrop(scale: 2, x: 0.1).rect(imageWidth: 200, imageHeight: 100, side: 100)
        #expect(abs(moved.x - -40) < 1e-9)
    }

    @Test func encodesAndClamps() throws {
        let crop = LogoCrop(scale: 1.5, x: -0.2, y: 0.1, background: .edge)
        let decoded = try #require(LogoCrop(encoded: crop.encoded))
        #expect(abs(decoded.scale - 1.5) < 1e-9 && decoded.background == .edge)
        #expect(LogoCrop(encoded: "nonsense") == nil)
        let wild = LogoCrop(scale: 50, x: 3, y: -3).clamped()
        #expect(wild.scale == 8 && wild.x == 1 && wild.y == -1)
    }
}

@Suite struct MetalTests {
    @Test func pureWeightAndPrice() {
        // A Krugerrand weighs 33.93 g at 916.7: one troy ounce of gold.
        let gross = Metal.Unit.troyOunce.grams(1 / Decimal(string: "0.9167")!)
        let pure = Metal.pureGrams(unitGrams: gross, fineness: Decimal(string: "0.9167")!, pieces: 2)
        #expect(abs((pure - 2 * Metal.gramsPerTroyOunce).doubleValue) < 0.01)
        #expect(Metal.pureGrams(unitGrams: 100, fineness: 0, pieces: 1) == Decimal(string: "99.99"))
        #expect(Metal.Unit.kilogram.grams(Decimal(string: "0.5")!) == 500)
        #expect(Metal.perGram(fromOunce: Metal.gramsPerTroyOunce * 120) == 120)
    }

    @Test func updatesAtOpenAndClose() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketHours.timeZone
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }
        // Tuesday 1 December 2026.
        #expect(Metal.latestUpdateMoment(before: at(1, 12)) == at(1, 9))
        #expect(Metal.latestUpdateMoment(before: at(1, 18)) == at(1, 17, 30))
        // Before Tuesday's open: Monday's close.
        let mondayClose = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 17, minute: 30))!
        #expect(Metal.latestUpdateMoment(before: at(1, 8)) == mondayClose)
        #expect(Metal.needsUpdate(lastUpdate: at(1, 9, 5), now: at(1, 12)) == false)
        #expect(Metal.needsUpdate(lastUpdate: at(1, 9, 5), now: at(1, 17, 45)))
        #expect(Metal.needsUpdate(lastUpdate: nil, now: at(1, 12)))
        // Saturday: Friday's close stays.
        #expect(Metal.needsUpdate(lastUpdate: at(4, 17, 40), now: at(5, 12)) == false)
    }
}

@Suite struct PeriodReturnTests {
    let start = Date(timeIntervalSince1970: 1_767_225_600) // 1 Jan 2026

    @Test func gainIgnoresDeposits() {
        let flows = [PeriodReturn.Flow(date: start.addingTimeInterval(86_400 * 30), amount: 500)]
        #expect(PeriodReturn.gain(startValue: 1000, endValue: 1600, flows: flows) == 100)
    }

    @Test func irrForAYearIsTheSimpleReturn() throws {
        let end = start.addingTimeInterval(365.25 * 86_400)
        let rate = try #require(PeriodReturn.annualRate(start: start, startValue: 1000, flows: [], end: end, endValue: 1100))
        #expect(abs(rate - 0.10) < 1e-6)
        let period = try #require(PeriodReturn.periodRate(start: start, startValue: 1000, flows: [], end: end, endValue: 1100))
        #expect(abs(period - 0.10) < 1e-6)
    }

    @Test func irrWeighsWhenMoneyArrived() throws {
        // 1000 at the start, 1000 more halfway, worth 2100 after a year.
        let end = start.addingTimeInterval(365.25 * 86_400)
        let middle = start.addingTimeInterval(365.25 * 86_400 / 2)
        let rate = try #require(PeriodReturn.annualRate(start: start, startValue: 1000,
                                                        flows: [.init(date: middle, amount: 1000)], end: end, endValue: 2100))
        // Money-weighted: more than the 5 % simple gain on 2000.
        #expect(rate > 0.06 && rate < 0.07)
        // A withdrawal: 1000 → take out 200 halfway → worth 900.
        let withdrawal = try #require(PeriodReturn.annualRate(start: start, startValue: 1000,
                                                              flows: [.init(date: middle, amount: -200)], end: end, endValue: 900))
        #expect(withdrawal > 0.10 && withdrawal < 0.13)
        #expect(PeriodReturn.annualRate(start: start, startValue: 0, flows: [], end: end, endValue: 0) == nil)
    }
}

@Suite struct DividendForecastTests {
    @Test func quarterlyPaymentsContinue() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func day(_ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: m, day: d))! }
        let history = [
            DividendForecast.Payment(date: day(3, 25), amount: 10, perShare: Decimal(string: "0.50")!),
            DividendForecast.Payment(date: day(6, 24), amount: 10, perShare: Decimal(string: "0.50")!),
            DividendForecast.Payment(date: day(9, 23), amount: 11, perShare: Decimal(string: "0.55")!),
        ]
        #expect(DividendForecast.interval(of: history.map(\.date)) == 91)
        let upcoming = DividendForecast.upcoming(history: history, shares: 30, now: day(11, 30), months: 12, calendar: calendar)
        #expect(upcoming.count == 4)
        #expect(upcoming.first?.amount == Decimal(string: "16.50"))
        #expect(calendar.component(.month, from: upcoming.first!.date) == 12)
        #expect(DividendForecast.upcoming(history: Array(history.prefix(1)), shares: 30, now: day(11, 30)).isEmpty)
    }
}

@Suite struct PortfolioTimelineTests {
    @Test func onePassValuesAndPutIn() {
        let day: (Int) -> Date = { Date(timeIntervalSince1970: 1_767_225_600 + Double($0) * 86_400) }
        let holding = PortfolioTimeline.Holding(
            trades: [(day(1), 10, 100), (day(5), -4, 120)],
            closes: [(day(2), 110), (day(4), 125)])
        let timeline = PortfolioTimeline(holdings: [holding], events: [
            .init(date: day(0), cash: 1000, putIn: 1000),
            .init(date: day(1), cash: -1000),
            .init(date: day(5), cash: 480),
        ], startingCash: 0, startingPutIn: 0)
        let points = timeline.points(at: [day(0), day(1), day(3), day(5)].map { $0.addingTimeInterval(3600) })
        #expect(points.map(\.value) == [1000, 1000, 1100, 480 + 6 * 125])
        #expect(points.allSatisfy { $0.putIn == 1000 })
        #expect(points.last?.profit == 230)
    }
}

@Suite struct TripPlannerTests {
    var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    func day(_ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: 12))! }
    func item(_ id: String, _ m: Int, _ d: Int, _ country: String, _ amount: Decimal) -> TripItem {
        TripItem(id: id, date: day(m, d), country: country, amount: amount)
    }

    @Test func gapOfSevenDaysJoinsTrips() {
        let items = [item("a", 11, 2, "IN", 10), item("b", 11, 6, "IN", 10), item("c", 11, 11, "IN", 10), item("d", 11, 14, "IN", 10)]
        #expect(TripPlanner.plan(items: items, saved: [], home: "DE", maxGap: 7, calendar: calendar).count == 1)
        #expect(TripPlanner.plan(items: items, saved: [], home: "DE", maxGap: 3, calendar: calendar).count == 2)
    }

    @Test func savedTripsClaimSpendingAndBookings() {
        let items = [item("flight", 9, 1, "DE", 300), item("a", 10, 3, "IT", 50), item("home", 10, 4, "DE", 20),
                     item("b", 10, 5, "FR", 30), item("later", 12, 1, "ES", 40)]
        let saved = SavedTrip(id: "t", start: day(10, 3), end: day(10, 6), countries: ["IT"], includesHome: true, bookings: ["flight"])
        let trips = TripPlanner.plan(items: items, saved: [saved], home: "DE", calendar: calendar)
        #expect(trips.count == 2)
        let trip = trips[0]
        #expect(trip.savedID == "t")
        #expect(Set(trip.itemIDs) == ["a", "home", "b"])
        #expect(trip.bookingIDs == ["flight"])
        #expect(trip.total == 400)
        #expect(trip.countries == ["IT", "FR"])
        #expect(trips[1].savedID == nil && trips[1].countries == ["ES"])
    }

    @Test func mergeSplitAndNames() throws {
        let items = [item("a", 3, 1, "AT", 10), item("b", 3, 20, "CH", 20)]
        let trips = TripPlanner.plan(items: items, saved: [], home: "DE", calendar: calendar)
        #expect(trips.count == 2)
        let merged = try #require(TripPlanner.merge(trips, id: "m"))
        #expect(merged.countries == ["AT", "CH"])
        #expect(merged.name == nil)
        let english = Locale(identifier: "en_US")
        #expect(TripPlanner.autoName(["AT", "CH"], locale: english) == "Austria & Switzerland")
        #expect(TripPlanner.autoName(["IT", "ES", "PT"], locale: english) == "Italy, Spain & Portugal")
        let plannedMerge = try #require(TripPlanner.plan(items: items, saved: [merged], home: "DE", calendar: calendar).first)
        #expect(plannedMerge.total == 30)
        let parts = try #require(TripPlanner.split(plannedMerge, at: day(3, 10), items: items, firstID: "1", secondID: "2", calendar: calendar))
        #expect(parts.0.countries == ["AT"] && parts.1.countries == ["CH"])
        #expect(calendar.component(.day, from: parts.0.end) == 9)
        #expect(TripPlanner.split(plannedMerge, at: day(3, 1), items: items, firstID: "1", secondID: "2", calendar: calendar) == nil)
    }

    @Test func recentCountries() {
        let used: [(date: Date, code: String)] = [(day(1, 1), "fr"), (day(3, 1), "IT"), (day(2, 1), "DE"), (day(4, 1), "FR")]
        #expect(Country.recent(used, home: "DE") == ["FR", "IT"])
        #expect(Country.recent(used, home: "DE", limit: 1) == ["FR"])
    }
}

@Suite struct RevPointsTests {
    @Test func ratePrecedenceAndDecimals() {
        let rules = [PointsRule(member: "sam", pointsPerEuro: Decimal(string: "0.25")!),
                     PointsRule(place: "hotel", pointsPerEuro: 3),
                     PointsRule(member: "sam", place: "hotel", pointsPerEuro: 5)]
        let account = Decimal(string: "0.1")!
        #expect(RevPoints.rate(account: account, rules: rules, member: "alex", place: nil) == account)
        #expect(RevPoints.rate(account: account, rules: rules, member: "sam", place: nil) == Decimal(string: "0.25"))
        #expect(RevPoints.rate(account: account, rules: rules, member: "alex", place: "hotel") == 3)
        #expect(RevPoints.rate(account: account, rules: rules, member: "sam", place: "hotel") == 5)
        #expect(RevPoints.points(for: Decimal(string: "19.90")!, rate: account) == Decimal(string: "1.99"))
        #expect(RevPoints.points(for: -5, rate: account) == 0)
    }

    @Test func describeAndParse() {
        #expect(RevPoints.describe(Decimal(string: "0.1")!) == "1 point per 10 €")
        #expect(RevPoints.describe(3) == "3 points per 1 €")
        #expect(RevPoints.rate(points: 1, per: 4) == Decimal(string: "0.25"))
        #expect(RevPoints.rate(points: 0, per: 4) == nil)
        #expect(RevPoints.parse("1,99") == Decimal(string: "1.99"))
        #expect(RevPoints.parse("12") == 12)
        #expect(RevPoints.parse("1.2.3") == nil)
        #expect(RevPoints.parse("") == nil)
        #expect(RevPoints.format(Decimal(string: "1.5")!, locale: Locale(identifier: "de_DE")) == "1,5")
    }
}

@Suite struct SubscriptionDetectorTests {
    var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    func day(_ m: Int, _ d: Int, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: m, day: d, hour: 10))!
    }

    @Test func separatesAPlaceByAmountAndAllowsPriceChanges() {
        var charges: [Charge] = []
        for month in 1...6 {
            charges.append(Charge(id: "icloud\(month)", date: day(month, 3), amount: Decimal(string: "2.99")!))
            charges.append(Charge(id: "music\(month)", date: day(month, 19), amount: month < 5 ? Decimal(string: "10.99")! : Decimal(string: "11.99")!))
        }
        charges.append(Charge(id: "tv", date: day(2, 10), amount: Decimal(string: "59.99")!))
        charges.append(Charge(id: "tv2", date: day(2, 10, year: 2027), amount: Decimal(string: "59.99")!))
        let groups = SubscriptionDetector.group(charges, calendar: calendar)
        #expect(groups.count == 3)
        let music = groups.first { $0.charges.first?.id == "music1" }
        #expect(music?.charges.count == 6)
        #expect(music?.cadence == .monthly)
        #expect(music?.amount == Decimal(string: "11.99"))
        #expect(music?.previousAmount == Decimal(string: "10.99"))
        let yearly = groups.first { $0.charges.first?.id == "tv" }
        #expect(yearly?.cadence == .yearly)
    }

    @Test func twoEqualSubscriptionsStaySeparate() {
        let charges = (1...3).flatMap { month in
            [Charge(id: "a\(month)", date: day(month, 1), amount: 5), Charge(id: "b\(month)", date: day(month, 1), amount: 5)]
        }
        let groups = SubscriptionDetector.group(charges, calendar: calendar)
        #expect(groups.count == 2)
        #expect(groups.allSatisfy { $0.charges.count == 3 && $0.cadence == .monthly })
    }

    @Test func cadencesAndSuggestions() {
        #expect(SubscriptionDetector.cadence(of: [day(1, 1), day(1, 8), day(1, 15)], calendar: calendar)?.cadence == .weekly)
        #expect(SubscriptionDetector.cadence(of: [day(1, 1), day(4, 1), day(7, 1)], calendar: calendar)?.interval == 3)
        #expect(SubscriptionDetector.cadence(of: [day(1, 1), day(1, 3), day(3, 20)], calendar: calendar) == nil)
        #expect(SubscriptionDetector.cadence(of: [day(1, 1)], calendar: calendar) == nil)
        let old = [Charge(id: "1", date: day(1, 5), amount: 9), Charge(id: "2", date: day(2, 5), amount: 9),
                   Charge(id: "3", date: day(3, 5), amount: 9)]
        #expect(SubscriptionDetector.suggestions(old, now: day(3, 20), calendar: calendar).count == 1)
        #expect(SubscriptionDetector.suggestions(Array(old.prefix(2)), now: day(3, 1), calendar: calendar).isEmpty) // two monthly charges aren't enough
        #expect(SubscriptionDetector.suggestions(old, now: day(9, 1), calendar: calendar).isEmpty) // stopped long ago
    }

    @Test func bestMatchPicksClosestAmountThenDate() {
        let candidates: [(id: String, amount: Decimal, renewsOn: Date?)] = [
            ("icloud", Decimal(string: "2.99")!, day(5, 3)), ("music", Decimal(string: "10.99")!, day(5, 19)),
        ]
        #expect(SubscriptionDetector.bestMatch(amount: Decimal(string: "11.99")!, date: day(5, 19), candidates: candidates) == "music")
        #expect(SubscriptionDetector.bestMatch(amount: Decimal(string: "2.99")!, date: day(5, 3), candidates: candidates) == "icloud")
        #expect(SubscriptionDetector.bestMatch(amount: 25, date: day(5, 3), candidates: candidates) == nil)
    }

    @Test func renewalsStatusAndMonthlyCost() {
        let next = SubscriptionSchedule.nextRenewal(after: day(3, 14), renewsOn: day(3, 15), keepsDay: true, cadence: .monthly,
                                                    interval: 1, calendar: calendar)
        #expect(calendar.component(.month, from: next) == 4 && calendar.component(.day, from: next) == 15)
        let followsCharge = SubscriptionSchedule.nextRenewal(after: day(3, 20), renewsOn: day(3, 15), keepsDay: false,
                                                             cadence: .monthly, interval: 1, calendar: calendar)
        #expect(calendar.component(.day, from: followsCharge) == 20)
        #expect(SubscriptionSchedule.monthly(120, cadence: .yearly, interval: 1) == 10)
        #expect(SubscriptionSchedule.monthly(12, cadence: .weekly, interval: 1) == 52)
        #expect(SubscriptionSchedule.status(isCancelled: false, endsOn: nil) == .active)
        #expect(SubscriptionSchedule.status(isCancelled: true, endsOn: day(5, 1), now: day(4, 1)) == .ending(day(5, 1)))
        #expect(SubscriptionSchedule.status(isCancelled: true, endsOn: day(5, 1), now: day(6, 1)) == .ended)
        #expect(SubscriptionSchedule.isMissing(renewsOn: day(5, 1), now: day(5, 10)))
        #expect(!SubscriptionSchedule.isMissing(renewsOn: day(5, 1), now: day(5, 3)))
        let reminder = SubscriptionSchedule.reminderDate(for: day(5, 10), calendar: calendar)
        #expect(reminder.map { calendar.component(.day, from: $0) } == 7)
    }
}

@Suite struct SubscriptionSuggestionTests {
    @Test func varyingShoppingIsNotSuggested() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func day(_ m: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: m, day: 4, hour: 10))! }
        let groceries = (1...5).map { Charge(id: "g\($0)", date: day($0), amount: Decimal(80 + $0 * 3)) }
        let music = (1...5).map { Charge(id: "m\($0)", date: day($0), amount: $0 < 4 ? Decimal(string: "10.99")! : Decimal(string: "11.99")!) }
        #expect(SubscriptionDetector.suggestions(groceries, now: day(6), calendar: calendar).isEmpty)
        #expect(SubscriptionDetector.suggestions(music, now: day(6), calendar: calendar).count == 1)
    }
}

@Suite struct AppLockTimingTests {
    @Test func locksAfterTheChosenTime() {
        let left = Date(timeIntervalSince1970: 1_000_000)
        #expect(!AppLockTiming.shouldLock(enabled: false, leftAt: nil, after: 60))
        #expect(AppLockTiming.shouldLock(enabled: true, leftAt: nil, after: 60))
        #expect(!AppLockTiming.shouldLock(enabled: true, leftAt: left, now: left.addingTimeInterval(30), after: 60))
        #expect(AppLockTiming.shouldLock(enabled: true, leftAt: left, now: left.addingTimeInterval(61), after: 60))
        #expect(AppLockTiming.shouldLock(enabled: true, leftAt: left, now: left.addingTimeInterval(1), after: 0))
        #expect(AppLockTiming.title(60) == "After 1 minute")
        #expect(AppLockTiming.title(300) == "After 5 minutes")
    }
}

@Suite struct MonthlyResultsTests {
    var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    func day(_ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: 12))! }

    @Test func depositsAreNotProfitDividendsAre() throws {
        // Jan: deposit 1000, buy 10 at 100. Feb: price 110. Mar: dividend 5, price 105, deposit 200 kept as cash.
        let holding = PortfolioTimeline.Holding(trades: [(day(1, 10), 10, 100)],
                                                closes: [(day(1, 31), 100), (day(2, 28), 110), (day(3, 31), 105)])
        let timeline = PortfolioTimeline(holdings: [holding], events: [
            .init(date: day(1, 5), cash: 1000, putIn: 1000), .init(date: day(1, 10), cash: -1000),
            .init(date: day(3, 15), cash: 5), .init(date: day(3, 20), cash: 200, putIn: 200),
        ], startingCash: 0, startingPutIn: 0)
        let first = MonthKey(year: 2026, month: 1)
        let dates = MonthlyResults.boundaries(first: first, last: MonthKey(year: 2026, month: 3), now: day(12, 1), calendar: calendar)
        #expect(dates.count == 4)
        let months = MonthlyResults.months(timeline.points(at: dates), first: first)
        #expect(months.map(\.profit) == [0, 100, -45])
        #expect(months[1].rate == 0.1)
        #expect(months[2].putIn == 200)
        let years = MonthlyResults.years(months)
        #expect(years.first?.profit == 55)
        #expect(years.first?.months.first?.month == MonthKey(year: 2026, month: 3))

        let combined = MonthlyResults.combine([months, months])
        #expect(combined.map(\.profit) == [0, 200, -90])

        let perHolding = timeline.holdingProfits(from: dates[1], to: dates[2])
        #expect(perHolding == [100])
        #expect(timeline.holdingProfits(from: dates[0], to: dates[1]) == [0]) // bought at the close price
    }
}

@Suite struct ReceiptParserTests {
    var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    @Test func germanSupermarketReceipt() {
        let lines = ["REWE", "Rewe Markt GmbH", "Hauptstr. 12, 10115 Berlin", "Tel. 030 1234567",
                     "BANANEN 1,49 B", "MILCH 3,5% 1,19 B", "BROT 2,99 B", "Zwischensumme 5,67",
                     "SUMME EUR 5,67", "Geg. EC-Karte EUR 5,67", "MwSt 7% 0,37", "28.11.2026 18:42 Bon-Nr. 4711"]
        let details = ReceiptParser.parse(lines, calendar: calendar)
        #expect(details.total == Decimal(string: "5.67"))
        #expect(details.currency == .eur)
        #expect(details.merchant == "REWE")
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: details.date!)
        #expect(parts.year == 2026 && parts.month == 11 && parts.day == 28 && parts.hour == 18 && parts.minute == 42)
    }

    @Test func englishReceiptWithTotalOnNextLine() {
        let lines = ["Welcome!", "Blue Bottle Coffee", "Receipt #1234", "Latte 4.50", "Croissant 3.25", "Subtotal 7.75",
                     "Tax 0.62", "Total", "$8.37", "2026-03-14"]
        let details = ReceiptParser.parse(lines, calendar: calendar)
        #expect(details.total == Decimal(string: "8.37"))
        #expect(details.currency == .usd)
        #expect(details.merchant == "Blue Bottle Coffee")
        #expect(calendar.component(.day, from: details.date!) == 14)
    }

    @Test func amountsAndFallbacks() {
        #expect(ReceiptParser.amounts(in: "Gesamt 1.234,56 EUR") == [Decimal(string: "1234.56")!])
        #expect(ReceiptParser.amounts(in: "TOTAL 1,234.56") == [Decimal(string: "1234.56")!])
        #expect(ReceiptParser.amounts(in: "2 x 0,99 1,98") == [Decimal(string: "0.99")!, Decimal(string: "1.98")!])
        #expect(ReceiptParser.amounts(in: "Kasse 3 Bon 4711").isEmpty)
        // No total keyword: the largest amount.
        #expect(ReceiptParser.parse(["Kiosk", "Zeitung 3,50", "Kaffee 2,20"], calendar: calendar).total == Decimal(string: "3.5"))
        #expect(ReceiptParser.parse(["12.03.26 Kiosk"], calendar: calendar).date.map { calendar.component(.year, from: $0) } == 2026)
    }
}

@Suite struct SparkasseTests {
    let csv = """
    "Ordering account";"Booking";"Value date";"Booking text";"Reference";"Creditor ID";"Mandate reference";"Customer reference (end-to-end)";"Collector reference";"Debit original amount";"Returned payment fee reimbursement";"Beneficiary/Payer";"Account number/IBAN";"BIC (SWIFT code)";"Amount";"Currency";"Info";"Category"
    "DE00111111111111111111";"11.11.26";"11.11.26";"ECHTZEIT-UEBERWEISUNG";"12345 DATUM 11.11.2026, 09.58 UHR";"";"";"";"";"";"";"Broker Example GmbH";"DE00222222222222222222";"TESTDEFFXXX";"-11000";"EUR";"Transaction booked";""
    "DE00111111111111111111";"05.11.26";"05.11.26";"FOLGELASTSCHRIFT";"HAUSRAT 0001 05.11.2026";"DE99ZZZ0001";"MANDATE-1";"";"";"";"";"Example Versicherung AG";"DE00333333333333333333";"TESTDEFFXXX";"-1351";"EUR";"Transaction booked";""
    "DE00111111111111111111";"02.11.26";"01.11.26";"ECHTZEIT-GUTSCHRIFT";"Rent";"";"";"";"";"";"";"Sam Example";"DE00444444444444444444";"TESTDEFFXXX";"198000";"EUR";"Transaction booked";""
    "DE00111111111111111111";"02.11.26";"01.11.26";"ENTGELTABSCHLUSS";"Entgeltabrechnung          siehe Anlage";"";"";"";"";"";"";"";"";"";"-495";"EUR";"Transaction booked";""
    "DE00111111111111111111";"02.11.26";"01.11.26";"ECHTZEIT-UEBERWEISUNG";"Miete DATUM 01.11.2026, 05.13 UHR";"";"";"";"";"";"";"Landlord Example";"DE00555555555555555555";"TESTDEFFXXX";"-198000";"EUR";"Transaction booked";""
    "DE00111111111111111111";"30.10.26";"05.11.26";"FOLGELASTSCHRIFT";"HAUSRAT 0001 05.11.2026";"DE99ZZZ0001";"MANDATE-1";"";"";"";"";"Example Versicherung AG";"DE00333333333333333333";"TESTDEFFXXX";"-1351";"EUR";"Transaction booked";""
    "DE00111111111111111111";"29.11.26";"29.11.26";"KARTENZAHLUNG";"REWE SAGT DANKE";"";"";"";"";"";"";"REWE SAGT DANKE 1234";"";"";"-2,40";"EUR";"Transaction not yet booked";""
    """

    @Test func readsTheExport() throws {
        let table = try #require(CSVTable.parse(csv))
        #expect(Sparkasse.isExport(table))
        #expect(!Revolut.isExport(table))
        let parsed = Sparkasse.parse(table, timeZone: TimeZone(identifier: "Europe/Berlin")!)
        #expect(parsed.rows.count == 6)
        #expect(parsed.skipped.first?.reason == "Not booked yet")
        let broker = parsed.rows[0]
        #expect(broker.amount == -110)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let parts = calendar.dateComponents([.day, .hour, .minute], from: broker.date)
        #expect(parts.day == 11 && parts.hour == 9 && parts.minute == 58)
        #expect(parsed.rows[1].amount == Decimal(string: "-13.51"))
        #expect(parsed.rows[1].isDirectDebit && parsed.rows[1].mandate == "MANDATE-1")
        #expect(parsed.rows[2].amount == 1980)
        #expect(parsed.rows[3].isFee && parsed.rows[3].amount == Decimal(string: "-4.95"))
        // The two equal debits on different days stay two.
        #expect(parsed.rows[1].id != parsed.rows[5].id)
        #expect(Sparkasse.accounts(in: parsed.rows) == ["DE00111111111111111111"])
        #expect(Set(Sparkasse.names(in: parsed.rows)) == ["Broker Example GmbH", "Sam Example", "Landlord Example"])
        // The same file parsed twice gives the same IDs (duplicate check).
        #expect(Sparkasse.parse(table).rows.map(\.id) == parsed.rows.map(\.id))
    }

    @Test func plansTransfersExpensesAndFees() throws {
        let table = try #require(CSVTable.parse(csv))
        let rows = Sparkasse.parse(table).rows
        let items = Sparkasse.plan(rows, accountForIBAN: ["DE00111111111111111111": "giro"],
                                   accountForName: [Revolut.nameKey("Broker Example GmbH"): "broker",
                                                    Revolut.nameKey("DE00444444444444444444"): "revolut"])
        #expect(items[0].kind == .transfer && items[0].account == "giro" && items[0].toAccount == "broker" && items[0].amount == 110)
        #expect(items[1].kind == .expense && items[1].mandate == "MANDATE-1" && items[1].payee == "Example Versicherung")
        // Matched by IBAN: money in from your own Revolut.
        #expect(items[2].kind == .transfer && items[2].account == "revolut" && items[2].toAccount == "giro")
        #expect(items[3].isFee && items[3].payee == "Sparkasse")
        #expect(items[4].kind == .expense && items[4].payee == "Landlord Example")
        #expect(Sparkasse.amount("-1.234,56") == Decimal(string: "-1234.56"))
        #expect(Sparkasse.placeName("REWE SAGT DANKE 1234") == "Rewe")
    }

    @Test func mandatesKeepSubscriptionsApart() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func day(_ m: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: m, day: 5, hour: 10))! }
        let charges = (1...3).flatMap { m in
            [Charge(id: "a\(m)", date: day(m), amount: 10, key: "HOME"), Charge(id: "b\(m)", date: day(m), amount: 10, key: "LIABILITY")]
        } + [Charge(id: "a4", date: day(4), amount: 14, key: "HOME")]
        let groups = SubscriptionDetector.group(charges, calendar: calendar)
        #expect(groups.count == 2)
        #expect(groups.first { $0.charges.first?.key == "HOME" }?.charges.count == 4) // a 40 % price rise, same mandate
    }
}

@Suite struct SparkasseDateTests {
    @Test func twoDigitYears() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = Sparkasse.date("30.10.26", timeZone: TimeZone(identifier: "UTC")!)
        #expect(date.map { calendar.component(.year, from: $0) } == 2026)
        #expect(Sparkasse.date("05.11.2026", timeZone: TimeZone(identifier: "UTC")!).map { calendar.component(.month, from: $0) } == 11)
    }
}

@Suite struct RevPointsRoundingTests {
    @Test func cutsLikeRevolut() {
        #expect(RevPoints.points(for: Decimal(string: "15.45")!, rate: Decimal(string: "0.5")!) == Decimal(string: "7.72"))
        #expect(RevPoints.points(for: Decimal(string: "19.99")!, rate: Decimal(string: "0.1")!) == Decimal(string: "1.99"))
        #expect(RevPoints.points(for: 9, rate: 1 / Decimal(3)) == 3)
        #expect(RevPoints.points(for: 10, rate: 1 / Decimal(3)) == Decimal(string: "3.33"))
    }
}

@Suite struct RevRewardsTests {
    @Test func vouchersShowWhatsAffordableAndMissing() {
        let vouchers = RevRewards.vouchers(amounts: [10, 5, 25], pointsPerEuro: 140, balance: 2000)
        #expect(vouchers.map(\.amount) == [5, 10, 25])
        #expect(vouchers.map(\.points) == [700, 1400, 3500])
        #expect(vouchers.map(\.missing) == [0, 0, 1500])
        #expect(RevRewards.best(vouchers)?.amount == 10)
        #expect(RevRewards.best(RevRewards.vouchers(amounts: [5], pointsPerEuro: 140, balance: 10)) == nil)
    }

    @Test func worthIsCutToCents() {
        #expect(RevRewards.worth(1000, pointsPerEuro: 140) == Decimal(string: "7.14"))
        #expect(RevRewards.worth(-5, pointsPerEuro: 140) == 0)
    }
}

@Suite struct TimeFrameTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test func presetsCoverTheRightDays() {
        let now = day(2026, 3, 15)
        #expect(TimeFrame.thisMonth.contains(day(2026, 3, 1), now: now, calendar: calendar))
        #expect(!TimeFrame.thisMonth.contains(day(2026, 2, 28), now: now, calendar: calendar))
        #expect(TimeFrame.lastMonth.contains(day(2026, 2, 28), now: now, calendar: calendar))
        #expect(TimeFrame.lastThreeMonths.contains(day(2026, 1, 1), now: now, calendar: calendar))
        #expect(!TimeFrame.lastThreeMonths.contains(day(2025, 12, 31), now: now, calendar: calendar))
        #expect(TimeFrame.thisYear.contains(day(2026, 12, 31), now: now, calendar: calendar))
        #expect(TimeFrame.lastYear.contains(day(2025, 6, 1), now: now, calendar: calendar))
        #expect(!TimeFrame.lastYear.contains(day(2026, 1, 1), now: now, calendar: calendar))
        #expect(TimeFrame.any.interval(now: now, calendar: calendar) == nil)
        #expect(TimeFrame.month(MonthKey(year: 2025, month: 11)).contains(day(2025, 11, 30), now: now, calendar: calendar))
    }

    @Test func customIncludesBothEnds() {
        let frame = TimeFrame.custom(from: day(2026, 3, 1), to: day(2026, 3, 10))
        #expect(frame.contains(calendar.startOfDay(for: day(2026, 3, 1)), calendar: calendar))
        #expect(frame.contains(day(2026, 3, 10).addingTimeInterval(11 * 3600), calendar: calendar))
        #expect(!frame.contains(day(2026, 3, 11), calendar: calendar))
        #expect(TimeFrame.custom(from: day(2026, 3, 1), to: nil).contains(day(2030, 1, 1), calendar: calendar))
        #expect(TimeFrame.custom(from: nil, to: nil).interval(calendar: calendar) == nil)
    }
}
