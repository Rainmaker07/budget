#if os(macOS)
import AppKit
import CoreData
import SwiftUI
import TideKit

/// One transaction as the Mac's transaction list shows it.
struct MacTransactionRow: Identifiable {
    let id: NSManagedObjectID
    let date: Date
    let payee: String
    let category: String
    var account: String = ""
    /// Signed: money out is negative (sorting and the green of money in).
    let amount: Decimal
    let amountText: String
    let verified: Bool
    /// The account's balance after this transaction (account pages).
    var balance: Decimal = 0
    var balanceText: String = ""
}

/// The column a transaction list is sorted by, and which way.
struct MacTransactionSort: Equatable {
    enum Column: String, CaseIterable {
        case date = "Date", payee = "Payee", category = "Category", account = "Account", amount = "Amount", balance = "Balance after"

        fileprivate var isNumeric: Bool { self == .amount || self == .balance }
    }

    var column: Column = .date
    var ascending = false

    var comparators: [KeyPathComparator<MacTransactionRow>] {
        let order: SortOrder = ascending ? .forward : .reverse
        let first: KeyPathComparator<MacTransactionRow>
        switch column {
        case .date: first = KeyPathComparator(\.date, order: order)
        case .payee: first = KeyPathComparator(\.payee, order: order)
        case .category: first = KeyPathComparator(\.category, order: order)
        case .account: first = KeyPathComparator(\.account, order: order)
        case .amount: first = KeyPathComparator(\.amount, order: order)
        case .balance: first = KeyPathComparator(\.balance, order: order)
        }
        // Ties newest first.
        return column == .date ? [first] : [first, KeyPathComparator(\.date, order: .reverse)]
    }

    /// Clicking a column title: the same column again reverses it; a new one
    /// starts newest or largest first for dates and amounts, A first for names.
    mutating func choose(_ column: Column) {
        if self.column == column {
            ascending.toggle()
        } else {
            self.column = column
            ascending = !(column == .date || column.isNumeric)
        }
    }
}

/// The Mac's transaction list, shared by Activity and the account pages:
/// columns with click-to-sort titles, striped rows, 50 to a page with a page
/// bar (Settings → Transactions per page), click to select, double-click to open, right-click menu, ↑/↓ to move
/// the selection (across pages), Delete and Space.
///
/// Drawn by SwiftUI rather than the Mac table component (0.7.10): the table
/// keeps an AppKit view per cell, and putting those back into the window made
/// showing a screen again slow. For the same reason it uses no AppKit-backed
/// controls (borderless buttons, for one) in its rows.
struct MacTransactionList<RowMenu: View>: View {
    /// Settings → Transactions per page (Mac): 25, 50 (default) or 100.
    static var pageSizeKey: String { "settings.mac.pageSize" }
    static var pageSize: Int {
        let size = UserDefaults.standard.integer(forKey: pageSizeKey)
        return size > 0 ? size : 50
    }

    let rows: [MacTransactionRow]
    let columns: [MacTransactionSort.Column]
    @Binding var sort: MacTransactionSort
    @Binding var selection: NSManagedObjectID?
    @Binding var page: Int
    /// false: the list sits in its page's scroll view and grows with its rows.
    let scrolls: Bool
    let tint: Color
    let emptyText: String
    let onOpen: (NSManagedObjectID) -> Void
    let onToggleVerified: (NSManagedObjectID) -> Void
    let onDelete: (NSManagedObjectID) -> Void
    let onSpace: (NSManagedObjectID) -> KeyPress.Result
    let menu: (NSManagedObjectID) -> RowMenu

    @FocusState private var focused: Bool
    @AppStorage("settings.mac.pageSize") private var pageSize = 50

    init(rows: [MacTransactionRow], columns: [MacTransactionSort.Column], sort: Binding<MacTransactionSort>,
         selection: Binding<NSManagedObjectID?>, page: Binding<Int>, scrolls: Bool = true,
         tint: Color = TidePalette.accent(for: .calm), emptyText: String = "No transactions",
         onOpen: @escaping (NSManagedObjectID) -> Void,
         onToggleVerified: @escaping (NSManagedObjectID) -> Void,
         onDelete: @escaping (NSManagedObjectID) -> Void,
         onSpace: @escaping (NSManagedObjectID) -> KeyPress.Result,
         @ViewBuilder menu: @escaping (NSManagedObjectID) -> RowMenu) {
        self.rows = rows
        self.columns = columns
        _sort = sort
        _selection = selection
        _page = page
        self.scrolls = scrolls
        self.tint = tint
        self.emptyText = emptyText
        self.onOpen = onOpen
        self.onToggleVerified = onToggleVerified
        self.onDelete = onDelete
        self.onSpace = onSpace
        self.menu = menu
    }

