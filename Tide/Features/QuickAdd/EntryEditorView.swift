import CoreData
import SwiftUI
import TideKit

/// The editor for a transaction: exchanges have their own.
struct EntryEditorSheet: View {
    let mode: EntryEditorView.Mode

    var body: some View {
        if let source = mode.source, source.isExchange {
            ExchangeEditorView(entry: mode.isEditing ? source : nil, template: source)
        } else {
            EntryEditorView(mode: mode)
        }
    }
}

/// Adds a new transaction or edits an existing one. Its parts are in the
/// files beside this one (amount, place, details, split, saving).
///
/// The number pad opens when you tap the amount (or straight away, if that's
/// switched on in Settings), so the place, category and details stay visible.
/// Paying abroad? Switch the currency and enter what your bank charged.
struct EntryEditorView: View {
    enum Mode: Identifiable {
        case new
        case edit(LedgerEntry)
        case duplicate(LedgerEntry)
        /// A payment into `account` by someone outside the household (0.5.7).
        case paymentByOther(Account)

        var id: String {
            switch self {
            case .new: "new"
            case .paymentByOther(let account): "other-\(account.objectID.uriRepresentation().absoluteString)"
            case .edit(let entry): "edit-\(entry.objectID.uriRepresentation().absoluteString)"
            case .duplicate(let entry): "duplicate-\(entry.objectID.uriRepresentation().absoluteString)"
            }
        }

        var source: LedgerEntry? {
            switch self {
            case .new, .paymentByOther: nil
            case .edit(let entry), .duplicate(let entry): entry
            }
        }

        var isEditing: Bool {
            if case .edit = self { return true }
            return false
        }
    }

    let mode: Mode

    @Environment(AppModel.self) var model
    @Environment(\.managedObjectContext) var context
    @Environment(\.dismiss) var dismiss

    // Re-render when categories change (e.g. edited from the long-press menu).
    @FetchRequest(sortDescriptors: []) var allCategories: FetchedResults<BudgetCategory>

    @State var showsExchange = false
    @State var kind: EntryKind = .expense
    @State var input = AmountInput(currency: .eur)
    @State var currency: CurrencyCode = .eur
    @State var chargedText = ""
    @State var category: BudgetCategory?
    @State var categoryChosenByUser = false
    @State var payer: Member?
    @State var account: Account?
    @State var accountChosenByUser = false
    @State var toAccount: Account?
    /// Pockets inside the account(s) (0.5.10).
    @State var pocket: Pocket?
    @State var toPocket: Pocket?
    /// Paid by someone outside the household (nil: by you).
    @State var otherPayer: String?
    @State var addingOtherPayer = false
    /// "Add cash…" in the account menus, when there's no cash account yet:
    /// which side the new one goes on.
    @State var addingCash: CashSide?
    enum CashSide: Identifiable { case from, to; var id: Self { self } }
    @State var country = "DE"
    @State var countryChosenByUser = false
    @State var splits: [SplitDraft] = []
    @State var rememberedDate: Date?
    @State var showsCurrencyPicker = false
    @State var showsCountryPicker = false
    @State var date = Date.now
    @State var placeText = ""
    @State var place: Place?
    @State var note = ""
    @State var tags = Set<Tag>()
    /// RevPoints; nil = not typed (a suggestion may apply).
    @State var points: Decimal?
    @State var editingPoints = false
    @State var pointsText = ""
    @State var showsPad = false
    /// The Mac: a click on the amount gives it the keyboard again.
    @State var amountFocusRequest = 0
    @State var scanning = false
    /// A scanned receipt photo to keep with the transaction.
    @State var receiptData: Data?
    @State var showsCategoryManager = false
    /// "Add again" (new transactions only).
    @State var frequent: [LedgerEntry] = []
    @State var rankedPlaces: [Place] = []
    @State var recentPlaces: [Place] = []
    @State var recentCategoryIDs: [NSManagedObjectID] = []
    @State var saveCount = 0
    @State var prepared = false
    /// The category whose linked account was last applied.
    @State var linkedCategory: BudgetCategory?
    @FocusState var focusedField: Field?
    @AppStorage(SettingsKey.lastPayer) var lastPayerURI = ""

    enum Field { case charged, place, note }

    var household: Household { model.household }
    var baseCurrency: CurrencyCode { household.currency }
    var isForeign: Bool { currency != baseCurrency }

    var chargedAmount: Decimal? {
        guard let value = AmountParser.parse(chargedText), value > 0 else { return nil }
        return value
    }

    var baseAmount: Decimal? {
        isForeign ? chargedAmount : input.value
    }

    var isSplitting: Bool { !splits.isEmpty }

    var splitTotal: Decimal { splits.reduce(Decimal(0)) { $0 + $1.amount(of: baseAmount ?? 0) } }

    var splitRemaining: Decimal { (baseAmount ?? 0) - splitTotal }

    var splitsValid: Bool {
        splits.count >= 2 && splitRemaining == 0 && splits.allSatisfy { $0.category != nil && $0.amount(of: baseAmount ?? 0) > 0 }
    }

    /// Transfers don't need a category when they go to one of your own
    /// accounts (say savings back to current); everything else does.
    var hasDestination: Bool {
        category != nil || (kind == .transfer && toAccount != nil)
    }

