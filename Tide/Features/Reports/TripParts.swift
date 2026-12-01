import CoreData
import SwiftUI
import TideKit

/// Flags wrapping onto lines.
struct FlowingFlags: View {
    var codes: [String]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(codes, id: \.self) { code in
                HStack(spacing: 6) {
                    Text(Country.flag(code))
                    Text(Country.name(code)).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Country outlines (Natural Earth, public domain) drawn flat, with the
/// countries you've visited filled in.
struct WorldMap: View {
    var highlighted: Set<String>
    var home: String

    var body: some View {
        let outlines = WorldOutlines.shared
        let accent = TidePalette.accent(for: .calm)
        Canvas { context, size in
            // Equirectangular, cropped to 84°N–56°S (no Antarctica).
            let top = 84.0, bottom = -56.0
            func point(_ lon: Double, _ lat: Double) -> CGPoint {
                CGPoint(x: (lon + 180) / 360 * size.width, y: (top - lat) / (top - bottom) * size.height)
            }
            for (code, rings) in outlines.countries {
                var path = Path()
                for ring in rings where ring.count >= 6 {
                    path.move(to: point(ring[0], ring[1]))
                    var index = 2
                    while index + 1 < ring.count {
                        path.addLine(to: point(ring[index], ring[index + 1]))
                        index += 2
                    }
                    path.closeSubpath()
                }
                let isHome = code == home
                let isVisited = highlighted.contains(code)
                let fill: Color = isHome ? accent : (isVisited ? accent.opacity(0.65) : Color.primary.opacity(0.12))
                context.fill(path, with: .color(fill))
                context.stroke(path, with: .color(Color.primary.opacity(0.15)), lineWidth: 0.3)
            }
        }
        .accessibilityLabel("World map with \(highlighted.count) countries visited")
    }
}

/// Simplified country outlines bundled with the app (WorldOutlines.json:
/// ISO code → rings of [lon, lat, lon, lat, …]).
final class WorldOutlines {
    static let shared = WorldOutlines()
    let countries: [String: [[Double]]]

    private init() {
        guard let url = Bundle.main.url(forResource: "WorldOutlines", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [[Double]]].self, from: data) else {
            countries = [:]
            return
        }
        countries = decoded
    }
}

/// Adds the price in the local currency to a transaction booked in euros.
/// The euro amount stays: it's what the bank charged.
struct OriginalPriceSheet: View {
    @ObservedObject var entry: LedgerEntry
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var amount: Decimal = 0
    @State private var currency: CurrencyCode = .usd
    @State private var choosingCurrency = false
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    LabeledContent("Charged", value: model.money(entry.base).formatted())
                    HStack {
                        AmountTextField(title: "Price", value: $amount, currency: currency, focusOnAppear: true)
                        Button(currency.rawValue) { choosingCurrency = true }
                            .buttonStyle(.glass)
                    }
                    if let rate = ExchangeRate.implied(original: Money(amount, currency), converted: Money(entry.base, model.currency)) {
                        LabeledContent("You paid", value: "1 \(rate.from.rawValue) = \(rate.rate.rounded(scale: 4).formatted()) \(rate.to.rawValue)")
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                } footer: {
                    Text("The price on the receipt in the local currency. The euro amount stays as your bank charged it.")
                }
                if entry.isForeign {
                    Section {
                        Button("Remove original price", role: .destructive) {
                            entry.originalAmount = entry.baseAmount
                            entry.originalCurrency = model.currency.rawValue
                            try? context.save()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Original price")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        entry.originalAmount = amount.number
                        entry.originalCurrency = currency.rawValue
                        try? context.save()
                        dismiss()
                    }
                    .disabled(amount <= 0 || currency == model.currency)
                }
            }
            .sheet(isPresented: $choosingCurrency) { CurrencyPicker(selection: $currency) }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if entry.isForeign {
                    amount = entry.original.amount
                    currency = entry.original.currency
                } else {
                    currency = TripStore.localCurrency(for: entry.country) ?? .usd
                }
            }
        }
    }
}
