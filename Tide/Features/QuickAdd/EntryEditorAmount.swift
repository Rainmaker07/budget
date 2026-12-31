import SwiftUI
import TideKit

/// The amount, its currency and what the bank charged; and the bar at the
/// bottom with the number pad and the Add button.
extension EntryEditorView {
    var amountDisplay: some View {
        VStack(spacing: 8) {
            Button {
                focusedField = nil
                #if os(macOS)
                amountFocusRequest += 1
                #else
                withTideAnimation(.snappy) { showsPad.toggle() }
                #endif
            } label: {
                VStack(spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if !currency.symbolTrails() {
                            Text(currency.symbol())
                                .font(.tideNumber(28, weight: .semibold))
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                        Text(input.displayText())
                            .font(.tideNumber(54, weight: .bold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .tideAnimation(.snappy(duration: 0.2), value: input)
                            .foregroundStyle(input.isEmpty ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.4)
                        if currency.symbolTrails() {
                            Text(currency.symbol())
                                .font(.tideNumber(28, weight: .semibold))
                                .foregroundStyle(TidePalette.secondaryText)
                        }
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

    var foreignCharge: some View {
        GlassCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Charged by your bank", systemImage: "building.columns")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    HStack(spacing: 2) {
                        if !baseCurrency.symbolTrails() {
                            Text(baseCurrency.symbol())
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                        TextField(Decimal(0).formatted(.number.precision(.fractionLength(2))), text: $chargedText)
                            .tideKeyboard(.decimal)
                            .multilineTextAlignment(.trailing)
                            .focused($focusedField, equals: .charged)
                            .frame(maxWidth: 110)
                        if baseCurrency.symbolTrails() {
                            Text(baseCurrency.symbol())
                                .foregroundStyle(TidePalette.secondaryText)
                        }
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

    var rateHint: String {
        guard input.value > 0, let charged = chargedAmount,
              let rate = ExchangeRate.implied(original: Money(input.value, currency), converted: Money(charged, baseCurrency))
        else {
            return "Enter the \(baseCurrency.rawValue) amount from your statement (or use the ECB rate). Budgets and reports use it."
        }
        return "1 \(currency.rawValue) = \(rate.rate.rounded(scale: 4).formatted()) \(baseCurrency.rawValue)"
    }

    // MARK: Bottom bar

    @ViewBuilder
    var bottomBar: some View {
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

    var saveTitle: String {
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

    var macOSOnly: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    func hidePad() {
        guard showsPad else { return }
        withTideAnimation(.snappy) { showsPad = false }
    }
}
