import Charts
import CoreData
import SwiftUI
import TideKit

/// An investment account's portfolio: value, returns, allocation, holdings.
struct PortfolioSection: View {
    @ObservedObject var account: Account
    @Environment(AppModel.self) private var model
    @State private var market = MarketData.shared

    var body: some View {
        let holdings = account.holdingList
        let open = holdings.filter { !$0.position.isClosed }
        let closed = holdings.filter { $0.position.isClosed }
        let summary = InvestmentStore.summary(holdings)
        let currency = account.currency

        VStack(alignment: .leading, spacing: 16) {
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        stat("Invested now", Money(summary.value, currency).formatted(cents: false))
                        stat("Total return", Money(summary.totalReturn, currency).formatted(cents: false, signed: true),
                             color: summary.totalReturn >= 0 ? TidePalette.income : TidePalette.accent(for: .over))
                    }
                    HStack(alignment: .top) {
                        stat("You put in", Money(summary.netInvested, currency).formatted(cents: false))
                        stat("Market growth", Money(summary.growth, currency).formatted(cents: false, signed: true))
                    }
                    HStack(alignment: .top) {
                        stat("Dividends", Money(summary.dividends, currency).formatted(cents: false))
                        stat("Realized", Money(summary.realized, currency).formatted(cents: false, signed: true))
                    }
                    if let error = market.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(TidePalette.accent(for: .watch))
                    }
                }
            }

            if open.count > 1 {
                GlassCard {
                    Chart(open, id: \.objectID) { holding in
                        SectorMark(angle: .value("Value", InvestmentStore.value(of: holding).doubleValue),
                                   innerRadius: .ratio(0.62), angularInset: 1.5)
                            .foregroundStyle(by: .value("Holding", holding.ticker.isEmpty ? holding.displayName : holding.ticker))
                            .cornerRadius(4)
                    }
                    .chartLegend(position: .trailing, alignment: .center)
                    .frame(height: 150)
                }
            }

            SectionHeader(title: "Holdings", detail: "\(open.count)")
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    if open.isEmpty {
                        Text("No holdings yet. Add one, or import your Trading 212 history from the ⋯ menu.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(14)
                    }
                    ForEach(open, id: \.objectID) { holding in
                        NavigationLink {
                            HoldingDetailView(holding: holding)
                        } label: {
                            HoldingRow(holding: holding)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !closed.isEmpty {
                SectionHeader(title: "Sold", detail: "\(closed.count)")
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(closed, id: \.objectID) { holding in
                            NavigationLink {
                                HoldingDetailView(holding: holding)
                            } label: {
                                HStack {
                                    Text(holding.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Spacer()
                                    let gain = holding.position.realizedGain
                                    Text(Money(gain, currency).formatted(signed: true))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(gain >= 0 ? TidePalette.income : TidePalette.accent(for: .over))
                                }
                                .padding(12)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func stat(_ title: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(value).font(.tideNumber(20, weight: .bold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Price with its time, and a badge when it's out of date.
struct PriceLabel: View {
    @ObservedObject var holding: Holding

    var body: some View {
        let stale = MarketHours.isStale(priceTime: holding.lastPriceAt, now: .now,
                                        refreshInterval: TimeInterval(MarketData.refreshMinutes * 60))
        HStack(spacing: 4) {
            if let price = InvestmentStore.price(of: holding) {
                Text(Money(price, holding.currency).formatted())
            }
            if let time = holding.lastPriceAt {
                Text("· \(Calendar.current.isDateInToday(time) ? time.formatted(date: .omitted, time: .shortened) : time.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
            }
            if holding.manualPrice {
                Text("· manual")
            } else if stale {
                Text("stale")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(TidePalette.accent(for: .watch).opacity(0.3), in: .capsule)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

struct HoldingRow: View {
    @ObservedObject var holding: Holding

    var body: some View {
        let position = holding.position
        let value = InvestmentStore.value(of: holding)
        let gain = value - position.costBasis
        HStack(spacing: 12) {
            Text(holding.ticker.prefix(4))
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(TidePalette.color(named: TidePalette.names[PlaceName.colorIndex(holding.displayName, paletteSize: TidePalette.names.count)]).gradient, in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text(holding.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                PriceLabel(holding: holding)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 3) {
                Text(Money(value, holding.account?.currency ?? .eur).formatted())
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                if position.costBasis > 0 {
                    let percent = (gain / position.costBasis).doubleValue * 100
                    Text("\(Money(gain, holding.account?.currency ?? .eur).formatted(signed: true)) · \(percent.formatted(.number.precision(.fractionLength(1))))%")
                        .font(.caption)
                        .foregroundStyle(gain >= 0 ? TidePalette.income : TidePalette.accent(for: .over))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One holding: price chart, position, trades, and actions.
struct HoldingDetailView: View {
    @ObservedObject var holding: Holding
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var trading: TradeRecord.Side?
    @State private var editing = false
    @State private var settingPrice = false
    @State private var priceText = ""

    var body: some View {
        let position = holding.position
        let currency = holding.account?.currency ?? .eur
        let points = holding.priceList.suffix(260)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(holding.displayName).font(.title2.weight(.semibold))
                    Text([holding.symbol, holding.isin].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                    if let price = InvestmentStore.price(of: holding) {
                        Text(Money(price, holding.currency).formatted())
                            .font(.tideNumber(40, weight: .bold))
                    }
                    PriceLabel(holding: holding)
                }

                if points.count > 1 {
                    GlassCard {
                        Chart(Array(points), id: \.objectID) { point in
                            LineMark(x: .value("Day", ISO8601DateFormatter.day.date(from: point.dayID ?? "") ?? .now),
                                     y: .value("Close", point.close?.decimalValue.doubleValue ?? 0))
                                .foregroundStyle(TidePalette.accent(for: .calm))
                                .interpolationMethod(.catmullRom)
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 170)
                    }
                }

                GlassCard {
                    VStack(spacing: 10) {
                        row("Shares", position.quantity.formatted(.number.precision(.fractionLength(0...6))))
                        row("Average cost", Money(position.averageCost, currency).formatted())
                        row("Value", Money(InvestmentStore.value(of: holding), currency).formatted())
                        row("Unrealized", Money(InvestmentStore.value(of: holding) - position.costBasis, currency).formatted(signed: true))
                        row("Realized", Money(position.realizedGain, currency).formatted(signed: true))
                        row("Dividends", Money(holding.dividends, currency).formatted())
                    }
                    .font(.subheadline)
                }

                GlassEffectContainer(spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        QuickActionButton(title: "Buy", systemImage: "plus") { trading = .buy }
                        QuickActionButton(title: "Sell", systemImage: "minus") { trading = .sell }
                        QuickActionButton(title: "Set price", systemImage: "eurosign") {
                            priceText = InvestmentStore.price(of: holding).map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
                            settingPrice = true
                        }
                    }
                }

                SectionHeader(title: "Trades", detail: "\(holding.tradeList.count)")
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(holding.tradeList.reversed(), id: \.objectID) { trade in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(trade.side == .buy ? "Buy" : "Sell").font(.subheadline.weight(.semibold))
                                    Text("\(trade.date?.formatted(date: .abbreviated, time: .omitted) ?? "") · \((trade.quantity?.decimalValue ?? 0).formatted(.number.precision(.fractionLength(0...6)))) × \(Money(trade.price?.decimalValue ?? 0, CurrencyCode(trade.priceCurrency ?? "EUR")).formatted())")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(Money(trade.amount?.decimalValue ?? 0, currency).formatted())
                                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                            }
                            .padding(12)
                            .contextMenu {
                                Button("Delete trade", systemImage: "trash", role: .destructive) {
                                    context.delete(trade)
                                    try? context.save()
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .tideBackground(model.snapshot.summary.health)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await MarketData.shared.refresh(model.household, context: context, force: true) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { editing = true }
            }
        }
        .sheet(item: Binding(get: { trading.map(SideBox.init) }, set: { trading = $0?.side })) { box in
            TradeEditorView(holding: holding, side: box.side)
        }
        .sheet(isPresented: $editing) {
            HoldingEditorView(account: holding.account, holding: holding)
        }
        .alert("Set price", isPresented: $settingPrice) {
            TextField("Price", text: $priceText).keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let price = AmountParser.parse(priceText), price > 0 {
                    InvestmentStore.setManualPrice(price, for: holding, context: context)
                }
            }
        } message: {
            Text("Used until the next automatic update (or always, if automatic prices are off for this holding).")
        }
    }

    private struct SideBox: Identifiable {
        let side: TradeRecord.Side
        var id: String { side.rawValue }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
    }
}

/// Adds or edits a holding.
struct HoldingEditorView: View {
    var account: Account?
    var holding: Holding?

    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isin = ""
    @State private var symbol = ""
    @State private var currency: CurrencyCode = .eur
    @State private var manualPrice = false
    @State private var showsCurrency = false
    @State private var confirmingDelete = false

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    TextField("Name (e.g. Vanguard FTSE Developed World)", text: $name)
                    TextField("ISIN (e.g. IE00BKX55T58)", text: $isin)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    Button { showsCurrency = true } label: {
                        LabeledContent("Currency", value: currency.rawValue)
                    }
                    .buttonStyle(.plain)
                }
                Section {
                    TextField("Symbol (e.g. VGVE.XETRA)", text: $symbol)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    Toggle("Enter prices by hand", isOn: $manualPrice)
                } header: {
                    Text("Price")
                } footer: {
                    Text("Ticker plus exchange: .XETRA for Xetra, .US for US stocks, .LSE for London.")
                }
                if holding != nil {
                    Section {
                        Button("Delete holding", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    } footer: {
                        Text("Deletes its trades and prices. Dividend transactions stay.")
                    }
                }
            }
            .navigationTitle(holding == nil ? "New holding" : "Edit holding")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save)
                        .disabled(name.isEmpty && symbol.isEmpty && isin.isEmpty)
                }
            }
            .sheet(isPresented: $showsCurrency) { CurrencyPicker(selection: $currency) }
            .confirmationDialog("Delete this holding?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let holding { context.delete(holding) }
                    try? context.save()
                    dismiss()
                }
            }
            .onAppear {
                guard let holding else { return }
                name = holding.name ?? ""
                isin = holding.isin ?? ""
                symbol = holding.symbol ?? ""
                currency = holding.currency
                manualPrice = holding.manualPrice
            }
        }
    }

    private func save() {
        let target = holding ?? Holding(context: context)
        if holding == nil {
            target.account = account
            target.sortOrder = Int16(account?.holdingList.count ?? 0)
        }
        target.name = name.isEmpty ? nil : name
        target.isin = isin.isEmpty ? nil : isin.uppercased()
        target.symbol = symbol.isEmpty ? nil : symbol.uppercased()
        target.currencyCode = currency.rawValue
        target.manualPrice = manualPrice
        try? context.save()
        dismiss()
    }
}

/// Records a buy or sell.
struct TradeEditorView: View {
    @ObservedObject var holding: Holding
    let side: TradeRecord.Side

    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var quantity: Decimal = 0
    @State private var price: Decimal = 0
    @State private var fees: Decimal = 0
    @State private var date = Date.now

    var body: some View {
        let currency = holding.account?.currency ?? .eur
        NavigationStack {
            TideForm {
                Section {
                    HStack {
                        Text("Shares")
                        Spacer()
                        TextField("0", value: $quantity, format: .number.precision(.fractionLength(0...10)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 140)
                    }
                    AmountTextField(title: "Price per share", value: $price, currency: holding.currency)
                    AmountTextField(title: "Fees", value: $fees, currency: currency)
                    DatePicker("Date", selection: $date)
                } footer: {
                    let gross = (quantity * price).rounded(scale: 2)
                    Text("\(side == .buy ? "Cost" : "Proceeds"): \(Money(side == .buy ? gross + fees : gross - fees, currency).formatted())")
                }
            }
            .navigationTitle(side == .buy ? "Buy \(holding.ticker)" : "Sell \(holding.ticker)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        InvestmentStore.addTrade(side, quantity: quantity, price: price, fees: fees, date: date,
                                                 holding: holding, context: context)
                        dismiss()
                    }
                    .disabled(quantity <= 0 || price <= 0 || (side == .sell && quantity > holding.position.quantity))
                }
            }
            .onAppear { price = InvestmentStore.price(of: holding) ?? 0 }
        }
    }
}

/// Previews and imports a Trading 212 export into an account.
struct Trading212ImportView: View {
    let account: Account
    let table: CSVTable

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var result: String?

    var body: some View {
        let plan = InvestmentStore.plan(table, into: account, context: context)
        NavigationStack {
            TideForm {
                Section("Found") {
                    LabeledContent("Buys", value: "\(plan.count(.buy))")
                    LabeledContent("Sells", value: "\(plan.count(.sell))")
                    LabeledContent("Dividends", value: "\(plan.count(.dividend))")
                    LabeledContent("Interest", value: "\(plan.count(.interest))")
                    LabeledContent("Deposits & withdrawals", value: "\(plan.count(.deposit) + plan.count(.withdrawal))")
                    if !plan.duplicates.isEmpty {
                        LabeledContent("Already imported (skipped)", value: "\(plan.duplicates.count)")
                    }
                }
                if !plan.newHoldings.isEmpty {
                    Section("New holdings") {
                        ForEach(plan.newHoldings, id: \.self) { Text($0) }
                    }
                }
                if !plan.skipped.isEmpty {
                    Section("Skipped rows") {
                        ForEach(plan.skipped, id: \.row) { row in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Row \(row.row): \(row.action.isEmpty ? "—" : row.action)")
                                Text(row.reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Trading 212 import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import \(plan.importable)") {
                        let count = InvestmentStore.importTrading212(plan, into: account, household: model.household, context: context)
                        result = "Imported \(count) items."
                        Task { await MarketData.shared.refresh(model.household, context: context) }
                    }
                    .disabled(plan.importable == 0)
                }
            }
            .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil; dismiss() } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }
}
