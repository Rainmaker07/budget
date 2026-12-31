import CoreData
import SwiftUI
import TideKit

// Managed object classes. Raw stored fields are suffixed `Raw` or kept
// optional for CloudKit; the typed accessors below are what views use.

/// Gives every record a stable id and creation date.
class TideObject: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var createdAt: Date?

    override func awakeFromInsert() {
        super.awakeFromInsert()
        if id == nil { id = UUID() }
        if createdAt == nil { createdAt = .now }
    }
}

@objc(TDHousehold)
final class Household: TideObject {
    @NSManaged var name: String?
    @NSManaged var baseCurrency: String?
    @NSManaged var budgetModeRaw: String?
    @NSManaged var members: NSSet?
    @NSManaged var categories: NSSet?
    @NSManaged var accounts: NSSet?
    @NSManaged var entries: NSSet?
    @NSManaged var budgets: NSSet?
    @NSManaged var goals: NSSet?
    @NSManaged var places: NSSet?
    @NSManaged var recurringRules: NSSet?
    @NSManaged var tags: NSSet?
    @NSManaged var organiseRules: NSSet?
    @NSManaged var assets: NSSet?
    @NSManaged var loyaltyCards: NSSet?
    @NSManaged var homeCountry: String?
    /// People outside the household who pay for things, one per line (0.5.7).
    @NSManaged var otherPeople: String?

    var currency: CurrencyCode { CurrencyCode(baseCurrency ?? "EUR") }
    var home: String { (homeCountry?.isEmpty == false ? homeCountry : nil) ?? "DE" }

    var budgetMode: BudgetMode {
        get { BudgetMode(rawValue: budgetModeRaw ?? "") ?? .limits }
        set { budgetModeRaw = newValue.rawValue }
    }

    var memberList: [Member] {
        (members as? Set<Member> ?? []).inStableOrder(\.sortOrder)
    }

    var categoryList: [BudgetCategory] {
        (categories as? Set<BudgetCategory> ?? []).inStableOrder(\.sortOrder)
    }

    var accountList: [Account] {
        (accounts as? Set<Account> ?? []).filter { !$0.isArchived }.inStableOrder(\.sortOrder)
    }

    /// Accounts and cards money is spent from or received into.
    var spendingAccounts: [Account] {
        accountList.filter { [AccountKind.current, .cash, .creditCard, .debitCard, .savings].contains($0.kind) }
    }

    var goalList: [SavingsGoal] {
        (goals as? Set<SavingsGoal> ?? []).inStableOrder(\.sortOrder)
    }

    /// Top-level categories of one kind (the middle level of the tree).
    func topCategories(_ kind: CategoryKind, includeHidden: Bool = false) -> [BudgetCategory] {
        categoryList.filter { $0.kind == kind && $0.parent == nil && (includeHidden || !$0.isHidden) }
    }

    /// Categories a transaction can be filed under: subcategories, or a
    /// top-level category that has none.
    func pickableCategories(_ kinds: [CategoryKind]) -> [BudgetCategory] {
        kinds.flatMap { kind in
            topCategories(kind).flatMap { top in
                top.childList.isEmpty ? [top] : top.childList
            }
        }
    }
}

@objc(TDMember)
final class Member: TideObject {
    @NSManaged var name: String?
    @NSManaged var colorName: String?
    @NSManaged var sortOrder: Int16
    @NSManaged var household: Household?
    @NSManaged var paidEntries: NSSet?
    /// The account or card this person usually pays with.
    @NSManaged var defaultAccount: Account?
    @NSManaged var ownedAccounts: NSSet?

    var displayName: String { name ?? "Someone" }
    var color: Color { TidePalette.color(named: colorName) }
    var initial: String { String(displayName.prefix(1)).uppercased() }
}

@objc(TDBudgetCategory)
final class BudgetCategory: TideObject {
    @NSManaged var name: String?
    @NSManaged var kindRaw: String?
    @NSManaged var icon: String?
    @NSManaged var colorName: String?
    @NSManaged var sortOrder: Int16
    @NSManaged var isHidden: Bool
    @NSManaged var isPersonal: Bool
    @NSManaged var household: Household?
    @NSManaged var parent: BudgetCategory?
    @NSManaged var children: NSSet?
    @NSManaged var entries: NSSet?
    @NSManaged var budgets: NSSet?
    @NSManaged var goals: NSSet?
    @NSManaged var accounts: NSSet?
    @NSManaged var splits: NSSet?

    var displayName: String { name ?? "Untitled" }
    var kind: CategoryKind { CategoryKind(rawValue: kindRaw ?? "") ?? .expense }
    var symbol: String { icon ?? "circle.fill" }

    /// Subcategories inherit their parent's color so groups read as one.
    var color: Color { TidePalette.color(named: parent?.colorName ?? colorName) }

    /// Visible subcategories, in order.
    var childList: [BudgetCategory] {
        allChildren.filter { !$0.isHidden }
    }

    /// All subcategories including hidden ones, in order.
    var allChildren: [BudgetCategory] {
        (children as? Set<BudgetCategory> ?? []).inStableOrder(\.sortOrder)
    }

    /// Hidden itself, or inside a hidden category.
    var isEffectivelyHidden: Bool { isHidden || (parent?.isHidden ?? false) }

    /// This category plus all its descendants (hidden ones included, so
    /// their history still counts in totals).
    var subtree: [BudgetCategory] {
        [self] + allChildren.flatMap(\.subtree)
    }

    /// "Food › Groceries"
    var path: String {
        if let parent { return "\(parent.displayName) › \(displayName)" }
        return displayName
    }
}

enum AccountKind: String, CaseIterable, Identifiable {
    case current, debitCard, creditCard, cash, savings, investment, metals, loan

