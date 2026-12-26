import SwiftUI
import TideKit

/// A single transaction: big logo and amount, its details, how much has
/// been spent at that place, and Edit / Duplicate / Delete.
struct EntryDetailView: View {
    @ObservedObject var entry: LedgerEntry
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var editorMode: EntryEditorView.Mode?
    @State private var recurringTarget: RecurringEditorView.Target?
    @State private var confirmingDelete = false
    @State private var pickingCategory = false
    @State private var pickingCountry = false
    @State private var editingExchange = false
    @State private var addingOriginalPrice = false
    @State private var editingCounting = false
    @State private var editingPoints = false
    @State private var pointsText = ""
    @State private var offeringPoints = false
    @State private var tripName: String?
    /// Who added it and who changed it last (shared budgets).
    @State private var byline: String?
    @State private var assigningTrip = false
    @State private var showsReceipt = false
    @State private var addingOtherPayer = false
    @AppStorage(SettingsKey.verifyEnabled) private var verifyEnabled = false

    var body: some View {
        let currency = model.currency
        ScrollView {
            VStack(spacing: 20) {
                header(currency: currency)
                detailsCard
                if verifyEnabled { verifyCard }
                PocketAssignCard(entry: entry)
                if entry.isPending {
                    pendingCard
                }
                if let place = entry.place {
                    placeCard(place, currency: currency)
                }
                recurringCard
                subscriptionCard
                actions
                if let byline {
                    Text(byline)
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .tideBackground(model.snapshot.summary.health)
        .inlineTitle()
        .tideToolbar {
            ToolbarItem(placement: .tideTrailing) {
                Button("Edit") {
                    if entry.isExchange { editingExchange = true } else { editorMode = .edit(entry) }
                }
            }
        }
        .sheet(item: $editorMode) { mode in
            EntryEditorSheet(mode: mode)
                .tideSheetSize(minHeight: 680)
        }
        .addOtherPayer(isPresented: $addingOtherPayer, household: model.household) { name in
            OtherPayerStore.mark(entry, paidBy: name)
            context.saveReporting()
        }
        .sheet(isPresented: $editingExchange) {
            ExchangeEditorView(entry: entry)
                .tideSheetSize()
        }
        .sheet(isPresented: $editingCounting) {
            CountingSheet(entry: entry)
                .tideSheetSize()
        }
        .sheet(isPresented: $addingOriginalPrice) {
            OriginalPriceSheet(entry: entry)
                .tideSheetSize()
        }
        .sheet(isPresented: $assigningTrip) {
            TripAssignSheet(entry: entry)
                .tideSheetSize()
        }
        .tideFullScreenCover(isPresented: $showsReceipt) {
            if let data = entry.receiptData {
                ReceiptPhotoView(data: data) {
                    entry.receiptData = nil
                    context.saveReporting()
                }
            }
        }
        .task(id: model.dataVersion) {
            byline = PartnerActivity.byline(for: entry, household: model.household)
            guard entry.kind == .expense else { return }
            tripName = TripStore.trip(for: entry, household: model.household, context: context)?.name
        }
        .alert("RevPoints", isPresented: $editingPoints) {
            TextField("Points", text: $pointsText).tideKeyboard(.decimal)
            Button("Cancel", role: .cancel) {}
            if let rate = PointsStore.rate(account: entry.account, member: entry.payer, place: entry.place) {
                let calculated = RevPoints.points(for: entry.base, rate: rate)
                Button("Use \(RevPoints.format(calculated))") {
                    entry.points = calculated
                    entry.pointsManual = false
                    context.saveReporting()
                }
            }
            Button("Save") {
                // Text that isn't a number changes nothing; empty clears.
                let isEmpty = pointsText.trimmingCharacters(in: .whitespaces).isEmpty
                let value = RevPoints.parse(pointsText) ?? (isEmpty ? 0 : entry.points)
                if value != entry.points {
                    entry.points = value
                    entry.pointsManual = true
                }
                context.saveReporting()
                if value != 0, let account = entry.account?.balanceAccount, !account.collectsPoints {
                    offeringPoints = true
                }
            }
        } message: {
            if let rate = PointsStore.rate(account: entry.account, member: entry.payer, place: entry.place) {
                Text("\(RevPoints.describe(rate, currencySymbol: model.currency.symbol())) = \(RevPoints.format(RevPoints.points(for: entry.base, rate: rate))) points.")
            }
        }
        .alert("Turn on RevPoints for \(entry.account?.balanceAccount.displayName ?? "this account")?", isPresented: $offeringPoints) {
            Button("Not now", role: .cancel) {}
            Button("Turn on") {
                if let account = entry.account?.balanceAccount {
                    account.collectsPoints = true
                    if (account.pointsPerEuro?.decimalValue ?? 0) == 0 {
                        account.pointsPerEuro = NSDecimalNumber(decimal: PointsStore.defaultRate)
                    }
                    context.saveReporting()
                }
            }
        } message: {
            Text("Its card payments then show RevPoints in Quick Add, and Revolut imports can suggest them. Set its rate in Wealth → account → Edit.")
        }
        .sheet(item: $recurringTarget) { target in
            RecurringEditorView(target: target)
                .tideSheetSize()
        }
        .sheet(isPresented: $pickingCategory) {
            QuickCategoryPicker(entry: entry)
                .tideSheetSize()
        }
        .sheet(isPresented: $pickingCountry) {
            CountryPicker(selection: Binding(
                get: { entry.country },
                set: { code in
                    entry.countryCode = code
                    context.saveReporting()
                }
            ), home: model.household.home)
        }
        .confirmationDialog("Delete this transaction?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                dismiss()
                UndoCenter.shared.delete([entry], named: "Delete Transaction", context: context)
            }
        }
    }

    private func header(currency: CurrencyCode) -> some View {
        VStack(spacing: 10) {
            EntryLogo(entry: entry, size: 80)
                .padding(.top, 8)
            Text(entry.title)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(amountText(currency))
                .font(.tideNumber(44, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(entry.kind == .income ? TidePalette.income : .primary)
            if let received = entry.exchangeReceived {
                Text("→ \(received.formatted())")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(TidePalette.secondaryText)
            } else if entry.isForeign {
                Text(entry.original.formatted())
                    .font(.headline)
                    .foregroundStyle(TidePalette.secondaryText)
            }
            if let date = entry.date {
                Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute()))
                    .font(.subheadline)
                    .foregroundStyle(TidePalette.secondaryText)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var verifyCard: some View {
        GlassCard(padding: 4) {
            HStack(spacing: 12) {
                Image(systemName: entry.verified ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(entry.verified ? TidePalette.income : TidePalette.secondaryText)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verified")
                    if let when = entry.verifiedAt, entry.verified {
                        Text(when.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    } else {
                        Text("Matches the real transaction")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
                Spacer()
                Toggle("Verified", isOn: Binding(get: { entry.verified }, set: { on in
                    entry.setVerified(on)
                    context.saveReporting()
                }))
                .labelsHidden()
            }
            .padding(12)
        }
    }

    private var detailsCard: some View {
        GlassCard(padding: 4) {
            VStack(spacing: 0) {
                PopoverPicker(options: typeOptions) {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.left.arrow.right")
                            .foregroundStyle(TidePalette.secondaryText)
                            .frame(width: 28)
                        Text("Type").foregroundStyle(TidePalette.secondaryText)
                        Spacer()
                        Text(entry.typeTitle)
                        changeIndicator
                    }
                    .padding(12)
                    .contentShape(.rect)
                }

                divider
                if entry.isSplit {
                    splitRows
                } else {
                    Button { pickingCategory = true } label: {
                        HStack(spacing: 12) {
                            IconBadge(systemName: entry.category?.symbol ?? "questionmark", color: entry.category?.color ?? .gray, size: 28)
                            Text("Category").foregroundStyle(TidePalette.secondaryText)
                            Spacer()
                            Text(entry.category?.path ?? "Choose").multilineTextAlignment(.trailing)
                            changeIndicator
                        }
                        .padding(12)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }

                divider
                if let name = entry.paidByName {
                    row(entry.kind == .transfer ? "From" : "Account", value: "\(name)'s money", icon: "gift")
                } else {
                PopoverPicker(options: model.household.accountList.map { account in
                    PickerOption(id: account.objectID.uriRepresentation().absoluteString, title: account.shortLabel,
                                 subtitle: "\(account.kind.title) · \(account.ownerLabel)", systemImage: account.symbol,
                                 color: account.color, isSelected: entry.account == account) {
                        // An exchange stays within one account.
                        if entry.isExchange { entry.toAccount = account }
                        entry.account = account
                        // A pocket belongs to one account.
                        if entry.pocket?.account != account.balanceAccount { entry.pocket = nil }
                        context.saveReporting()
                    }
                }) {
                    HStack(spacing: 12) {
                        Image(systemName: entry.account?.symbol ?? "building.columns")
                            .foregroundStyle(entry.account?.color ?? .secondary)
                            .frame(width: 28)
                        Text(entry.kind == .transfer ? "From" : "Account").foregroundStyle(TidePalette.secondaryText)
                        Spacer()
                        Text(entry.account?.shortLabel ?? "Choose").multilineTextAlignment(.trailing)
                        changeIndicator
                    }
                    .padding(12)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                }

                if entry.kind == .transfer {
                    divider
                    PopoverPicker(options: model.household.accountList.map { account in
                        PickerOption(id: account.objectID.uriRepresentation().absoluteString, title: account.shortLabel,
                                     subtitle: "\(account.kind.title) · \(account.ownerLabel)", systemImage: account.symbol,
                                     color: account.color, isSelected: entry.toAccount == account) {
                            entry.toAccount = account
                            if entry.toPocket?.account != account.balanceAccount { entry.toPocket = nil }
                            AccountStore.splitDebtPayment(entry)
                            context.saveReporting()
                        }
                    }) {
                        HStack(spacing: 12) {
                            Image(systemName: entry.toAccount?.symbol ?? "tray.and.arrow.down")
                                .foregroundStyle(entry.toAccount?.color ?? .secondary)
                                .frame(width: 28)
                            Text("To").foregroundStyle(TidePalette.secondaryText)
                            Spacer()
                            Text(entry.toAccount?.shortLabel ?? "Choose").multilineTextAlignment(.trailing)
                            changeIndicator
                        }
                        .padding(12)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                if entry.kind == .transfer, entry.toAccount != nil {
                    if let interest = entry.interestAmount?.decimalValue, let principal = entry.principalAmount?.decimalValue {
                        divider
                        row("Of which interest", value: model.money(interest).formatted(), icon: "percent")
                        divider
                        row("Paid off", value: model.money(principal).formatted(), icon: "arrow.down.right")
                    }
                }

                divider
                PopoverPicker(options: payerOptions) {
                    HStack(spacing: 12) {
                        if entry.paidByOther {
                            Image(systemName: "gift.fill")
                                .foregroundStyle(TidePalette.accent(for: .calm))
                                .frame(width: 28)
                        } else {
                            MemberAvatar(member: entry.payer, size: 28)
                        }
                        Text(entry.kind == .income ? "Received by" : "Paid by").foregroundStyle(TidePalette.secondaryText)
                        Spacer()
                        Text(entry.paidByName ?? entry.payer?.displayName ?? (entry.kind == .transfer ? "No one" : "Choose"))
                        changeIndicator
                    }
                    .padding(12)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)

                divider
                Button { pickingCountry = true } label: {
                    HStack(spacing: 12) {
                        Text(Country.flag(entry.country))
                            .font(.title3)
                            .frame(width: 28)
                        Text("Country").foregroundStyle(TidePalette.secondaryText)
                        Spacer()
                        Text(Country.name(entry.country))
                        changeIndicator
                    }
                    .padding(12)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)

                if entry.kind == .expense {
                    divider
                    Button { assigningTrip = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "airplane").foregroundStyle(TidePalette.secondaryText).frame(width: 28)
                            Text("Trip").foregroundStyle(TidePalette.secondaryText)
                            Spacer()
                            Text(tripName ?? "None")
                                .foregroundStyle(tripName == nil ? TidePalette.secondaryText : Color.primary)
                                .lineLimit(1)
                            changeIndicator
                        }
                        .padding(12)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                if entry.paidByOther {
                    divider
                    Text(entry.paidByOtherNote)
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                } else if entry.kind != .transfer {
                    divider
                    Button { editingCounting = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "chart.pie").foregroundStyle(TidePalette.secondaryText).frame(width: 28)
                            Text("Counts in budgets").foregroundStyle(TidePalette.secondaryText)
                            Spacer()
                            Text(EntryCountingLabel.text(for: entry, currency: model.currency) ?? "Fully")
                            changeIndicator
                        }
                        .padding(12)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                if !entry.isExchange, entry.kind != .transfer, entry.isAbroad || entry.isForeign {
                    divider
                    Button { addingOriginalPrice = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "banknote").foregroundStyle(TidePalette.secondaryText).frame(width: 28)
                            Text("Original price").foregroundStyle(TidePalette.secondaryText)
                            Spacer()
                            Text(entry.isForeign ? entry.original.formatted() : "Add")
                                .foregroundStyle(entry.isForeign ? Color.primary : TidePalette.accent(for: .calm))
                            changeIndicator
                        }
                        .padding(12)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                if entry.isForeign, let rate = exchangeRate {
                    divider
                    row("Exchange rate", value: rate, icon: "globe")
                }
                if entry.points != 0 || entry.kind == .expense {
                    divider
                    Button {
                        pointsText = entry.points == 0 ? "" : RevPoints.editText(entry.points)
                        editingPoints = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkle").foregroundStyle(TidePalette.secondaryText).frame(width: 28)
                            Text("RevPoints").foregroundStyle(TidePalette.secondaryText)
                            Spacer()
                            Text(entry.points == 0 ? "Add" : RevPoints.format(entry.points))
                                .foregroundStyle(entry.points == 0 ? TidePalette.accent(for: .calm) : Color.primary)
                            changeIndicator
                        }
                        .padding(12)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                if entry.receiptData != nil {
                    divider
                    Button { showsReceipt = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.text.fill").foregroundStyle(TidePalette.secondaryText).frame(width: 28)
                            Text("Receipt").foregroundStyle(TidePalette.secondaryText)
                            Spacer()
                            Text("View")
                            changeIndicator
                        }
                        .padding(12)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                if !entry.tagList.isEmpty {
                    divider
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "tag").foregroundStyle(TidePalette.secondaryText).frame(width: 28)
                        ChipFlow(spacing: 6, lineSpacing: 6) {
                            ForEach(entry.tagList, id: \.objectID) { tag in
                                HStack(spacing: 5) {
                                    Circle().fill(tag.color).frame(width: 7, height: 7)
                                    Text(tag.displayName)
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(tag.color.opacity(0.15), in: .capsule)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                if let note = entry.note, !note.isEmpty {
                    divider
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Note", systemImage: "text.alignleft")
                            .foregroundStyle(TidePalette.secondaryText)
                        Text(note)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
            }
            .font(.subheadline)
        }
    }

    /// The parts of a split transaction, with a stacked bar.
    private var splitRows: some View {
        let parts = entry.splitList
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Split · \(parts.count) categories", systemImage: "square.split.2x1")
                    .foregroundStyle(TidePalette.secondaryText)
                Spacer()
            }
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.objectID) { part in
                        let share = entry.base > 0 ? (part.value / entry.base).doubleValue : 0
                        Capsule()
                            .fill(part.category?.color ?? .gray)
                            .frame(width: max(4, proxy.size.width * share - 2))
                    }
                }
            }
            .frame(height: 8)
            ForEach(parts, id: \.objectID) { part in
                HStack(spacing: 10) {
                    IconBadge(systemName: part.category?.symbol ?? "questionmark", color: part.category?.color ?? .gray, size: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(part.category?.path ?? "No category")
                        if let note = part.note, !note.isEmpty {
                            Text(note).font(.caption).foregroundStyle(TidePalette.secondaryText)
                        }
                    }
                    Spacer()
                    Text(model.money(part.value).formatted())
                        .monospacedDigit()
                }
            }
        }
        .padding(12)
    }

    private var changeIndicator: some View {
        Image(systemName: "chevron.up.chevron.down")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private func placeCard(_ place: Place, currency: CurrencyCode) -> some View {
        let isIncome = entry.kind == .income
        let stats = PlaceStore.stats(for: place, kind: isIncome ? .income : .expense, period: .year)
        let visits = isIncome
            ? (stats.visits == 1 ? "1 payment" : "\(stats.visits) payments")
            : (stats.visits == 1 ? "1 visit" : "\(stats.visits) visits")
        let headline = isIncome
            ? "\(Money(stats.total, currency).formatted(cents: false, signed: true)) \(PlaceStore.incomeWord(for: place)) this year"
            : "\(Money(stats.total, currency).formatted(cents: false)) spent here this year"
        return NavigationLink {
            PlaceDetailView(place: place)
        } label: {
            HStack(spacing: 12) {
                PlaceLogo(place: place, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline)
                        .font(.subheadline.weight(.semibold))
                    Text(visits)
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .contentShape(.rect(cornerRadius: 24))
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
    }

    private var pendingCard: some View {
        GlassCard(padding: 14, tint: TidePalette.accent(for: .watch)) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Waiting for you to confirm")
                        .font(.subheadline.weight(.semibold))
                    Text("Change the amount with Edit if it differs this time.")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                Spacer()
                Button("Confirm") { RecurringStore.confirm(entry, context: context) }
                    .buttonStyle(.glassProminent)
            }
        }
    }

    @ViewBuilder
    private var recurringCard: some View {
        if let rule = entry.recurringRule {
            Button {
                recurringTarget = .edit(rule)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "repeat")
                        .font(.headline)
                        .foregroundStyle(TidePalette.secondaryText)
                        .frame(width: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Repeats · \(rule.displayName)")
                            .font(.subheadline.weight(.semibold))
                        Text([rule.scheduleTitle, rule.upcomingDate.map { "next \($0.formatted(.dateTime.day().month(.abbreviated)))" }]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(14)
                .contentShape(.rect(cornerRadius: 24))
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
            }
            .buttonStyle(.plain)
        }
    }

    /// The subscription this charge belongs to, or "Make subscription".
    @ViewBuilder
    private var subscriptionCard: some View {
        if let subscription = entry.subscription {
            NavigationLink {
                SubscriptionDetailView(subscription: subscription)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "repeat.circle")
                        .font(.headline)
                        .foregroundStyle(TidePalette.secondaryText)
                        .frame(width: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Subscription · \(subscription.displayName)")
                            .font(.subheadline.weight(.semibold))
                        Text(SubscriptionStore.chargedAfterCancelling(entry) ? "Charged after cancelling" : SubscriptionText.status(subscription))
                            .font(.caption)
                            .foregroundStyle(SubscriptionStore.chargedAfterCancelling(entry) ? TidePalette.accent(for: .watch) : TidePalette.secondaryText)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(14)
                .contentShape(.rect(cornerRadius: 24))
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
            }
            .buttonStyle(.plain)
        } else if entry.kind == .expense, entry.place != nil, entry.recurringRule == nil {
            Button {
                SubscriptionStore.create(from: entry, household: model.household, context: context)
            } label: {
                Label("Make subscription", systemImage: "repeat.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
        }
    }

    private var actions: some View {
        GlassEffectContainer(spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                if entry.recurringRule == nil {
                    QuickActionButton(title: "Repeat", systemImage: "repeat") {
                        recurringTarget = .from(entry)
                    }
                }
                QuickActionButton(title: "Duplicate", systemImage: "plus.square.on.square") {
                    editorMode = .duplicate(entry)
                }
                QuickActionButton(title: "Delete", systemImage: "trash", tint: .red, role: .destructive) {
                    confirmingDelete = true
                }
            }
            .padding(.top, 4)
        }
    }

    private var divider: some View {
        Divider().padding(.leading, 52)
    }

    private func row(_ title: String, value: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(TidePalette.secondaryText)
                .frame(width: 28)
            Text(title).foregroundStyle(TidePalette.secondaryText)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .padding(12)
    }

    /// The people, plus "No one" for transfers (money moved from the account itself).
    private var payerOptions: [PickerOption] {
        var options = model.household.memberList.map { member in
            PickerOption(id: member.objectID.uriRepresentation().absoluteString, title: member.displayName,
                         systemImage: "person.crop.circle.fill", color: member.color,
                         isSelected: !entry.paidByOther && entry.payer == member) {
                OtherPayerStore.mark(entry, paidBy: nil)
                entry.payer = member
                context.saveReporting()
            }
        }
        if entry.kind == .transfer {
            options.append(PickerOption(id: "none", title: "No one (from the account)", systemImage: "building.columns",
                                        isSelected: !entry.paidByOther && entry.payer == nil) {
                OtherPayerStore.mark(entry, paidBy: nil)
                entry.payer = nil
                context.saveReporting()
            })
        }
        options += OtherPayerOptions.options(household: model.household, selected: entry.paidByOther ? entry.otherPayer : nil,
                                             onAdd: { addingOtherPayer = true }) { name in
            OtherPayerStore.mark(entry, paidBy: name)
            context.saveReporting()
        }
        return options
    }

    private var typeOptions: [PickerOption] {
        let current = entry.typeTitle
        var options = [EntryKind.expense, .income, .transfer].map { kind in
            PickerOption(id: kind.rawValue, title: kind.title, systemImage: kind == .expense ? "arrow.up.right" : kind == .income ? "arrow.down.left" : "arrow.left.arrow.right",
                         isSelected: current == kind.title) {
                ExchangeStore.setKind(kind, for: entry)
                context.saveReporting()
                if kind == .transfer, entry.toAccount == nil { editorMode = .edit(entry) }
            }
        }
        options.append(PickerOption(id: "exchange", title: "Exchange", subtitle: "Between currencies", systemImage: "dollarsign.arrow.circlepath",
                                    isSelected: entry.isExchange) {
            editingExchange = true
        })
        return options
    }

    private func amountText(_ currency: CurrencyCode) -> String {
        if entry.isExchange { return entry.original.formatted() }
        let money = Money(entry.base, currency)
        switch entry.kind {
        case .income: return money.formatted(signed: true)
        case .expense: return (-money).formatted(signed: true)
        case .transfer: return money.formatted()
        }
    }

    private var exchangeRate: String? {
        let base = Money(entry.base, entry.household?.currency ?? .eur)
        guard let rate = ExchangeRate.implied(original: entry.original, converted: base) else { return nil }
        return "1 \(rate.from.rawValue) = \(rate.rate.rounded(scale: 4).formatted()) \(rate.to.rawValue)"
    }
}

/// Changes a transaction's category in one tap.
private struct QuickCategoryPicker: View {
    @ObservedObject var entry: LedgerEntry
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TideList {
                ForEach(entry.kind.categoryKinds) { kind in
                    Section(kind.title) {
                        ForEach(model.household.pickableCategories([kind]), id: \.objectID) { category in
                            Button {
                                // Close first, then change: saving recalculates the month.
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                    entry.category = category
                                    context.saveReporting()
                                }
                            } label: {
                                HStack {
                                    CategoryRow(category: category, detail: category.parent?.displayName)
                                    Spacer()
                                    if entry.category == category {
                                        Image(systemName: "checkmark").foregroundStyle(.tint)
                                    }
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Category")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }
}
