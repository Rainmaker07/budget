import CoreData
import SwiftUI
import TideKit

/// Changes category, account, who paid or country for many transactions at
/// once. Anything left on "Keep" stays as it is.
struct BulkEditView: View {
    let entries: [LedgerEntry]
    var onDone: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var type: BulkEdit.TypeChange?
    @State private var category: BudgetCategory?
    @State private var pointsText = ""
    /// Give each purchase without points its points from its rate.
    @State private var pointsFromRate = false
    @State private var transfersWithoutPayer = false
    @State private var counting: BulkEdit.CountingChange?
    @State private var account: Account?
    @State private var pocketChange: BulkEdit.PocketChange?
    @State private var payer: Member?
    @State private var country: String?
    @State private var choosingCountry = false
    @State private var tripChange: BulkEdit.TripChange?
    @State private var plan: TripStore.Plan?

    var body: some View {
        let kinds = Set(entries.map(\.kind))
        let categoryKinds = kinds.flatMap(\.categoryKinds)
        NavigationStack {
            TideForm {
                Section {
                    Picker("Type", selection: $type) {
                        Text("Keep").tag(BulkEdit.TypeChange?.none)
                        ForEach(BulkEdit.TypeChange.allCases) { change in
                            Text(change.title).tag(Optional(change))
                        }
                    }
                } footer: {
                    if type == .exchange {
                        Text("Transactions paid or received in another currency become exchanges (e.g. 5,73 € → 6,65 US$). Others stay as they are.")
                    }
                }

                Section {
                    Picker("Category", selection: $category) {
                        Text("Keep").tag(BudgetCategory?.none)
                        ForEach(model.household.pickableCategories(Array(Set(categoryKinds)).sorted { $0.rawValue < $1.rawValue }),
                                id: \.objectID) { option in
                            Text(option.path).tag(Optional(option))
                        }
                    }
                    Picker("Account", selection: $account) {
                        Text("Keep").tag(Account?.none)
                        ForEach(model.household.accountList, id: \.objectID) { option in
                            Text(option.shortLabel).tag(Optional(option))
                        }
                    }
                    if !pocketChoices.isEmpty {
                        Picker("Pocket", selection: $pocketChange) {
                            Text("Keep").tag(BulkEdit.PocketChange?.none)
                            Text("No pocket").tag(Optional(BulkEdit.PocketChange.noPocket))
                            ForEach(pocketChoices, id: \.objectID) { pocket in
                                Text("\(pocket.account?.shortLabel ?? "") › \(pocket.displayName)")
                                    .tag(Optional(BulkEdit.PocketChange.pocket(pocket)))
                            }
                        }
                    }
                    Picker("Paid by", selection: $payer) {
                        Text("Keep").tag(Member?.none)
                        ForEach(model.household.memberList, id: \.objectID) { member in
                            Text(member.displayName).tag(Optional(member))
                        }
                    }
                    if kinds.contains(.transfer) {
                        Toggle("Transfers: no one paid (from the account)", isOn: $transfersWithoutPayer)
                            .onChange(of: transfersWithoutPayer) { if transfersWithoutPayer { payer = nil } }
                    }
                    Picker("Counts in budgets", selection: $counting) {
                        Text("Keep").tag(BulkEdit.CountingChange?.none)
                        ForEach(BulkEdit.CountingChange.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    Toggle("RevPoints from rate (where missing)", isOn: $pointsFromRate)
                        .onChange(of: pointsFromRate) { if pointsFromRate { pointsText = "" } }
                    if !pointsFromRate {
                        HStack {
                            Text("RevPoints")
                            Spacer()
                            TextField("Keep", text: $pointsText)
                                .tideKeyboard(.decimal)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 100)
                        }
                    }
                    if kinds.contains(.expense) {
                        Picker("Trip", selection: $tripChange) {
                            Text("Keep").tag(BulkEdit.TripChange?.none)
                            Text("Remove from trip").tag(Optional(BulkEdit.TripChange.remove))
                            ForEach(plan?.visible.prefix(30).map { $0 } ?? []) { trip in
                                Text(trip.name + " · " + trip.start.formatted(.dateTime.month(.abbreviated).year())).tag(Optional(BulkEdit.TripChange.add(trip.id)))
                            }
                        }
                    }
                    Button {
                        choosingCountry = true
                    } label: {
                        LabeledContent("Country", value: country.map { "\(Country.flag($0)) \(Country.name($0))" } ?? "Keep")
                    }
                    .buttonStyle(.plain)
                    if country != nil {
                        Button("Keep country", role: .destructive) { country = nil }
                    }
                } footer: {
                    Text(kinds.count > 1
                         ? "A category only applies to transactions of a matching type (expense or income). Split transactions keep their split."
                         : "Split transactions keep their split categories.")
                }
            }
            .navigationTitle(entries.count == 1 ? "Edit 1 transaction" : "Edit \(entries.count) transactions")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        BulkEdit.save(BulkEdit.Changes(
                            type: type, category: category, account: account, payer: payer, country: country,
                            pocket: pocketChange, counting: counting, trip: tripChange, pointsFromRate: pointsFromRate,
                            transfersWithoutPayer: transfersWithoutPayer, points: RevPoints.parse(pointsText)
                        ), to: entries, plan: plan, household: model.household, context: context)
                        model.refresh()
                        onDone()
                        dismiss()
                    }
                    .disabled(type == nil && category == nil && account == nil && pocketChange == nil && payer == nil && country == nil && pointsText.isEmpty
                              && counting == nil && tripChange == nil && !pointsFromRate && !transfersWithoutPayer)
                }
            }
            .task { plan = TripStore.plan(model.household, context: context) }
            .sheet(isPresented: $choosingCountry) {
                CountryPicker(selection: Binding(get: { country ?? model.household.home }, set: { country = $0 }),
                              home: model.household.home)
            }
        }
    }
}