    var id: String { rawValue }

    var title: String {
        switch self {
        case .current: "Current account"
        case .debitCard: "Debit card"
        case .creditCard: "Credit card"
        case .cash: "Cash"
        case .savings: "Savings"
        case .investment: "Investments"
        case .metals: "Precious metals"
        case .loan: "Loan"
        }
    }

    var defaultIcon: String {
        switch self {
        case .current: "building.columns.fill"
        case .debitCard: "creditcard"
        case .creditCard: "creditcard.fill"
        case .cash: "eurosign.circle.fill"
        case .savings: "banknote.fill"
        case .investment: "chart.line.uptrend.xyaxis"
        case .metals: "square.stack.3d.up.fill"
        case .loan: "doc.text.fill"
        }
    }

    /// Money you owe. Shown as a positive "owed" amount, counted negative in net worth.
    var isLiability: Bool { self == .creditCard || self == .loan }

    /// Debit cards have no balance of their own: they spend from their account.
    var hasOwnBalance: Bool { self != .debitCard }

    var group: String {
        switch self {
        case .current, .debitCard: "Everyday"
        case .cash: "Cash"
        case .creditCard: "Credit cards"
        case .savings: "Savings"
        case .investment, .metals: "Investments"
        case .loan: "Loans"
        }
    }
}

@objc(TDAccount)
final class Account: TideObject {
    @NSManaged var name: String?
    @NSManaged var kindRaw: String?
    @NSManaged var currencyCode: String?
    @NSManaged var icon: String?
    @NSManaged var colorName: String?
    @NSManaged var openingBalance: NSDecimalNumber?
    @NSManaged var interestRate: NSDecimalNumber?
    @NSManaged var minimumPayment: NSDecimalNumber?
    @NSManaged var dueDay: Int16
    @NSManaged var sortOrder: Int16
    @NSManaged var isArchived: Bool
    @NSManaged var household: Household?
    @NSManaged var category: BudgetCategory?
    @NSManaged var entries: NSSet?
    @NSManaged var incomingTransfers: NSSet?
    @NSManaged var snapshots: NSSet?
    @NSManaged var goals: NSSet?
    @NSManaged var institution: String?
    @NSManaged var last4: String?
    @NSManaged var parentAccount: Account?
    @NSManaged var cards: NSSet?
    /// Whose account it is; nil means joint.
    @NSManaged var owner: Member?
    @NSManaged var holdings: NSSet?
    /// When it was archived (nil for accounts archived before 0.20.0).
    @NSManaged var closedAt: Date?
    @NSManaged var adjustments: NSSet?

    var adjustmentList: [BalanceAdjustment] {
        (adjustments as? Set<BalanceAdjustment> ?? []).sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }
    /// Sub-accounts inside this account (0.5.10).
    @NSManaged var pockets: NSSet?

    /// Active pockets in the order set by the user.
    var pocketList: [Pocket] {
        (pockets as? Set<Pocket> ?? []).filter { !$0.isArchived }
            .sorted { ($0.sortOrder, $0.displayName) < ($1.sortOrder, $1.displayName) }
    }

    var holdingList: [Holding] {
        (holdings as? Set<Holding> ?? []).sorted { ($0.sortOrder, $0.displayName) < ($1.sortOrder, $1.displayName) }
    }

    var ownerLabel: String { owner?.displayName ?? "Joint" }

    /// Transactions on this account can collect RevPoints.
    @NSManaged var collectsPoints: Bool
    /// Cash accounts (0.7.13): when true, transactions on it still count in
    /// budgets and reports but don't change its balance, which stays what
    /// was set (Set balance…, check-ins). Stored inverted so existing
    /// accounts keep false = transactions change the balance.
    @NSManaged var balanceIgnoresTransactions: Bool

    /// Whether this account's transactions move its balance (always, except
    /// a cash account with that switched off).
    var transactionsChangeBalance: Bool {
        !(kind == .cash && balanceIgnoresTransactions)
    }
    /// RevPoints per 1 of the home currency (0.1 = one point per 10 €).
    @NSManaged var pointsPerEuro: NSDecimalNumber?
    /// Special rates for a person or a place.
    @NSManaged var pointsRates: NSSet?

    var pointsRateList: [PointsRate] {
        (pointsRates as? Set<PointsRate> ?? []).sorted {
            ($0.member?.displayName ?? "", $0.place?.displayName ?? "") < ($1.member?.displayName ?? "", $1.place?.displayName ?? "")
        }
    }
    /// Investment accounts: correction so cash matches the broker.
    @NSManaged var cashAdjustment: NSDecimalNumber?

    /// Names this account goes by in bank exports, one per line or comma
    /// (e.g. "F" for transfers to yourself, "Instant Access Savings").
    @NSManaged var importNames: String?

