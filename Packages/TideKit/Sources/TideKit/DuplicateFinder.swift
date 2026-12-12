import Foundation

/// One transaction as the duplicate check sees it: when (a day number),
/// how much (always positive) and where (a `PlaceName.key`).
public struct DuplicateCandidate: Hashable, Sendable {
    /// Days since 1 Jan 1970 (UTC), so a day either side is `±1`.
    public var day: Int
    public var amount: Decimal
    public var place: String
    /// For the transactions already in Tide: whether you typed it in by hand
    /// (a bank row may repeat those a day later, under the bank's own name).
    public var isManual: Bool

    public init(day: Int, amount: Decimal, place: String, isManual: Bool = false) {
        self.day = day
        self.amount = amount
        self.place = place
        self.isManual = isManual
    }

    public static func day(of date: Date) -> Int {
        Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
    }
}

public enum DuplicateVerdict: Hashable, Sendable {
    /// Nothing like it in Tide.
    case new
    /// The same day, amount and place as one already in Tide.
    case same
    /// A transaction you entered by hand, a day either side, same amount
    /// and a similar place ("REWE SAGT DANKE" for "Rewe").
    case possible
}

/// Decides which imported rows look like transactions Tide already has.
public enum DuplicateFinder {
    /// One verdict per row. Each transaction already in Tide matches at most
    /// one row, so two real purchases on one day (two coffees) are not
    /// both taken for the one you already entered.
    public static func verdicts(for rows: [DuplicateCandidate], existing: [DuplicateCandidate]) -> [DuplicateVerdict] {
        var byAmount: [Decimal: [Int]] = [:]
        for (index, item) in existing.enumerated() { byAmount[item.amount, default: []].append(index) }
        var used = Set<Int>()
        var result = Array(repeating: DuplicateVerdict.new, count: rows.count)

        // The same day, amount and place first, so they claim their match
        // before a looser one could.
        for (index, row) in rows.enumerated() {
            guard let match = byAmount[row.amount]?.first(where: {
                !used.contains($0) && existing[$0].day == row.day && existing[$0].place == row.place
            }) else { continue }
            used.insert(match)
            result[index] = .same
        }
        for (index, row) in rows.enumerated() where result[index] == .new {
            guard let match = byAmount[row.amount]?.first(where: {
                !used.contains($0) && existing[$0].isManual && abs(existing[$0].day - row.day) <= 1
                    && placesLookAlike(existing[$0].place, row.place)
            }) else { continue }
            used.insert(match)
            result[index] = .possible
        }
        return result
    }

    /// Two place keys that are the same, or where one holds the other
    /// ("rewe" in "rewe sagt danke 1234"), or that share a word of 4 or
    /// more letters. Empty places never look alike (unless both are empty).
    public static func placesLookAlike(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard !a.isEmpty, !b.isEmpty else { return false }
        if min(a.count, b.count) >= 3, a.contains(b) || b.contains(a) { return true }
        func words(_ text: String) -> Set<String> {
            Set(text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 4 })
        }
        return !words(a).isDisjoint(with: words(b))
    }
}
