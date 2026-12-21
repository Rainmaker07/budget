import Foundation
import Testing
@testable import TideKit

struct DataSafetyTests {
    private func decimal(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))! }

    @Test func plainDecimalsKeepThreeDigits() {
        #expect(CSVValue.plainDecimal("0.123") == decimal("0.123"))
        #expect(CSVValue.plainDecimal("103.375") == decimal("103.375"))
        #expect(CSVValue.plainDecimal("8.2345") == decimal("8.2345"))
    }

    @Test func twoDigitYearsAreNotTheYear26() throws {
        let date = try #require(CSVValue.date("01.02.26"))
        #expect(Calendar.current.component(.year, from: date) == 2026)
        #expect(CSVValue.detectDateFormat(["01.02.26", "28.02.26"]) == "dd.MM.yy")
    }

    @Test func identicalRevolutRowsGetDifferentIDs() throws {
        let csv = """
        Type,Product,Started Date,Completed Date,Description,Amount,Fee,Currency,State,Balance
        CARD_PAYMENT,Current,2026-03-05 18:30:00,2026-03-05 18:30:00,Kiosk,-2.00,0.00,EUR,COMPLETED,10.00
        CARD_PAYMENT,Current,2026-03-05 18:30:00,2026-03-05 18:30:00,Kiosk,-2.00,0.00,EUR,COMPLETED,8.00
        """
        let ids = Revolut.parse(try #require(CSVTable.parse(csv))).rows.map(\.id)
        #expect(Set(ids).count == 2)
        #expect(ids.first?.hasSuffix("#2") == false)
    }

    @Test func misreadNumbersAreRecognised() {
        #expect(DataCheckMath.misreadFactor(103_375, reference: 104) == 1000)
        #expect(DataCheckMath.misreadFactor(82_345, reference: 8) == 10_000)
        #expect(DataCheckMath.misreadFactor(150, reference: 100) == nil)
        #expect(DataCheckMath.median([3, 1, 2]) == 2)
    }
}