    var importNameList: [String] {
        get {
            (importNames ?? "").split(whereSeparator: { $0 == "," || $0 == "\n" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        set {
            var seen = Set<String>()
            let unique = newValue.map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            importNames = unique.isEmpty ? nil : unique.joined(separator: ", ")
        }
    }

    var displayName: String { name ?? "Account" }
    var kind: AccountKind {
        get { AccountKind(rawValue: kindRaw ?? "") ?? .current }
        set { kindRaw = newValue.rawValue }
    }
    var currency: CurrencyCode { CurrencyCode(currencyCode ?? "EUR") }
    var symbol: String { icon ?? kind.defaultIcon }
    var color: Color { TidePalette.color(named: colorName) }

    /// "Visa ••4821" style label.
    var shortLabel: String {
        if let last4, !last4.isEmpty { return "\(displayName) ••\(last4)" }
        return displayName
    }

    /// The account whose balance this one's transactions change (a debit
    /// card's current account, otherwise itself).
    var balanceAccount: Account { kind == .debitCard ? (parentAccount ?? self) : self }

    var cardList: [Account] {
        (cards as? Set<Account> ?? []).filter { !$0.isArchived }.inStableOrder(\.sortOrder)
    }

    var rate: Decimal { interestRate?.decimalValue ?? 0 }
    var minimum: Decimal { minimumPayment?.decimalValue ?? 0 }
    var opening: Decimal { openingBalance?.decimalValue ?? 0 }
}

@objc(TDLedgerEntry)
final class LedgerEntry: TideObject {
    /// Changing any of these on a verified transaction clears the check: the
    /// data no longer matches what was verified. Notes, categories and the
    /// like keep it.
    private static let verifiedKeys: Set<String> = [
        "originalAmount", "originalCurrency", "baseAmount", "account", "toAccount", "date", "payee", "place",
    ]

    override func willSave() {
        if !isInserted, !isDeleted, primitiveValue(forKey: "verified") as? Bool == true {
            let changes = changedValues()
            let keys = changes.keys.filter { Self.verifiedKeys.contains($0) }
            let before = committedValues(forKeys: keys)
            // Saving the same value again isn't a change.
            let differs = keys.contains { key in
                let old = before[key] as? NSObject, new = changes[key] as? NSObject
                return old == nil ? new != nil : !(old!.isEqual(new))
            }
            if changes["verified"] == nil, differs {
                setPrimitiveValue(false, forKey: "verified")
                setPrimitiveValue(nil, forKey: "verifiedAt")
            }
        }
        super.willSave()
    }

    func setVerified(_ on: Bool, at date: Date = .now) {
        guard verified != on else { return }
        verified = on
        verifiedAt = on ? date : nil
    }

    @NSManaged var kindRaw: String?
    @NSManaged var date: Date?
    @NSManaged var payee: String?
    @NSManaged var note: String?
    /// The amount as paid, in `originalCurrency` (e.g. £42.10 abroad).
    @NSManaged var originalAmount: NSDecimalNumber?
    @NSManaged var originalCurrency: String?
    /// The same amount in the household's base currency (e.g. €49.38).
    /// All budgets and reports use this.
    @NSManaged var baseAmount: NSDecimalNumber?
    /// For debt payments: the part that reduced the balance (Milestone 3).
    @NSManaged var principalAmount: NSDecimalNumber?
    @NSManaged var interestAmount: NSDecimalNumber?
    @NSManaged var sourceRaw: String?
    @NSManaged var externalID: String?
    @NSManaged var isPending: Bool
    @NSManaged var household: Household?
    @NSManaged var category: BudgetCategory?
    @NSManaged var account: Account?
    @NSManaged var toAccount: Account?
    @NSManaged var payer: Member?
    @NSManaged var place: Place?
    @NSManaged var recurringRule: RecurringRule?
    @NSManaged var countryCode: String?
    @NSManaged var splits: NSSet?
    /// Dividends: the holding that paid it, and tax withheld.
    @NSManaged var holding: Holding?
    @NSManaged var taxAmount: NSDecimalNumber?
    /// Currency exchanges: what came in. The original amount/currency is
    /// what went out; `baseAmount` is its value in the household currency.
    /// Whole RevPoints from before 0.4.9; moved to `pointsEarned` on upgrade.
    @NSManaged var rewardPoints: Int32
    /// RevPoints (or other reward points) collected with this payment, with decimals.
    @NSManaged var pointsEarned: NSDecimalNumber?
    /// The points were typed in (Recalculate leaves them alone).
    @NSManaged var pointsManual: Bool
    /// Checked once for a subscription it belongs to (so removing it from one sticks).
    @NSManaged var subscriptionChecked: Bool
    /// A trip it was added to by hand (e.g. a flight booked earlier).
    @NSManaged var trip: Trip?
    @NSManaged var subscription: Subscription?
    /// A scanned receipt (JPEG), kept with the transaction.
    @NSManaged var receiptData: Data?

    var points: Decimal {
        get { pointsEarned?.decimalValue ?? 0 }
        set { pointsEarned = newValue == 0 ? .zero : NSDecimalNumber(decimal: newValue) }
    }
    /// How much counts in budgets and reports (nil = all of it).
    @NSManaged var countedAmount: NSDecimalNumber?
    /// Paid by someone outside the household (0.5.7): it changes the balance
    /// of the account it went to, but isn't your spending or cash flow.
    @NSManaged var paidByOther: Bool
    @NSManaged var otherPayer: String?
    /// Checked against the real transaction (the data-entry phase in Settings).
    @NSManaged var tags: NSSet?
    /// Rule IDs (comma-separated) whose suggestion for this transaction was skipped.
    @NSManaged var skippedRules: String?

    var tagList: [Tag] { (tags as? Set<Tag> ?? []).sorted { ($0.name ?? "").localizedCaseInsensitiveCompare($1.name ?? "") == .orderedAscending } }
    var skippedRuleIDs: Set<String> {
        get { Set((skippedRules ?? "").split(separator: ",").map(String.init)) }
        set { skippedRules = newValue.isEmpty ? nil : newValue.sorted().joined(separator: ",") }
    }

    @NSManaged var verified: Bool
    @NSManaged var verifiedAt: Date?
    /// The pocket inside `account` this belongs to, and for transfers the
    /// pocket inside `toAccount` the money went to (0.5.10). nil is the
    /// part of the account that isn't in any pocket.
    @NSManaged var pocket: Pocket?
    @NSManaged var toPocket: Pocket?
    /// "open" or "settled" for expenses you'll get back (e.g. paid for work).
    @NSManaged var reimbursementRaw: String?
    /// The refund that settled this expense, and the expenses a refund settles.
    @NSManaged var settledBy: LedgerEntry?
    @NSManaged var settles: NSSet?
    @NSManaged var exchangeAmount: NSDecimalNumber?
    @NSManaged var exchangeCurrency: String?

    /// A currency exchange (stored as a transfer; doesn't count as spending
    /// or income).
    var isExchange: Bool { exchangeCurrency != nil && kind == .transfer }

    var exchangeReceived: Money? {
        guard let code = exchangeCurrency else { return nil }
        return Money(exchangeAmount?.decimalValue ?? 0, CurrencyCode(code))
    }

    var kind: EntryKind {
        get { EntryKind(rawValue: kindRaw ?? "") ?? .expense }
        set { kindRaw = newValue.rawValue }
    }

    var base: Decimal { baseAmount?.decimalValue ?? 0 }

    var original: Money {
        Money(originalAmount?.decimalValue ?? 0, CurrencyCode(originalCurrency ?? "EUR"))
    }

    var isForeign: Bool { original.currency != (household?.currency ?? .eur) }

    /// The place name if there is one, else the category.
    var title: String {
        if isExchange { return "\(original.currency.rawValue) → \(exchangeCurrency ?? "?")" }
        if let name = place?.name, !name.isEmpty { return name }
        if let payee, !payee.isEmpty { return payee }
        return category?.displayName ?? kind.title
    }

    /// "Expense", "Income", "Transfer" or "Exchange".
    var typeTitle: String { isExchange ? "Exchange" : kind.title }

    var placeName: String? {
        if let name = place?.name, !name.isEmpty { return name }
        if let payee, !payee.isEmpty { return payee }
        return nil
    }

    /// Category split lines, in order. Empty when the whole amount has one category.
    var splitList: [EntrySplit] {
        (splits as? Set<EntrySplit> ?? []).inStableOrder(\.sortOrder)
    }

    var isSplit: Bool { !(splits as? Set<EntrySplit> ?? []).isEmpty }

    /// How the counted amount is divided among categories (one part if not
    /// split). Parts that don't count (reimbursed, excluded) are scaled away.
    var allocations: [(category: BudgetCategory?, amount: Decimal)] {
        let lines = splitList
        let factor = countFactor
        // A withdrawal lowers the category it was taken out of.
        if let source = withdrawalCategory { return [(source, -counted)] }
        if lines.isEmpty { return [(category, counted)] }
        return lines.map { ($0.category, factor == 1 ? $0.value : ($0.value * factor).rounded(scale: 2)) }
    }

    /// For a transfer with no category that leaves an account linked to a
    /// savings, investment or debt category for another account: that
    /// category (the withdrawal lowers it). Moves inside one account, such as
    /// between pockets, and transfers between accounts of one category don't.
    var withdrawalCategory: BudgetCategory? {
        // Naming the source's own category on the way out means the same.
        guard kind == .transfer, splitList.isEmpty,
              let source = account?.balanceAccount, let from = source.category, from.kind.isBalanceBacked,
              category == nil || category == from,
              let target = toAccount?.balanceAccount, target != source,
              target.category?.objectID != from.objectID else { return nil }
        return from
    }

    // MARK: Counting in budgets (0.4.7)

    enum Reimbursement: String { case open, settled }

    var reimbursement: Reimbursement? {
        get { reimbursementRaw.flatMap(Reimbursement.init(rawValue:)) }
        set { reimbursementRaw = newValue?.rawValue }
    }

    /// What counts in budgets, reports and the savings rate: all of it,
    /// a part, or nothing (excluded, or waiting to be reimbursed).
    var counted: Decimal {
        if paidByOther { return 0 }
        if let part = countedAmount?.decimalValue { return min(max(part, 0), base) }
        if reimbursement != nil { return 0 }
        return base
    }

    var countFactor: Decimal { base > 0 ? counted / base : 1 }

    /// Counted fully, the usual case.
    var countsFully: Bool { countedAmount == nil && reimbursement == nil && !paidByOther }

    /// Who paid, when it was someone outside the household.
    var paidByName: String? {
        guard paidByOther else { return nil }
        let name = otherPayer?.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? "Someone else" : name
    }

    /// What a payment by someone else does (shown on the transaction).
    var paidByOtherNote: String {
        let name = paidByName ?? "Someone else"
        guard kind == .transfer, let target = toAccount?.balanceAccount else {
            return "Paid by \(name). It isn't part of your spending, budgets or cash flow."
        }
        if target.kind.isLiability {
            return "Paid by \(name). It lowers what's owed on \(target.displayName), but isn't part of your transfers or cash flow."
        }
        if target.kind == .investment {
            return "Paid in by \(name). It counts as money put in (not as a gain), but isn't your income or cash flow."
        }
        return "Paid in by \(name). It raises the balance of \(target.displayName) and your net worth, but isn't your income or cash flow."
    }

    /// Category parts of the whole amount, including payments by others
    /// (savings goals count those too).
    var fullAllocations: [(category: BudgetCategory?, amount: Decimal)] {
        guard paidByOther else { return allocations }
        let lines = splitList
        if lines.isEmpty { return [(category, base)] }
        return lines.map { ($0.category, $0.value) }
    }

    /// Whether any part of this transaction is in `category` or its subcategories.
    func touches(_ categoryIDs: Set<NSManagedObjectID>) -> Bool {
        allocations.contains { $0.category.map { categoryIDs.contains($0.objectID) } ?? false }
    }

    var country: String { countryCode ?? household?.home ?? "DE" }
    var isAbroad: Bool { country != (household?.home ?? "DE") }

    /// Signed amount for totals: spending positive, income negative.
    var spendingAmount: Decimal {
        switch kind {
        case .expense: counted
        case .income: -counted
        case .transfer: 0
        }
    }
}

@objc(TDEntrySplit)
final class EntrySplit: TideObject {
    @NSManaged var amount: NSDecimalNumber?
    @NSManaged var note: String?
    @NSManaged var sortOrder: Int16
    @NSManaged var entry: LedgerEntry?
    @NSManaged var category: BudgetCategory?

    var value: Decimal { amount?.decimalValue ?? 0 }
}

@objc(TDMonthlyBudget)
final class MonthlyBudget: TideObject {
    @NSManaged var monthID: String?
    @NSManaged var amount: NSDecimalNumber?
    @NSManaged var rollsOver: Bool
    @NSManaged var household: Household?
    @NSManaged var category: BudgetCategory?

    var value: Decimal { amount?.decimalValue ?? 0 }
}

@objc(TDBalanceSnapshot)
final class BalanceSnapshot: TideObject {
    @NSManaged var monthID: String?
    @NSManaged var balance: NSDecimalNumber?
    @NSManaged var account: Account?
}

/// A correction of an account's balance, from the day you made it on
/// ("Set balance"). Earlier months stay as they were.
@objc(TDBalanceAdjustment)
final class BalanceAdjustment: TideObject {
    @NSManaged var date: Date?
    @NSManaged var amount: NSDecimalNumber?
    @NSManaged var account: Account?

    var value: Decimal { amount?.decimalValue ?? 0 }
}

@objc(TDSavingsGoal)
final class SavingsGoal: TideObject {
    @NSManaged var name: String?
    @NSManaged var kindRaw: String?
    @NSManaged var icon: String?
    @NSManaged var colorName: String?
    @NSManaged var targetAmount: NSDecimalNumber?
    @NSManaged var savedAmount: NSDecimalNumber?
    @NSManaged var targetDate: Date?
    @NSManaged var sortOrder: Int16
    @NSManaged var targetMonths: Int16
    @NSManaged var household: Household?
    @NSManaged var category: BudgetCategory?
    @NSManaged var account: Account?

    var kind: GoalKind {
        get { GoalKind(rawValue: kindRaw ?? "") ?? .save }
        set { kindRaw = newValue.rawValue }
    }

    var displayName: String { name ?? "Goal" }
    var target: Decimal { targetAmount?.decimalValue ?? 0 }
    var saved: Decimal { savedAmount?.decimalValue ?? 0 }
    var color: Color { TidePalette.color(named: colorName) }
    var symbol: String { icon ?? "star.fill" }

    var progress: Double {
        target > 0 ? min(1, (saved / target).doubleValue) : 0
    }

    /// Monthly amount needed to hit the target by the target date.
    func monthlyNeeded(from date: Date = .now, calendar: Calendar = .current) -> Decimal? {
        guard let targetDate, target > saved else { return nil }
        let months = calendar.dateComponents([.month], from: date, to: targetDate).month ?? 0
        return ((target - saved) / Decimal(max(1, months))).rounded(scale: 0, mode: .up)
    }
}

@objc(TDPlace)
final class Place: TideObject {
    @NSManaged var name: String?
    @NSManaged var colorName: String?
    @NSManaged var emoji: String?
    @NSManaged var symbol: String?
    @NSManaged var logoData: Data?
    @NSManaged var countryCode: String?
    @NSManaged var website: String?
    /// A logo found automatically (logo.dev); the user's own logo wins.
    @NSManaged var autoLogoData: Data?
    @NSManaged var autoLogoChecked: Date?
    @NSManaged var autoLogoDisabled: Bool
    /// The automatic logo with its plain background removed (nil if it had none).
    @NSManaged var autoLogoClearData: Data?
    /// The automatic logo has been checked for a removable background.
    @NSManaged var autoLogoProcessed: Bool
    /// Show the automatic logo with its original background.
    @NSManaged var autoLogoUseOriginal: Bool
    /// The automatic logo is mostly dark.
    @NSManaged var autoLogoDark: Bool
    /// The photo chosen as logo before cropping, and the crop
    /// ("scale,x,y,background").
    @NSManaged var logoOriginalData: Data?
    @NSManaged var logoCrop: String?
    @NSManaged var household: Household?
    @NSManaged var entries: NSSet?

    var displayName: String { name ?? "Place" }

    /// The place's own color, or a stable one derived from its name.
    var color: Color { LogoAppearance.color(named: colorName, or: displayName) }

    var entryList: [LedgerEntry] {
        (entries as? Set<LedgerEntry> ?? []).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// Entries shown outside investment accounts (no dividends or interest
    /// booked inside an investment account).
    var visibleEntryList: [LedgerEntry] { entryList.filter { !$0.isInvestmentInternal } }
}

extension LedgerEntry {
    /// Dividends, interest and fees booked inside an investment account. They
    /// only show on that account; everywhere else only money moving between
    /// accounts counts.
    var isInvestmentInternal: Bool {
        kind != .transfer && (holding != nil || account?.balanceAccount.kind == .investment)
    }

    /// Written so a missing account or parent never makes the comparison
    /// unknown (which would hide the entry).
    static let notInvestmentInternal = NSPredicate(
        format: "kindRaw == %@ OR (holding == nil AND (account == nil OR (account.kindRaw != %@ AND (account.parentAccount == nil OR account.parentAccount.kindRaw != %@))))",
        EntryKind.transfer.rawValue, AccountKind.investment.rawValue, AccountKind.investment.rawValue)

    /// `predicate` limited to entries that show outside investment accounts.
    static func visible(_ predicate: NSPredicate) -> NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates: [predicate, notInvestmentInternal])
    }
}

enum GoalKind: String, CaseIterable, Identifiable {
    case save, emergency, payOff, netWorth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .save: "Save up"
        case .emergency: "Emergency fund"
        case .payOff: "Pay off a debt"
        case .netWorth: "Net worth"
        }
    }

