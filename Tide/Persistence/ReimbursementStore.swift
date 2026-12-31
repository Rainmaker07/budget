import CoreData
import Foundation
import TideKit

/// Counting transactions partly or not at all, and reimbursements: expenses
/// you'll get back (e.g. paid for work) and the refunds that settle them.
@MainActor
enum ReimbursementStore {
    enum Counting: Hashable {
        case fully, partly(Decimal), notAtAll, reimbursed
    }

    static func counting(of entry: LedgerEntry) -> Counting {
        if entry.reimbursement != nil { return .reimbursed }
        if let part = entry.countedAmount?.decimalValue { return part == 0 ? .notAtAll : .partly(part) }
        return .fully
    }

    /// Sets how much of `entry` counts. A partly amount can be "30" (euros)
    /// or a share of the amount.
    static func set(_ counting: Counting, for entry: LedgerEntry) {
        switch counting {
        case .fully:
            entry.countedAmount = nil
            if entry.reimbursement == .open { entry.reimbursement = nil }
        case .partly(let amount):
            entry.countedAmount = min(max(amount, 0), entry.base).number
            if entry.reimbursement == .open { entry.reimbursement = nil }
        case .notAtAll:
            entry.countedAmount = Decimal(0).number
            if entry.reimbursement == .open { entry.reimbursement = nil }
        case .reimbursed:
            entry.countedAmount = nil
            if entry.reimbursement == nil { entry.reimbursement = .open }
        }
    }

    /// "30" → 30 €, "40 %" → 40 % of the amount.
    static func parsePart(_ text: String, of total: Decimal) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix("%") {
            guard let percent = AmountParser.parse(String(trimmed.dropLast())) else { return nil }
            return (total * percent / 100).rounded(scale: 2)
        }
        return AmountParser.parse(trimmed)
    }

    // MARK: Open reimbursements

    static func open(_ household: Household, context: NSManagedObjectContext) -> [LedgerEntry] {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND reimbursementRaw == %@", household, LedgerEntry.Reimbursement.open.rawValue)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
        return context.readAll(request)
    }

    static func owed(_ household: Household, context: NSManagedObjectContext) -> Decimal {
        open(household, context: context).reduce(Decimal(0)) { $0 + $1.base }
    }

    /// Links `refund` to `expenses`. Neither counts as spending or income;
    /// if the refund is smaller, the difference counts as your spending
    /// (spread over the expenses); if larger, the extra counts as income.
    static func settle(_ expenses: [LedgerEntry], with refund: LedgerEntry) {
        let total = expenses.reduce(Decimal(0)) { $0 + $1.base }
        let shortfall = max(0, total - refund.base)
        var left = shortfall
        for (index, expense) in expenses.enumerated() {
            expense.reimbursement = .settled
            expense.settledBy = refund
            let share = total > 0 ? expense.base / total : 0
            // The last one takes the rounding, so the parts add up to the cent.
            let part = index == expenses.count - 1 ? left : (shortfall * share).rounded(scale: 2)
            left -= part
            expense.countedAmount = shortfall > 0 ? part.number : nil
        }
        refund.countedAmount = max(0, refund.base - total).number
        refund.reimbursement = .settled
    }

    /// Undoes a settlement: the expenses are open again, the refund counts.
    static func unsettle(_ refund: LedgerEntry) {
        for expense in (refund.settles as? Set<LedgerEntry>) ?? [] {
            expense.settledBy = nil
            expense.reimbursement = .open
            expense.countedAmount = nil
        }
        refund.reimbursement = nil
        refund.countedAmount = nil
    }

    /// After a transaction changed: a settlement it belongs to is worked
    /// out again from the new figures.
    static func resettle(_ entry: LedgerEntry) {
        if let refund = entry.settledBy {
            // No longer an expense: it leaves the settlement.
            if entry.kind != .expense {
                entry.settledBy = nil
                entry.reimbursement = nil
                entry.countedAmount = nil
            }
            let expenses = settled(by: refund)
            if expenses.isEmpty { unsettle(refund) } else { settle(expenses, with: refund) }
        } else if !settled(by: entry).isEmpty {
            if entry.kind == .income { settle(settled(by: entry), with: entry) } else { unsettle(entry) }
        }
    }

    /// Before `entries` are deleted: what they settled is open again, and a
    /// refund whose expense goes is worked out from the ones that stay.
    static func unlink(_ entries: [LedgerEntry]) {
        let going = Set(entries)
        for refund in Set(entries.compactMap(\.settledBy)) where !going.contains(refund) {
            let staying = settled(by: refund).filter { !going.contains($0) }
            for expense in settled(by: refund) where going.contains(expense) { expense.settledBy = nil }
            if staying.isEmpty { unsettle(refund) } else { settle(staying, with: refund) }
        }
        for entry in entries where !settled(by: entry).isEmpty { unsettle(entry) }
    }

    /// After Undo brought `entries` back: settles again what was settled.
    static func relink(_ entries: [LedgerEntry]) {
        for refund in Set(entries.compactMap(\.settledBy) + entries.filter { !settled(by: $0).isEmpty }) {
            settle(settled(by: refund), with: refund)
        }
    }

    private static func settled(by refund: LedgerEntry) -> [LedgerEntry] {
        ((refund.settles as? Set<LedgerEntry>) ?? []).sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }

    // MARK: Suggestions

    struct Suggestion: Identifiable {
        var refund: LedgerEntry
        var expenses: [LedgerEntry]
        var id: NSManagedObjectID { refund.objectID }
    }

    /// Recent income that matches open reimbursements: the same amount
    /// within 60 days after one of them, or the total of all open ones.
    static func suggestions(_ household: Household, context: NSManagedObjectContext, now: Date = .now) -> [Suggestion] {
        let open = open(household, context: context)
        guard !open.isEmpty, let earliest = open.compactMap(\.date).min() else { return [] }
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "household == %@ AND kindRaw == %@ AND reimbursementRaw == nil AND countedAmount == nil AND date >= %@",
                                        household, EntryKind.income.rawValue, earliest as NSDate)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        let incomes = context.readAll(request).filter { !$0.isInvestmentInternal }
        let dismissed = Set(UserDefaults.standard.stringArray(forKey: SettingsKey.reimbursementsDismissed) ?? [])
        var used = Set<NSManagedObjectID>()
        var result: [Suggestion] = []
        let total = open.reduce(Decimal(0)) { $0 + $1.base }
        for income in incomes where !dismissed.contains(income.objectID.uriRepresentation().absoluteString) {
            guard let date = income.date else { continue }
            if let match = open.first(where: { expense in
                !used.contains(expense.objectID) && expense.base == income.base
                    && (expense.date.map { date >= $0 && date.timeIntervalSince($0) <= 60 * 86_400 } ?? false)
            }) {
                used.insert(match.objectID)
                result.append(Suggestion(refund: income, expenses: [match]))
            } else if open.count > 1, income.base == total, used.isEmpty {
                open.forEach { used.insert($0.objectID) }
                result.append(Suggestion(refund: income, expenses: open))
            }
        }
        return result
    }

    static func dismiss(_ suggestion: Suggestion) {
        var dismissed = UserDefaults.standard.stringArray(forKey: SettingsKey.reimbursementsDismissed) ?? []
        dismissed.append(suggestion.refund.objectID.uriRepresentation().absoluteString)
        UserDefaults.standard.set(dismissed, forKey: SettingsKey.reimbursementsDismissed)
    }
}
