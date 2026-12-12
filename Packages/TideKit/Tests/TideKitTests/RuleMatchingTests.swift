import Testing
@testable import TideKit

@Suite("RuleMatching")
struct RuleMatchingTests {
    @Test func containsIgnoresCaseAndAccents() {
        #expect(RuleMatching.matches(place: "REWE Markt GmbH", pattern: "rewe"))
        #expect(RuleMatching.matches(place: "Café Müller", pattern: "cafe muller"))
        #expect(RuleMatching.matches(place: "Bäckerei Schmidt", pattern: "backerei"))
    }

    @Test func allWordsMustAppear() {
        #expect(RuleMatching.matches(place: "Lidl Berlin Mitte", pattern: "lidl mitte"))
        #expect(!RuleMatching.matches(place: "Lidl Berlin", pattern: "lidl mitte"))
    }

    @Test func emptyPatternMatchesNothing() {
        #expect(!RuleMatching.matches(place: "Rewe", pattern: "  "))
        #expect(!RuleMatching.matches(place: "", pattern: "rewe"))
    }
}