    var symbol: String {
        switch self {
        case .save: "star.fill"
        case .emergency: "lifepreserver.fill"
        case .payOff: "creditcard.fill"
        case .netWorth: "chart.line.uptrend.xyaxis"
        }
    }

    /// Which categories this kind of goal tracks money moved into.
    var categoryKinds: [CategoryKind] {
        switch self {
        case .save, .emergency: [.savings, .investment]
        case .payOff: [.debt]
        case .netWorth: []
        }
    }
}

@objc(TDRecurringRule)
final class RecurringRule: TideObject {
    @NSManaged var name: String?
    @NSManaged var kindRaw: String?
    @NSManaged var amount: NSDecimalNumber?
    @NSManaged var currencyCode: String?
    @NSManaged var cadenceRaw: String?
    @NSManaged var interval: Int16
    @NSManaged var startDate: Date?
    @NSManaged var nextDate: Date?
    @NSManaged var endDate: Date?
    @NSManaged var autoPost: Bool
    @NSManaged var isPaused: Bool
    @NSManaged var note: String?
    @NSManaged var household: Household?
    @NSManaged var category: BudgetCategory?
    @NSManaged var account: Account?
    @NSManaged var payer: Member?
    @NSManaged var place: Place?
    @NSManaged var entries: NSSet?