    var canSave: Bool {
        guard input.value > 0, baseAmount != nil else { return false }
        return isSplitting ? splitsValid : hasDestination
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Type", selection: Binding(
                        get: { kind.rawValue },
                        set: { value in
                            if value == "exchange" { showsExchange = true } else if let new = EntryKind(rawValue: value) { kind = new }
                        }
                    )) {
                        ForEach(EntryKind.allCases) { kind in
                            Text(kind.title).tag(kind.rawValue)
                        }
                        if !mode.isEditing {
                            Text("Exchange").tag("exchange")
                        }
                    }
                    .pickerStyle(.segmented)

                    amountDisplay

                    if isForeign {
                        foreignCharge
                    }

                    if !frequent.isEmpty, input.isEmpty, place == nil, placeText.isEmpty, kind == .expense {
                        AddAgainRow(entries: frequent, onSelect: addAgain)
                    }

                    placeField

                    if isSplitting {
                        splitEditor
                    } else {
                        CategoryChips(
                            categories: orderedCategories,
                            selection: Binding(
                                get: { category },
                                set: { newValue in
                                    // Tapping the chosen category again clears it (transfers only).
                                    category = kind == .transfer && newValue == category ? nil : newValue
                                    categoryChosenByUser = true
                                    hidePad()
                                }
                            ),
                            onManage: { showsCategoryManager = true }
                        )
                        if kind != .income {
                            Button {
                                startSplit()
                            } label: {
                                Label("Split across categories", systemImage: "square.split.2x1")
                                    .font(.footnote.weight(.semibold))
                            }
                            .buttonStyle(.glass)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    details
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 12)
                .background {
                    // Tapping empty space closes the number pad.
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture { hidePad() }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { hidePad() }
            }
            .safeAreaInset(edge: .bottom) {
                bottomBar
            }
            .navigationTitle(title)
            .inlineTitle()
            .alert("RevPoints", isPresented: $editingPoints) {
                TextField("Points", text: $pointsText).tideKeyboard(.decimal)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let isEmpty = pointsText.trimmingCharacters(in: .whitespaces).isEmpty
                    points = RevPoints.parse(pointsText) ?? (isEmpty ? 0 : points)
                }
            } message: {
                Text("Points collected with this payment.")
            }
            .sheet(isPresented: $showsExchange) {
                ExchangeEditorView(entry: nil) { dismiss() }
            }
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .tideTrailing) {
                    Button("Scan receipt", systemImage: receiptData == nil ? "doc.text.viewfinder" : "doc.text.fill") { scanning = true }
                }
            }
            .sheet(isPresented: $scanning) {
                ReceiptScanSheet { scan in apply(scan) }
            }
        }
        .presentationDetents([.large])
        .background { TideBackground(health: model.snapshot.summary.health) }
        .sensoryFeedback(.success, trigger: saveCount)
        .onAppear(perform: prepare)
        .onChange(of: kind) {
            if let category, !kind.categoryKinds.contains(category.kind) {
                self.category = nil
                categoryChosenByUser = false
            }
            // Split parts in categories of the other type can't stay.
            if splits.contains(where: { $0.category.map { !kind.categoryKinds.contains($0.kind) } ?? false }) {
                splits = []
            }
            if let place, !categoryChosenByUser {
                category = PlaceStore.usualCategory(for: place, kind: kind)
            }
        }
        .onChange(of: currency) {
            input.setMaxFractionDigits(currency.fractionDigits)
            if !countryChosenByUser { suggestCountry() }
        }
        .sheet(item: $addingCash) { side in
            AccountEditorView(target: .newCash) { cash in
                switch side {
                case .from:
                    account = cash
                    accountChosenByUser = true
                case .to:
                    toAccount = cash
                }
            }
        }
        .addOtherPayer(isPresented: $addingOtherPayer, household: household) { name in
            otherPayer = name
        }
        .onChange(of: account) {
            if pocket?.account != account?.balanceAccount { pocket = nil }
        }
        .onChange(of: toAccount) {
            if toPocket?.account != toAccount?.balanceAccount { toPocket = nil }
        }
        .onChange(of: payer) {
            if !accountChosenByUser, let preferred = payer?.defaultAccount, !preferred.isArchived { account = preferred }
        }
        .onChange(of: category) {
            // Only when the category is picked here: opening a saved transfer
            // keeps the destination it has.
            guard category != linkedCategory else { return }
            linkedCategory = category
            if kind == .transfer, let category { toAccount = linkedAccount(for: category) ?? toAccount }
        }
        .sheet(isPresented: $showsCurrencyPicker) {
            CurrencyPicker(selection: $currency)
        }
        .sheet(isPresented: $showsCountryPicker) {
            CountryPicker(selection: Binding(get: { country }, set: { country = $0; countryChosenByUser = true }),
                          home: household.home)
        }
        .onChange(of: focusedField) {
            if focusedField != nil { hidePad() }
        }
        .onChange(of: placeText) {
            if let place, PlaceName.key(place.displayName) != PlaceName.key(placeText) {
                self.place = nil
            }
        }
        .sheet(isPresented: $showsCategoryManager) {
            NavigationStack {
                CategoriesView()
                    .tideToolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", systemImage: "checkmark") { showsCategoryManager = false }
                        }
                    }
            }
        }
    }

    var title: String {
        switch mode {
        case .edit: "Edit \(kind.title.lowercased())"
        case .new, .duplicate: "New \(kind.title.lowercased())"
        case .paymentByOther(let account): account.kind.isLiability ? "Payment by someone else" : "Paid in by someone else"
        }
    }
}

#Preview {
    Color.clear.sheet(isPresented: .constant(true)) {
        EntryEditorView(mode: .new)
            .environment(AppModel(context: PersistenceController.preview.viewContext))
            .environment(\.managedObjectContext, PersistenceController.preview.viewContext)
    }
}
