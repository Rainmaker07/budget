import Foundation

/// "Place contains …" for organise rules: case and accents don't matter, and
/// the words of the rule must all appear.
public enum RuleMatching {
    /// Whether `place` matches `pattern`. An empty pattern matches nothing.
    public static func matches(place: String, pattern: String) -> Bool {
        let wanted = fold(pattern)
        guard !wanted.isEmpty else { return false }
        let text = fold(place)
        return wanted.split(separator: " ").allSatisfy { text.contains($0) }
    }

    private static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