    var displayName: String {
        if let name, !name.isEmpty { return name }
        return place?.displayName ?? category?.displayName ?? "Recurring"
    }

    var kind: EntryKind {
        get { EntryKind(rawValue: kindRaw ?? "") ?? .expense }
        set { kindRaw = newValue.rawValue }
    }

    var cadence: Cadence {
        get { Cadence(rawValue: cadenceRaw ?? "") ?? .monthly }
        set { cadenceRaw = newValue.rawValue }
    }

    var value: Decimal { amount?.decimalValue ?? 0 }

    var recurrence: Recurrence? {
        guard let startDate else { return nil }
        return Recurrence(cadence: cadence, interval: max(1, Int(interval)), start: startDate, end: endDate)
    }

    var scheduleTitle: String { cadence.title(every: max(1, Int(interval))) }

    /// The next occurrence, nil once the schedule has ended (`nextDate` then
    /// stays past the end, so nothing is added twice).
    var upcomingDate: Date? {
        guard let nextDate else { return nil }
        if let endDate, nextDate > endDate { return nil }
        return nextDate
    }
}

@objc(TDHolding)
final class Holding: TideObject {
    /// Precious metals: which metal, the weight of one piece in grams, and
    /// how pure it is (0.9999 = 999.9; 0 means 999.9).
    @NSManaged var metalRaw: String?
    @NSManaged var unitGrams: NSDecimalNumber?
    @NSManaged var fineness: NSDecimalNumber?

