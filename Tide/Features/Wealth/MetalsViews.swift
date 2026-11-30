import Charts
import CoreData
import SwiftUI
import TideKit

/// A precious metals account: total value, gain, price per metal, items.
struct MetalsSection: View {
    @ObservedObject var account: Account
    @Environment(AppModel.self) private var model
    @State private var market = MarketData.shared
    @State private var editing: ObjectRef<Holding>?

    var body: some View {
        let items = account.holdingList.filter { $0.isMetal && !$0.position.isClosed }
        let value = items.reduce(Decimal(0)) { $0 + InvestmentStore.value(of: $1) }
        let paid = items.reduce(Decimal(0)) { $0 + $1.position.costBasis }
        let paidKnown = items.allSatisfy { $0.position.costBasis > 0 }
        let currency = account.currency

        VStack(alignment: .leading, spacing: 16) {
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        stat("Worth now", Money(value, currency).formatted(cents: false))
                        if paid > 0 {
                            stat(paidKnown ? "Gain" : "Gain (where known)",
                                 Money(gain(items), currency).formatted(cents: false, signed: true),
                                 color: gain(items) >= 0 ? TidePalette.income : TidePalette.accent(for: .over))
                        }
                    }
                    ForEach(Metal.allCases.filter { metal in items.contains { $0.metal == metal } }) { metal in
                        let group = items.filter { $0.metal == metal }
                        let grams = group.reduce(Decimal(0)) { $0 + $1.pureGrams }
                        HStack {
                            Text(metal.title).font(.subheadline.weight(.semibold))
                            Text("\(grams.rounded(scale: 2).formatted()) g pure").font(.caption).foregroundStyle(TidePalette.secondaryText)
                            Spacer()
                            if let price = group.first.flatMap({ InvestmentStore.pricePerGram(of: $0) }) {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text("\(Money(price, currency).formatted())/g").font(.subheadline).monospacedDigit()
                                    Text(priceTime(group))
                                        .font(.caption2).foregroundStyle(TidePalette.secondaryText)
                                }
                            } else {
                                Text("No price yet").font(.caption).foregroundStyle(TidePalette.accent(for: .watch))
                            }
                        }
                    }
                    if let error = market.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(TidePalette.accent(for: .watch))
                    }
                    Text("Prices update after Xetra opens (9:00) and closes (17:30), the first time Tide is open after each.")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
            }

            ForEach(Metal.allCases.filter { metal in items.contains { $0.metal == metal && $0.priceList.count > 1 } }) { metal in
                if let holding = items.first(where: { $0.metal == metal }) {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(metal.title) per gram").font(.headline)
                            Chart(Array(holding.priceList.suffix(120)), id: \.objectID) { point in
                                LineMark(x: .value("Day", ISO8601DateFormatter.day.date(from: point.dayID ?? "") ?? .now),
                                         y: .value("Price", point.close?.decimalValue.doubleValue ?? 0))
                                    .foregroundStyle(metal == .gold ? Color.yellow : Color.gray)
                                    .interpolationMethod(.catmullRom)
                            }
                            .chartYScale(domain: .automatic(includesZero: false))
                            .frame(height: 140)
                        }
                    }
                }
            }

            SectionHeader(title: "Items", detail: "\(items.count)")
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    if items.isEmpty {
                        Text("No items yet. Add a coin or bar from the ⋯ menu.")
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.secondaryText)
                            .padding(14)
                    }
                    ForEach(items, id: \.objectID) { item in
                        Button {
                            editing = ObjectRef(object: item)
                        } label: {
                            MetalItemRow(item: item, currency: currency)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .sheet(item: $editing) { ref in
            MetalItemEditor(account: account, item: ref.object)
        }
    }

    private func itemsValue(_ items: [Holding]) -> Decimal {
        items.reduce(Decimal(0)) { $0 + InvestmentStore.value(of: $1) }
    }

    /// Gain on the items whose purchase price is known.
    private func gain(_ items: [Holding]) -> Decimal {
        let known = items.filter { $0.position.costBasis > 0 }
        return itemsValue(known) - known.reduce(Decimal(0)) { $0 + $1.position.costBasis }
    }

    private func priceTime(_ group: [Holding]) -> String {
        guard let time = group.compactMap(\.lastPriceAt).max() else { return "" }
        let manual = group.contains(where: \.manualPrice) ? " · manual" : ""
        return time.formatted(.dateTime.weekday(.abbreviated).hour().minute()) + manual
    }

    private func stat(_ title: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
            Text(value).font(.tideNumber(22, weight: .bold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MetalItemRow: View {
    @ObservedObject var item: Holding
    var currency: CurrencyCode

    var body: some View {
        let value = InvestmentStore.value(of: item)
        let cost = item.position.costBasis
        HStack(spacing: 12) {
            Image(systemName: "square.stack.3d.up.fill")
                .foregroundStyle(item.metal == .gold ? Color.yellow : Color.gray)
                .frame(width: 44, height: 44)
                .background((item.metal == .gold ? Color.yellow : Color.gray).opacity(0.18), in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(TidePalette.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 3) {
                Text(Money(value, currency).formatted()).font(.subheadline.weight(.semibold)).monospacedDigit()
                if cost > 0 {
                    Text(Money(value - cost, currency).formatted(signed: true))
                        .font(.caption)
                        .foregroundStyle(value >= cost ? TidePalette.income : TidePalette.accent(for: .over))
                }
            }
        }
        .contentShape(.rect)
    }

    private var detail: String {
        let pieces = item.position.quantity
        let grams = item.unitGrams?.decimalValue ?? 0
        let fineness = (item.fineness?.decimalValue ?? 0) > 0 ? item.fineness!.decimalValue : Decimal(string: "0.9999")!
        return "\(pieces.formatted()) × \(grams.rounded(scale: 2).formatted()) g · \((fineness * 1000).rounded(scale: 1).formatted()) · \(item.pureGrams.rounded(scale: 2).formatted()) g pure"
    }
}

/// Adds or edits a coin or bar.
struct MetalItemEditor: View {
    @ObservedObject var account: Account
    var item: Holding?

    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var metal: Metal = .gold
    @State private var weight: Decimal = 1
    @State private var unit: Metal.Unit = .troyOunce
    @State private var pieces: Decimal = 1
    @State private var fineness: Decimal = Decimal(string: "0.9999")!
    @State private var boughtFor: Decimal = 0
    @State private var date = Date.now
    @State private var confirmingDelete = false
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    TextField("Name (e.g. Krugerrand, 100 g bar)", text: $name)
                    Picker("Metal", selection: $metal) {
                        ForEach(Metal.allCases) { Text($0.title).tag($0) }
                    }
                }
                Section {
                    HStack {
                        Text("Weight of one")
                        Spacer()
                        TextField("1", value: $weight, format: .number.precision(.fractionLength(0...3)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 90)
                        Picker("Unit", selection: $unit) {
                            ForEach(Metal.Unit.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                    }
                    Stepper(value: $pieces, in: 1...10_000) {
                        LabeledContent("Pieces", value: pieces.formatted())
                    }
                    Picker("Fineness", selection: $fineness) {
                        ForEach(Metal.finenessPresets, id: \.self) { value in
                            Text((value * 1000).rounded(scale: 1).formatted()).tag(value)
                        }
                    }
                } footer: {
                    Text("Pure metal: \(Metal.pureGrams(unitGrams: unit.grams(weight), fineness: fineness, pieces: pieces).rounded(scale: 2).formatted()) g. 999.9 for bars, 916.7 for 22-carat coins like the Krugerrand.")
                }
                Section {
                    AmountTextField(title: "Bought for (optional)", value: $boughtFor, currency: account.currency)
                    DatePicker("Bought on", selection: $date, displayedComponents: .date)
                } footer: {
                    Text("With a purchase price Tide shows your gain or loss.")
                }
                if item != nil {
                    Section {
                        Button("Delete item", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    }
                }
            }
            .navigationTitle(item == nil ? "Add item" : "Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save)
                        .disabled(weight <= 0 || pieces <= 0)
                }
            }
            .confirmationDialog("Delete this item?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let item { context.delete(item) }
                    try? context.save()
                    dismiss()
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded, let item else { return }
        loaded = true
        name = item.name ?? ""
        metal = item.metal ?? .gold
        let grams = item.unitGrams?.decimalValue ?? 0
        // Show whole troy ounces in oz, else grams.
        let ounces = grams / Metal.gramsPerTroyOunce
        if ounces >= Decimal(string: "0.099")!, (ounces * 10).rounded(scale: 0) == (ounces * 10).rounded(scale: 3) {
            unit = .troyOunce
            weight = ounces.rounded(scale: 3)
        } else {
            unit = .gram
            weight = grams
        }
        pieces = item.position.quantity
        let stored = item.fineness?.decimalValue ?? 0
        fineness = Metal.finenessPresets.min { abs($0 - stored) < abs($1 - stored) } ?? fineness
        boughtFor = item.position.costBasis
        date = item.tradeList.first?.date ?? .now
    }

    private func save() {
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? "\(metal.title) \(weight.formatted()) \(unit.title)" : name
        if let item {
            item.name = title
            item.metalRaw = metal.rawValue
            item.unitGrams = unit.grams(weight).number
            item.fineness = fineness.number
            if let trade = item.tradeList.first {
                trade.quantity = pieces.number
                trade.amount = boughtFor.number
                trade.price = (pieces > 0 ? (boughtFor / pieces).rounded(scale: 4) : 0).number
                trade.date = date
            }
            try? context.save()
        } else {
            InvestmentStore.addMetal(metal, name: title, unitGrams: unit.grams(weight), fineness: fineness, pieces: pieces,
                                     boughtFor: boughtFor, on: date, to: account, context: context)
        }
        dismiss()
    }
}

/// Sets a metal's price by hand (per gram), e.g. when there's no automatic price.
struct MetalPriceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var metal: Metal = .gold
    @State private var price: Decimal = 0
    @State private var perOunce = false

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    Picker("Metal", selection: $metal) {
                        ForEach(Metal.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Price per", selection: $perOunce) {
                        Text("Gram").tag(false)
                        Text("Troy ounce").tag(true)
                    }
                    .pickerStyle(.segmented)
                    AmountTextField(title: perOunce ? "Price per oz" : "Price per g", value: $price, currency: model.currency)
                } footer: {
                    Text("Used until you turn automatic prices back on (⋯ → Update prices).")
                }
            }
            .navigationTitle("Set price")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        let perGram = perOunce ? Metal.perGram(fromOunce: price) : price
                        InvestmentStore.setMetalPrice(perGram, for: metal, in: model.household, manual: true, context: context)
                        dismiss()
                    }
                    .disabled(price <= 0)
                }
            }
        }
    }
}
