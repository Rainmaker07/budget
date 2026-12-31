import SwiftUI
import TideKit

enum AmountParser {
    /// Parses "1.234,56", "1,234.56", "1234.5", "12,5" or "€ 40".
    /// The last "." or "," is the decimal point when 1–2 digits follow it;
    /// with 3 digits after it it's a thousands separator ("1.234" = 1234).
    /// `precise` is for prices and quantities: a single separator is always
    /// the decimal point ("103.375" stays 103.375).
    static func parse(_ text: String, precise: Bool = false) -> Decimal? {
        let kept = text.filter { $0.isNumber || $0 == "," || $0 == "." }
        guard !kept.isEmpty else { return nil }
        var normalized = kept.filter(\.isNumber)
        if let last = kept.lastIndex(where: { $0 == "," || $0 == "." }) {
            let tail = kept[kept.index(after: last)...].filter(\.isNumber)
            let separators = kept.filter { $0 == "," || $0 == "." }
            // One separator, or a different one after the grouping ones.
            let pointsOff = precise && !tail.isEmpty
                && (separators.count == 1 || Set(separators).count == 2)
            if (1...2).contains(tail.count) || pointsOff {
                let whole = kept[..<last].filter(\.isNumber)
                normalized = (whole.isEmpty ? "0" : String(whole)) + "." + tail
            }
        }
        guard let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")), value >= 0 else { return nil }
        return value
    }

    /// Like `parse`, keeping a leading minus (an overdrawn balance).
    static func signed(_ text: String, precise: Bool = false) -> Decimal? {
        guard let value = parse(text, precise: precise) else { return nil }
        let first = text.first { $0.isNumber || $0 == "-" || $0 == "−" }
        return first == "-" || first == "−" ? -value : value
    }

    static func string(_ value: Decimal) -> String {
        value == 0 ? "" : NSDecimalNumber(decimal: value).stringValue
    }
}

/// A text field for an amount with the currency symbol in front.
struct AmountTextField: View {
    var title: String
    @Binding var value: Decimal
    var currency: CurrencyCode
    /// Put the cursor here (keyboard up) when the field appears.
    var focusOnAppear = false
    /// A balance that can be below zero: the keyboard has a minus key.
    var allowsNegative = false
    /// A price with more than two decimals.
    var precise = false

    @State private var text = ""
    /// The text the field was filled with: it isn't read back, so opening a
    /// form never changes the value.
    @State private var filled: String?
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            if !currency.symbolTrails() {
                Text(currency.symbol())
                    .foregroundStyle(TidePalette.secondaryText)
            }
            TextField("0", text: $text)
                .tideKeyboard(allowsNegative ? .numbersAndPunctuation : .decimal)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(maxWidth: 140)
                .focused($focused)
                .onChange(of: text) {
                    guard text != filled else { return }
                    filled = nil
                    value = AmountParser.signed(text, precise: precise) ?? 0
                }
            if currency.symbolTrails() {
                Text(currency.symbol())
                    .foregroundStyle(TidePalette.secondaryText)
            }
        }
        .onAppear {
            fill()
            if focusOnAppear { focused = true }
        }
        .onChange(of: value) {
            // Set from outside (a button, or a form that loaded): show it.
            // Filled text is read precisely: it's the exact value.
            let shown = AmountParser.signed(text, precise: precise || text == filled) ?? 0
            if value != shown { fill() }
        }
    }

    private func fill() {
        let string = AmountParser.string(value)
        filled = string
        text = string
    }
}
