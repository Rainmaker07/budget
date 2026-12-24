import Foundation

/// The names a search can recognise: your categories, places and tags.
public struct SearchVocabulary: Sendable {
    public var categories: [String]
    public var places: [String]
    public var tags: [String]

    public init(categories: [String] = [], places: [String] = [], tags: [String] = []) {
        self.categories = categories
        self.places = places
        self.tags = tags
    }
}

/// One thing the search understood, shown as a chip you can remove.
public struct SearchChip: Hashable, Identifiable, Sendable {
    public enum Kind: String, Sendable { case category, place, tag, date, amount, type }

    public var id: String
    public var label: String
    public var kind: Kind
}

/// What "groceries bought in march" or "restaurants over 50 euros last year"
/// was read as. Plain rules, no AI: it works offline on every device.
public struct ParsedSearch: Sendable {
    public var chips: [SearchChip] = []
    public var categories: [String] = []
    public var places: [String] = []
    public var tags: [String] = []
    public var interval: DateInterval?
    public var minAmount: Decimal?
    public var maxAmount: Decimal?
    /// true: income only, false: spending only, nil: either.
    public var income: Bool?
    /// What is left to look for in the text.
    public var text: String = ""

    public init() {}

    public var isStructured: Bool { !chips.isEmpty }
}

public enum SearchParser {
    // MARK: Entry point

    /// - Parameter ignored: chip IDs you removed; their words go back to
    ///   plain text.
    public static func parse(_ input: String, vocabulary: SearchVocabulary, ignored: Set<String> = [],
                             now: Date = .now, calendar: Calendar = .current,
                             startDay: Int = MonthKey.startDay) -> ParsedSearch {
        let tokens = tokenize(input)
        var result = ParsedSearch()
        guard !tokens.isEmpty else { return result }
        var used = Array(repeating: false, count: tokens.count)
        let index = VocabularyIndex(vocabulary)
        let words = tokens.count

        func take(_ range: Range<Int>) { for i in range { used[i] = true } }
        func free(_ i: Int) -> Bool { i < words && !used[i] }
        func chip(_ id: String, _ label: String, _ kind: SearchChip.Kind) -> Bool {
            if ignored.contains(id) { return false }
            if !result.chips.contains(where: { $0.id == id }) { result.chips.append(SearchChip(id: id, label: label, kind: kind)) }
            return true
        }

        var i = 0
        while i < words {
            guard free(i) else { i += 1; continue }

            if let (range, low, high) = amount(tokens, at: i) {
                var label = ""
                if let low, let high { label = "\(format(low))–\(format(high))" }
                else if let low { label = "over \(format(low))" }
                else if let high { label = "under \(format(high))" }
                if chip("amount:\(label)", label, .amount) {
                    result.minAmount = low ?? result.minAmount
                    result.maxAmount = high ?? result.maxAmount
                    take(range); i = range.upperBound; continue
                }
            }

            if let (range, interval, label) = date(tokens, at: i, now: now, calendar: calendar, startDay: startDay) {
                if chip("date:\(label)", label, .date) {
                    if result.interval == nil { result.interval = interval }
                    take(range); i = range.upperBound; continue
                }
            }

            if let kindWord = kindWords[tokens[i].key] {
                let id = "type:\(kindWord ? "income" : "spending")"
                if chip(id, kindWord ? "Income" : "Spending", .type) {
                    result.income = kindWord
                    take(i..<(i + 1)); i += 1; continue
                }
            }

            // Names of yours, longest first. Only in longer questions: one
            // word stays a plain search.
            if words >= 2, let (length, match) = index.match(tokens, at: i, used: used) {
                let id = "\(match.kind.rawValue):\(match.name.lowercased())"
                if chip(id, match.name, match.kind) {
                    switch match.kind {
                    case .category: result.categories.append(match.name)
                    case .place: result.places.append(match.name)
                    default: result.tags.append(match.name)
                    }
                    take(i..<(i + length)); i += length; continue
                }
            }
            i += 1
        }

        let leftover = tokens.enumerated().filter { !used[$0.offset] }.map(\.element)
        // Filler words only go when something was understood.
        let kept = result.isStructured ? leftover.filter { !fillers.contains($0.key) } : leftover
        result.text = kept.map(\.raw).joined(separator: " ")
        return result
    }

    // MARK: Words

    struct Token {
        var raw: String
        /// Lowercase, no accents, no trailing punctuation.
        var key: String
    }

