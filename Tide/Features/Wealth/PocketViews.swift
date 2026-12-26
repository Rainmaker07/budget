import CoreData
import SwiftUI
import TideKit

/// Pockets on an account page (0.5.10): sub-accounts that keep money apart,
/// each with its balance, plus what's left unassigned.
struct PocketsCard: View {
    @ObservedObject var account: Account
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var moving = false

    var body: some View {
        let pockets = account.pocketList
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Pockets", detail: pockets.isEmpty ? nil : "\(pockets.count)")
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    if pockets.isEmpty {
                        Text("Keep money apart inside \(account.displayName) for different things, like holidays or bills. Your balance stays the same.")
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    } else {
                        ForEach(pockets, id: \.objectID) { pocket in
                            NavigationLink {
                                PocketDetailView(pocket: pocket)
                            } label: {
                                row(icon: pocket.symbol, color: pocket.color, title: pocket.displayName,
                                    amount: PocketStore.balance(of: pocket), chevron: true)
                            }
                            .buttonStyle(.plain)
                            Divider().padding(.leading, 52)
                        }
                        row(icon: "tray", color: .gray, title: "Unassigned", amount: PocketStore.unassigned(account), chevron: false)
                    }
                    Divider().padding(.leading, 12)
                    HStack(spacing: 10) {
                        Button("Add pocket", systemImage: "plus") { adding = true }
                        Spacer()
                        if !pockets.isEmpty {
                            Button("Move money", systemImage: "arrow.left.arrow.right") { moving = true }
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(12)
                }
            }
        }
        .sheet(isPresented: $adding) { PocketEditorView(account: account, pocket: nil) }
        .sheet(isPresented: $moving) { PocketMoveSheet(account: account, from: nil, to: nil) }
    }

    private func row(icon: String, color: Color, title: String, amount: Decimal, chevron: Bool) -> some View {
        HStack(spacing: 12) {
            IconBadge(systemName: icon, color: color, size: 30)
            Text(title).font(.subheadline.weight(.medium))
            Spacer()
            Text(Money(amount, account.currency).formatted())
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(amount < 0 ? TidePalette.accent(for: .over) : .primary)
            if chevron { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
        }
        .padding(12)
        .contentShape(.rect)
    }
}

/// Adds or edits a pocket: name, starting balance, color, symbol.
struct PocketEditorView: View {
    let account: Account
    let pocket: Pocket?

    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var opening: Decimal = 0
    @State private var colorName = "teal"
    @State private var icon = "tray.fill"
    @State private var loaded = false

