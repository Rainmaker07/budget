import CoreData
import SwiftUI
import TideKit
import UIKit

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

/// Presents the system share sheet for files.
struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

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
    @State private var search = ""

    var body: some View {
        NavigationStack {
            TideList {
                if search.isEmpty {
                    Section("Home") { row(home) }
                }
                Section {
                    ForEach(filtered, id: \.self) { row($0) }
                }
            }
            .searchable(text: $search, prompt: "Search countries")
            .navigationTitle("Country")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }

    private var filtered: [String] {
        let all = Country.all()
        guard !search.isEmpty else { return all }
        let query = PlaceName.key(search)
        return all.filter { PlaceName.key(Country.name($0)).contains(query) || $0.lowercased() == query }
    }

    private func row(_ code: String) -> some View {
        Button {
            selection = code
            dismiss()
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
            .searchable(text: $search, prompt: "Search, e.g. rupee or INR")
            .navigationTitle("Currency")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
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

    var body: some View {
        let months = monthTotals()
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
                                    Text(month.firstDay().formatted(.dateTime.month(.wide)))
                                        .fontWeight(month == model.month ? .semibold : .regular)
                                    Spacer()
                                    Text(model.money(months[month] ?? 0).formatted(cents: false))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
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
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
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
        request.predicate = NSPredicate(format: "household == %@", model.household)
        var totals: [MonthKey: Decimal] = [MonthKey(date: .now): 0]
        for entry in (try? context.fetch(request)) ?? [] {
            guard let date = entry.date else { continue }
            totals[MonthKey(date: date), default: 0] += entry.kind == .expense && !entry.isPending ? entry.base : 0
        }
        return totals
    }
}
