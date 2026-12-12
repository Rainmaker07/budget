import Foundation

/// Months of an account whose month-end balance can't be trusted: nothing
/// was booked and no balance was entered, so the figure is only carried over
/// from before.
public enum BalanceGaps {
    /// - Parameters:
    ///   - activeMonths: months with at least one transaction.
    ///   - enteredMonths: months with a balance you entered.
    ///   - through: the last month to look at (normally the month before the current one).
    ///   - closed: a closed account stops at its last month with data.
    /// - Returns: months from the first sign of life up to the end, oldest first,
    ///   that have neither transactions nor an entered balance.
    public static func missing(activeMonths: Set<MonthKey>, enteredMonths: Set<MonthKey>, through: MonthKey,
                               closed: Bool = false) -> [MonthKey] {
        let known = activeMonths.union(enteredMonths)
        guard let first = known.min() else { return [] }
        var last = through
        if closed, let latest = known.max() { last = min(last, latest) }
        guard first <= last else { return [] }
        var result: [MonthKey] = []
        var month = first
        while month <= last {
            if !known.contains(month) { result.append(month) }
            month = month.next
        }
        return result
    }
}
