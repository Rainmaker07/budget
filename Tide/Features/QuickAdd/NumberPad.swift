import SwiftUI
import TideKit

/// A glass number pad. Uses the locale's decimal separator.
struct NumberPad: View {
    /// Without a decimal key (cents-first entry) that key types "00" instead.
    var showsSeparator = true
    var onKey: (AmountInput.Key) -> Void

    private let rows: [[AmountInput.Key]] = [
        [.digit(1), .digit(2), .digit(3)],
        [.digit(4), .digit(5), .digit(6)],
        [.digit(7), .digit(8), .digit(9)],
        [.separator, .digit(0), .delete],
    ]

    @State private var taps = 0

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                ForEach(rows.indices, id: \.self) { row in
                    HStack(spacing: 8) {
                        ForEach(rows[row], id: \.self) { key in
                            Button {
                                taps += 1
                                if key == .separator, !showsSeparator {
                                    onKey(.digit(0))
                                    onKey(.digit(0))
                                } else {
                                    onKey(key)
                                }
                            } label: {
                                label(for: key)
                                    .font(.tideNumber(26, weight: .medium))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 48)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
                            .accessibilityLabel(accessibilityLabel(for: key))
                        }
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: taps)
    }

    @ViewBuilder
    private func label(for key: AmountInput.Key) -> some View {
        switch key {
        case .digit(let digit):
            Text("\(digit)")
        case .separator:
            Text(showsSeparator ? (Locale.current.decimalSeparator ?? ".") : "00")
        case .delete:
            Image(systemName: "delete.left")
                .font(.title3.weight(.medium))
        }
    }

    private func accessibilityLabel(for key: AmountInput.Key) -> String {
        switch key {
        case .digit(let digit): "\(digit)"
        case .separator: showsSeparator ? "Decimal point" : "Double zero"
        case .delete: "Delete"
        }
    }
}

extension View {
    /// Lets a keyboard type into `input` while `active` (the number pad is
    /// showing): digits, the decimal separator (. or ,), Delete (⌫ and ⌦),
    /// and Return, which calls `onReturn`.
    /// Changing `focusRequest` puts the keyboard focus back on the amount
    /// (the Mac, where the amount is typed and there's no number pad).
    func amountKeys(_ input: Binding<AmountInput>, active: Bool, focusRequest: Int = 0,
                    onReturn: (() -> Void)? = nil) -> some View {
        modifier(AmountKeys(input: input, active: active, focusRequest: focusRequest, onReturn: onReturn))
    }
}

private struct AmountKeys: ViewModifier {
    @Binding var input: AmountInput
    var active: Bool
    var focusRequest: Int
    var onReturn: (() -> Void)?
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable(active)
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { press in typed(press) }
            .onAppear { if active { DispatchQueue.main.async { focused = true } } }
            .onChange(of: active) { DispatchQueue.main.async { focused = active } }
            .onChange(of: focusRequest) { if active { DispatchQueue.main.async { focused = true } } }
    }

    private func typed(_ press: KeyPress) -> KeyPress.Result {
        guard active else { return .ignored }
        switch press.key {
        case .delete, .deleteForward:
            input.press(.delete)
            return .handled
        case .return:
            guard let onReturn else { return .ignored }
            onReturn()
            return .handled
        default:
            break
        }
        guard press.modifiers.subtracting(.shift).isEmpty, !press.characters.isEmpty else { return .ignored }
        var keys: [AmountInput.Key] = []
        for character in press.characters {
            if character.isASCII, let digit = character.wholeNumberValue {
                keys.append(.digit(digit))
            } else if character == "." || character == "," {
                if input.showsSeparatorKey { keys.append(.separator) }
            } else {
                return .ignored
            }
        }
        for key in keys { input.press(key) }
        return .handled
    }
}
