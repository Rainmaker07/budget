#if os(macOS)
import CoreData
import SwiftUI
import TideKit

/// Accounts, budgets and places as sortable tables (Go menu ⌘6 – ⌘8).
enum MacTable: String, Identifiable, CaseIterable {
    case accounts, budgets, places
    var id: String { rawValue }

    var title: String {
        switch self {
        case .accounts: "Accounts"
        case .budgets: "Budgets"
        case .places: "Places"
        }
    }

    var symbol: String {
        switch self {
        case .accounts: "building.columns"
        case .budgets: "chart.pie"
        case .places: "mappin.and.ellipse"
        }
    }
}

/// The sheet holding one of the tables.
struct MacTableSheet: View {
    let table: MacTable
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(table.title, systemImage: table.symbol)
                    .font(.title2.weight(.bold))
                if table == .budgets {
                    Text(model.month.labelDate().formatted(.dateTime.month(.wide).year()))
                        .foregroundStyle(TidePalette.secondaryText)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
            switch table {
            case .accounts: AccountsTable(onClose: { dismiss() })
            case .budgets: BudgetsTable()
            case .places: PlacesTable()
            }
        }
        .frame(minWidth: 760, minHeight: 520)
    }
}

private struct MacAccountRow: Identifiable {
    let id: NSManagedObjectID
    let name: String
    let kind: String
    let institution: String
    let balance: Decimal
    let balanceText: String
}

private struct AccountsTable: View {
    var onClose: () -> Void
    @Environment(AppModel.self) private var model
    @State private var selection: NSManagedObjectID?
    @State private var sortOrder = [KeyPathComparator(\MacAccountRow.name)]

    var body: some View {
        let _ = model.dataVersion
        let rows = AccountStore.ownBalanceAccounts(model.household).filter { !$0.isArchived }.map { account in
            let balance = AccountStore.balance(of: account)
            return MacAccountRow(id: account.objectID, name: account.displayName, kind: account.kind.title,
                              institution: account.institution ?? "", balance: balance,
                              balanceText: Money(balance, account.currency).formatted())
        }.sorted(using: sortOrder)
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Account", value: \.name) { Text($0.name).fontWeight(.medium) }
                .width(min: 160, ideal: 240)
            TableColumn("Type", value: \.kind)
                .width(min: 110, ideal: 150)
            TableColumn("Institution", value: \.institution)
                .width(min: 110, ideal: 170)
            TableColumn("Balance", value: \.balance) { row in
                Text(row.balanceText).monospacedDigit()
            }
            .width(min: 110, ideal: 140)
        }
        .contextMenu(forSelectionType: NSManagedObjectID.self) { _ in } primaryAction: { ids in
            guard let id = ids.first else { return }
            model.accountFilter = id
            model.pocketFilter = nil
            model.selectedTab = .activity
            onClose()
        }
        Text("Double-click an account to see its transactions.")
            .font(.footnote)
            .foregroundStyle(TidePalette.secondaryText)
            .padding(10)
    }
}

private struct MacBudgetRow: Identifiable {
    let id: NSManagedObjectID
    let name: String
    let budgeted: Decimal
    let carryover: Decimal
    let spent: Decimal
    let remaining: Decimal
}

private struct BudgetsTable: View {
    @Environment(AppModel.self) private var model
    @State private var sortOrder = [KeyPathComparator(\MacBudgetRow.name)]

    var body: some View {
        let lines = model.snapshot.lines
        let rows = model.household.categoryList.filter { $0.kind == .expense }.compactMap { category -> MacBudgetRow? in
            guard let line = lines[category.objectID], line.budgeted != 0 || line.actual != 0 || line.carryover != 0 else { return nil }
            return MacBudgetRow(id: category.objectID, name: category.path, budgeted: line.budgeted, carryover: line.carryover,
                             spent: line.actual, remaining: line.remaining)
        }.sorted(using: sortOrder)
        Table(rows, sortOrder: $sortOrder) {
            TableColumn("Category", value: \.name) { Text($0.name).fontWeight(.medium) }
                .width(min: 160, ideal: 260)
            TableColumn("Budget", value: \.budgeted) { money($0.budgeted) }
            TableColumn("Carried over", value: \.carryover) { money($0.carryover) }
            TableColumn("Spent", value: \.spent) { money($0.spent) }
            TableColumn("Left", value: \.remaining) { row in
                money(row.remaining)
                    .foregroundStyle(row.remaining < 0 ? TidePalette.over : Color.primary)
            }
        }
    }

    private func money(_ amount: Decimal) -> some View {
        Text(Money(amount, model.currency).formatted()).monospacedDigit()
    }
}

private struct MacPlaceRow: Identifiable {
    let id: NSManagedObjectID
    let name: String
    let visits: Int
    let spent: Decimal
    let last: Date
}

private struct PlacesTable: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var sortOrder = [KeyPathComparator(\MacPlaceRow.spent, order: .reverse)]

    var body: some View {
        let _ = model.dataVersion
        let rows = PlaceStore.all(in: model.household, context: context).compactMap { place -> MacPlaceRow? in
            let entries = place.visibleEntryList
            guard !entries.isEmpty else { return nil }
            let spent = entries.filter { $0.kind == .expense }.reduce(Decimal(0)) { $0 + $1.base }
            let last = entries.compactMap(\.date).max() ?? .distantPast
            return MacPlaceRow(id: place.objectID, name: place.displayName, visits: entries.count, spent: spent, last: last)
        }.sorted(using: sortOrder)
        Table(rows, sortOrder: $sortOrder) {
            TableColumn("Place", value: \.name) { Text($0.name).fontWeight(.medium) }
                .width(min: 160, ideal: 260)
            TableColumn("Transactions", value: \.visits) { Text("\($0.visits)").monospacedDigit() }
                .width(min: 90, ideal: 110)
            TableColumn("Spent", value: \.spent) { row in
                Text(Money(row.spent, model.currency).formatted()).monospacedDigit()
            }
            .width(min: 110, ideal: 140)
            TableColumn("Last", value: \.last) { row in
                Text(row.last, format: .dateTime.day().month(.abbreviated).year())
                    .foregroundStyle(TidePalette.secondaryText)
            }
            .width(min: 100, ideal: 120)
        }
    }
}
#endif