    static func tokenize(_ input: String) -> [Token] {
        input.split(whereSeparator: { $0.isWhitespace }).compactMap { piece in
            let raw = String(piece).trimmingCharacters(in: CharacterSet(charactersIn: ",;:!?\"'()"))
            guard !raw.isEmpty else { return nil }
            return Token(raw: raw, key: fold(raw))
        }
    }

    static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: CharacterSet(charactersIn: ",;:!?.\"'()"))
    }

    /// "groceries" and "grocery" are the same word.
    static func singular(_ word: String) -> String {
        if word.count > 4, word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
        return word
    }

    /// true: income, false: spending.
    static let kindWords: [String: Bool] = [
        "income": true, "earned": true, "received": true, "salary": true, "einnahmen": true,
        "expenses": false, "spent": false, "spending": false, "paid": false, "bought": false, "ausgaben": false,
    ]

    static let fillers: Set<String> = [
        "in", "on", "at", "for", "of", "from", "during", "the", "a", "an", "my", "all", "me", "show", "what", "did", "i",
        "how", "much", "was", "were", "is", "are", "to", "and", "with", "transactions", "transaction", "purchases", "payments",
        "bought", "spent", "spend", "paid", "euros", "euro", "eur", "any", "every", "total", "list",
        "in", "im", "am", "fuer", "fur", "von",
    ]

    // MARK: Numbers and amounts

    static func number(_ raw: String) -> Decimal? {
        var text = raw.trimmingCharacters(in: CharacterSet(charactersIn: "€$£ "))
        text = text.replacingOccurrences(of: "eur", with: "").replacingOccurrences(of: "€", with: "")
        guard !text.isEmpty, text.first!.isNumber, text.last!.isNumber else { return nil }
        let dots = text.filter { $0 == "." }.count, commas = text.filter { $0 == "," }.count
        if dots > 0 && commas > 0 {
            let decimalIsComma = (text.lastIndex(of: ",")!) > (text.lastIndex(of: ".")!)
            text = decimalIsComma ? text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
                                  : text.replacingOccurrences(of: ",", with: "")
        } else if commas > 0 {
            let after = text.split(separator: ",", omittingEmptySubsequences: false).last?.count ?? 0
            text = (commas == 1 && after <= 2) ? text.replacingOccurrences(of: ",", with: ".") : text.replacingOccurrences(of: ",", with: "")
        } else if dots > 1 {
            text = text.replacingOccurrences(of: ".", with: "")
        }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }

    static func format(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    private static let overWords: [[String]] = [["more", "than"], ["at", "least"], ["over"], ["above"], ["exceeding"], ["ueber"], ["uber"], ["mehr", "als"]]
    private static let underWords: [[String]] = [["less", "than"], ["at", "most"], ["up", "to"], ["under"], ["below"], ["unter"], ["weniger", "als"]]
    private static let currencyWords: Set<String> = ["euros", "euro", "eur", "€", "dollars", "dollar", "usd", "$"]

    /// "over 50 euros", "under 20", "between 10 and 50".
    static func amount(_ tokens: [Token], at i: Int) -> (Range<Int>, Decimal?, Decimal?)? {
        func currencyEnd(_ j: Int) -> Int { j < tokens.count && currencyWords.contains(tokens[j].key) ? j + 1 : j }
        if tokens[i].key == "between", i + 3 < tokens.count, tokens[i + 2].key == "and",
           let a = number(tokens[i + 1].key), let b = number(tokens[i + 3].key) {
            return (i..<currencyEnd(i + 4), min(a, b), max(a, b))
        }
        for words in overWords + underWords {
            guard i + words.count < tokens.count,
                  (0..<words.count).allSatisfy({ tokens[i + $0].key == words[$0] }),
                  let value = number(tokens[i + words.count].key) else { continue }
            let range = i..<currencyEnd(i + words.count + 1)
            return overWords.contains(words) ? (range, value, nil) : (range, nil, value)
        }
        return nil
    }

    // MARK: Dates

    static let monthNames: [String: Int] = [
        "january": 1, "jan": 1, "januar": 1, "february": 2, "feb": 2, "februar": 2, "march": 3, "mar": 3, "maerz": 3, "marz": 3,
        "april": 4, "apr": 4, "may": 5, "mai": 5, "june": 6, "jun": 6, "juni": 6, "july": 7, "jul": 7, "juli": 7,
        "august": 8, "aug": 8, "september": 9, "sep": 9, "sept": 9, "october": 10, "oct": 10, "oktober": 10,
        "november": 11, "nov": 11, "december": 12, "dec": 12, "dezember": 12,
    ]

    static func date(_ tokens: [Token], at i: Int, now: Date, calendar: Calendar,
                     startDay: Int) -> (Range<Int>, DateInterval, String)? {
        let key = tokens[i].key
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }

        if key == "today" { return (i..<(i + 1), DateInterval(start: today, end: day(1)), "today") }
        if key == "yesterday" { return (i..<(i + 1), DateInterval(start: day(-1), end: today), "yesterday") }

        // this / last week, month, year
        if ["this", "last", "past", "previous"].contains(key), i + 1 < tokens.count {
            let unit = tokens[i + 1].key
            let isThis = key == "this"
            // "last 30 days", "past 3 months"
            if !isThis, i + 2 < tokens.count, let n = Int(unit), n > 0 {
                let unitWord = tokens[i + 2].key
                let component: Calendar.Component? = ["day": .day, "days": .day, "week": .weekOfYear, "weeks": .weekOfYear,
                                                      "month": .month, "months": .month][unitWord]
                if let component, let start = calendar.date(byAdding: component, value: -n, to: today) {
                    return (i..<(i + 3), DateInterval(start: start, end: day(1)), "last \(n) \(unitWord)")
                }
            }
            switch unit {
            case "week":
                let anchor = isThis ? today : day(-7)
                if let range = calendar.dateInterval(of: .weekOfYear, for: anchor) { return (i..<(i + 2), range, "\(key == "this" ? "this" : "last") week") }
            case "month":
                let month = MonthKey(date: now, calendar: calendar, startDay: startDay)
                let target = isThis ? month : month.previous
                return (i..<(i + 2), target.interval(calendar: calendar, startDay: startDay), "\(isThis ? "this" : "last") month")
            case "year":
                let year = calendar.component(.year, from: now) - (isThis ? 0 : 1)
                if let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
                   let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) {
                    return (i..<(i + 2), DateInterval(start: start, end: end), "\(isThis ? "this" : "last") year")
                }
            default: break
            }
        }

        // March, March 2025
        if let month = monthNames[key] {
            // "may" and "mar" are ordinary words too: only as a month
            // when written in full or followed by a year.
            let hasYear = i + 1 < tokens.count && Self.year(tokens[i + 1].key) != nil
            if !hasYear, ["may", "mar", "sep", "dec", "jan", "feb", "apr", "jun", "jul", "aug", "oct", "nov", "sept"].contains(key) { return nil }
            let explicit = hasYear ? Self.year(tokens[i + 1].key) : nil
            var year = explicit ?? calendar.component(.year, from: now)
            var target = MonthKey(year: year, month: month)
            if explicit == nil, target.firstDay(calendar: calendar, startDay: startDay) > now {
                year -= 1
                target = MonthKey(year: year, month: month)
            }
            let range = target.interval(calendar: calendar, startDay: startDay)
            let name = calendar.monthSymbols[month - 1]
            return (i..<(i + (hasYear ? 2 : 1)), range, "\(name) \(year)")
        }

        // 2024
        if let year = Self.year(key),
           let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
           let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) {
            return (i..<(i + 1), DateInterval(start: start, end: end), "\(year)")
        }
        return nil
    }

    static func year(_ key: String) -> Int? {
        guard key.count == 4, let year = Int(key), (2000...2100).contains(year) else { return nil }
        return year
    }

    // MARK: Vocabulary

    struct Match {
        var name: String
        var kind: SearchChip.Kind
    }

    struct VocabularyIndex {
        var entries: [String: Match] = [:]
        var longest = 1

        init(_ vocabulary: SearchVocabulary) {
            // Categories win over places over tags when names collide.
            for (names, kind) in [(vocabulary.tags, SearchChip.Kind.tag), (vocabulary.places, .place), (vocabulary.categories, .category)] {
                for name in names {
                    let key = SearchParser.phrase(name)
                    guard !key.isEmpty else { continue }
                    entries[key] = Match(name: name, kind: kind)
                    longest = max(longest, key.split(separator: " ").count)
                }
            }
        }

        func match(_ tokens: [Token], at i: Int, used: [Bool]) -> (Int, Match)? {
            for length in stride(from: min(longest, 4, tokens.count - i), through: 1, by: -1) {
                guard (i..<(i + length)).allSatisfy({ !used[$0] }) else { continue }
                let key = tokens[i..<(i + length)].map { SearchParser.singular($0.key) }.joined(separator: " ")
                if length == 1, SearchParser.fillers.contains(tokens[i].key) { continue }
                if let match = entries[key] { return (length, match) }
            }
            return nil
        }
    }

    static func phrase(_ name: String) -> String {
        name.split(whereSeparator: { $0.isWhitespace }).map { singular(fold(String($0))) }.joined(separator: " ")
    }
}
