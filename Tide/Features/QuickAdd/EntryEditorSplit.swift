import SwiftUI
import TideKit

/// Splitting a transaction across categories.
extension EntryEditorView {
    var splitEditor: some View {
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
                        withTideAnimation(.snappy) { endSplit() }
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

    func startSplit() {
        hidePad()
        withTideAnimation(.snappy) {
            splits = [SplitDraft(category: category, amountText: NSDecimalNumber(decimal: baseAmount ?? 0).stringValue), SplitDraft()]
        }
    }

    func endSplit() {
        if category == nil { category = splits.first?.category }
        splits = []
    }

    func splitEvenly() {
        let total = baseAmount ?? 0
        guard !splits.isEmpty else { return }
        let each = (total / Decimal(splits.count)).rounded(scale: 2, mode: .down)
        for index in splits.indices {
            let amount = index == splits.count - 1 ? total - each * Decimal(splits.count - 1) : each
            splits[index].amountText = NSDecimalNumber(decimal: amount).stringValue
        }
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
