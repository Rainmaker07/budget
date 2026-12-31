import CoreData
import TideKit

/// Merges one account into another (0.5.6): everything moves to the account
/// you keep, transfers between the two are removed, balances are added.
@MainActor
enum AccountMerge {
    struct Preview: Equatable {
        var transactions = 0
        var transfersRemoved = 0
        var cards = 0
        var recurring = 0
        var subscriptions = 0
        var goals = 0
        var snapshots = 0
        /// Why they can't be merged, if they can't.
        var problem: String?
    }

    /// Accounts `source` can merge into: same currency, not itself or one of
    /// its cards, and not investments or metals (those have holdings).
    static func targets(for source: Account, in household: Household) -> [Account] {
        household.accountList.filter { problem(source, $0) == nil }
    }

    static func problem(_ source: Account, _ target: Account) -> String? {
        if source == target { return "That's the same account." }
        if source.kind == .debitCard || target.kind == .debitCard { return "Cards move with their account; merge the accounts instead." }
        if [.investment, .metals].contains(source.kind) || [.investment, .metals].contains(target.kind) {
            return "Investment and metals accounts can't be merged yet."
        }
        if source.currency != target.currency { return "Both accounts need the same currency." }
        return nil
    }

    /// Transfers that only move money between the two accounts (or their cards).
    static func transfersBetween(_ a: Account, _ b: Account) -> [LedgerEntry] {
        AccountStore.entries(for: a).filter { entry in
            guard entry.kind == .transfer,
                  let from = entry.account?.balanceAccount, let to = entry.toAccount?.balanceAccount else { return false }
            return Set([from, to]) == Set([a, b])
        }
    }

    static func preview(_ source: Account, into target: Account) -> Preview {
        var preview = Preview()
        preview.problem = problem(source, target)
        let between = transfersBetween(source, target)
        preview.transfersRemoved = between.count
        let all = Set(AccountStore.entries(for: source))
        preview.transactions = all.subtracting(between).count
        preview.cards = source.cardList.count
        preview.recurring = set(source, "recurringRules").count
        preview.subscriptions = set(source, "subscriptions").count
        preview.goals = set(source, "goals").count
        preview.snapshots = set(source, "snapshots").count
        return preview
    }

    private static func set(_ object: NSManagedObject, _ key: String) -> Set<NSManagedObject> {
        guard object.entity.relationshipsByName[key] != nil else { return [] }
        return object.value(forKey: key) as? Set<NSManagedObject> ?? []
    }

    /// Moves everything from `source` to `target` and deletes `source`.
    /// Make a backup first (the sheet does).
    @discardableResult
    static func merge(_ source: Account, into target: Account, context: NSManagedObjectContext) -> Preview {
        let preview = preview(source, into: target)
        guard preview.problem == nil else { return preview }

        // What each account was worth at every month either has a check-in
        // for, before anything moves.
        let calendar = Calendar.current
        let months = Set((AccountStore.snapshots(for: source) + AccountStore.snapshots(for: target)).compactMap(\.monthID))
        var totals: [String: Decimal] = [:]
        for id in months {
            guard let month = MonthKey(id: id) else { continue }
            let end = calendar.date(byAdding: .second, value: -1, to: month.next.firstDay()) ?? month.next.firstDay()
            totals[id] = [source, target].reduce(Decimal(0)) { total, account in
                let confirmed = AccountStore.snapshots(for: account).first { $0.monthID == id }?.balance?.decimalValue
                return total + (confirmed ?? AccountStore.balance(of: account, at: end))
            }
        }

        // The same for every moment a balance was set on either account.
        let moments = (source.adjustmentList + target.adjustmentList).compactMap(\.date)
        let setTotals = Dictionary(moments.map { moment in
            (moment, AccountStore.balance(of: source, at: moment) + AccountStore.balance(of: target, at: moment))
        }, uniquingKeysWith: { first, _ in first })

        for transfer in transfersBetween(source, target) { context.delete(transfer) }

        // Every to-many relationship that points at an account: move it.
        // (Entries, incoming transfers, cards, goals, recurring items,
        // subscriptions, defaults per person.)
        for (name, relationship) in source.entity.relationshipsByName where relationship.isToMany {
            guard let inverse = relationship.inverseRelationship, !inverse.isToMany,
                  !["pointsRates", "snapshots", "holdings", "adjustments"].contains(name) else { continue }
            for object in set(source, name) {
                object.setValue(target, forKey: inverse.name)
            }
        }

        // RevPoints rates: the kept account's own rates win.
        for rate in source.pointsRateList {
            if target.pointsRateList.contains(where: { $0.member == rate.member && $0.place == rate.place && $0 != rate }) {
                context.delete(rate)
            } else {
                rate.account = target
            }
        }
        if !target.collectsPoints, source.collectsPoints {
            target.collectsPoints = true
            target.pointsPerEuro = source.pointsPerEuro
        }

        // Month-end check-ins: added together month by month.
        let kept = Dictionary(AccountStore.snapshots(for: target).compactMap { snapshot in
            snapshot.monthID.map { ($0, snapshot) }
        }, uniquingKeysWith: { first, _ in first })
        for snapshot in AccountStore.snapshots(for: source) {
            if let month = snapshot.monthID, kept[month] != nil {
                context.delete(snapshot)
            } else {
                snapshot.account = target
            }
        }
        for snapshot in AccountStore.snapshots(for: source) + AccountStore.snapshots(for: target) where !snapshot.isDeleted {
            if let id = snapshot.monthID, let total = totals[id] { snapshot.balance = NSDecimalNumber(decimal: total) }
        }

        for adjustment in source.adjustmentList { adjustment.account = target }
        for adjustment in target.adjustmentList {
            if let date = adjustment.date, let total = setTotals[date] { adjustment.amount = NSDecimalNumber(decimal: total) }
        }

        target.openingBalance = NSDecimalNumber(decimal: target.opening + source.opening)
        let cash = (target.cashAdjustment?.decimalValue ?? 0) + (source.cashAdjustment?.decimalValue ?? 0)
        target.cashAdjustment = cash == 0 ? nil : NSDecimalNumber(decimal: cash)
        // Bank exports still name the old account: keep matching it.
        target.importNameList = target.importNameList + source.importNameList + [source.displayName]
        if target.last4 == nil { target.last4 = source.last4 }
        if target.institution == nil { target.institution = source.institution }

        context.delete(source)
        context.saveReporting()
        return preview
    }
}