    private static var dateWidth: CGFloat { 110 }
    private static var numberWidth: CGFloat { 120 }
    private static var checkWidth: CGFloat { 24 }
    private static var spacing: CGFloat { 12 }
    private static var rowHeight: CGFloat { 28 }

    var body: some View {
        let paging = Paging(total: rows.count, pageSize: pageSize)
        let current = paging.clamped(page)
        let shown = Array(rows[paging.range(of: current)])
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header
                Divider()
                if scrolls {
                    ScrollView {
                        rowStack(shown)
                    }
                    .overlay { emptyNote(shown) }
                } else {
                    rowStack(shown)
                        .overlay { emptyNote(shown) }
                        .frame(minHeight: shown.isEmpty ? 60 : 0)
                }
                if paging.isPaged {
                    Divider()
                    pageBar(paging, current: current, proxy: proxy)
                }
            }
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .clipShape(.rect(cornerRadius: 14))
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .modifier(ListKeys(delete: {
                if let selection { onDelete(selection) }
            }, space: {
                guard let selection else { return .ignored }
                return onSpace(selection)
            }, verify: {
                guard let selection else { return .ignored }
                onToggleVerified(selection)
                return .handled
            }, move: { step in
                move(step, proxy: proxy)
            }))
        }
    }

    private enum Anchor: Hashable { case top }

    private func rowStack(_ shown: [MacTransactionRow]) -> some View {
        LazyVStack(spacing: 0) {
            Color.clear.frame(height: 0).id(Anchor.top)
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                rowView(row, striped: !index.isMultiple(of: 2))
                    .id(row.id)
            }
        }
    }

    @ViewBuilder
    private func emptyNote(_ shown: [MacTransactionRow]) -> some View {
        if shown.isEmpty {
            Text(emptyText).foregroundStyle(TidePalette.secondaryText)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: Self.spacing) {
            ForEach(columns, id: \.self) { column in
                headerButton(column)
            }
            Image(systemName: "checkmark")
                .frame(width: Self.checkWidth)
                .accessibilityLabel("Verified")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(TidePalette.secondaryText)
        .padding(.horizontal, 12)
        .frame(height: 28)
    }

    private func headerButton(_ column: MacTransactionSort.Column) -> some View {
        let isSorted = sort.column == column
        return Button {
            sort.choose(column)
            page = 0
        } label: {
            HStack(spacing: 3) {
                Text(column.rawValue)
                    .foregroundStyle(isSorted ? Color.primary : TidePalette.secondaryText)
                if isSorted {
                    Image(systemName: sort.ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .lineLimit(1)
            // The whole column title is clickable, not just its words.
            .columnFrame(column)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Sort by \(column.rawValue.lowercased())")
        .accessibilityValue(isSorted ? (sort.ascending ? "Sorted ascending" : "Sorted descending") : "")
    }

    // MARK: - Rows

    private func rowView(_ row: MacTransactionRow, striped: Bool) -> some View {
        let selected = selection == row.id
        let date = row.date.formatted(.dateTime.day().month(.abbreviated).year())
        return HStack(spacing: Self.spacing) {
            ForEach(columns, id: \.self) { column in
                cell(column, row: row, date: date, selected: selected)
                    .columnFrame(column)
            }
            Button {
                onToggleVerified(row.id)
            } label: {
                Image(systemName: row.verified ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.white : (row.verified ? TidePalette.income : TidePalette.secondaryText))
                    .contentShape(.rect)
            }
            // Plain, not borderless: a borderless button is an AppKit view.
            .buttonStyle(.plain)
            .frame(width: Self.checkWidth)
            .help(row.verified ? "Verified (press V to undo)" : "Not verified (select and press V)")
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: Self.rowHeight)
        .background(selected ? tint : (striped ? Color.primary.opacity(0.04) : Color.clear))
        .contentShape(.rect)
        .onTapGesture { click(row.id) }
        .contextMenu { menu(row.id) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(row, date: date))
        .accessibilityValue(row.verified ? "Verified" : "")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selection = row.id }
        .accessibilityAction(named: "Open") { onOpen(row.id) }
        .accessibilityAction(named: row.verified ? "Mark as Not Verified" : "Mark as Verified") { onToggleVerified(row.id) }
        .accessibilityAction(named: "Delete") { onDelete(row.id) }
    }

    @ViewBuilder
    private func cell(_ column: MacTransactionSort.Column, row: MacTransactionRow, date: String, selected: Bool) -> some View {
        let secondary: Color = selected ? .white.opacity(0.85) : TidePalette.secondaryText
        switch column {
        case .date:
            Text(date).foregroundStyle(secondary)
        case .payee:
            Text(row.payee).fontWeight(.medium).foregroundStyle(selected ? Color.white : Color.primary)
        case .category:
            Text(row.category).foregroundStyle(secondary)
        case .account:
            Text(row.account).foregroundStyle(secondary)
        case .amount:
            Text(row.amountText)
                .monospacedDigit()
                .fontWeight(.semibold)
                .foregroundStyle(selected ? Color.white : (row.amount > 0 ? TidePalette.income : Color.primary))
        case .balance:
            Text(row.balanceText).monospacedDigit().foregroundStyle(secondary)
        }
    }

    private func accessibilityText(_ row: MacTransactionRow, date: String) -> String {
        var parts = [row.payee, row.category, row.amountText, date]
        if columns.contains(.account), !row.account.isEmpty { parts.append(row.account) }
        if columns.contains(.balance), !row.balanceText.isEmpty { parts.append("balance after \(row.balanceText)") }
        return parts.joined(separator: ", ")
    }

    // MARK: - Pages

    private func pageBar(_ paging: Paging, current: Int, proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 4) {
            Text(paging.label(for: current))
                .monospacedDigit()
                .foregroundStyle(TidePalette.secondaryText)
            Spacer(minLength: 12)
            pageStep("chevron.left", "Previous page", enabled: current > 0) { go(to: current - 1, proxy: proxy) }
            ForEach(Array(paging.buttons(current: current).enumerated()), id: \.offset) { _, item in
                if let item {
                    let isOn = item == current
                    // The whole tile is the button, not just the digits.
                    Button { go(to: item, proxy: proxy) } label: {
                        Text("\(item + 1)")
                            .monospacedDigit()
                            .fontWeight(isOn ? .semibold : .regular)
                            .foregroundStyle(isOn ? Color.white : Color.primary)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 28, minHeight: 26)
                            .background(isOn ? tint : Color.primary.opacity(0.06), in: .rect(cornerRadius: 7))
                            .contentShape(.rect(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                        .accessibilityLabel("Page \(item + 1)")
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                } else {
                    Text("…")
                        .foregroundStyle(TidePalette.secondaryText)
                        .frame(minWidth: 20)
                        .accessibilityHidden(true)
                }
            }
            pageStep("chevron.right", "Next page", enabled: current < paging.pageCount - 1) { go(to: current + 1, proxy: proxy) }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private func pageStep(_ symbol: String, _ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .frame(width: 28, height: 26)
                .background(Color.primary.opacity(enabled ? 0.06 : 0.03), in: .rect(cornerRadius: 7))
                .contentShape(.rect(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(title)
        .accessibilityLabel(title)
    }

    /// A page chosen in the page bar: shown from its first row.
    private func go(to target: Int, proxy: ScrollViewProxy) {
        page = target
        DispatchQueue.main.async { proxy.scrollTo(Anchor.top, anchor: .top) }
    }

    // MARK: - Selection

    private func click(_ id: NSManagedObjectID) {
        selection = id
        focused = true
        if NSApp.currentEvent?.clickCount == 2 { onOpen(id) }
    }

    /// ↑/↓: the previous or next transaction, onto the next page when the
    /// selection leaves this one, kept in view.
    private func move(_ step: Int, proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let target: Int
        if let id = selection, let index = rows.firstIndex(where: { $0.id == id }) {
            target = min(max(0, index + step), rows.count - 1)
        } else {
            target = Paging(total: rows.count, pageSize: pageSize).range(of: page).lowerBound
        }
        let id = rows[target].id
        selection = id
        page = target / max(1, pageSize)
        DispatchQueue.main.async { proxy.scrollTo(id) }
        return .handled
    }

    /// The page holding a transaction (to show one picked elsewhere, such as
    /// on an account's graph).
    static func page(of id: NSManagedObjectID, in rows: [MacTransactionRow]) -> Int? {
        rows.firstIndex { $0.id == id }.map { $0 / pageSize }
    }
}

/// Delete, Space, V (verify) and ↑/↓ for the list, switched off while its screen is a
/// hidden tab (it can keep keyboard focus when another tab is shown).
private struct ListKeys: ViewModifier {
    @Environment(\.tideTabActive) private var active
    let delete: () -> Void
    let space: () -> KeyPress.Result
    let verify: () -> KeyPress.Result
    let move: (Int) -> KeyPress.Result

    func body(content: Content) -> some View {
        content
            .onDeleteCommand(perform: active ? delete : nil)
            .onKeyPress(.space) { active ? space() : .ignored }
            // V marks the selected transaction verified (again: not verified).
            .onKeyPress(KeyEquivalent("v")) { active ? verify() : .ignored }
            .onKeyPress(.upArrow) { active ? move(-1) : .ignored }
            .onKeyPress(.downArrow) { active ? move(1) : .ignored }
    }
}

private extension View {
    /// Dates and figures get a fixed width; names share what's left.
    @ViewBuilder
    func columnFrame(_ column: MacTransactionSort.Column) -> some View {
        switch column {
        case .date: frame(width: 110, alignment: .leading)
        case .amount, .balance: frame(width: 120, alignment: .trailing)
        case .payee, .category, .account: frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
    }
}
#endif
