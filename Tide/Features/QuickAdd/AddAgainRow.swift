import CoreData
import SwiftUI
import TideKit

/// Purchases made several times lately, one tap away while the form is still
/// empty. A tap fills everything in; you still check it and press Add.
struct AddAgainRow: View {
    var entries: [LedgerEntry]
    var onSelect: (LedgerEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add again")
                .font(.caption.weight(.semibold))
                .foregroundStyle(TidePalette.secondaryText)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(entries, id: \.objectID) { entry in
                        Button { onSelect(entry) } label: {
                            HStack(spacing: 8) {
                                EntryLogo(entry: entry, size: 26)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Text(entry.original.formatted())
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(TidePalette.secondaryText)
                                }
                            }
                            .padding(.leading, 8)
                            .padding(.trailing, 14)
                            .frame(height: 46)
                            .contentShape(.capsule)
                            .glassEffect(.regular.interactive(), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .padding(.horizontal, -16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Your repeated purchases of the last three months. Recurring items add
    /// themselves, and split ones rarely repeat: both are left out.
    @MainActor
    static func candidates(_ household: Household, context: NSManagedObjectContext, now: Date = .now) -> [LedgerEntry] {
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = LedgerEntry.visible(NSPredicate(
            format: "household == %@ AND kindRaw == %@ AND isPending == NO AND recurringRule == nil AND date >= %@ AND date <= %@",
            household, EntryKind.expense.rawValue, now.addingTimeInterval(-90 * 86_400) as NSDate, now as NSDate))
        request.relationshipKeyPathsForPrefetching = ["place", "category"]
        let entries = context.readAll(request).filter { !$0.paidByOther && $0.place != nil && $0.category != nil && !$0.isSplit }
        let items = entries.map { entry in
            FrequentPurchases.Item(id: entry.objectID, key: [
                PlaceName.key(entry.placeName ?? ""), "\(entry.original.amount)", entry.original.currency.rawValue,
                entry.category?.objectID.uriRepresentation().absoluteString ?? "",
            ].joined(separator: "|"), date: entry.date ?? .distantPast)
        }
        let byID = Dictionary(entries.map { ($0.objectID, $0) }, uniquingKeysWith: { first, _ in first })
        return FrequentPurchases.rank(items).compactMap { byID[$0] }
    }
}
