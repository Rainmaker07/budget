import Foundation

/// Plans paying off several debts with a fixed monthly budget.
///
/// Each month: interest is added (balance × APR / 12), every debt gets its
/// minimum payment, and everything left over (the extra amount plus minimums
/// freed up by debts already paid off) goes to the debt the strategy picks.
public enum DebtPlanner {
    public enum Strategy: String, CaseIterable, Sendable, Identifiable {
        /// Highest interest rate first: least interest paid overall.
        case avalanche
        /// Smallest balance first: quick wins.
        case snowball
        /// The order you choose.
        case custom

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .avalanche: "Avalanche"
            case .snowball: "Snowball"
            case .custom: "My order"
            }
        }

        public var summary: String {
            switch self {
            case .avalanche: "Highest interest first. Pays the least interest."
            case .snowball: "Smallest balance first. Quick wins keep you going."
            case .custom: "Pays debts in the order you set."
            }
        }
    }

    public struct Debt: Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var balance: Decimal
        /// Yearly interest rate in percent, e.g. 18.9.
        public var interestRate: Decimal
        public var minimumPayment: Decimal

        public init(id: String, name: String, balance: Decimal, interestRate: Decimal, minimumPayment: Decimal) {
            self.id = id
            self.name = name
            self.balance = balance
            self.interestRate = interestRate
            self.minimumPayment = minimumPayment
        }
    }

    public struct Month: Hashable, Sendable {
        /// 0 = the first month of the plan.
        public var index: Int
        /// Balance of each debt at the end of the month.
        public var balances: [String: Decimal]
        public var interest: Decimal
        public var paid: Decimal

        public var totalBalance: Decimal { balances.values.reduce(0, +) }
    }

    public struct Plan: Hashable, Sendable {
        public var months: [Month]
        /// Months until each debt is paid off (1 = paid off in the first month).
        public var payoffMonth: [String: Int]
        public var totalInterest: Decimal
        public var totalPaid: Decimal
        /// False if the payments can't keep up with the interest.
        public var isPayable: Bool

        public var monthsToDebtFree: Int? { isPayable ? months.count : nil }
    }

    /// Simulates paying off `debts` with their minimums plus `extra` a month.
    public static func plan(_ debts: [Debt], strategy: Strategy, extra: Decimal, customOrder: [String] = [],
                            maxMonths: Int = 600) -> Plan {
        var balances = Dictionary(uniqueKeysWithValues: debts.map { ($0.id, max(0, $0.balance)) })
        let byID = Dictionary(uniqueKeysWithValues: debts.map { ($0.id, $0) })
        let budget = debts.reduce(Decimal(0)) { $0 + $1.minimumPayment } + max(0, extra)

        var months: [Month] = []
        var payoff: [String: Int] = [:]
        var totalInterest: Decimal = 0
        var totalPaid: Decimal = 0

        for id in balances.keys where balances[id] == 0 { payoff[id] = 0 }

        var index = 0
        while balances.values.contains(where: { $0 > 0 }), index < maxMonths {
            var monthInterest: Decimal = 0
            for (id, balance) in balances where balance > 0 {
                let interest = (balance * (byID[id]?.interestRate ?? 0) / 1200).rounded(scale: 2)
                balances[id] = balance + interest
                monthInterest += interest
            }

            var available = budget
            // Minimums first.
            for (id, balance) in balances where balance > 0 {
                let payment = min(balance, byID[id]?.minimumPayment ?? 0, available)
                balances[id] = balance - payment
                available -= payment
            }
            // Then the rest to the target debt(s), in strategy order.
            for id in order(debts, strategy: strategy, customOrder: customOrder, balances: balances) where available > 0 {
                guard let balance = balances[id], balance > 0 else { continue }
                let payment = min(balance, available)
                balances[id] = balance - payment
                available -= payment
            }

            let paid = budget - available
            totalPaid += paid
            totalInterest += monthInterest
            for (id, balance) in balances where balance <= 0 && payoff[id] == nil {
                payoff[id] = index + 1
            }
            months.append(Month(index: index, balances: balances, interest: monthInterest, paid: paid))

            // If nothing went down, the payments can't cover the interest.
            if paid <= monthInterest, index > 0, months[index - 1].totalBalance <= months[index].totalBalance {
                return Plan(months: months, payoffMonth: payoff, totalInterest: totalInterest, totalPaid: totalPaid, isPayable: false)
            }
            index += 1
        }
        let payable = !balances.values.contains(where: { $0 > 0 })
        return Plan(months: months, payoffMonth: payoff, totalInterest: totalInterest, totalPaid: totalPaid, isPayable: payable)
    }

    static func order(_ debts: [Debt], strategy: Strategy, customOrder: [String], balances: [String: Decimal]) -> [String] {
        switch strategy {
        case .avalanche:
            return debts.sorted { ($0.interestRate, $1.balance) > ($1.interestRate, $0.balance) }.map(\.id)
        case .snowball:
            return debts.sorted { (balances[$0.id] ?? 0, $1.interestRate) < (balances[$1.id] ?? 0, $0.interestRate) }.map(\.id)
        case .custom:
            let known = Set(customOrder)
            return customOrder.filter { id in debts.contains { $0.id == id } } + debts.map(\.id).filter { !known.contains($0) }
        }
    }

    /// Splits a payment on a debt into interest and principal, assuming one
    /// month of interest is due, less what was `alreadyCharged` this month.
    public static func split(payment: Decimal, balance: Decimal, interestRate: Decimal, alreadyCharged: Decimal = 0)
        -> (interest: Decimal, principal: Decimal) {
        let interest = min(payment, max(0, (balance * interestRate / 1200).rounded(scale: 2) - alreadyCharged))
        return (interest, payment - interest)
    }
}
