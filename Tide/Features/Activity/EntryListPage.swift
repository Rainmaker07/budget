import CoreData
import SwiftUI
import TideKit

/// A page of transactions behind a number in a report: a category in a trip,
/// a bar in a chart, a shop's RevPoints. Shows the total and opens each one.
struct EntryListPage: View {
    enum Order { case newest, largest, mostPoints }

    var title: String
    var subtitle: String?
    var entries: [LedgerEntry]
    var order: Order = .newest
    /// Shows the points earned instead of the amount on the right.
    var showsPoints = false

    @Environment(AppModel.self) private var model

    var body: some View {
        let sorted = Self.sorted(entries, by: order)
        let total = entries.reduce(Decimal(0)) { $0 + (showsPoints ? $1.points : $1.base) }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GlassCard {
                    VStack(alignment: .leading, spacing: 4) {
                        if let subtitle {
                            Text(subtitle).font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
                        }
                        Text(showsPoints ? "\(RevPoints.format(total)) points" : model.money(total).formatted())
                            .font(.tideNumber(28, weight: .bold))
                            .monospacedDigit()
                        Text("\(entries.count) \(entries.count == 1 ? "transaction" : "transactions")")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GlassCard(padding: 4) {
                    if sorted.isEmpty {
                        Text("No transactions.")
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.secondaryText)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(sorted, id: \.objectID) { entry in
                                NavigationLink {
                                    EntryDetailView(entry: entry)
                                } label: {
                                    row(entry)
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
        .scrollIndicators(.hidden)
        .tideBackground(model.snapshot.summary.health)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func row(_ entry: LedgerEntry) -> some View {
        if showsPoints {
            HStack(spacing: 8) {
                EntryRow(entry: entry, showsDate: true)
                Text("+\(RevPoints.format(entry.points))")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(TidePalette.accent(for: .calm))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        } else {
            EntryRow(entry: entry, showsDate: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
        }
    }

    static func sorted(_ entries: [LedgerEntry], by order: Order) -> [LedgerEntry] {
        switch order {
        case .newest: entries.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        case .largest: entries.sorted { abs($0.base) > abs($1.base) }
        case .mostPoints: entries.sorted { ($0.points, $0.date ?? .distantPast) > ($1.points, $1.date ?? .distantPast) }
        }
    }
}

/// Transactions to open from a report (a tapped bar or row).
struct ReportDrill: Identifiable, Hashable {
    var title: String
    var subtitle: String?
    var ids: [NSManagedObjectID]
    var order: EntryListPage.Order = .newest

    init(title: String, subtitle: String? = nil, entries: [LedgerEntry], order: EntryListPage.Order = .newest) {
        self.title = title
        self.subtitle = subtitle
        self.ids = entries.map(\.objectID)
        self.order = order
    }

    var id: String { "\(title)|\(subtitle ?? "")|\(ids.count)|\(ids.first?.uriRepresentation().absoluteString ?? "")" }
}

private struct ReportDrillPage: View {
    var drill: ReportDrill
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        EntryListPage(title: drill.title, subtitle: drill.subtitle,
                      entries: drill.ids.compactMap { try? context.existingObject(with: $0) as? LedgerEntry },
                      order: drill.order)
    }
}

extension View {
    /// Opens a report drill's transactions when it's set.
    func reportDrill(_ drill: Binding<ReportDrill?>) -> some View {
        navigationDestination(item: drill) { ReportDrillPage(drill: $0) }
    }
}
