import Charts
import CoreData
import PhotosUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import SwiftUI
import TideKit

/// A place with its totals for a period.
struct PlaceSummary: Identifiable {
    let place: Place
    let stats: PlaceStats
    var id: NSManagedObjectID { place.objectID }

    @MainActor
    static func list(_ places: [Place], period: StatsPeriod, now: Date = .now) -> [PlaceSummary] {
        places
            .map { PlaceSummary(place: $0, stats: PlaceStore.stats(for: $0, period: period, now: now)) }
            // Where money is spent: leave out employers and other income sources.
            .filter { $0.stats.visits > 0 && $0.stats.total > 0 }
            .sorted { ($0.stats.total, $0.stats.visits) > ($1.stats.total, $1.stats.visits) }
    }
}

/// One place in a list: logo, name, visits and average, total.
struct PlaceSummaryRow: View {
    let summary: PlaceSummary
    var currency: CurrencyCode

    var body: some View {
        HStack(spacing: 12) {
            PlaceLogo(place: summary.place, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.place.displayName)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(TidePalette.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Money(summary.stats.total, currency).formatted())
                .font(.body.weight(.semibold))
                .monospacedDigit()
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let visits = summary.stats.visits == 1 ? "1 visit" : "\(summary.stats.visits) visits"
        return "\(visits) · \(Money(summary.stats.average, currency).formatted()) avg"
    }
}

/// Places as a standalone screen (from Settings).
struct PlacesScreen: View {
    @Environment(AppModel.self) private var model
    @FetchRequest(sortDescriptors: []) private var places: FetchedResults<Place>
    @State private var period: StatsPeriod = .month
    @State private var memo = Memo()

