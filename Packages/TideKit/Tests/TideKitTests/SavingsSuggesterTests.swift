import Foundation
import Testing
@testable import TideKit

@Suite("SavingsSuggester")
struct SavingsSuggesterTests {
    @Test func suggestsMostOfWhatYouKeepWithACushion() throws {
        let s = try #require(SavingsSuggester.suggest(monthlyKept: [500, 450, 550], goals: []))
        #expect(s.averageKept == 500)
        #expect(s.total == 400)
        #expect(s.shares.isEmpty)
        #expect(s.leftover == 400)
    }

    @Test func fillsTheMostPressingGoalsFirst() throws {
        let goals = [
            SavingsSuggester.GoalNeed(id: "a", name: "Holiday", monthlyNeeded: 150),
            SavingsSuggester.GoalNeed(id: "b", name: "Car", monthlyNeeded: 300),
            SavingsSuggester.GoalNeed(id: "c", name: "Laptop", monthlyNeeded: 100),
        ]
        let s = try #require(SavingsSuggester.suggest(monthlyKept: [500, 500], goals: goals))
        #expect(s.total == 400)
        #expect(s.shares.map(\.name) == ["Car", "Holiday"])
        #expect(s.shares.map(\.amount) == [300, 100]) // the holiday gets what is left
        #expect(s.leftover == 0)
    }

    @Test func nothingToSuggestWithoutASurplusOrHistory() {
        #expect(SavingsSuggester.suggest(monthlyKept: [-100, 50], goals: []) == nil)
        #expect(SavingsSuggester.suggest(monthlyKept: [500], goals: []) == nil)
        #expect(SavingsSuggester.suggest(monthlyKept: [], goals: []) == nil)
        #expect(SavingsSuggester.suggest(monthlyKept: [5, 5], goals: []) == nil)
    }
}