    @NSManaged var name: String?
    @NSManaged var isin: String?
    /// Price-feed symbol, e.g. "VGVE.XETRA".
    @NSManaged var symbol: String?
    @NSManaged var currencyCode: String?
    @NSManaged var lastPrice: NSDecimalNumber?
    @NSManaged var lastPriceAt: Date?
    @NSManaged var manualPrice: Bool
    @NSManaged var sortOrder: Int16
    @NSManaged var account: Account?
    @NSManaged var trades: NSSet?
    @NSManaged var prices: NSSet?
    @NSManaged var incomeEntries: NSSet?

    var displayName: String { (name?.isEmpty == false ? name : nil) ?? symbol ?? isin ?? "Holding" }
    var currency: CurrencyCode { CurrencyCode(currencyCode ?? "EUR") }
    var price: Decimal? { lastPrice?.decimalValue }
    var ticker: String { symbol?.split(separator: ".").first.map(String.init) ?? symbol ?? "" }

    var metal: Metal? { metalRaw.flatMap(Metal.init(rawValue:)) }
    var isMetal: Bool { metal != nil }
    /// Pure metal in grams (all pieces).
    var pureGrams: Decimal {
        Metal.pureGrams(unitGrams: unitGrams?.decimalValue ?? 0, fineness: fineness?.decimalValue ?? 0, pieces: position.quantity)
    }

    var tradeList: [Trade] {
        ModelCache.value("trades", for: self) {
            (trades as? Set<Trade> ?? []).sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        }
    }

    var priceList: [PricePoint] {
        ModelCache.value("prices", for: self) {
            (prices as? Set<PricePoint> ?? []).sorted { ($0.dayID ?? "") < ($1.dayID ?? "") }
        }
    }

    var records: [TradeRecord] {
        tradeList.compactMap { trade in
            guard let date = trade.date else { return nil }
            return TradeRecord(date: date, side: trade.side, quantity: trade.quantity?.decimalValue ?? 0,
                               amount: trade.amount?.decimalValue ?? 0)
        }
    }

    var position: Position {
        ModelCache.value("position", for: self) { Position.from(records) }
    }

    var dividends: Decimal {
        (incomeEntries as? Set<LedgerEntry> ?? []).reduce(Decimal(0)) { $0 + $1.base }
    }
}

@objc(TDTrade)
final class Trade: TideObject {
    @NSManaged var sideRaw: String?
    @NSManaged var date: Date?
    @NSManaged var quantity: NSDecimalNumber?
    @NSManaged var price: NSDecimalNumber?
    @NSManaged var priceCurrency: String?
    /// Cost (buy) or proceeds (sell) in the account's currency, fees included.
    @NSManaged var amount: NSDecimalNumber?
    @NSManaged var externalID: String?
    @NSManaged var note: String?
    @NSManaged var holding: Holding?

    var side: TradeRecord.Side {
        get { TradeRecord.Side(rawValue: sideRaw ?? "") ?? .buy }
        set { sideRaw = newValue.rawValue }
    }
}