    var body: some View {
        // Worked out again when the data changes, not on every redraw.
        let summaries = memo("places", "\(period)|\(model.dataVersion)|\(DataStamp.value)|\(places.count)") {
            PlaceSummary.list(Array(places), period: period)
        }
        TideList {
            Section {
                Picker("Period", selection: $period) {
                    ForEach(StatsPeriod.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                ForEach(summaries) { summary in
                    NavigationLink {
                        PlaceDetailView(place: summary.place)
                    } label: {
                        PlaceSummaryRow(summary: summary, currency: model.currency)
                    }
                }
            }
        }
        .overlay {
            if summaries.isEmpty {
                ContentUnavailableView("No places yet", systemImage: "storefront",
                                       description: Text("Add a place when you log a transaction."))
            }
        }
        .navigationTitle("Places")
    }
}

/// Everything about one place: totals, monthly chart, transactions,
/// logo, rename and merge.
struct PlaceDetailView: View {
    @ObservedObject var place: Place
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var period: StatsPeriod = .year
    @State private var editingLogo = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var collision: ObjectRef<Place>?
    @State private var choosingMergeTarget = false
    @State private var choosingCountry = false
    @State private var editingWebsite = false
    @State private var websiteText = ""
    @State private var choosingCategoryForAll = false
    @State private var categoryResult: String?
    @State private var separating = false
    @State private var pointsLine: PlaceOptionsMenu.RateLine?

    var body: some View {
        let currency = model.currency
        // Spending and income are counted separately (a refund or interest
        // isn't negative spending).
        let spent = PlaceStore.stats(for: place, kind: .expense, period: period)
        let received = PlaceStore.stats(for: place, kind: .income, period: period)
        let incomeOnly = spent.visits == 0 && received.visits > 0
        let stats = incomeOnly ? received : spent
        let visits = PlaceStore.visits(for: place, kind: incomeOnly ? .income : .expense)
        let monthly = PlaceStats.monthly(visits, last: MonthKey(date: .now), count: 6)
        let incomeWord = PlaceStore.incomeWord(for: place).capitalized

        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    PlaceLogo(place: place, size: 88)

                    Text(place.displayName)
                        .font(.title.weight(.bold))
                        .multilineTextAlignment(.center)
                    if let category = PlaceStore.mostUsedCategory(for: place) {
                        Label(category.path, symbol: category.symbol)
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
                .padding(.top, 8)

                Picker("Period", selection: $period) {
                    ForEach(StatsPeriod.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        if incomeOnly {
                            statTile(incomeWord, Money(stats.total, currency).formatted(cents: false))
                            statTile("Payments", "\(stats.visits)")
                            statTile("Average", Money(stats.average, currency).formatted(cents: false))
                        } else if received.visits > 0 {
                            statTile("Spent", Money(spent.total, currency).formatted(cents: false))
                            statTile(incomeWord, Money(received.total, currency).formatted(cents: false))
                            statTile("Visits", "\(spent.visits)")
                        } else {
                            statTile("Spent", Money(stats.total, currency).formatted(cents: false))
                            statTile("Visits", "\(stats.visits)")
                            statTile("Average", Money(stats.average, currency).formatted(cents: false))
                        }
                    }
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Last 6 months")
                            .font(.subheadline.weight(.semibold))
                        Chart(monthly, id: \.month) { item in
                            BarMark(
                                x: .value("Month", item.month.labelDate(), unit: .month),
                                y: .value("Spent", item.total.doubleValue)
                            )
                            .foregroundStyle(place.color.gradient)
                            .cornerRadius(6)
                        }
                        .chartXAxis {
                            AxisMarks(values: .stride(by: .month)) { _ in
                                AxisValueLabel(format: .dateTime.month(.abbreviated))
                            }
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading) { value in
                                AxisGridLine()
                                AxisValueLabel {
                                    if let amount = value.as(Double.self) {
                                        Text(Money(Decimal(amount), currency).formatted(cents: false))
                                    }
                                }
                            }
                        }
                        .frame(height: 160)
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Transactions", detail: "\(place.visibleEntryList.count)")
                    GlassCard(padding: 4) {
                        LazyVStack(spacing: 0) {
                            ForEach(place.visibleEntryList, id: \.objectID) { entry in
                                NavigationLink {
                                    EntryDetailView(entry: entry)
                                } label: {
                                    EntryRow(entry: entry, showsDate: true)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 10)
                                }
                                .buttonStyle(.plain)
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
        .tideToolbar {
            ToolbarItem(placement: .tideTrailing) {
                PlaceOptionsMenu(state: menuState, perform: perform)
                    .equatable()
            }
        }
        .sheet(isPresented: $editingLogo) {
            PlaceLogoEditor(place: place)
        }
        .sheet(isPresented: $separating) {
            SubscriptionSeparateView(place: place) {}
        }
        .sheet(item: $pointsLine) { line in
            if let account = PlaceDetailView.object(line.account, context: context) as? Account {
                let member = line.member.flatMap { PlaceDetailView.object($0, context: context) } as? Member
                let rule = account.pointsRateList.first { $0.place == place && $0.member == member }
                let fallback = PointsStore.rate(account: account, member: member, place: place) ?? PointsStore.accountRate(account)
                PointsRateSheet(title: "\(place.displayName) on \(account.displayName)", rate: rule?.rate ?? fallback,
                                removable: rule != nil,
                                removeTitle: member == nil ? "Use the account rate" : "Use the rate for everyone",
                                choosesMember: account.owner == nil && model.household.memberList.count > 1,
                                member: member) { new, chosen, _ in
                    if let new {
                        PointsStore.setRate(new, on: account, member: chosen, place: place, context: context)
                    } else if let existing = account.pointsRateList.first(where: { $0.place == place && $0.member == chosen }) {
                        context.delete(existing)
                    }
                    context.saveReporting()
                }
            }
        }
        .sheet(isPresented: $choosingCategoryForAll) {
            PlaceCategoryPicker(place: place) { count, category in
                categoryResult = "\(count) \(count == 1 ? "transaction" : "transactions") at \(place.displayName) moved to \(category.path)."
            }
        }
        .alert(categoryResult ?? "", isPresented: Binding(get: { categoryResult != nil }, set: { if !$0 { categoryResult = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .alert("Website", isPresented: $editingWebsite) {
            TextField("e.g. koro.de", text: $websiteText)
                .tideCapitalization(.never)
                .tideKeyboard(.url)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let cleaned = LogoService.cleanDomain(websiteText)
                place.website = cleaned.isEmpty ? nil : cleaned
                context.saveReporting()
                Task { await LogoService.refetch(place, context: context) }
            }
        } message: {
            Text("Tides uses the website to find the right logo.")
        }
        .sheet(isPresented: $choosingCountry) {
            CountryPicker(selection: Binding(
                get: { place.countryCode ?? model.household.home },
                set: { place.countryCode = $0; context.saveReporting() }
            ), home: model.household.home)
        }
        .sheet(isPresented: $choosingMergeTarget) {
            MergePlaceSheet(source: place) { dismiss() }
        }
        .alert("Rename place", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                if let other = PlaceStore.rename(place, to: newName, context: context) {
                    collision = ObjectRef(object: other)
                }
            }
        } message: {
            Text("Renames this place on all its transactions.")
        }
        .alert(
            "“\(collision?.object.displayName ?? "")” already exists",
            isPresented: Binding(get: { collision != nil }, set: { if !$0 { collision = nil } }),
            presenting: collision
        ) { other in
            Button("Cancel", role: .cancel) {}
            Button("Merge") {
                PlaceStore.merge(place, into: other.object, context: context)
                dismiss()
            }
        } message: { other in
            Text("Merge \(place.displayName) into \(other.object.displayName)? All transactions move there.")
        }
    }

    // MARK: - Options menu

    static func object(_ uri: String, context: NSManagedObjectContext) -> NSManagedObject? {
        guard let url = URL(string: uri),
              let id = context.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url) else { return nil }
        return try? context.existingObject(with: id)
    }

    /// What the ⋯ menu shows, as plain values: the menu only redraws when
    /// one of these changes, so the page updating (logo, stats, saves)
    /// doesn't cancel the menu while it opens.
    private var menuState: PlaceOptionsMenu.State {
        let home = model.household.home
        let members = model.household.memberList
        var lines: [PlaceOptionsMenu.RateLine] = []
        for account in model.household.accountList where account.collectsPoints {
            let isJoint = account.owner == nil && members.count > 1
            let people: [Member?] = isJoint ? [nil] + members.map { Optional($0) } : [nil]
            for member in people {
                let rule = account.pointsRateList.first { $0.place == place && $0.member == member }
                let value = rule.map { RevPoints.describe($0.rate, currencySymbol: model.currency.symbol()) }
                    ?? (member == nil ? "account rate" : "same as everyone")
                let who = isJoint ? " · \(member?.displayName ?? "Everyone")" : ""
                lines.append(.init(account: PointsStore.key(account) ?? "", member: PointsStore.key(member),
                                   title: "\(account.displayName)\(who): \(value)"))
            }
        }
        return PlaceOptionsMenu.State(
            rateLines: lines,
            website: place.website,
            showsOriginalToggle: place.autoLogoClearData != nil && !place.autoLogoDisabled && place.logoData == nil,
            usesOriginal: place.autoLogoUseOriginal,
            removesAutoLogo: place.autoLogoData != nil && !place.autoLogoDisabled,
            findsLogo: LogoService.hasKey,
            country: "\(Country.flag(place.countryCode ?? home)) \(Country.name(place.countryCode ?? home))"
        )
    }

    private func perform(_ action: PlaceOptionsMenu.Action) {
        switch action {
        case .logo: editingLogo = true
        case .categoryForAll: choosingCategoryForAll = true
        case .subscriptions: separating = true
        case .rate(let line): pointsLine = line
        case .rename:
            newName = place.displayName
            renaming = true
        case .merge: choosingMergeTarget = true
        case .website:
            websiteText = place.website ?? ""
            editingWebsite = true
        case .useOriginal(let on):
            place.autoLogoUseOriginal = on
            context.saveReporting()
        case .removeAutoLogo:
            place.autoLogoDisabled = true
            context.saveReporting()
        case .findLogo:
            Task { await LogoService.refetch(place, context: context) }
        case .country: choosingCountry = true
        }
    }

    private func statTile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(TidePalette.secondaryText)
            Text(value)
                .font(.tideNumber(20, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}

/// A place's ⋯ menu. Built from plain values and compared by them, so it
/// isn't rebuilt (and its opening cancelled) when the page redraws.
struct PlaceOptionsMenu: View, Equatable {
    struct RateLine: Hashable, Identifiable {
        /// Object URIs (plain strings, so the menu compares by value).
        var account: String
        var member: String?
        var title: String
        var id: String { "\(account)-\(member ?? "all")" }
    }

    struct State: Equatable {
        var rateLines: [RateLine]
        var website: String?
        var showsOriginalToggle: Bool
        var usesOriginal: Bool
        var removesAutoLogo: Bool
        var findsLogo: Bool
        var country: String
    }

    enum Action {
        case logo, categoryForAll, subscriptions, rate(RateLine), rename, merge, website
        case useOriginal(Bool), removeAutoLogo, findLogo, country
    }

    let state: State
    let perform: (Action) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.state == rhs.state }

    var body: some View {
        Menu {
            Button("Change logo", systemImage: "photo.circle") { perform(.logo) }
            Button("Change category for all…", systemImage: "folder") { perform(.categoryForAll) }
            Button("Subscriptions here…", systemImage: "repeat.circle") { perform(.subscriptions) }
            if !state.rateLines.isEmpty {
                Menu {
                    ForEach(state.rateLines) { line in
                        Button(line.title) { perform(.rate(line)) }
                    }
                } label: {
                    Label("RevPoints rate here", systemImage: "sparkle")
                }
            }
            Button("Rename", systemImage: "pencil") { perform(.rename) }
            Button("Merge with…", systemImage: "arrow.triangle.merge") { perform(.merge) }
            Button(state.website == nil ? "Set website…" : "Website: \(state.website ?? "")", systemImage: "globe.europe.africa") {
                perform(.website)
            }
            if state.showsOriginalToggle {
                Toggle(isOn: Binding(get: { state.usesOriginal }, set: { perform(.useOriginal($0)) })) {
                    Label("Logo: original background", systemImage: "square.on.circle")
                }
            }
            if state.removesAutoLogo {
                Button("Remove automatic logo", systemImage: "xmark.circle") { perform(.removeAutoLogo) }
            } else if state.findsLogo {
                Button("Find logo", systemImage: "sparkles") { perform(.findLogo) }
            }
            Button("Country: \(state.country)", systemImage: "globe") { perform(.country) }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Place options")
    }
}

/// Picks another place to merge into.
struct MergePlaceSheet: View {
    @ObservedObject var source: Place
    var onMerged: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var confirming: ObjectRef<Place>?

    var body: some View {
        NavigationStack {
            TideList {
                ForEach(candidates, id: \.objectID) { place in
                    Button {
                        confirming = ObjectRef(object: place)
                    } label: {
                        HStack(spacing: 12) {
                            PlaceLogo(place: place, size: 36)
                            Text(place.displayName)
                            Spacer()
                            Text("\(place.visibleEntryList.count)")
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .tideSearchable(text: $search, prompt: "Search places")
            .navigationTitle("Merge \(source.displayName) into…")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
            .confirmationDialog("Merge places?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                                titleVisibility: .visible, presenting: confirming) { target in
                Button("Merge into \(target.object.displayName)", role: .destructive) {
                    PlaceStore.merge(source, into: target.object, context: context)
                    dismiss()
                    onMerged()
                }
            } message: { target in
                Text("All \(source.entryList.count) transactions from \(source.displayName) move to \(target.object.displayName).")
            }
        }
    }

    private var candidates: [Place] {
        let others = PlaceStore.ranked(in: model.household, context: context).filter { $0 != source }
        guard !search.isEmpty else { return others }
        let names = PlaceName.suggestions(for: search, in: others.map(\.displayName), limit: others.count)
        let byName = Dictionary(others.map { ($0.displayName, $0) }, uniquingKeysWith: { first, _ in first })
        return names.compactMap { byName[$0] }
    }
}

/// Chooses a place's logo: initial, emoji, symbol or photo, plus its color.
struct PlaceLogoEditor: View {
    @ObservedObject var place: Place
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    enum Style: String, CaseIterable, Identifiable {
        case initial = "Initial", emoji = "Emoji", symbol = "Symbol", photo = "Photo"
        var id: String { rawValue }
    }

    @State private var style: Style = .initial
    @State private var emoji = ""
    @State private var symbol = "cart.fill"
    @State private var colorName = ""
    @State private var photoData: Data?
    @State private var photoItem: PhotosPickerItem?
    /// The chosen photo before cropping, and how it's cropped.
    @State private var original: Data?
    @State private var crop = LogoCrop()
    @State private var photos = Memo()
    @State private var confirmingRemove = false

    var body: some View {
        NavigationStack {
            TideForm {
                if !(style == .photo && originalImage != nil) {
                    Section {
                        PlaceLogo(appearance: previewAppearance, size: 96)
                            .frame(maxWidth: .infinity)
                            .listRowBackground(Color.clear)
                    }
                }

                Section {
                    Picker("Style", selection: $style) {
                        ForEach(Style.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                switch style {
                case .initial:
                    EmptyView()
                case .emoji:
                    Section("Emoji") {
                        TextField("Type or paste one emoji", text: $emoji)
                            .font(.largeTitle)
                            .onChange(of: emoji) {
                                if let last = emoji.last, emoji.count > 1 { emoji = String(last) }
                            }
                    }
                case .symbol:
                    Section("Symbol") {
                        IconPicker(selection: $symbol, color: TidePalette.color(named: colorName.isEmpty ? nil : colorName))
                            .padding(.vertical, 4)
                    }
                case .photo:
                    Section("Photo") {
                        if let image = originalImage {
                            LogoCropView(image: image, crop: $crop)
                                .listRowBackground(Color.clear)
                        }
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label(original == nil ? "Choose a photo" : "Choose another photo", systemImage: "photo.on.rectangle")
                        }
                        if let automatic = place.autoLogoClearData ?? place.autoLogoData {
                            Button("Adjust the automatic logo", systemImage: "crop") {
                                original = automatic
                                crop = LogoCrop(background: place.autoLogoClearData != nil ? .clear : .white)
                            }
                        }
                        if original != nil {
                            Button("Remove photo", systemImage: "trash", role: .destructive) { confirmingRemove = true }
                        }
                    }
                }

                if style != .photo {
                    Section("Color") {
                        ColorSwatchPicker(selection: $colorName)
                            .padding(.vertical, 4)
                        if !colorName.isEmpty {
                            Button("Use automatic color") { colorName = "" }
                        }
                    }
                }
            }
            .navigationTitle(place.displayName)
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save)
                }
            }
            .confirmationDialog("Remove the photo for \(place.displayName)?", isPresented: $confirmingRemove, titleVisibility: .visible) {
                Button("Remove photo", role: .destructive) {
                    original = nil
                    photoData = nil
                    photoItem = nil
                    crop = LogoCrop()
                    style = .initial
                }
            } message: {
                Text(place.autoLogoData != nil && !place.autoLogoDisabled
                     ? "It shows its automatic logo again. Tap ✓ to save."
                     : "It shows its initial again. Tap ✓ to save.")
            }
            .onAppear(perform: load)
            .onChange(of: photoItem) {
                Task {
                    if let data = try? await photoItem?.loadTransferable(type: Data.self),
                       let kept = LogoImage.original(from: data), let image = UIImage(data: kept) {
                        original = kept
                        crop = LogoCrop(scale: LogoCrop.fillScale(width: image.size.width, height: image.size.height))
                    }
                }
            }
        }
    }

    /// Decoded once per photo, not on every step of a pinch or drag.
    private var originalImage: UIImage? {
        guard let original else { return nil }
        return photos("photo", "\(original.count)|\(original.hashValue)") { UIImage(data: original) }
    }

    /// The edited logo, before it's saved.
    private var previewAppearance: LogoAppearance {
        LogoAppearance(
            name: place.displayName,
            colorName: colorName.isEmpty ? nil : colorName,
            emoji: style == .emoji && !emoji.isEmpty ? emoji : nil,
            symbol: style == .symbol ? symbol : nil,
            imageData: style == .photo ? photoData : nil
        )
    }

    private func load() {
        colorName = place.colorName ?? ""
        emoji = place.emoji ?? ""
        symbol = place.symbol ?? "cart.fill"
        photoData = place.logoData
        original = place.logoOriginalData ?? place.logoData
        crop = place.logoCrop.flatMap(LogoCrop.init(encoded:)) ?? LogoCrop()
        if place.logoData != nil { style = .photo }
        else if place.emoji?.isEmpty == false { style = .emoji }
        else if place.symbol?.isEmpty == false { style = .symbol }
        else { style = .initial }
    }

    private func save() {
        let logo = previewAppearance
        place.colorName = logo.colorName
        place.emoji = logo.emoji
        place.symbol = logo.symbol
        if style == .photo, let image = originalImage {
            place.logoData = LogoImage.render(image, crop: crop.clamped())
            place.logoOriginalData = original
            place.logoCrop = crop.clamped().encoded
        } else {
            PlaceStore.removePhoto(place)
            place.logoData = logo.imageData
        }
        context.saveReporting()
        dismiss()
    }
}

/// Picks one category for every transaction at a place.
struct PlaceCategoryPicker: View {
    @ObservedObject var place: Place
    var onDone: (Int, BudgetCategory) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TideList {
                Section {
                    Text("Every transaction at \(place.displayName) moves to the category you pick (split transactions keep their split). New ones there will use it too.")
                        .font(.subheadline)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                ForEach([CategoryKind.expense, .income], id: \.self) { kind in
                    Section(kind.title) {
                        ForEach(model.household.pickableCategories([kind]), id: \.objectID) { category in
                            Button {
                                let count = PlaceStore.setCategory(category, forAllAt: place)
                                dismiss()
                                onDone(count, category)
                            } label: {
                                CategoryRow(category: category, detail: category.parent?.displayName)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Category for all")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }
}