    private static let icons = ["tray.fill", "airplane", "house.fill", "car.fill", "gift.fill", "cart.fill", "heart.fill",
                                "graduationcap.fill", "banknote.fill", "star.fill", "fork.knife", "wrench.and.screwdriver.fill"]

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    TextField("Name (e.g. Holiday)", text: $name)
                    AmountTextField(title: "Balance now", value: $opening, currency: account.currency, allowsNegative: true)
                } footer: {
                    Text(pocket == nil
                         ? "How much of \(account.displayName) is already set aside for this. It moves out of Unassigned."
                         : "Corrects the pocket's starting balance. Transactions tagged to it are added on top.")
                }
                Section("Symbol") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(Self.icons, id: \.self) { symbol in
                            Button { icon = symbol } label: {
                                Image(systemName: symbol)
                                    .frame(width: 40, height: 40)
                                    .background(icon == symbol ? TidePalette.color(named: colorName).opacity(0.25) : .clear, in: .circle)
                                    .foregroundStyle(TidePalette.color(named: colorName))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Section("Color") {
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(TidePalette.names, id: \.self) { color in
                                Button { colorName = color } label: {
                                    Circle().fill(TidePalette.color(named: color)).frame(width: 30, height: 30)
                                        .overlay { if colorName == color { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .navigationTitle(pocket == nil ? "New pocket" : "Edit pocket")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let pocket {
                    name = pocket.displayName
                    opening = pocket.opening
                    colorName = pocket.colorName ?? "teal"
                    icon = pocket.symbol
                }
            }
        }
        .presentationDetents([.large])
    }

    private func save() {
        if let pocket {
            pocket.name = name.trimmingCharacters(in: .whitespaces)
            pocket.openingBalance = opening.number
            pocket.colorName = colorName
            pocket.icon = icon
            context.saveReporting()
        } else {
            PocketStore.create(name: name, icon: icon, color: colorName, opening: opening, in: account, context: context)
        }
        dismiss()
    }
}

/// Moves money between two pockets (or the unassigned part) of an account.
struct PocketMoveSheet: View {
    let account: Account
    var from: Pocket?
    var to: Pocket?

    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var source: Pocket?
    @State private var target: Pocket?
    @State private var amount: Decimal = 0
    @State private var date = Date.now
    @State private var loaded = false

    var body: some View {
        let pockets = account.pocketList
        let overdraws = amount > 0 && PocketStore.wouldOverdraw(source, in: account, taking: amount)
        NavigationStack {
            TideForm {
                Section {
                    Picker("From", selection: $source) {
                        Text("Unassigned").tag(Pocket?.none)
                        ForEach(pockets, id: \.objectID) { Text($0.displayName).tag(Optional($0)) }
                    }
                    Picker("To", selection: $target) {
                        Text("Unassigned").tag(Pocket?.none)
                        ForEach(pockets, id: \.objectID) { Text($0.displayName).tag(Optional($0)) }
                    }
                    AmountTextField(title: "Amount", value: $amount, currency: account.currency, focusOnAppear: true)
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                } footer: {
                    Text("A move between pockets doesn't change \(account.displayName)'s balance, your spending or your budgets.")
                }
                if overdraws {
                    Section {
                        Label("\(source?.displayName ?? "Unassigned") only has \(Money(source.map { PocketStore.balance(of: $0) } ?? PocketStore.unassigned(account), account.currency).formatted()). This takes it below zero.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.accent(for: .watch))
                    }
                }
            }
            .navigationTitle("Move money")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move") {
                        PocketStore.move(amount, from: source, to: target, in: account, on: date, context: context)
                        dismiss()
                    }
                    .disabled(amount <= 0 || source == target)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                source = from
                target = to ?? account.pocketList.first { $0 != from }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// One pocket: its balance and the transactions tagged to it.
struct PocketDetailView: View {
    @ObservedObject var pocket: Pocket
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var moving = false
    @State private var confirmingDelete = false

    var body: some View {
        let account = pocket.account
        let currency = account?.currency ?? .eur
        let balance = PocketStore.balance(of: pocket)
        let entries = PocketStore.entries(for: pocket)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 8) {
                    IconBadge(systemName: pocket.symbol, color: pocket.color, size: 64)
                    Text(pocket.displayName).font(.title2.weight(.semibold))
                    Text(Money(balance, currency).formatted())
                        .font(.tideNumber(40, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(balance < 0 ? TidePalette.accent(for: .over) : .primary)
                    if let account {
                        Text("Inside \(account.displayName)").foregroundStyle(TidePalette.secondaryText)
                    }
                    if balance < 0 {
                        Label("Below zero: more went out of this pocket than is in it.", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(TidePalette.accent(for: .watch))
                    }
                }
                .frame(maxWidth: .infinity)

                SectionHeader(title: "Transactions", detail: "\(entries.count)")
                GlassCard(padding: 4) {
                    LazyVStack(spacing: 0) {
                        ForEach(entries.prefix(200), id: \.objectID) { entry in
                            NavigationLink {
                                EntryDetailView(entry: entry)
                            } label: {
                                EntryRow(entry: entry, showsDate: true)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)
                        }
                        if entries.isEmpty {
                            Text("Nothing tagged to this pocket yet.")
                                .font(.subheadline)
                                .foregroundStyle(TidePalette.secondaryText)
                                .padding(12)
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
                Menu {
                    Button("Move money", systemImage: "arrow.left.arrow.right") { moving = true }
                    Button("Edit pocket", systemImage: "pencil") { editing = true }
                    Divider()
                    Button("Delete pocket", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $editing) { if let account = pocket.account { PocketEditorView(account: account, pocket: pocket) } }
        .sheet(isPresented: $moving) { if let account = pocket.account { PocketMoveSheet(account: account, from: pocket, to: nil) } }
        .confirmationDialog("Delete \(pocket.displayName)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete pocket", role: .destructive) {
                PocketStore.delete(pocket, context: context)
                model.refresh()
                dismiss()
            }
        } message: {
            Text("Its money goes back to Unassigned. Transactions stay; only the pocket tag is removed.")
        }
    }
}

/// Account ⋯ → Make it a pocket of…: the account becomes a pocket of another
/// account (Revolut pockets that were set up as accounts, for example).
struct ConvertToPocketSheet: View {
    @ObservedObject var source: Account
    var onDone: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var target: Account?
    @State private var failed: String?

    var body: some View {
        NavigationStack {
            TideForm {
                let targets = PocketStore.targets(for: source, in: model.household)
                Section {
                    if targets.isEmpty {
                        Text(model.household.accountList.compactMap { PocketStore.problem(source, into: $0) }.first
                             ?? "There's no other account it can be a pocket of.")
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    ForEach(targets, id: \.objectID) { account in
                        Button { target = account } label: {
                            HStack(spacing: 12) {
                                IconBadge(systemName: account.symbol, color: account.color, size: 30)
                                Text(account.displayName).foregroundStyle(.primary)
                                Spacer()
                                if account == target { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Make \(source.displayName) a pocket of")
                } footer: {
                    Text("\(source.displayName) is removed as an account and becomes a pocket with the same balance.")
                }

                if let target {
                    let preview = PocketStore.preview(source, into: target)
                    Section("What happens") {
                        LabeledContent("Transactions move into the pocket", value: "\(preview.transactions)")
                        if preview.movesBetween > 0 {
                            LabeledContent("Transfers between the two become moves between pockets", value: "\(preview.movesBetween)")
                        }
                        Text("Those moves no longer count as saving or paying off. \(target.displayName)'s balance grows by \(Money(AccountStore.balance(of: source), target.currency).formatted()); your net worth stays the same. Recurring items move too, and bank exports still find the pocket by its old name.")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    Section {
                        Button("Make it a pocket of \(target.displayName)", role: .destructive) {
                            do {
                                try AutoBackup.save(context: context, reason: "before pocket")
                            } catch {
                                failed = "Couldn't save a backup first, so nothing was changed."
                                return
                            }
                            PocketStore.convert(source, into: target, context: context)
                            model.refresh()
                            dismiss()
                            onDone()
                        }
                    } footer: {
                        Text("Tides saves a backup first (Settings → Data & iCloud).")
                    }
                }
            }
            .navigationTitle("Make it a pocket")
            .inlineTitle()
            .alert(failed ?? "", isPresented: Binding(get: { failed != nil }, set: { if !$0 { failed = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }
}

/// On a transaction's page: which pocket it belongs to, or for a transfer
/// the pockets it moves money out of and into (0.5.10). Only shows when the
/// account has pockets.
struct PocketAssignCard: View {
    @ObservedObject var entry: LedgerEntry
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        let from = entry.paidByOther ? nil : entry.account?.balanceAccount
        let to = entry.kind == .transfer ? entry.toAccount?.balanceAccount : nil
        let fromPockets = from?.pocketList ?? []
        let toPockets = to?.pocketList ?? []
        let showsFrom = !fromPockets.isEmpty || entry.pocket != nil
        let showsTo = !toPockets.isEmpty || entry.toPocket != nil
        if showsFrom || showsTo {
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    if showsFrom {
                        row(entry.kind == .transfer ? "From pocket" : "Pocket", pockets: fromPockets, selection: entry.pocket) { entry.pocket = $0 }
                    }
                    if showsFrom && showsTo { Divider().padding(.leading, 52) }
                    if showsTo {
                        row("To pocket", pockets: toPockets, selection: entry.toPocket) { entry.toPocket = $0 }
                    }
                }
            }
        }
    }

    private func row(_ title: String, pockets: [Pocket], selection: Pocket?, set: @escaping (Pocket?) -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: selection?.symbol ?? "tray")
                .foregroundStyle(selection?.color ?? TidePalette.secondaryText)
                .frame(width: 28)
            Text(title).foregroundStyle(TidePalette.secondaryText)
            Spacer()
            Menu {
                Button("No pocket", systemImage: "tray") { change(set, nil) }
                ForEach(pockets, id: \.objectID) { option in
                    Button(option.displayName, systemImage: option.symbol) { change(set, option) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(selection?.displayName ?? "None")
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
            }
        }
        .padding(12)
    }

    private func change(_ set: (Pocket?) -> Void, _ pocket: Pocket?) {
        set(pocket)
        context.saveReporting()
        model.refresh()
    }
}
