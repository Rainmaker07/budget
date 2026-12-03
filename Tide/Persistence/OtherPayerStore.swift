import CoreData
import TideKit

/// People outside the household who pay for things (0.5.7): a parent paying
/// the car loan, a friend covering dinner, a gift into savings.
///
/// Their payments change the balance of the account they went to (a debt
/// goes down, savings go up) but aren't your spending, income or cash flow.
@MainActor
enum OtherPayerStore {
    /// The names, in the order they were added.
    static func names(_ household: Household) -> [String] {
        (household.otherPeople ?? "")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private static func setNames(_ names: [String], _ household: Household) {
        household.otherPeople = names.isEmpty ? nil : names.joined(separator: "\n")
    }

    /// Adds a name (once; case doesn't matter). Returns the stored spelling.
    @discardableResult
    static func add(_ name: String, to household: Household) -> String? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard !clean.isEmpty else { return nil }
        var list = names(household)
        if let existing = list.first(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) { return existing }
        list.append(clean)
        setNames(list, household)
        return clean
    }

    /// Renames someone, including on every payment they made.
    static func rename(_ old: String, to new: String, household: Household, context: NSManagedObjectContext) {
        let clean = new.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard !clean.isEmpty, clean != old else { return }
        var list = names(household)
        if list.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame && $0 != old }) {
            list.removeAll { $0 == old }
        } else if let index = list.firstIndex(of: old) {
            list[index] = clean
        }
        setNames(list, household)
        for entry in entries(paidBy: old, household: household, context: context) { entry.otherPayer = clean }
    }

    /// Takes a name off the list. Their payments stay marked as theirs.
    static func remove(_ name: String, from household: Household) {
        setNames(names(household).filter { $0 != name }, household)
    }

    /// Marks a transaction as paid by `name` (or by you again with nil).
    /// Money paid by someone else didn't leave any of your accounts.
    static func mark(_ entry: LedgerEntry, paidBy name: String?) {
        if let name {
            entry.paidByOther = true
            entry.otherPayer = name
            entry.payer = nil
            entry.account = nil
            entry.countedAmount = nil
            entry.reimbursement = nil
        } else {
            entry.paidByOther = false
            entry.otherPayer = nil
        }
    }

    /// Everything paid by others, newest first. `name` narrows it to one person.
    static func entries(paidBy name: String? = nil, household: Household, context: NSManagedObjectContext) -> [LedgerEntry] {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = name.map { NSPredicate(format: "household == %@ AND paidByOther == YES AND otherPayer == %@", household, $0) }
            ?? NSPredicate(format: "household == %@ AND paidByOther == YES", household)
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        return (try? context.fetch(request)) ?? []
    }

    struct Total: Identifiable, Hashable {
        var name: String
        var amount: Decimal
        var count: Int
        var id: String { name }
    }

    /// What each person paid, largest first.
    static func totals(of entries: [LedgerEntry]) -> [Total] {
        var result: [String: Total] = [:]
        for entry in entries where entry.paidByOther {
            let name = entry.paidByName ?? "Someone else"
            result[name, default: Total(name: name, amount: 0, count: 0)].amount += entry.base
            result[name, default: Total(name: name, amount: 0, count: 0)].count += 1
        }
        return result.values.sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.name < $1.name }
    }

    /// Everyone on the list with what they paid (zero if nothing yet), plus
    /// anyone who paid but was taken off the list.
    static func people(_ household: Household, context: NSManagedObjectContext) -> [Total] {
        let paid = Dictionary(totals(of: entries(household: household, context: context)).map { ($0.name, $0) },
                              uniquingKeysWith: { first, _ in first })
        var result = names(household).map { paid[$0] ?? Total(name: $0, amount: 0, count: 0) }
        let listed = Set(result.map(\.name))
        result += paid.values.filter { !listed.contains($0.name) }.sorted { $0.name < $1.name }
        return result
    }

    /// Payments by others into an account (or its cards), per person.
    static func totals(for account: Account) -> [Total] {
        totals(of: AccountStore.entries(for: account).filter(\.paidByOther))
    }
}
