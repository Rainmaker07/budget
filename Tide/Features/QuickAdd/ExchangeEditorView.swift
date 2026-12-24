import CoreData
import SwiftUI
import TideKit

/// Turning a transaction into a currency exchange (or creating one), and
/// changing a transaction's type.
@MainActor
enum ExchangeStore {
    /// What an existing transaction most likely was, as an exchange: money
    /// received in a foreign currency was bought with home currency; money
    /// paid in a foreign currency was sold for home currency.
    static func suggestion(for entry: LedgerEntry) -> (from: Money, to: Money) {
        let home = entry.household?.currency ?? .eur
        let base = Money(entry.base, home)
        if let received = entry.exchangeReceived { return (entry.original, received) }
        guard entry.isForeign else { return (base, Money(0, home)) }
        return entry.kind == .expense ? (entry.original, base) : (base, entry.original)
    }

    /// The value of `from` in the household currency.
    static func baseValue(from: Money, to: Money, home: CurrencyCode, on date: Date) -> Decimal? {
        if from.currency == home { return from.amount }
        if to.currency == home, to.amount > 0 { return to.amount }
        if let rate = ExchangeService.rate(from: from.currency, to: home, on: date) {
            return rate.convert(from).amount
        }
        return nil
    }

    /// Makes `entry` an exchange within its account.
    static func makeExchange(_ entry: LedgerEntry, from: Money, to: Money, value: Decimal? = nil) {
        let home = entry.household?.currency ?? .eur
        entry.kind = .transfer
        entry.toAccount = entry.account
        entry.originalAmount = from.amount.number
        entry.originalCurrency = from.currency.rawValue
        // Imports without a known rate keep 1:1; "Check my data" lists them.
        entry.baseAmount = (value ?? baseValue(from: from, to: to, home: home, on: entry.date ?? .now) ?? from.amount).number
        entry.toPocket = nil
        entry.exchangeAmount = to.amount.number
        entry.exchangeCurrency = to.currency.rawValue
        entry.category = nil
        entry.place = nil
        entry.principalAmount = nil
        entry.interestAmount = nil
        for split in entry.splitList { entry.managedObjectContext?.delete(split) }
    }

    /// Back to an expense or income (or a plain transfer).
    static func setKind(_ kind: EntryKind, for entry: LedgerEntry) {
        if entry.isExchange {
            entry.exchangeAmount = nil
            entry.exchangeCurrency = nil
            entry.toAccount = nil
        }
        entry.kind = kind
        if kind != .transfer {
            entry.toAccount = nil
            entry.toPocket = nil
            entry.principalAmount = nil
            entry.interestAmount = nil
        }
        // Parts in categories of the other type can't stay.
        if entry.splitList.contains(where: { $0.category.map { !kind.categoryKinds.contains($0.kind) } ?? false }) {
            for split in entry.splitList { entry.managedObjectContext?.delete(split) }
        }
        if let category = entry.category, !kind.categoryKinds.contains(category.kind) {
            entry.category = entry.place.flatMap { PlaceStore.usualCategory(for: $0, kind: kind) }
        }
    }
}

/// A transaction shown in a sheet.
struct ExchangeTarget: Identifiable {
    let entry: LedgerEntry
    var id: NSManagedObjectID { entry.objectID }
}

/// ECB rates for exchanges whose other side isn't known.
@MainActor
enum ExchangeService {
    static func rate(from: CurrencyCode, to: CurrencyCode, on date: Date) -> ExchangeRate? {
        ExchangeRateService.shared.rates?.rate(from: from, to: to, on: date)
    }
}

/// From amount and currency, to amount and currency, account and date.
struct ExchangeEditorView: View {
    /// The transaction to turn into (or edit as) an exchange; nil for a new one.
    var entry: LedgerEntry?
    /// Fills in a new exchange (Duplicate).
    var template: LedgerEntry?
    var onSaved: () -> Void = {}

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var fromAmount: Decimal = 0
    @State private var fromCurrency: CurrencyCode = .eur
    @State private var toAmount: Decimal = 0
    @State private var toCurrency: CurrencyCode = .usd
    @State private var account: Account?
    @State private var date = Date.now
    @State private var picking: Side?
    @State private var loaded = false
    /// The worth in your main currency, when no rate is known.
    @State private var homeValue: Decimal = 0

