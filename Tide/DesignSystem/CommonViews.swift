import CoreData
import SwiftUI
import TideKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// A round glass action with its label underneath, like Wallet's quick
/// actions. The label never wraps; at very large text sizes only the icon
/// shows (VoiceOver still reads the label).
struct QuickActionButton: View {
    var title: String
    var systemImage: String
    var tint: Color = .accentColor
    var role: ButtonRole?
    var action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            ViewThatFits(in: .horizontal) {
                VStack(spacing: 6) {
                    icon
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(tint)
                }
                icon
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var icon: some View {
        Image(systemName: systemImage)
            .font(.title3.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 56, height: 56)
            .glassEffect(.regular.tint(tint.opacity(0.12)).interactive(), in: .circle)
    }
}

#if os(iOS)
/// Presents the system share sheet for files.
struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif

/// A shareable file wrapper for `.sheet(item:)`.
struct SharedFile: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// Searchable list of all countries with flags.
struct CountryPicker: View {
    @Binding var selection: String
    var home: String
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var search = ""
    @State private var recent: [String] = []

    var body: some View {
        NavigationStack {
            TideList {
                if search.isEmpty {
                    Section("Home") { row(home) }
                    if !recent.isEmpty {
                        Section("Recent") { ForEach(recent, id: \.self) { row($0) } }
                    }
                }
                Section {
                    ForEach(filtered, id: \.self) { row($0) }
                }
            }
            .tideSearchable(text: $search, prompt: "Search countries")
            .task { recent = TripStore.recentCountries(model.household, context: context).filter { $0 != home } }
            .navigationTitle("Country")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }

    /// Sorted by name once (it's about 250 localized names).
    private static let allCountries = Country.all()

    private var filtered: [String] {
        let all = Self.allCountries
        guard !search.isEmpty else { return all }
        let query = PlaceName.key(search)
        return all.filter { PlaceName.key(Country.name($0)).contains(query) || $0.lowercased() == query }
    }

    private func row(_ code: String) -> some View {
        Button {
            // Close first, then apply: the tap answers at once.
            dismiss()
            let binding = $selection
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { binding.wrappedValue = code }
        } label: {
            HStack {
                Text(Country.flag(code)).font(.title3)
                Text(Country.name(code))
                Spacer()
                if code == selection {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Searchable list of all currencies.
struct CurrencyPicker: View {
    @Binding var selection: CurrencyCode
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            TideList {
                ForEach(filtered, id: \.self) { code in
                Button {
                    selection = CurrencyCode(code)
                    dismiss()
                } label: {
                    HStack {
                        Text(code).font(.body.monospaced().weight(.semibold)).frame(width: 52, alignment: .leading)
                        Text(CurrencyCode(code).localizedName())
                        Spacer()
                        if code == selection.rawValue { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                }
            }
            .tideSearchable(text: $search, prompt: "Search, e.g. rupee or INR")
            .navigationTitle("Currency")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }

    private var filtered: [String] {
        let all = Locale.commonISOCurrencyCodes
        guard !search.isEmpty else { return all }
        let query = PlaceName.key(search)
        return all.filter { $0.lowercased().contains(query) || PlaceName.key(CurrencyCode($0).localizedName()).contains(query) }
    }
}

/// Every month that has transactions (plus the current one), by year.
struct MonthHistorySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var memo = Memo()

    var body: some View {
        let months = memo("months", "\(model.dataVersion)") { monthTotals() }
        let years = Dictionary(grouping: months.keys) { $0.year }
        NavigationStack {
            TideList {
                ForEach(years.keys.sorted(by: >), id: \.self) { year in
                    Section(String(year)) {
                        ForEach((years[year] ?? []).sorted(by: >)) { month in
                            Button {
                                model.month = month
                                dismiss()
                            } label: {
                                HStack {
                                    Text(month.labelDate().formatted(.dateTime.month(.wide)))
                                        .fontWeight(month == model.month ? .semibold : .regular)
                                    Spacer()
                                    Text(model.money(months[month] ?? 0).formatted(cents: false))
                                        .monospacedDigit()
                                        .foregroundStyle(TidePalette.secondaryText)
                                    if month == model.month {
                                        Image(systemName: "checkmark").foregroundStyle(.tint)
                                    }
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Months")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Spending per month for every month with transactions.
    private func monthTotals() -> [MonthKey: Decimal] {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = LedgerEntry.visible(NSPredicate(format: "household == %@", model.household))
        var totals: [MonthKey: Decimal] = [MonthKey(date: .now): 0]
        for entry in (try? context.fetch(request)) ?? [] {
            guard let date = entry.date else { continue }
            totals[MonthKey(date: date), default: 0] += entry.kind == .expense && !entry.isPending ? entry.counted : 0
        }
        return totals
    }
}

/// One choice in a `PopoverPicker`.
struct PickerOption: Identifiable {
    var id: String
    var title: String
    var subtitle: String?
    var systemImage: String?
    var color: Color?
    var isSelected = false
    var action: () -> Void
}

/// A choice list that opens as a small popover next to its row. Unlike a
/// `Menu` inside a glass card, the card stays in place behind it.
struct PopoverPicker<Label: View>: View {
    var options: [PickerOption]
    @ViewBuilder var label: Label
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: { label }
            .buttonStyle(.plain)
            .popover(isPresented: $isOpen) {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(options) { option in
                            Button {
                                // Close first; the change (and the recalculation it
                                // causes) follows once the popover is gone.
                                isOpen = false
                                let action = option.action
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { action() }
                            } label: {
                                HStack(spacing: 12) {
                                    if let symbol = option.systemImage {
                                        Image(symbol: symbol)
                                            .foregroundStyle(option.color ?? TidePalette.accent(for: .calm))
                                            .frame(width: 24)
                                    }
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(option.title).foregroundStyle(.primary)
                                        if let subtitle = option.subtitle {
                                            Text(subtitle).font(.caption).foregroundStyle(TidePalette.secondaryText)
                                        }
                                    }
                                    Spacer(minLength: 12)
                                    if option.isSelected {
                                        Image(systemName: "checkmark")
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(TidePalette.accent(for: .calm))
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(option.isSelected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(minWidth: 260, idealWidth: 300, maxHeight: 420)
                .fixedSize(horizontal: false, vertical: options.count <= 7)
                .presentationCompactAdaptation(.popover)
            }
    }
}
