import CoreData
import SwiftUI
import TideKit

/// Adds a new transaction or edits an existing one.
///
/// The number pad opens only when you tap the amount, so the place, category
/// and details stay visible. Paying abroad? Switch the currency and enter
/// what your bank charged.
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

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    // Re-render when categories change (e.g. edited from the long-press menu).
    @FetchRequest(sortDescriptors: []) private var allCategories: FetchedResults<BudgetCategory>

    @State private var showsExchange = false
    @State private var kind: EntryKind = .expense
    @State private var input = AmountInput(currency: .eur)
    @State private var currency: CurrencyCode = .eur
    @State private var chargedText = ""
    @State private var category: BudgetCategory?
    @State private var categoryChosenByUser = false
    @State private var payer: Member?
    @State private var account: Account?
    @State private var accountChosenByUser = false
    @State private var toAccount: Account?
    /// Pockets inside the account(s) (0.5.10).
    @State private var pocket: Pocket?
    @State private var toPocket: Pocket?
    /// Paid by someone outside the household (nil: by you).
    @State private var otherPayer: String?
    @State private var addingOtherPayer = false
    /// "Add cash…" in the account menus, when there's no cash account yet:
    /// which side the new one goes on.
    @State private var addingCash: CashSide?
    private enum CashSide: Identifiable { case from, to; var id: Self { self } }
    @State private var country = "DE"
    @State private var countryChosenByUser = false
    @State private var splits: [SplitDraft] = []
    @State private var rememberedDate: Date?
    @State private var showsCurrencyPicker = false
    @State private var showsCountryPicker = false
    @State private var date = Date.now
    @State private var placeText = ""
    @State private var place: Place?
    @State private var note = ""
    @State private var tags = Set<Tag>()
    /// RevPoints; nil = not typed (a suggestion may apply).
    @State private var points: Decimal?
    @State private var editingPoints = false
    @State private var pointsText = ""
    @State private var showsPad = false
    /// The Mac: a click on the amount gives it the keyboard again.
    @State private var amountFocusRequest = 0
    @State private var scanning = false
    /// A scanned receipt photo to keep with the transaction.
    @State private var receiptData: Data?
    @State private var showsCategoryManager = false
    @State private var rankedPlaces: [Place] = []
    @State private var recentPlaces: [Place] = []
    @State private var recentCategoryIDs: [NSManagedObjectID] = []
    @State private var saveCount = 0
    @State private var prepared = false
    /// The category whose linked account was last applied.
    @State private var linkedCategory: BudgetCategory?
    @FocusState private var focusedField: Field?
    @AppStorage("quickAdd.lastPayer") private var lastPayerURI = ""

    private enum Field { case charged, place, note }

    private var household: Household { model.household }
    private var baseCurrency: CurrencyCode { household.currency }
    private var isForeign: Bool { currency != baseCurrency }

    private var chargedAmount: Decimal? {
        guard let value = AmountParser.parse(chargedText), value > 0 else { return nil }
        return value
    }

    private var baseAmount: Decimal? {
        isForeign ? chargedAmount : input.value
    }

    private var isSplitting: Bool { !splits.isEmpty }

    private var splitTotal: Decimal { splits.reduce(Decimal(0)) { $0 + $1.amount(of: baseAmount ?? 0) } }

    private var splitRemaining: Decimal { (baseAmount ?? 0) - splitTotal }

    private var splitsValid: Bool {
        splits.count >= 2 && splitRemaining == 0 && splits.allSatisfy { $0.category != nil && $0.amount(of: baseAmount ?? 0) > 0 }
    }

    /// Transfers don't need a category when they go to one of your own
    /// accounts (say savings back to current); everything else does.
    private var hasDestination: Bool {
        category != nil || (kind == .transfer && toAccount != nil)
    }

    private var canSave: Bool {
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

    private var title: String {
        switch mode {
        case .edit: "Edit \(kind.title.lowercased())"
        case .new, .duplicate: "New \(kind.title.lowercased())"
        case .paymentByOther(let account): account.kind.isLiability ? "Payment by someone else" : "Paid in by someone else"
        }
    }

    // MARK: - Amount

    private var amountDisplay: some View {
        VStack(spacing: 8) {
            Button {
                focusedField = nil
                #if os(macOS)
                amountFocusRequest += 1
                #else
                withAnimation(.snappy) { showsPad.toggle() }
                #endif
            } label: {
                VStack(spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(currency.symbol())
                            .font(.tideNumber(28, weight: .semibold))
                            .foregroundStyle(TidePalette.secondaryText)
                        Text(input.displayText())
                            .font(.tideNumber(54, weight: .bold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.snappy(duration: 0.2), value: input)
                            .foregroundStyle(input.isEmpty ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.4)
                    }
                    Text(macOSOnly ? "Type the amount"
                         : showsPad ? "Tap Done when finished" : (input.isEmpty ? "Tap to enter amount" : "Tap to change"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(TidePalette.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Amount \(Money(input.value, currency).formatted())")
            .accessibilityHint(macOSOnly ? "Type the amount" : "Opens the number pad")
            // Typed digits, Delete (⌫) and Return reach the amount. On the
            // Mac there's no number pad: the amount always takes the keys
            // (when it has the focus: from the start, or after a click on it).
            .amountKeys($input, active: macOSOnly || showsPad, focusRequest: amountFocusRequest,
                        onReturn: macOSOnly ? nil : { hidePad() })

            Menu {
                let recents = AppSettings.recentCurrencies.map { CurrencyCode($0) }.filter { $0 != baseCurrency }
                if !recents.isEmpty {
                    Section("Recently used") {
                        ForEach(recents, id: \.self) { code in
                            Button("\(code.rawValue) – \(code.localizedName())") { currency = code }
                        }
                    }
                }
                Section {
                    ForEach(currencyChoices.filter { !recents.contains($0) }, id: \.self) { code in
                        Button("\(code.rawValue) – \(code.localizedName())") { currency = code }
                    }
                }
                Button("More currencies…", systemImage: "magnifyingglass") { showsCurrencyPicker = true }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "globe")
                    Text(currency.rawValue)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
            .buttonStyle(.glass)
        }
    }

    private var foreignCharge: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Charged by your bank", systemImage: "building.columns")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    HStack(spacing: 2) {
                        Text(baseCurrency.symbol())
                            .foregroundStyle(TidePalette.secondaryText)
                        TextField("0.00", text: $chargedText)
                            .tideKeyboard(.decimal)
                            .multilineTextAlignment(.trailing)
                            .focused($focusedField, equals: .charged)
                            .frame(maxWidth: 110)
                    }
                    .font(.tideNumber(20, weight: .semibold))
                }
                Text(rateHint)
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
                if let suggestion = ExchangeRateService.shared.suggestion(for: Money(input.value, currency), in: baseCurrency, on: date),
                   chargedAmount != suggestion.amount.amount {
                    Button {
                        chargedText = NSDecimalNumber(decimal: suggestion.amount.amount).stringValue
                    } label: {
                        Label("Use ECB rate: \(suggestion.amount.formatted()) (\(suggestion.rate.date.formatted(.dateTime.day().month(.abbreviated))))",
                              systemImage: "wand.and.sparkles")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.glass)
                }
            }
        }
        .task { await ExchangeRateService.shared.refreshIfNeeded() }
    }

    private var rateHint: String {
        guard input.value > 0, let charged = chargedAmount,
              let rate = ExchangeRate.implied(original: Money(input.value, currency), converted: Money(charged, baseCurrency))
        else {
            return "Enter the \(baseCurrency.rawValue) amount from your statement (or use the ECB rate). Budgets and reports use it."
        }
        return "1 \(currency.rawValue) = \(rate.rate.rounded(scale: 4).formatted()) \(baseCurrency.rawValue)"
    }

    // MARK: - Place

    private var placeField: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let place {
                    PlaceLogo(place: place, size: 28)
                } else if !PlaceName.clean(placeText).isEmpty {
                    PlaceLogo(appearance: LogoAppearance(name: placeText), size: 28)
                } else {
                    Image(systemName: kind == .income ? "person.crop.circle" : "storefront")
                        .foregroundStyle(TidePalette.secondaryText)
                        .frame(width: 28)
                }
                TextField(kind == .income ? "From (employer, client…)" : "Place (shop, vendor…)", text: $placeText)
                    .font(.body.weight(.medium))
                    .focused($focusedField, equals: .place)
                    .tideCapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(commitTypedPlace)
                if !placeText.isEmpty {
                    Button {
                        placeText = ""
                        place = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear place")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .glassEffect(.regular.interactive(), in: .capsule)

            if focusedField == .place {
                placeSuggestions
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.snappy, value: focusedField == .place)
    }

    @ViewBuilder
    private var placeSuggestions: some View {
        let query = PlaceName.clean(placeText)
        if query.isEmpty {
            if !recentPlaces.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(recentPlaces, id: \.objectID) { candidate in
                            Button {
                                select(candidate)
                            } label: {
                                HStack(spacing: 6) {
                                    PlaceLogo(place: candidate, size: 22)
                                    Text(candidate.displayName)
                                        .font(.subheadline.weight(.medium))
                                }
                                .padding(.leading, 6)
                                .padding(.trailing, 12)
                                .frame(height: 34)
                                .glassEffect(.regular.interactive(), in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.hidden)
            }
        } else {
            let names = PlaceName.suggestions(for: query, in: rankedPlaces.map(\.displayName), limit: 4)
            let matches = names.compactMap { name in rankedPlaces.first { $0.displayName == name } }
                .filter { PlaceName.key($0.displayName) != PlaceName.key(query) || place == nil }
            if !matches.isEmpty {
                VStack(spacing: 0) {
                    ForEach(matches, id: \.objectID) { candidate in
                        Button {
                            select(candidate)
                        } label: {
                            HStack(spacing: 10) {
                                PlaceLogo(place: candidate, size: 30)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(candidate.displayName)
                                        .font(.subheadline.weight(.semibold))
                                    if let usual = PlaceStore.usualCategory(for: candidate, kind: kind) {
                                        Text(usual.path)
                                            .font(.caption)
                                            .foregroundStyle(TidePalette.secondaryText)
                                    }
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
            }
        }
    }

    /// Fills in what was read from a receipt; everything stays editable.
    private func apply(_ scan: ScannedReceipt) {
        receiptData = scan.imageData ?? receiptData
        let details = scan.details
        if !mode.isEditing { kind = .expense }
        if let scanned = details.currency, scanned != currency { currency = scanned }
        if let total = details.total, total > 0 {
            input = AmountInput(value: total, currency: currency, centsFirst: AppSettings.centsFirst)
        }
        if let scannedDate = details.date { date = scannedDate }
        if let name = details.merchant {
            let key = PlaceName.key(name)
            let match = rankedPlaces.first { PlaceName.key($0.displayName) == key }
                ?? rankedPlaces.first { let placeKey = PlaceName.key($0.displayName); return placeKey.count >= 3 && key.hasPrefix(placeKey) }
            if let match {
                select(match)
            } else {
                placeText = PlaceName.clean(name.capitalized)
            }
        }
    }

    private func select(_ candidate: Place) {
        place = candidate
        placeText = candidate.displayName
        focusedField = nil
        if !countryChosenByUser { suggestCountry() }
        if !categoryChosenByUser || category == nil,
           let usual = PlaceStore.usualCategory(for: candidate, kind: kind) {
            withAnimation(.snappy) { category = usual }
        }
    }

    /// On Return: if the typed name matches a known place, use it.
    private func commitTypedPlace() {
        if place == nil, let match = rankedPlaces.first(where: { PlaceName.key($0.displayName) == PlaceName.key(placeText) }) {
            select(match)
        }
        focusedField = nil
    }

    // MARK: - Details

    /// Date, who paid, account, country as compact glass chips, plus a note.
    private var details: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                DatePicker("Date", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .padding(2)
                    .background(isRememberedDate ? TidePalette.accent(for: .watch).opacity(0.35) : .clear, in: .capsule)
                if !Calendar.current.isDateInToday(date) {
                    Button("Today") {
                        date = .now
                        rememberedDate = nil
                    }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.glass)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isRememberedDate {
                Label("Same date as your last entry", systemImage: "clock.arrow.circlepath")
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Wrapping lines, not a sideways scroller: every chip (To pocket
            // too) stays in view, also in the Mac's narrower editor window.
            ChipFlow(spacing: 8) {
                    Menu {
                        ForEach(household.memberList, id: \.objectID) { member in
                            Button(member.displayName) {
                                payer = member
                                otherPayer = nil
                                lastPayerURI = member.objectID.uriRepresentation().absoluteString
                            }
                        }
                        if kind == .transfer {
                            Button("No one (from the account)", systemImage: "building.columns") {
                                payer = nil
                                otherPayer = nil
                            }
                        }
                        Section("Someone else") {
                            ForEach(OtherPayerStore.names(household), id: \.self) { name in
                                Button(name, systemImage: "gift") { otherPayer = name }
                            }
                            Button("Add name…", systemImage: "person.badge.plus") { addingOtherPayer = true }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if let otherPayer {
                                Image(systemName: "gift.fill").foregroundStyle(TidePalette.accent(for: .calm))
                                Text(kind == .transfer ? "From \(otherPayer)" : otherPayer).lineLimit(1)
                            } else {
                                MemberAvatar(member: payer, size: 20)
                                Text(payer?.displayName ?? (kind == .transfer ? "No one" : "Who paid"))
                                    .lineLimit(1)
                            }
                        }
                        .detailChip()
                    }
                    .accessibilityLabel("Paid by \(otherPayer ?? payer?.displayName ?? "nobody")")

                    if otherPayer == nil {
                    Menu {
                        ForEach(RecentAccounts.sorted(spendingAccounts), id: \.objectID) { option in
                            Button(option.shortLabel, systemImage: option.symbol) {
                                account = option
                                accountChosenByUser = true
                            }
                        }
                        if !hasCash {
                            Divider()
                            Button("Add cash…", systemImage: "banknote") { addingCash = .from }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: account?.symbol ?? "building.columns")
                                .foregroundStyle(account?.color ?? .secondary)
                            Text(account?.shortLabel ?? "Account")
                                .lineLimit(1)
                        }
                        .detailChip()
                    }
                    .accessibilityLabel("\(kind == .transfer ? "From" : "Account") \(account?.shortLabel ?? "none")")
                    PocketChip(account: account, selection: $pocket, title: kind == .transfer ? "From pocket" : "Pocket")
                    }

                    if kind == .transfer {
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(TidePalette.secondaryText)
                        Menu {
                            ForEach(RecentAccounts.sorted(household.accountList.filter { $0 != account && $0.kind.hasOwnBalance }), id: \.objectID) { option in
                                Button(option.shortLabel, systemImage: option.symbol) { toAccount = option }
                            }
                            if !hasCash {
                                Divider()
                                Button("Add cash…", systemImage: "banknote") { addingCash = .to }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: toAccount?.symbol ?? "tray.and.arrow.down")
                                    .foregroundStyle(toAccount?.color ?? .secondary)
                                Text(toAccount?.shortLabel ?? "To account")
                                    .lineLimit(1)
                            }
                            .detailChip()
                        }
                        .accessibilityLabel("To \(toAccount?.shortLabel ?? "none")")
                        PocketChip(account: toAccount, selection: $toPocket, title: "To pocket")
                    }

                    Button {
                        showsCountryPicker = true
                    } label: {
                        HStack(spacing: 6) {
                            Text(Country.flag(country))
                            Text(country)
                        }
                        .detailChip()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Country \(Country.name(country))")

                    if kind == .expense, account?.balanceAccount.collectsPoints == true {
                        Button {
                            pointsText = RevPoints.editText(points ?? suggestedPoints)
                            editingPoints = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkle")
                                Text("\(RevPoints.format(points ?? suggestedPoints)) RevPoints")
                                    .lineLimit(1)
                            }
                            .detailChip()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("RevPoints")
                    }
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Image(systemName: "text.alignleft")
                    .foregroundStyle(TidePalette.secondaryText)
                    .frame(width: 28)
                TextField("Note (optional)", text: $note, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($focusedField, equals: .note)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))

            EntryTagsRow(selection: $tags)
        }
    }

    private var isRememberedDate: Bool {
        rememberedDate.map { $0 == date } ?? false
    }

    // MARK: - Split

    private var splitEditor: some View {
        let total = baseAmount ?? 0
        return GlassCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Split by category", systemImage: "square.split.2x1")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("Evenly") { splitEvenly() }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.glass)
                    Button {
                        withAnimation(.snappy) { endSplit() }
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Stop splitting")
                }

                ForEach($splits) { $line in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            PopoverPicker(options: orderedCategories.map { option in
                                PickerOption(id: option.objectID.uriRepresentation().absoluteString, title: option.path,
                                             systemImage: option.symbol, color: option.color,
                                             isSelected: line.category == option) { line.category = option }
                            }) {
                                HStack(spacing: 6) {
                                    SymbolImage(name: line.category?.symbol ?? "questionmark.circle", size: 15)
                                        .foregroundStyle(line.category?.color ?? .secondary)
                                    Text(line.category?.displayName ?? "Category")
                                        .lineLimit(1)
                                }
                                .detailChip()
                            }
                            Spacer(minLength: 4)
                            TextField("0 or 30%", text: $line.amountText)
                                .tideKeyboard(.numbersAndPunctuation)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(maxWidth: 90)
                            Button("Rest") {
                                let others = splits.filter { $0.id != line.id }.reduce(Decimal(0)) { $0 + $1.amount(of: total) }
                                line.amountText = NSDecimalNumber(decimal: max(0, total - others)).stringValue
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.glass)
                            if splits.count > 2 {
                                Button {
                                    splits.removeAll { $0.id == line.id }
                                } label: {
                                    Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove line")
                            }
                        }
                        TextField("Note for this part (optional)", text: $line.note)
                            .font(.caption)
                    }
                    Divider()
                }

                Button {
                    splits.append(SplitDraft())
                } label: {
                    Label("Add line", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.plain)

                Text(splitRemaining == 0 ? "Adds up to \(model.money(total).formatted()) ✓"
                     : splitRemaining > 0 ? "\(model.money(splitRemaining).formatted()) left to assign"
                     : "\(model.money(-splitRemaining).formatted()) too much")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(splitRemaining == 0 ? TidePalette.income : TidePalette.accent(for: .watch))
            }
        }
    }

    private func startSplit() {
        hidePad()
        withAnimation(.snappy) {
            splits = [SplitDraft(category: category, amountText: NSDecimalNumber(decimal: baseAmount ?? 0).stringValue), SplitDraft()]
        }
    }

    private func endSplit() {
        if category == nil { category = splits.first?.category }
        splits = []
    }

    private func splitEvenly() {
        let total = baseAmount ?? 0
        guard !splits.isEmpty else { return }
        let each = (total / Decimal(splits.count)).rounded(scale: 2, mode: .down)
        for index in splits.indices {
            let amount = index == splits.count - 1 ? total - each * Decimal(splits.count - 1) : each
            splits[index].amountText = NSDecimalNumber(decimal: amount).stringValue
        }
    }

    // MARK: - Bottom bar

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 10) {
            if showsPad {
                VStack(spacing: 8) {
                    HStack {
                        Spacer()
                        Button("Done") { hidePad() }
                            .font(.headline)
                            .buttonStyle(.glass)
                    }
                    NumberPad(showsSeparator: input.showsSeparatorKey) { input.press($0) }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Button(action: save) {
                Text(saveTitle)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(!canSave)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var saveTitle: String {
        guard input.value > 0 else { return "Enter an amount" }
        if isSplitting {
            guard splitsValid else { return "Finish the split" }
        } else {
            guard hasDestination else { return kind == .transfer ? "Choose a category or account" : "Choose a category" }
        }
        if isForeign, chargedAmount == nil { return "Enter the \(baseCurrency.rawValue) amount" }
        let amount = Money(input.value, currency).formatted()
        return mode.isEditing ? "Save \(amount)" : "Add \(amount)"
    }

    private var macOSOnly: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    private func hidePad() {
        guard showsPad else { return }
        withAnimation(.snappy) { showsPad = false }
    }

    // MARK: - Data

    private var currencyChoices: [CurrencyCode] {
        var codes = CurrencyCode.common
        if !codes.contains(baseCurrency) { codes.insert(baseCurrency, at: 0) }
        if !codes.contains(currency) { codes.append(currency) }
        return codes
    }

    private var spendingAccounts: [Account] { household.spendingAccounts }

    /// Whether there's a cash account to pick (else the menus offer "Add cash…").
    private var hasCash: Bool { household.accountList.contains { $0.kind == .cash && !$0.isArchived } }

    private func linkedAccount(for category: BudgetCategory) -> Account? {
        ((category.accounts as? Set<Account>) ?? []).first { !$0.isArchived }
            ?? ((category.parent?.accounts as? Set<Account>) ?? []).first { !$0.isArchived }
    }

    private func suggestCountry() {
        let lastUsed = UserDefaults.standard.string(forKey: "editor.lastCountry")
        country = Country.suggest(placeCountry: place?.countryCode, currency: currency, home: household.home,
                                  homeCurrency: baseCurrency, lastUsed: lastUsed)
    }

    /// Categories for the chosen type, most recently used first. Keeps the
    /// current category even if it was hidden since.
    private var orderedCategories: [BudgetCategory] {
        _ = allCategories.count
        var all = household.pickableCategories(kind.categoryKinds)
        if let category, !all.contains(category), kind.categoryKinds.contains(category.kind) {
            all.insert(category, at: 0)
        }
        let rank = Dictionary(recentCategoryIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return all.enumerated()
            .sorted { lhs, rhs in
                let left = rank[lhs.element.objectID] ?? Int.max
                let right = rank[rhs.element.objectID] ?? Int.max
                return left == right ? lhs.offset < rhs.offset : left < right
            }
            .map(\.element)
    }

    /// Points at the matching rate for what's entered so far.
    private var suggestedPoints: Decimal {
        PointsStore.suggested(amount: baseAmount ?? 0, account: account, member: payer, place: place)
    }

    private func prepare() {
        guard !prepared else { return }
        prepared = true
        if model.startsWithScan {
            model.startsWithScan = false
            scanning = true
        }
        if case .edit(let existing) = mode, existing.points != 0 { points = existing.points }

        rankedPlaces = PlaceStore.ranked(in: household, context: context)
        recentPlaces = PlaceStore.recent(in: household, context: context)

        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        request.fetchLimit = 60
        var seen = Set<NSManagedObjectID>()
        recentCategoryIDs = ((try? context.fetch(request)) ?? []).compactMap { entry in
            guard let id = entry.category?.objectID, seen.insert(id).inserted else { return nil }
            return id
        }

        let centsFirst = AppSettings.centsFirst
        if let source = mode.source {
            kind = source.kind
            currency = source.original.currency
            input = AmountInput(value: source.original.amount, currency: source.original.currency, centsFirst: centsFirst)
            if source.isForeign {
                chargedText = NSDecimalNumber(decimal: source.base).stringValue
            }
            category = source.category
            linkedCategory = source.category
            categoryChosenByUser = true
            payer = source.payer
            // Editing keeps a transaction without an account as it is.
            account = mode.isEditing ? source.account : source.account ?? spendingAccounts.first
            place = source.place
            placeText = source.placeName ?? ""
            note = source.note ?? ""
            tags = source.tags as? Set<Tag> ?? []
            toAccount = source.toAccount
            pocket = source.pocket
            toPocket = source.toPocket
            otherPayer = source.paidByOther ? source.paidByName : nil
            country = source.country
            countryChosenByUser = true
            accountChosenByUser = true
            splits = source.splitList.map {
                SplitDraft(category: $0.category, amountText: NSDecimalNumber(decimal: $0.value).stringValue, note: $0.note ?? "")
            }
            if mode.isEditing {
                date = source.date ?? .now
            } else {
                let start = AppSettings.startDate()
                date = start.date
                rememberedDate = start.remembered ? start.date : nil
            }
        } else {
            currency = baseCurrency
            input = AmountInput(currency: baseCurrency, centsFirst: centsFirst)
            if case .paymentByOther(let target) = mode {
                kind = .transfer
                toAccount = target
                category = target.category
                linkedCategory = target.category
                categoryChosenByUser = target.category != nil
                otherPayer = OtherPayerStore.names(household).first
                if otherPayer == nil { addingOtherPayer = true }
            }
            payer = household.memberList.first { $0.objectID.uriRepresentation().absoluteString == lastPayerURI }
                ?? household.memberList.first
            account = payer?.defaultAccount.flatMap { $0.isArchived ? nil : $0 } ?? spendingAccounts.first
            country = household.home
            let start = AppSettings.startDate()
            date = start.date
            rememberedDate = start.remembered ? start.date : nil
        }
    }

    private func save() {
        guard canSave, let baseAmount else { return }
        // A split transaction's main category is its biggest part.
        let parts = splits.map { (category: $0.category, amount: $0.amount(of: baseAmount), note: $0.note) }
        let category = isSplitting ? parts.max(by: { $0.amount < $1.amount })?.category : category
        guard category != nil || (kind == .transfer && toAccount != nil) else { return }
        let entry: LedgerEntry
        if case .edit(let existing) = mode {
            entry = existing
        } else {
            entry = LedgerEntry(context: context)
            entry.household = household
            entry.sourceRaw = EntrySource.manual.rawValue
        }

        let cleanedPlace = PlaceName.clean(placeText)
        let resolvedPlace: Place?
        if cleanedPlace.isEmpty {
            resolvedPlace = nil
        } else if let place, PlaceName.key(place.displayName) == PlaceName.key(cleanedPlace) {
            resolvedPlace = place
        } else {
            resolvedPlace = PlaceStore.findOrCreate(named: cleanedPlace, in: household, context: context)
        }

        entry.kind = kind
        entry.date = date
        entry.originalAmount = input.value.number
        entry.originalCurrency = currency.rawValue
        entry.baseAmount = baseAmount.number
        entry.category = category
        entry.account = account
        RecentAccounts.remember(account)
        if kind == .transfer { RecentAccounts.remember(toAccount) }
        entry.payer = payer
        entry.place = resolvedPlace
        entry.payee = resolvedPlace?.name
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.note = trimmedNote.isEmpty ? nil : trimmedNote
        entry.tags = NSSet(set: tags)
        if let receiptData { entry.receiptData = receiptData }
        entry.toAccount = kind == .transfer ? (toAccount ?? category.flatMap(linkedAccount(for:))) : nil
        entry.pocket = otherPayer == nil && pocket?.account == account?.balanceAccount ? pocket : nil
        entry.toPocket = kind == .transfer && toPocket?.account == entry.toAccount?.balanceAccount ? toPocket : nil
        entry.countryCode = country
        if let points {
            if points != entry.points { entry.pointsManual = true }
            entry.points = points
        } else if kind == .expense, account?.balanceAccount.collectsPoints == true, !mode.isEditing {
            entry.points = PointsStore.suggested(amount: baseAmount, account: account, member: payer, place: resolvedPlace)
            entry.pointsManual = false
        }
        if let resolvedPlace, resolvedPlace.countryCode == nil || country != household.home {
            resolvedPlace.countryCode = country
        }

        for old in entry.splitList { context.delete(old) }
        if isSplitting {
            for (index, part) in parts.enumerated() {
                let split = EntrySplit(context: context)
                split.amount = part.amount.number
                split.category = part.category
                let trimmed = part.note.trimmingCharacters(in: .whitespacesAndNewlines)
                split.note = trimmed.isEmpty ? nil : trimmed
                split.sortOrder = Int16(index)
                split.entry = entry
            }
        }
        if let otherPayer {
            OtherPayerStore.mark(entry, paidBy: otherPayer)
            entry.points = 0
        } else if entry.paidByOther {
            OtherPayerStore.mark(entry, paidBy: nil)
        }
        AccountStore.splitDebtPayment(entry)

        do {
            try context.save()
            if !mode.isEditing { AppSettings.rememberDate(date) }
            if currency != baseCurrency { AppSettings.noteCurrencyUsed(currency) }
            UserDefaults.standard.set(country, forKey: "editor.lastCountry")
            let household = household
            let context = context
            Task { await LogoService.fillMissing(household, context: context, limit: 3) }
            saveCount += 1
            dismiss()
        } catch {
            context.rollback()
            NotificationCenter.default.post(name: .tideSaveFailed,
                                            object: "Couldn't save this transaction: \(error.localizedDescription)")
        }
    }
}

/// Two rows of swipeable category chips. Long-press to manage categories.
private struct CategoryChips: View {
    var categories: [BudgetCategory]
    @Binding var selection: BudgetCategory?
    var onManage: () -> Void

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 8) {
                            ForEach(rowItems(row), id: \.objectID) { category in
                                chip(category)
                            }
                            if row == 1 {
                                Button(action: onManage) {
                                    Image(systemName: "slider.horizontal.3")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(width: 40, height: 40)
                                        .glassEffect(.regular.interactive(), in: .circle)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Edit categories")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -16)
    }

    /// Splits categories across two rows, keeping the order reading left to right.
    private func rowItems(_ row: Int) -> [BudgetCategory] {
        let half = (categories.count + 1) / 2
        return row == 0 ? Array(categories.prefix(half)) : Array(categories.dropFirst(half))
    }

    private func chip(_ category: BudgetCategory) -> some View {
        let isSelected = selection == category
        return Button {
            withAnimation(.snappy) { selection = category }
        } label: {
            HStack(spacing: 6) {
                SymbolImage(name: category.symbol, size: 15)
                    .foregroundStyle(isSelected ? .white : category.color)
                Text(category.displayName)
                    .foregroundStyle(isSelected ? .white : .primary)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(height: 40)
            .glassEffect(isSelected ? .regular.tint(category.color).interactive() : .regular.interactive(),
                         in: .capsule)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Edit categories…", systemImage: "slider.horizontal.3", action: onManage)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Picks a pocket inside an account, when it has any (0.5.10).
private struct PocketChip: View {
    let account: Account?
    @Binding var selection: Pocket?
    var title: String

    var body: some View {
        let pockets = account?.balanceAccount.pocketList ?? []
        if !pockets.isEmpty {
            Menu {
                Button("No pocket", systemImage: "tray") { selection = nil }
                ForEach(pockets, id: \.objectID) { option in
                    Button(option.displayName, systemImage: option.symbol) { selection = option }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: selection?.symbol ?? "tray")
                        .foregroundStyle(selection?.color ?? .secondary)
                    Text(selection?.displayName ?? title).lineLimit(1)
                }
                .detailChip()
            }
            .accessibilityLabel("\(title) \(selection?.displayName ?? "none")")
        }
    }
}

extension View {
    func detailChip() -> some View {
        font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .glassEffect(.regular.interactive(), in: .capsule)
    }
}

#Preview {
    Color.clear.sheet(isPresented: .constant(true)) {
        EntryEditorView(mode: .new)
            .environment(AppModel(context: PersistenceController.preview.viewContext))
            .environment(\.managedObjectContext, PersistenceController.preview.viewContext)
    }
}

/// One line of a category split while editing. The amount can be typed as
/// a number ("25,50") or a percentage of the total ("30%").
struct SplitDraft: Identifiable, Hashable {
    let id = UUID()
    var category: BudgetCategory?
    var amountText = ""
    var note = ""

    func amount(of total: Decimal) -> Decimal {
        let text = amountText.trimmingCharacters(in: .whitespaces)
        if text.hasSuffix("%"), let percent = AmountParser.parse(String(text.dropLast())) {
            return (total * percent / 100).rounded(scale: 2)
        }
        return AmountParser.parse(text) ?? 0
    }
}
