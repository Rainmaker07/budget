import Foundation
import Testing
@testable import TideKit

@Suite("Duplicate finder")
struct DuplicateFinderTests {
    private func item(_ day: Int, _ amount: Decimal, _ place: String, manual: Bool = false) -> DuplicateCandidate {
        DuplicateCandidate(day: day, amount: amount, place: place, isManual: manual)
    }

    @Test func sameDayAmountAndPlaceIsTheSame() {
        let verdicts = DuplicateFinder.verdicts(for: [item(100, 12, "rewe")], existing: [item(100, 12, "rewe")])
        #expect(verdicts == [.same])
    }

    @Test func differentAmountDayOrPlaceIsNew() {
        let existing = [item(100, 12, "rewe")]
        #expect(DuplicateFinder.verdicts(for: [item(100, 13, "rewe")], existing: existing) == [.new])
        #expect(DuplicateFinder.verdicts(for: [item(101, 12, "rewe")], existing: existing) == [.new]) // not entered by hand
        #expect(DuplicateFinder.verdicts(for: [item(100, 12, "aldi")], existing: existing) == [.new])
    }

    @Test func eachExistingTransactionMatchesOneRow() {
        // Two coffees today, one already in Tide: the second is a real new one.
        let rows = [item(100, 3.5, "cafe"), item(100, 3.5, "cafe")]
        #expect(DuplicateFinder.verdicts(for: rows, existing: [item(100, 3.5, "cafe")]) == [.same, .new])
        // Both already in Tide: both are duplicates (importing a file twice).
        #expect(DuplicateFinder.verdicts(for: rows, existing: rows) == [.same, .same])
        #expect(DuplicateFinder.verdicts(for: rows, existing: []) == [.new, .new])
    }

    @Test func aHandEnteredTransactionMatchesADayLaterUnderTheBanksName() {
        let existing = [item(100, 44.39, "rewe", manual: true)]
        let rows = [item(101, 44.39, "rewe sagt danke 4711")]
        #expect(DuplicateFinder.verdicts(for: rows, existing: existing) == [.possible])
        // Three days apart, or a different amount, is not a duplicate.
        #expect(DuplicateFinder.verdicts(for: [item(103, 44.39, "rewe")], existing: existing) == [.new])
        #expect(DuplicateFinder.verdicts(for: [item(101, 44.40, "rewe")], existing: existing) == [.new])
        // Only hand-entered transactions are matched loosely.
        let imported = [item(100, 44.39, "rewe", manual: false)]
        #expect(DuplicateFinder.verdicts(for: rows, existing: imported) == [.new])
    }

    @Test func exactMatchesClaimTheirTransactionBeforeLooseOnes() {
        let existing = [item(100, 10, "shop", manual: true)]
        let rows = [item(101, 10, "shop"), item(100, 10, "shop")]
        // The row on the same day takes it; the other (a day later) is new.
        #expect(DuplicateFinder.verdicts(for: rows, existing: existing) == [.new, .same])
    }

    @Test func placesLookAlike() {
        #expect(DuplicateFinder.placesLookAlike("rewe", "rewe"))
        #expect(DuplicateFinder.placesLookAlike("rewe", "rewe sagt danke"))
        #expect(DuplicateFinder.placesLookAlike("blue door coffee", "coffee shop blue door gmbh"))
        #expect(!DuplicateFinder.placesLookAlike("rewe", "aldi"))
        #expect(!DuplicateFinder.placesLookAlike("", "rewe"))
        #expect(DuplicateFinder.placesLookAlike("", ""))
        #expect(!DuplicateFinder.placesLookAlike("ab", "abc")) // too short to say
    }

    @Test func dayNumbers() {
        let noon = Date(timeIntervalSince1970: 86_400 * 20_000 + 43_200)
        #expect(DuplicateCandidate.day(of: noon) == 20_000)
        #expect(DuplicateCandidate.day(of: noon.addingTimeInterval(86_400)) == 20_001)
    }
}
