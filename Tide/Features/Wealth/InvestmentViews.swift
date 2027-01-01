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
        let summary = InvestmentStore.portfolio(account)
        let currency = account.currency
        let over = TidePalette.accent(for: .over)

        VStack(alignment: .leading, spacing: 16) {
            InvestmentChartCard(account: account)

            NavigationLink {
                MonthlyResultsView()
            } label: {
                Label("Month by month (all investments)", systemImage: "chart.bar.xaxis")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)

            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        stat("Holdings", Money(summary.holdingsValue, currency).formatted(cents: false))
                        stat("Cash", Money(summary.cash, currency).formatted(cents: false))
                    }
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            stat("You put in", Money(summary.putIn - summary.fromOthers, currency).formatted(cents: false))
                            if summary.fromOthers != 0 {
                                Label("\(Money(summary.fromOthers, currency).formatted(cents: false)) from others", systemImage: "gift")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(TidePalette.secondaryText)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            stat("Total return", Money(summary.totalReturn, currency).formatted(cents: false, signed: true),
                                 color: summary.totalReturn >= 0 ? TidePalette.income : over)
                            if let rate = summary.totalReturnRate {
                                Text(rate.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always())))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(rate >= 0 ? TidePalette.income : over)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider()
                    HStack(alignment: .top) {
                        stat("Unrealized", Money(summary.unrealized, currency).formatted(cents: false, signed: true), size: 16)
                        stat("Realized", Money(summary.realized, currency).formatted(cents: false, signed: true), size: 16)
                    }
                    HStack(alignment: .top) {
                        stat("Dividends", Money(summary.dividends, currency).formatted(cents: false, signed: true), size: 16)
                        stat("Interest", Money(summary.interest, currency).formatted(cents: false, signed: true), size: 16)
                    }
                    if summary.other != 0 {
                        stat("Fees & other", Money(summary.other, currency).formatted(cents: false, signed: true), size: 16)
                    }
                    if let error = market.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(TidePalette.accent(for: .watch))
                    }
                }
            }

            if open.count + (summary.cash > 0 ? 1 : 0) > 1 {
                GlassCard {
                    Chart(allocation(open, cash: summary.cash)) { slice in
                        SectorMark(angle: .value("Value", slice.value), innerRadius: .ratio(0.62), angularInset: 1.5)
                            .foregroundStyle(by: .value("Holding", slice.label))
                            .cornerRadius(4)
                    }
                    .chartForegroundStyleScale(domain: allocation(open, cash: summary.cash).map(\.label),
                                               range: allocation(open, cash: summary.cash).map(\.color))
                    .chartLegend(position: .trailing, alignment: .center)
                    .frame(height: 150)
                }
            }

            DividendPreviewCard(account: account)

            SectionHeader(title: "Holdings", detail: "\(open.count)")
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    NavigationLink {
                        CashHistoryView(account: account)
                    } label: {
                        CashRow(amount: summary.cash, currency: currency)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    if open.isEmpty {
                        Text("No holdings yet. Add one, or import your Trading 212 history from the ⋯ menu.")
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.secondaryText)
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
                SoldPerformanceChart(holdings: closed, currency: currency)
            }
        }
    }

    private struct Slice: Identifiable {
        var label: String
        var value: Double
        var color: Color
        var id: String { label }
    }

    private func allocation(_ open: [Holding], cash: Decimal) -> [Slice] {
        let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .yellow, .red, .mint, .cyan, .brown]
        var slices = open.enumerated().map { index, holding in
            Slice(label: holding.ticker.isEmpty ? holding.displayName : holding.ticker,
                  value: InvestmentStore.value(of: holding).doubleValue, color: palette[index % palette.count])
        }
        if cash > 0 { slices.append(Slice(label: "Cash", value: cash.doubleValue, color: .gray)) }
        return slices
    }

    private func stat(_ title: String, _ value: String, color: Color = .primary, size: CGFloat = 20) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
            Text(value).font(.tideNumber(size, weight: .bold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Uninvested money in an investment account.
struct CashRow: View {
    var amount: Decimal
    var currency: CurrencyCode

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "eurosign")
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Color.gray.gradient, in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text("Cash").font(.subheadline.weight(.semibold))
                Text("Uninvested").font(.caption).foregroundStyle(TidePalette.secondaryText)
            }
            Spacer(minLength: 6)
            Text(Money(amount, currency).formatted())
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Every cash movement in an investment account with the running balance.
struct CashHistoryView: View {
    @ObservedObject var account: Account
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        let movements = InvestmentStore.cashMovements(account)
        let summary = InvestmentStore.portfolio(account)
        let currency = account.currency
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 4) {
                    Text("Cash").font(.headline).foregroundStyle(TidePalette.secondaryText)
                    Text(Money(summary.cash, currency).formatted())
                        .font(.tideNumber(40, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)

                GlassCard(padding: 4) {
                    LazyVStack(spacing: 0) {
                        if movements.isEmpty {
                            Text("No deposits, trades or dividends yet.")
                                .font(.subheadline)
                                .foregroundStyle(TidePalette.secondaryText)
                                .padding(14)
                        }
                        ForEach(movements) { item in
                            if let entry = try? context.existingObject(with: item.id) as? LedgerEntry {
                                NavigationLink {
                                    EntryDetailView(entry: entry)
                                } label: {
                                    movementRow(item, currency: currency)
                                }
                                .buttonStyle(.plain)
                            } else {
                                movementRow(item, currency: currency)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .tideBackground(model.snapshot.summary.health)
        .navigationTitle("Cash")
        .inlineTitle()
    }

    private func movementRow(_ item: InvestmentStore.CashMovement, currency: CurrencyCode) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TidePalette.accent(for: .calm))
                .frame(width: 32, height: 32)
                .background(TidePalette.accent(for: .calm).opacity(0.14), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.detail.isEmpty ? item.title : "\(item.title) · \(item.detail)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(item.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
            }
            Spacer()
            Text(Money(item.amount, currency).formatted(signed: true))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(item.amount >= 0 ? TidePalette.income : Color.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(.rect)
    }
}

/// Sold positions as horizontal bars: total return in money or percent,
/// best first. Losses grow left from zero, gains right.
struct SoldPerformanceChart: View {
    var holdings: [Holding]
    var currency: CurrencyCode
    @AppStorage(SettingsKey.soldByPercent) private var byPercent = false

    struct Item: Identifiable {
        var holding: Holding
        var label: String
        var total: Decimal
        var rate: Double?
        var id: NSManagedObjectID { holding.objectID }
    }

    static func items(_ holdings: [Holding]) -> [Item] {
        holdings.map { holding in
            let position = holding.position
            let dividends = holding.dividends
            return Item(holding: holding,
                        label: holding.ticker.isEmpty ? String(holding.displayName.prefix(6)) : holding.ticker,
                        total: position.realizedGain + dividends,
                        rate: position.realizedReturn(income: dividends))
        }
    }

    var body: some View {
        let items = Self.items(holdings).sorted { lhs, rhs in
            byPercent ? (lhs.rate ?? -.infinity) > (rhs.rate ?? -.infinity) : lhs.total > rhs.total
        }
        let values = items.map(metric)
        let maxGain = max(values.max() ?? 0, 0)
        let maxLoss = max(-(values.min() ?? 0), 0)
        let span = max(maxGain + maxLoss, 0.000_001)
        let zero = maxLoss / span

        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Sold", detail: "\(items.count)")
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Show", selection: $byPercent) {
                        Text("€ Total").tag(false)
                        Text("% Return").tag(true)
                    }
                    .pickerStyle(.segmented)

                    VStack(spacing: 6) {
                        ForEach(items) { item in
                            NavigationLink {
                                HoldingDetailView(holding: item.holding)
                            } label: {
                                row(item, value: metric(item), zero: zero, span: span)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text(byPercent ? "Gain on what you sold, plus dividends, as a share of what those shares cost."
                                   : "Gain on what you sold, plus dividends received.")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
            }
        }
    }

    private func metric(_ item: Item) -> Double {
        byPercent ? (item.rate ?? 0) : item.total.doubleValue
    }

    private func row(_ item: Item, value: Double, zero: Double, span: Double) -> some View {
        let color = value >= 0 ? TidePalette.income : TidePalette.accent(for: .over)
        return HStack(spacing: 8) {
            Text(item.label)
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 58, alignment: .trailing)
            GeometryReader { proxy in
                let width = proxy.size.width
                let length = max(abs(value) / span * width, 3)
                let origin = zero * width
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(TidePalette.secondaryText.opacity(0.35))
                        .frame(width: 1)
                        .offset(x: origin)
                    Capsule()
                        .fill(color.gradient)
                        .frame(width: length, height: 12)
                        .offset(x: value >= 0 ? origin : origin - length)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 20)
            Text(byPercent ? (item.rate.map { $0.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always())) } ?? "–")
                           : Money(item.total, currency).formatted(signed: true))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 78, alignment: .trailing)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Price with its time, and a badge when it's out of date.
struct PriceLabel: View {
    @ObservedObject var holding: Holding

    var body: some View {
        let stale = MarketHours.isPriceStale(priceTime: holding.lastPriceAt, now: .now)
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
        .foregroundStyle(TidePalette.secondaryText)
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
                        .font(.caption).foregroundStyle(TidePalette.secondaryText)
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
                                .interpolationMethod(.monotone)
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
                    LazyVStack(spacing: 0) {
                        ForEach(holding.tradeList.reversed(), id: \.objectID) { trade in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(trade.side == .split ? "Stock split" : trade.side == .buy ? "Buy" : "Sell").font(.subheadline.weight(.semibold))
                                    Text("\(trade.date?.formatted(date: .abbreviated, time: .omitted) ?? "") · \(trade.side == .split ? "\((trade.quantity?.decimalValue ?? 0).formatted(.number.precision(.fractionLength(0...6)).sign(strategy: .always()))) shares" : "\((trade.quantity?.decimalValue ?? 0).formatted(.number.precision(.fractionLength(0...6)))) × \(Money(trade.price?.decimalValue ?? 0, CurrencyCode(trade.priceCurrency ?? "EUR")).formatted())")")
                                        .font(.caption).foregroundStyle(TidePalette.secondaryText)
                                }
                                Spacer()
                                Text(Money(trade.amount?.decimalValue ?? 0, currency).formatted())
                                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                            }
                            .padding(12)
                            .contextMenu {
                                Button("Delete trade", systemImage: "trash", role: .destructive) {
                                    UndoCenter.shared.delete([trade], named: "Delete Trade", context: context)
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
        .inlineTitle()
        .refreshable { await MarketData.shared.refresh(model.household, context: context) }
        .tideToolbar {
            ToolbarItem(placement: .tideTrailing) {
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
            TextField("Price", text: $priceText).tideKeyboard(.decimal)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let price = AmountParser.parse(priceText, precise: true), price > 0 {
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
            Text(title).foregroundStyle(TidePalette.secondaryText)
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
                        .tideCapitalization(.characters)
                        .autocorrectionDisabled()
                    Button { showsCurrency = true } label: {
                        LabeledContent("Currency", value: currency.rawValue)
                    }
                    .buttonStyle(.plain)
                }
                Section {
                    TextField("Symbol (e.g. VGVE.XETRA)", text: $symbol)
                        .tideCapitalization(.characters)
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
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save)
                        .disabled(name.isEmpty && symbol.isEmpty && isin.isEmpty)
                }
            }
            .sheet(isPresented: $showsCurrency) { CurrencyPicker(selection: $currency) }
            .confirmationDialog("Delete this holding?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let holding { UndoCenter.shared.delete([holding], named: "Delete Holding", context: context) }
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
        context.saveReporting()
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
    /// The value before fees in the account's currency, when the holding
    /// trades in another one (0: use the ECB rate).
    @State private var converted: Decimal = 0

    var body: some View {
        let currency = holding.account?.currency ?? .eur
        let gross = (quantity * price).rounded(scale: 2)
        let isForeign = holding.currency != currency
        let automatic = isForeign ? ExchangeRateService.shared.exactRate(from: holding.currency, to: currency, on: date)?
            .convert(Money(gross, holding.currency)).amount : gross
        let value: Decimal? = isForeign && converted > 0 ? converted : automatic
        NavigationStack {
            TideForm {
                Section {
                    HStack {
                        Text("Shares")
                        Spacer()
                        TextField("0", value: $quantity, format: .number.precision(.fractionLength(0...10)))
                            .tideKeyboard(.decimal)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 140)
                    }
                    AmountTextField(title: "Price per share", value: $price, currency: holding.currency, precise: true)
                    AmountTextField(title: "Fees", value: $fees, currency: currency)
                    if isForeign {
                        AmountTextField(title: "Value in \(currency.rawValue) (optional)", value: $converted, currency: currency)
                    }
                    DatePicker("Date", selection: $date)
                } footer: {
                    if let value {
                        Text("\(side == .buy ? "Cost" : "Proceeds"): \(Money(side == .buy ? value + fees : value - fees, currency).formatted())\(isForeign && converted == 0 ? " at the ECB rate" : "")")
                    } else {
                        Text("Enter the value in \(currency.rawValue): there's no exchange rate for that date.")
                    }
                }
            }
            .navigationTitle(side == .buy ? "Buy \(holding.ticker)" : "Sell \(holding.ticker)")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        InvestmentStore.addTrade(side, quantity: quantity, price: price, fees: fees, date: date,
                                                 value: value, holding: holding, context: context)
                        dismiss()
                    }
                    .disabled(quantity <= 0 || price <= 0 || value == nil || (side == .sell && quantity > holding.position.quantity))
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
    /// You confirmed leaving out the ones imported before.
    @State private var leavesOutKnown = false
    /// Your answers on transfers that look like ones already there.
    @State private var leftOut = Set<String>()
    @State private var kept = Set<String>()
    @State private var rates: [CurrencyCode: Decimal] = [:]
    @State private var memo = Memo()

    var body: some View {
        let plan = memo("plan", "\(account.objectID.uriRepresentation().absoluteString)|\(DataStamp.value)") {
            InvestmentStore.plan(table, into: account, context: context)
        }
        let home = model.household.currency
        let _ = ExchangeRateService.shared.rates?.days.count
        let unrated = Set(plan.events.filter { event in
            [.dividend, .interest, .deposit, .withdrawal].contains(event.kind) && event.currency != home
                && !plan.duplicates.contains(event.id) && !leftOut.contains(event.id)
                && ExchangeRateService.shared.exactRate(from: event.currency, to: home, on: event.date) == nil
        }.map(\.currency)).sorted { $0.rawValue < $1.rawValue }
        let undecided = plan.doubles.keys.filter { !leftOut.contains($0) && !kept.contains($0) }
        NavigationStack {
            TideForm {
                Section("Found") {
                    LabeledContent("Buys", value: "\(plan.count(.buy))")
                    LabeledContent("Sells", value: "\(plan.count(.sell))")
                    LabeledContent("Dividends", value: "\(plan.count(.dividend))")
                    LabeledContent("Interest", value: "\(plan.count(.interest))")
                    LabeledContent("Deposits & withdrawals", value: "\(plan.count(.deposit) + plan.count(.withdrawal))")
                    if plan.count(.split) > 0 { LabeledContent("Stock splits", value: "\(plan.count(.split))") }
                    if !plan.duplicates.isEmpty {
                        LabeledContent("Already imported", value: "\(plan.duplicates.count)")
                        Toggle("Leave these out", isOn: $leavesOutKnown)
                    }
                }
                if !plan.doubles.isEmpty {
                    Section {
                        ForEach(plan.events.filter { plan.doubles[$0.id] != nil }) { event in
                            Picker(selection: Binding(get: { leftOut.contains(event.id) ? 1 : kept.contains(event.id) ? 2 : 0 },
                                                      set: { choice in
                                                          leftOut.remove(event.id)
                                                          kept.remove(event.id)
                                                          if choice == 1 { leftOut.insert(event.id) }
                                                          if choice == 2 { kept.insert(event.id) }
                                                      })) {
                                Text("Decide…").tag(0)
                                Text("Leave out (same one)").tag(1)
                                Text("Import as well").tag(2)
                            } label: {
                                Text("\(event.kind == .deposit ? "Deposit" : "Withdrawal") \(Money(event.total, event.currency).formatted()) · \(event.date.formatted(date: .abbreviated, time: .omitted))")
                            }
                        }
                    } header: {
                        Text("Already there from your bank?")
                    } footer: {
                        Text("A transfer for the same amount is already on this account within a few days. Nothing is left out unless you say so.")
                    }
                }
                if !unrated.isEmpty {
                    MissingRatesSection(currencies: unrated, rates: $rates)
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
                                Text(row.reason).font(.caption).foregroundStyle(TidePalette.secondaryText)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Trading 212 import")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import \(plan.importable - leftOut.count)") {
                        let count = InvestmentStore.importTrading212(plan, into: account, household: model.household, context: context,
                                                                     leftOut: leftOut, rates: rates)
                        result = "Imported \(count) items."
                        Task { await MarketData.shared.refresh(model.household, context: context) }
                    }
                    .disabled(plan.importable == 0 || (!plan.duplicates.isEmpty && !leavesOutKnown) || !undecided.isEmpty
                              || unrated.contains { (rates[$0] ?? 0) <= 0 })
                }
            }
            .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil; dismiss() } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }
}

/// Value or profit/loss over 1D … 3Y, with the return and money-weighted
/// rate of return for the chosen time frame.
struct InvestmentChartCard: View {
    @ObservedObject var account: Account
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsKey.investmentChartRange) private var rangeRaw = InvestmentHistory.Range.year.rawValue
    @AppStorage(SettingsKey.investmentChartProfit) private var showsProfit = false
    @State private var summary: InvestmentHistory.Summary?
    @State private var selected: Date?

    private var range: InvestmentHistory.Range { InvestmentHistory.Range(rawValue: rangeRaw) ?? .year }

    var body: some View {
        let data = summary ?? InvestmentHistory.Summary(points: [], gain: 0, rate: nil)
        let currency = account.currency
        let over = TidePalette.accent(for: .over)
        let lineColor = data.gain >= 0 ? TidePalette.income : over
        let shown = selected.flatMap { day in data.points.min { abs($0.date.timeIntervalSince(day)) < abs($1.date.timeIntervalSince(day)) } }

        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(returnTitle).font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
                        Text(Money(data.gain, currency).formatted(signed: true))
                            .font(.tideNumber(20, weight: .bold))
                            .foregroundStyle(data.gain >= 0 ? TidePalette.income : over)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(range.isAnnual ? "Rate of return p.a." : "Rate of return")
                            .font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
                        Text(data.rate.map { $0.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always())) } ?? "–")
                            .font(.tideNumber(20, weight: .bold))
                            .foregroundStyle((data.rate ?? 0) >= 0 ? TidePalette.income : over)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Picker("Show", selection: $showsProfit) {
                    Text("Value").tag(false)
                    Text("Profit/Loss").tag(true)
                }
                .pickerStyle(.segmented)

                if let shown {
                    Text("\(shown.date.formatted(range == .day ? .dateTime.hour().minute() : .dateTime.day().month(.abbreviated).year())) · \(Money(showsProfit ? shown.profit : shown.value, currency).formatted(signed: showsProfit))")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                }

                Chart(data.points) { point in
                    LineMark(x: .value("Date", point.date), y: .value(showsProfit ? "Profit" : "Value", (showsProfit ? point.profit : point.value).doubleValue))
                        .foregroundStyle(lineColor)
                        .interpolationMethod(.monotone)
                    AreaMark(x: .value("Date", point.date), y: .value(showsProfit ? "Profit" : "Value", (showsProfit ? point.profit : point.value).doubleValue))
                        .foregroundStyle(LinearGradient(colors: [lineColor.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    if let shown, shown.date == point.date {
                        RuleMark(x: .value("Date", point.date)).foregroundStyle(Color.primary.opacity(0.3))
                    }
                }
                .chartYScale(domain: .automatic(includesZero: showsProfit))
                .chartXSelection(value: $selected)
                .frame(height: 190)
                .overlay {
                    if data.points.count < 2 {
                        Text(range == .day ? "Prices from today appear as Tides updates them." : "Not enough history yet.")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }

                HStack(spacing: 4) {
                    ForEach(InvestmentHistory.Range.allCases) { option in
                        Button {
                            rangeRaw = option.rawValue
                        } label: {
                            Text(option.rawValue)
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(option == range ? Color.primary.opacity(0.1) : .clear, in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(option == range ? .isSelected : [])
                    }
                }
            }
        }
        .task(id: "\(rangeRaw)|\(model.dataVersion)") {
            summary = await InvestmentHistory.summary(for: account, range: range)
        }
    }

    private var returnTitle: String {
        switch range {
        case .day: "Return today"
        case .week: "Return 1 week"
        case .month: "Return 1 month"
        case .threeMonths: "Return 3 months"
        case .ytd: "Return this year"
        case .year: "Return 1 year"
        case .threeYears: "Return 3 years"
        }
    }
}

/// Expected dividends, from each holding's past payments.
@MainActor
enum DividendStore {
    struct Upcoming: Identifiable {
        var holding: Holding
        var payment: DividendForecast.Payment
        var id: String { "\(holding.objectID.uriRepresentation().absoluteString)|\(payment.date.timeIntervalSince1970)" }
    }

    static func history(of holding: Holding) -> [DividendForecast.Payment] {
        ((holding.incomeEntries as? Set<LedgerEntry>) ?? []).compactMap { entry in
            guard let date = entry.date else { return nil }
            let shares = Position.quantity(of: holding.records, at: date)
            guard shares > 0 else { return nil }
            return DividendForecast.Payment(date: date, amount: entry.base, perShare: (entry.base / shares).rounded(scale: 6))
        }
        .sorted { $0.date < $1.date }
    }

    static func upcoming(_ account: Account, months: Int = 12, now: Date = .now) -> [Upcoming] {
        ModelCache.value("dividends|\(months)|\(Calendar.current.startOfDay(for: now).timeIntervalSince1970)", for: account) {
            account.holdingList.filter { !$0.position.isClosed }.flatMap { holding in
                DividendForecast.upcoming(history: history(of: holding), shares: holding.position.quantity, now: now, months: months)
                    .map { Upcoming(holding: holding, payment: $0) }
            }
            .sorted { $0.payment.date < $1.payment.date }
        }
    }
}

/// Upcoming dividends: a preview card for the portfolio page.
struct DividendPreviewCard: View {
    @ObservedObject var account: Account

    var body: some View {
        let upcoming = DividendStore.upcoming(account)
        if !upcoming.isEmpty {
            let year = upcoming.reduce(Decimal(0)) { $0 + $1.payment.amount }
            NavigationLink {
                DividendCalendarView(account: account)
            } label: {
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Upcoming dividends", systemImage: "calendar.badge.clock").font(.headline)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        ForEach(upcoming.prefix(3)) { item in
                            DividendRow(item: item, currency: account.currency)
                        }
                        Text("About \(Money(year, account.currency).formatted(cents: false)) in the next 12 months (expected from past payments).")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }
}

struct DividendRow: View {
    let item: DividendStore.Upcoming
    var currency: CurrencyCode

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 0) {
                Text(item.payment.date.formatted(.dateTime.day())).font(.headline).monospacedDigit()
                Text(item.payment.date.formatted(.dateTime.month(.abbreviated))).font(.caption2)
            }
            .frame(width: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.holding.ticker.isEmpty ? item.holding.displayName : item.holding.ticker).font(.subheadline.weight(.semibold))
                Text("≈ \(Money(item.payment.perShare, currency).formatted()) per share")
                    .font(.caption).foregroundStyle(TidePalette.secondaryText)
            }
            Spacer()
            Text("≈ \(Money(item.payment.amount, currency).formatted())")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(TidePalette.income)
        }
    }
}

/// Twelve months of expected dividends, by month.
struct DividendCalendarView: View {
    @ObservedObject var account: Account
    @Environment(AppModel.self) private var model

    var body: some View {
        let upcoming = DividendStore.upcoming(account)
        let byMonth = Dictionary(grouping: upcoming) { MonthKey(date: $0.payment.date) }.sorted { $0.key < $1.key }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Expected per month").font(.headline)
                        Chart(byMonth, id: \.key) { month in
                            BarMark(x: .value("Month", month.key.labelDate(), unit: .month),
                                    y: .value("Dividends", month.value.reduce(Decimal(0)) { $0 + $1.payment.amount }.doubleValue))
                                .foregroundStyle(TidePalette.income)
                                .cornerRadius(3)
                        }
                        .chartXAxis {
                            AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                                AxisValueLabel(format: .dateTime.month(.abbreviated))
                            }
                        }
                        .frame(height: 150)
                        Text("Expected from each fund's past payments: the same rhythm (monthly, quarterly…) and the last amount per share × the shares you hold now. Actual dates and amounts can differ.")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
                ForEach(byMonth, id: \.key) { month in
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: month.key.labelDate().formatted(.dateTime.month(.wide).year()),
                                      detail: "≈ \(Money(month.value.reduce(Decimal(0)) { $0 + $1.payment.amount }, account.currency).formatted())")
                        GlassCard(padding: 12) {
                            VStack(spacing: 10) {
                                ForEach(month.value) { item in DividendRow(item: item, currency: account.currency) }
                            }
                        }
                    }
                }
                if upcoming.isEmpty {
                    Text("Dividends appear here once a holding has paid at least twice.")
                        .font(.subheadline)
                        .foregroundStyle(TidePalette.secondaryText)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .tideBackground(model.snapshot.summary.health)
        .navigationTitle("Dividend calendar")
        .inlineTitle()
    }
}