extension BulkEditView {
    /// Pockets of the accounts these transactions are on (or the chosen account).
    fileprivate var pocketChoices: [Pocket] {
        var accounts: [Account] = []
        let sources = account.map { [$0] } ?? entries.flatMap { [$0.account, $0.toAccount].compactMap { $0 } }
        for account in sources.map(\.balanceAccount) where !accounts.contains(account) { accounts.append(account) }
        return accounts.filter(PocketStore.canHavePockets).flatMap(\.pocketList)
    }
}

@MainActor
enum BulkEdit {
    enum TripChange: Hashable {
        case remove
        case add(String)
    }

    /// Everything chosen in the bulk editor; nil or off means keep.
    struct Changes {
        var type: TypeChange?
        var category: BudgetCategory?
        var account: Account?
        var payer: Member?
        var country: String?
        var pocket: PocketChange?
        var counting: CountingChange?
        var trip: TripChange?
        var pointsFromRate = false
        var transfersWithoutPayer = false
        var points: Decimal?
    }

    static func save(_ changes: Changes, to entries: [LedgerEntry], plan: TripStore.Plan?, household: Household,
                     context: NSManagedObjectContext) {
        apply(to: entries, type: changes.type, category: changes.category, account: changes.account,
              payer: changes.payer, country: changes.country)
        if let pocket = changes.pocket { applyPocket(pocket, to: entries) }
        if let counting = changes.counting {
            for entry in entries where entry.kind != .transfer && entry.reimbursement != .settled {
                switch counting {
                case .fully: ReimbursementStore.set(.fully, for: entry)
                case .notAtAll: ReimbursementStore.set(.notAtAll, for: entry)
                case .reimbursed where entry.kind == .expense: ReimbursementStore.set(.reimbursed, for: entry)
                case .reimbursed: break
                }
            }
        }
        if let trip = changes.trip, let plan {
            let expenses = entries.filter { $0.kind == .expense }
            switch trip {
            case .remove: for entry in expenses { entry.trip = nil }
            case .add(let id):
                if let found = plan.trip(id) {
                    TripStore.addBookings(expenses, to: found, plan: plan, household: household, context: context)
                }
            }
        }
        if changes.pointsFromRate { fillPointsFromRate(entries) }
        if changes.transfersWithoutPayer {
            for entry in entries where entry.kind == .transfer { entry.payer = nil }
        }
        if let points = changes.points {
            // Only purchases earn points.
            for entry in entries where entry.kind == .expense {
                entry.points = points
                entry.pointsManual = true
            }
        }
        context.saveReporting()
    }

    /// Pocket for many transactions (0.5.10).
    enum PocketChange: Hashable {
        /// Out of every pocket.
        case noPocket
        case pocket(Pocket)
    }

    /// Tags transactions with a pocket: on the account side, or for a
    /// transfer into that pocket's account the receiving side. Transactions
    /// on other accounts are left alone.
    static func applyPocket(_ change: PocketChange, to entries: [LedgerEntry]) {
        for entry in entries {
            switch change {
            case .noPocket:
                entry.pocket = nil
                if entry.kind == .transfer { entry.toPocket = nil }
            case .pocket(let pocket):
                guard let target = pocket.account else { continue }
                if !entry.paidByOther, entry.account?.balanceAccount == target {
                    entry.pocket = pocket
                } else if entry.kind == .transfer, entry.toAccount?.balanceAccount == target {
                    entry.toPocket = pocket
                }
            }
        }
    }

    enum CountingChange: String, CaseIterable, Identifiable {
        case fully, notAtAll, reimbursed
        var id: String { rawValue }
        var title: String {
            switch self {
            case .fully: "Fully"
            case .notAtAll: "Not at all"
            case .reimbursed: "To be reimbursed"
            }
        }
    }

    enum TypeChange: String, CaseIterable, Identifiable {
        case expense, income, exchange
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    /// Each purchase without points (and not set by hand) gets the points
    /// its rate gives. Returns how many got points.
    @discardableResult
    static func fillPointsFromRate(_ entries: [LedgerEntry]) -> Int {
        var count = 0
        for entry in entries where entry.points == 0 && !entry.pointsManual {
            guard let points = PointsStore.pointsFromRate(for: entry) else { continue }
            entry.points = points
            count += 1
        }
        return count
    }

    /// Applies the chosen changes; nil means keep.
    static func apply(to entries: [LedgerEntry], type: TypeChange? = nil, category: BudgetCategory?, account: Account?,
                      payer: Member?, country: String?) {
        for entry in entries {
            switch type {
            case .expense?: ExchangeStore.setKind(.expense, for: entry)
            case .income?: ExchangeStore.setKind(.income, for: entry)
            case .exchange?:
                if entry.isForeign || entry.isExchange {
                    let suggestion = ExchangeStore.suggestion(for: entry)
                    ExchangeStore.makeExchange(entry, from: suggestion.from, to: suggestion.to)
                }
            case nil: break
            }
            if let category, !entry.isSplit, entry.kind.categoryKinds.contains(category.kind) {
                entry.category = category
            }
            if let account, entry.toAccount != account {
                entry.account = account
                // A pocket belongs to one account.
                if entry.pocket?.account != account.balanceAccount { entry.pocket = nil }
            }
            if let payer {
                OtherPayerStore.mark(entry, paidBy: nil)
                entry.payer = payer
            }
            if let country { entry.countryCode = country }
        }
    }
}