@objc(TDPricePoint)
final class PricePoint: TideObject {
    /// "2026-11-27"
    @NSManaged var dayID: String?
    @NSManaged var close: NSDecimalNumber?
    @NSManaged var holding: Holding?
}

extension Decimal {
    var number: NSDecimalNumber { NSDecimalNumber(decimal: self) }
}

@objc(TDPointsRedemption)
final class PointsRedemption: TideObject {
    @NSManaged var date: Date?
    /// Whole points from before 0.4.9; moved to `pointsSpent` on upgrade.
    @NSManaged var points: Int32
    @NSManaged var pointsSpent: NSDecimalNumber?

    var spent: Decimal {
        get { pointsSpent?.decimalValue ?? 0 }
        set { pointsSpent = NSDecimalNumber(decimal: newValue) }
    }
    @NSManaged var note: String?
    @NSManaged var household: Household?
    /// Whose points were used (nil = not said; counts only for both of you).
    @NSManaged var member: Member?
    @NSManaged var shop: RewardShop?
    /// The voucher's value in euros, when redeemed from a shop.
    @NSManaged var voucher: NSDecimalNumber?
}

/// A shop RevPoints can be redeemed at (Amazon, Apple Store Online…).
@objc(TDRewardShop)
final class RewardShop: TideObject {
    @NSManaged var name: String?
    /// What one euro of voucher costs in points (140).
    @NSManaged var pointsPerEuro: NSDecimalNumber?
    /// Voucher values, "5,10,15,25,50,100".
    @NSManaged var amounts: String?
    @NSManaged var sortOrder: Int16
    @NSManaged var household: Household?
    @NSManaged var redemptions: NSSet?

    var displayName: String { name ?? "Shop" }
    var rate: Decimal { pointsPerEuro?.decimalValue ?? 0 }

    var amountList: [Decimal] {
        get {
            (amounts ?? "").split(separator: ",")
                .compactMap { RevPoints.parse(String($0)) }
                .filter { $0 > 0 }
                .sorted()
        }
        set {
            amounts = Array(Set(newValue.filter { $0 > 0 })).sorted()
                .map { NSDecimalNumber(decimal: $0).stringValue }.joined(separator: ",")
        }
    }
}

/// A trip the user created or changed. Detected trips aren't stored.
@objc(TDTrip)
final class Trip: TideObject {
    /// nil = named after its countries.
    @NSManaged var name: String?
    @NSManaged var start: Date?
    @NSManaged var end: Date?
    /// "IN,NP"
    @NSManaged var countries: String?
    @NSManaged var includesHome: Bool
    /// Detected trips you hid stay saved so they don't come back.
    @NSManaged var isHidden: Bool
    @NSManaged var household: Household?
    /// Transactions added by hand (flights, hotels booked before…).
    @NSManaged var bookings: NSSet?

    var countryList: [String] {
        get { (countries ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty } }
        set { countries = newValue.isEmpty ? nil : newValue.joined(separator: ",") }
    }

    var bookingList: [LedgerEntry] { Array(bookings as? Set<LedgerEntry> ?? []) }
}

/// A RevPoints rate for one person and/or one place on an account.
@objc(TDPointsRate)
final class PointsRate: TideObject {
    @NSManaged var pointsPerEuro: NSDecimalNumber?
    @NSManaged var account: Account?
    @NSManaged var member: Member?
    @NSManaged var place: Place?

    var rate: Decimal { pointsPerEuro?.decimalValue ?? 0 }
}

/// A subscription: charges at a place on a schedule (Apple can have several).
@objc(TDSubscription)
final class Subscription: TideObject {
    @NSManaged var name: String?
    /// The expected price (the latest charge).
    @NSManaged var amount: NSDecimalNumber?
    @NSManaged var cadenceRaw: String?
    @NSManaged var interval: Int16
    /// The next renewal (active) …
    @NSManaged var renewsOn: Date?
    /// … set by hand, so later renewals keep its day.
    @NSManaged var keepsDay: Bool
    @NSManaged var isCancelled: Bool
    @NSManaged var cancelledOn: Date?
    /// When access ends after cancelling.
    @NSManaged var endsOn: Date?
    @NSManaged var note: String?
    @NSManaged var household: Household?
    @NSManaged var place: Place?
    @NSManaged var category: BudgetCategory?
    @NSManaged var account: Account?
    @NSManaged var payer: Member?
    @NSManaged var entries: NSSet?
    /// The last "Still using this?" answer (yes, notSure, cancel) and when.
    @NSManaged var checkInAnswerRaw: String?
    @NSManaged var checkedInAt: Date?

    var displayName: String {
        if let name, !name.isEmpty { return name }
        return place?.displayName ?? "Subscription"
    }

    var cadence: Cadence {
        get { Cadence(rawValue: cadenceRaw ?? "") ?? .monthly }
        set { cadenceRaw = newValue.rawValue }
    }

    var every: Int { max(1, Int(interval)) }
    var price: Decimal { amount?.decimalValue ?? 0 }
    var monthly: Decimal { SubscriptionSchedule.monthly(price, cadence: cadence, interval: every) }
    var scheduleTitle: String { cadence.title(every: every) }