    private enum Side: String, Identifiable {
        case from, to
        var id: String { rawValue }
    }

    /// Neither side is your main currency and there's no rate for the day.
    private var needsValue: Bool {
        fromCurrency != model.currency && toCurrency != model.currency
            && ExchangeService.rate(from: fromCurrency, to: model.currency, on: date) == nil
    }

    var body: some View {
        NavigationStack {
            TideForm {
                Section("You exchanged") {
                    amountRow(amount: $fromAmount, currency: fromCurrency, side: .from)
                }
                Section("You got") {
                    amountRow(amount: $toAmount, currency: toCurrency, side: .to)
                    if let rate = ExchangeRate.implied(original: Money(fromAmount, fromCurrency), converted: Money(toAmount, toCurrency)) {
                        LabeledContent("Rate", value: "1 \(rate.from.rawValue) = \(rate.rate.rounded(scale: 4).formatted()) \(rate.to.rawValue)")
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    if toAmount == 0 {
                        Button("Use the ECB rate", systemImage: "globe.europe.africa") {
                            if let rate = ExchangeService.rate(from: fromCurrency, to: toCurrency, on: date) {
                                toAmount = rate.convert(Money(fromAmount, fromCurrency)).amount
                            }
                        }
                        .disabled(fromAmount == 0 || ExchangeService.rate(from: fromCurrency, to: toCurrency, on: date) == nil)
                    }
                }
                if needsValue {
                    Section {
                        AmountTextField(title: "Worth", value: $homeValue, currency: model.currency)
                    } footer: {
                        Text("Tides has no exchange rate for that date. Enter what it was worth.")
                    }
                }
                Section {
                    Picker("Account", selection: $account) {
                        Text("Choose").tag(Account?.none)
                        ForEach(model.household.accountList.filter(\.kind.hasOwnBalance), id: \.objectID) { option in
                            Text(option.shortLabel).tag(Optional(option))
                        }
                    }
                    DatePicker("Date", selection: $date)
                } footer: {
                    Text("An exchange moves money between currency pockets of the same account. It doesn't count as spending or income.")
                }
            }
            .navigationTitle(entry == nil ? "New exchange" : "Exchange")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save)
                        .disabled(fromAmount <= 0 || toAmount <= 0 || fromCurrency == toCurrency || account == nil
                                  || (needsValue && homeValue <= 0))
                }
            }
            .sheet(item: $picking) { side in
                CurrencyPicker(selection: Binding(
                    get: { side == .from ? fromCurrency : toCurrency },
                    set: { if side == .from { fromCurrency = $0 } else { toCurrency = $0 } }
                ))
            }
            .onAppear(perform: load)
        }
    }

    private func amountRow(amount: Binding<Decimal>, currency: CurrencyCode, side: Side) -> some View {
        HStack {
            AmountTextField(title: "Amount", value: amount, currency: currency)
            Button(currency.rawValue) { picking = side }
                .buttonStyle(.glass)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let home = model.currency
        fromCurrency = home
        toCurrency = home == .usd ? .eur : .usd
        account = model.household.accountList.first { $0.kind == .current }
        guard let entry = entry ?? template else { return }
        let suggestion = ExchangeStore.suggestion(for: entry)
        fromAmount = suggestion.from.amount
        fromCurrency = suggestion.from.currency
        toAmount = suggestion.to.amount
        if suggestion.to.currency != suggestion.from.currency { toCurrency = suggestion.to.currency }
        account = entry.account?.balanceAccount ?? account
        date = entry.date ?? .now
        homeValue = entry.base
    }

    private func save() {
        let target = entry ?? {
            let new = LedgerEntry(context: context)
            new.household = model.household
            new.payer = template?.payer ?? account?.owner ?? model.household.memberList.first
            new.sourceRaw = EntrySource.manual.rawValue
            return new
        }()
        target.account = account
        target.date = date
        ExchangeStore.makeExchange(target, from: Money(fromAmount, fromCurrency), to: Money(toAmount, toCurrency),
                                   value: needsValue ? homeValue : nil)
        context.saveReporting()
        onSaved()
        dismiss()
    }
}
