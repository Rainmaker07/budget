import Foundation
import Testing
@testable import TideKit

/// 0.6.6: prices are fetched twice a day (after the open, after the close).
@Suite("Price updates")
struct PriceUpdateTests {
    func berlin(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = MarketHours.timeZone
        return calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    @Test func twoUpdatesADay() {
        // Friday 27 Nov 2026.
        #expect(MarketHours.needsPriceUpdate(lastFetch: nil, now: berlin(2026, 11, 27, 12)))
        #expect(!MarketHours.needsPriceUpdate(lastFetch: berlin(2026, 11, 27, 9, 25), now: berlin(2026, 11, 27, 12)))
        #expect(MarketHours.needsPriceUpdate(lastFetch: berlin(2026, 11, 27, 9, 25), now: berlin(2026, 11, 27, 17, 51)))
        #expect(!MarketHours.needsPriceUpdate(lastFetch: berlin(2026, 11, 27, 17, 55), now: berlin(2026, 11, 28, 12)))
        // Before the morning moment the evening fetch still counts.
        #expect(!MarketHours.needsPriceUpdate(lastFetch: berlin(2026, 11, 26, 17, 55), now: berlin(2026, 11, 27, 9, 10)))
        #expect(MarketHours.needsPriceUpdate(lastFetch: berlin(2026, 11, 26, 17, 55), now: berlin(2026, 11, 27, 9, 21)))
        // Over the weekend nothing more is due after Friday's evening fetch.
        #expect(!MarketHours.needsPriceUpdate(lastFetch: berlin(2026, 11, 27, 18), now: berlin(2026, 11, 29, 12)))
    }

    @Test func historyOnlyWhenClosesAreMissing() {
        #expect(MarketHours.needsHistory(lastDayID: nil, now: berlin(2026, 11, 27, 12)))
        // Today's close alone comes from the evening quote.
        #expect(!MarketHours.needsHistory(lastDayID: "2026-11-26", now: berlin(2026, 11, 27, 18)))
        #expect(MarketHours.needsHistory(lastDayID: "2026-11-25", now: berlin(2026, 11, 27, 18)))
        // In the morning yesterday's close is the latest one.
        #expect(!MarketHours.needsHistory(lastDayID: "2026-11-26", now: berlin(2026, 11, 27, 10)))
        #expect(MarketHours.needsHistory(lastDayID: "2026-11-25", now: berlin(2026, 11, 27, 10)))
        // The next morning a missed close has to be asked for.
        #expect(MarketHours.needsHistory(lastDayID: "2026-11-26", now: berlin(2026, 11, 29, 12)))
        #expect(!MarketHours.needsHistory(lastDayID: "2026-11-27", now: berlin(2026, 11, 29, 12)))
    }

    @Test func stalePrices() {
        let friday = berlin(2026, 11, 27, 13)
        #expect(!MarketHours.isPriceStale(priceTime: berlin(2026, 11, 27, 9, 30), now: friday))
        #expect(MarketHours.isPriceStale(priceTime: berlin(2026, 11, 26, 17, 35), now: friday))
        #expect(!MarketHours.isPriceStale(priceTime: berlin(2026, 11, 27, 17, 35), now: berlin(2026, 11, 29, 12)))
        #expect(MarketHours.isPriceStale(priceTime: nil, now: friday))
    }

    @Test func closingPriceAndDayID() {
        #expect(MarketHours.isClosingPrice(at: berlin(2026, 11, 27, 17, 35)))
        #expect(!MarketHours.isClosingPrice(at: berlin(2026, 11, 27, 12)))
        #expect(!MarketHours.isClosingPrice(at: berlin(2026, 11, 28, 18)))
        #expect(MarketHours.dayID(berlin(2026, 11, 27, 17, 35)) == "2026-11-27")
    }
}