    /// Charges, newest first.
    var charges: [LedgerEntry] {
        (entries as? Set<LedgerEntry> ?? []).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    func status(now: Date = .now) -> SubscriptionSchedule.Status {
        SubscriptionSchedule.status(isCancelled: isCancelled, endsOn: endsOn, now: now)
    }
}

/// A sub-account inside an account, to keep money for something apart
/// (0.5.10). Its balance is its opening balance plus what's tagged to it;
/// the rest of the account is "Unassigned". Net worth doesn't change.
@objc(TDPocket)
final class Pocket: TideObject {
    @NSManaged var name: String?
    @NSManaged var icon: String?
    @NSManaged var colorName: String?
    @NSManaged var openingBalance: NSDecimalNumber?
    @NSManaged var sortOrder: Int16
    @NSManaged var isArchived: Bool
    /// Names it goes by in bank exports (like an account's).
    @NSManaged var importNames: String?
    @NSManaged var account: Account?
    @NSManaged var entries: NSSet?
    @NSManaged var incomingTransfers: NSSet?

    var displayName: String { name ?? "Pocket" }
    var symbol: String { icon ?? "tray.fill" }
    var color: Color { TidePalette.color(named: colorName) }
    var opening: Decimal { openingBalance?.decimalValue ?? 0 }

    var importNameList: [String] {
        get {
            (importNames ?? "").split(whereSeparator: { $0 == "," || $0 == "\n" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        set {
            var seen = Set<String>()
            let unique = newValue.map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            importNames = unique.isEmpty ? nil : unique.joined(separator: ", ")
        }
    }
}

extension Sequence where Element: NSManagedObject {
    /// Sorted by a stored position, with ties always in the same order (by
    /// when the object was created, through its ID). Sorting a Core Data set
    /// by position alone put equal positions in a different order on each
    /// redraw, so lists such as the Mac sidebar's accounts jumped around.
    func inStableOrder<Key: Comparable>(_ key: KeyPath<Element, Key>) -> [Element] {
        // The ID text is built only for items with equal positions.
        var texts: [NSManagedObjectID: String] = [:]
        func text(_ element: Element) -> String {
            if let known = texts[element.objectID] { return known }
            let built = element.objectID.uriRepresentation().absoluteString
            texts[element.objectID] = built
            return built
        }
        return sorted { lhs, rhs in
            let left = lhs[keyPath: key], right = rhs[keyPath: key]
            if left != right { return left < right }
            return text(lhs).localizedStandardCompare(text(rhs)) == .orderedAscending
        }
    }
}

/// A label that cuts across categories ("Holiday 2026", "tax deductible"). A
/// transaction can carry several.
@objc(TDTag)
final class Tag: TideObject {
    @NSManaged var name: String?
    @NSManaged var colorName: String?
    @NSManaged var sortOrder: Int16
    @NSManaged var household: Household?
    @NSManaged var entries: NSSet?
    @NSManaged var organiseRules: NSSet?

    var displayName: String { name ?? "Tag" }
    var color: Color { TidePalette.color(named: colorName) }
    var entryList: [LedgerEntry] { Array(entries as? Set<LedgerEntry> ?? []) }
}

/// "Place contains REWE → category Groceries". A rule never changes anything
/// by itself: matching transactions are listed as suggestions you Apply or Skip.
@objc(TDOrganiseRule)
final class OrganiseRule: TideObject {
    @NSManaged var matchText: String?
    /// The place the transaction is moved to (a new name for the place).
    @NSManaged var renameTo: String?
    @NSManaged var isPaused: Bool
    @NSManaged var sortOrder: Int16
    @NSManaged var household: Household?
    @NSManaged var category: BudgetCategory?
    @NSManaged var tag: Tag?

    /// A short description such as "REWE → Groceries".
    var summary: String {
        var parts: [String] = []
        if let renameTo, !renameTo.isEmpty { parts.append("place \(renameTo)") }
        if let category { parts.append("category \(category.name ?? "")") }
        if let tag { parts.append("tag \(tag.displayName)") }
        return "“\(matchText ?? "")” → " + (parts.isEmpty ? "nothing yet" : parts.joined(separator: ", "))
    }
}

/// Something you own that isn't an account (a house, a car, a collection)
/// and whose value you update yourself. Counted in net worth with its own
/// history (0.7.18).
@objc(TDAsset)
final class Asset: TideObject {
    @NSManaged var name: String?
    @NSManaged var icon: String?
    @NSManaged var colorName: String?
    @NSManaged var note: String?
    @NSManaged var sortOrder: Int16
    @NSManaged var isArchived: Bool
    /// When it was sold or given up: history counts it until then.
    @NSManaged var closedAt: Date?
    @NSManaged var household: Household?
    @NSManaged var values: NSSet?

    var displayName: String { (name?.isEmpty == false ? name : nil) ?? "Asset" }
    var symbol: String { icon ?? "house.fill" }
    var color: Color { TidePalette.color(named: colorName) }

    /// The values you gave it, newest first.
    var valueList: [AssetValue] {
        (values as? Set<AssetValue> ?? []).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }
}

/// What an asset was worth on a day, as you entered it.
@objc(TDAssetValue)
final class AssetValue: TideObject {
    @NSManaged var date: Date?
    @NSManaged var amount: NSDecimalNumber?
    @NSManaged var asset: Asset?

    var value: Decimal { amount?.decimalValue ?? 0 }
}

/// A shop or membership card: a name, the number, and the code shown at the
/// till (0.7.20).
@objc(TDLoyaltyCard)
final class LoyaltyCard: TideObject {
    @NSManaged var name: String?
    @NSManaged var number: String?
    @NSManaged var codeTypeRaw: String?
    @NSManaged var colorName: String?
    @NSManaged var note: String?
    @NSManaged var sortOrder: Int16
    @NSManaged var household: Household?

    var displayName: String { (name?.isEmpty == false ? name : nil) ?? "Card" }
    var cardNumber: String { number ?? "" }
    var color: Color { TidePalette.color(named: colorName) }
    var codeType: CardCodeType {
        get { CardCodeType(rawValue: codeTypeRaw ?? "") ?? .qr }
        set { codeTypeRaw = newValue.rawValue }
    }
}
