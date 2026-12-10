import Foundation

/// Splits a list into pages of a fixed size and lays out the page buttons
/// under it: every page when there are few, else the first and last page,
/// the current one with its neighbours, and gaps ("…") in between.
public struct Paging: Equatable, Sendable {
    public let total: Int
    public let pageSize: Int

    public init(total: Int, pageSize: Int = 50) {
        self.total = max(0, total)
        self.pageSize = max(1, pageSize)
    }

    /// At least one page, even when the list is empty.
    public var pageCount: Int { max(1, (total + pageSize - 1) / pageSize) }

    /// Whether a page bar is needed at all.
    public var isPaged: Bool { total > pageSize }

    /// A page index (0-based) kept inside the pages that exist.
    public func clamped(_ page: Int) -> Int { min(max(0, page), pageCount - 1) }

    /// The items of a page (0-based), as positions in the whole list.
    public func range(of page: Int) -> Range<Int> {
        let page = clamped(page)
        let start = page * pageSize
        return start..<min(total, start + pageSize)
    }

    /// "1–50 of 149" (positions counted from 1).
    public func label(for page: Int) -> String {
        let range = range(of: page)
        guard !range.isEmpty else { return "0 of 0" }
        return "\(range.lowerBound + 1)–\(range.upperBound) of \(total)"
    }

    /// The page buttons for a page bar: page indices (0-based), nil for a gap.
    /// At most nine items, so the bar stays one short line.
    public func buttons(current: Int) -> [Int?] {
        let count = pageCount
        guard count > 7 else { return Array(0..<count) }
        let current = clamped(current)
        var pages: [Int]
        if current <= 3 {
            pages = Array(0...4) + [count - 1]
        } else if current >= count - 4 {
            pages = [0] + Array((count - 5)..<count)
        } else {
            pages = [0, current - 1, current, current + 1, count - 1]
        }
        var result: [Int?] = []
        for page in pages {
            if let last = result.last ?? nil, page > last + 1 { result.append(nil) }
            result.append(page)
        }
        return result
    }
}
