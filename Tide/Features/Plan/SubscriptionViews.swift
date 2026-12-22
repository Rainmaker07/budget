import CoreData
import SwiftUI
import TideKit

/// Plan → Subscriptions: what they cost a month, what renews next, suggestions
/// from your charges, and cancelled ones with their history.
struct SubscriptionsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var adding = false
    @State private var separating: Place?
    @State private var choosingPlace = false
    @State private var suggestions: [SubscriptionStore.Suggestion] = []
    @State private var loadedVersion = -1
    @State private var cancelling: Subscription?

    var body: some View {
        let _ = model.dataVersion
        let all = SubscriptionStore.all(model.household, context: context)
        let now = Date.now
        let active = all.filter { $0.status(now: now) == .active }
        let ending = all.filter { if case .ending = $0.status(now: now) { return true } else { return false } }
        let ended = all.filter { $0.status(now: now) == .ended }
        let totals = SubscriptionStore.totals(all, now: now)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SubscriptionTotalsCard(totals: totals, next: active.first)

                let rises = SubscriptionStore.rises(all, now: now)
                if !rises.isEmpty { priceRises(rises) }

                let due = SubscriptionStore.dueCheckIns(all, now: now)
                if !due.isEmpty { checkIn(due) }

                let unsure = SubscriptionStore.notSure(all, now: now)
                if !unsure.isEmpty { notSureList(unsure) }

                if !suggestions.isEmpty {
                    SectionHeader(title: "Found \(suggestions.count) possible \(suggestions.count == 1 ? "subscription" : "subscriptions")", detail: nil)
                    GlassCard(padding: 4) {
                        VStack(spacing: 0) {
                            ForEach(suggestions.prefix(8)) { suggestion in
                                SuggestionRow(suggestion: suggestion) {
                                    SubscriptionStore.create(from: suggestion.group, at: suggestion.place, name: nil,
                                                             household: model.household, context: context)
                                    reloadSuggestions()
                                } separate: {
                                    separating = suggestion.place
                                } dismiss: {
                                    SubscriptionStore.dismiss(suggestion)
                                    reloadSuggestions()
                                }
                            }
                        }
                    }
                }

                SectionHeader(title: "Active", detail: active.isEmpty ? nil : "\(active.count)")
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        if active.isEmpty {
                            Text("Add subscriptions with +, or confirm the ones Tides finds in your charges. Places with several (like Apple) can be separated by amount.")
                                .font(.subheadline).foregroundStyle(TidePalette.secondaryText).padding(14)
                        }
                        ForEach(active, id: \.objectID) { subscription in link(subscription) }
                    }
                }

                if !ending.isEmpty {
                    SectionHeader(title: "Cancelled, still running", detail: "\(ending.count)")
                    GlassCard(padding: 4) {
                        VStack(spacing: 0) { ForEach(ending, id: \.objectID) { link($0) } }
                    }
                }
                if !ended.isEmpty {
                    SectionHeader(title: "Cancelled", detail: "\(ended.count)")
                    GlassCard(padding: 4) {
                        VStack(spacing: 0) { ForEach(ended, id: \.objectID) { link($0) } }
                    }
                }

                Text("Charges stay normal transactions in your budget, so nothing counts twice. New charges at the same place join their subscription automatically.")
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .tideBackground(model.snapshot.summary.health)
        .navigationTitle("Subscriptions")
        .inlineTitle()
        .tideToolbar {
            ToolbarItem(placement: .tideTrailing) {
                Menu {
                    Button("Add subscription", systemImage: "plus") { adding = true }
                    Button("Separate a place's subscriptions…", systemImage: "square.split.2x1") { choosingPlace = true }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add")
            }
        }
        .sheet(isPresented: $adding) { SubscriptionEditorView(subscription: nil) }
        .sheet(item: Binding(get: { cancelling.map { ObjectRef(object: $0) } }, set: { cancelling = $0?.object })) { ref in
            SubscriptionCancelSheet(subscription: ref.object)
        }
        .sheet(item: Binding(get: { separating.map { ObjectRef(object: $0) } }, set: { separating = $0?.object })) { ref in
            SubscriptionSeparateView(place: ref.object) { reloadSuggestions() }
        }
        .sheet(isPresented: $choosingPlace) {
            NavigationStack {
                PlaceChooser(selection: Binding(get: { nil }, set: { place in
                    choosingPlace = false
                    if let place {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { separating = place }
                    }
                }))
            }
        }
        .task(id: model.dataVersion) {
            SubscriptionStore.assignNew(model.household, context: context)
            reloadSuggestions()
        }
    }

    /// "Netflix went from 12,99 € to 15,99 €": what it costs more a year.
    private func priceRises(_ rises: [SubscriptionStore.Rise]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Price \(rises.count == 1 ? "rise" : "rises")", detail: "\(rises.count)")
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(rises) { item in
                        NavigationLink {
                            SubscriptionDetailView(subscription: item.subscription)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "arrow.up.right.circle.fill")
                                    .foregroundStyle(TidePalette.accent(for: .over))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.subscription.displayName).font(.subheadline.weight(.semibold))
                                    Text("\(model.money(item.rise.old).formatted()) → \(model.money(item.rise.new).formatted()) since \(item.rise.date.formatted(.dateTime.month(.abbreviated).year()))")
                                        .font(.caption)
                                        .foregroundStyle(TidePalette.secondaryText)
                                        .monospacedDigit()
                                }
                                Spacer()
                                Text("+\(model.money(item.yearly).formatted()) a year")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(TidePalette.accent(for: .over))
                                    .monospacedDigit()
                            }
                            .padding(12)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// "Still using this?": Yes, Not sure or Cancel, every few months.
    private func checkIn(_ due: [Subscription]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Still using these?", detail: "\(due.count)")
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(due, id: \.objectID) { subscription in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(subscription.displayName).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text("\(model.money(subscription.monthly * 12).formatted()) a year")
                                    .font(.subheadline).monospacedDigit()
                                    .foregroundStyle(TidePalette.secondaryText)
                            }
                            HStack(spacing: 10) {
                                Button("Yes") { SubscriptionStore.answer(subscription, .yes, context: context) }
                                Button("Not sure") { SubscriptionStore.answer(subscription, .notSure, context: context) }
                                Button("Cancel it…") {
                                    SubscriptionStore.answer(subscription, .cancel, context: context)
                                    cancelling = subscription
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(12)
                    }
                }
            }
            Text("Tides only sees the charges, not whether you use it. Change how often it asks, or turn it off, in Settings.")
                .font(.caption)
                .foregroundStyle(TidePalette.secondaryText)
                .padding(.horizontal, 4)
        }
    }

    /// The ones you weren't sure about, with what they cost a year.
    private func notSureList(_ unsure: [Subscription]) -> some View {
        let total = unsure.reduce(Decimal(0)) { $0 + $1.monthly * 12 }
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Not sure about", detail: "\(model.money(total).formatted()) a year")
            GlassCard(padding: 4) {
                VStack(spacing: 0) { ForEach(unsure, id: \.objectID) { link($0) } }
            }
        }
    }

    private func reloadSuggestions() {
        suggestions = SubscriptionStore.suggestions(model.household, context: context)
    }

    private func link(_ subscription: Subscription) -> some View {
        NavigationLink {
            SubscriptionDetailView(subscription: subscription)
        } label: {
            SubscriptionRow(subscription: subscription)
        }
        .buttonStyle(.plain)
    }
}

/// The Plan tab's link to Subscriptions: monthly total and what renews next.
struct SubscriptionsCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        let _ = model.dataVersion
        let all = SubscriptionStore.all(model.household, context: context)
        let totals = SubscriptionStore.totals(all)
        let next = all.first { $0.status() == .active && $0.renewsOn != nil }
        NavigationLink {
            SubscriptionsView()
        } label: {
            GlassCard {
                HStack(spacing: 12) {
                    IconBadge(systemName: "repeat.circle.fill", color: TidePalette.accent(for: .calm), size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Subscriptions").font(.headline)
                        Text(totals.active == 0
                             ? "Find them in your charges"
                             : "\(totals.active) active · \(model.money(totals.monthly).formatted(cents: false))/month")
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.secondaryText)
                        if let next, let date = next.renewsOn {
                            Text("\(next.displayName) renews \(SubscriptionText.relative(date))")
                                .font(.caption)
                                .foregroundStyle(TidePalette.secondaryText)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(TidePalette.secondaryText)
                }
                .contentShape(.rect(cornerRadius: 28))
            }
        }
        .buttonStyle(.plain)
    }
}

/// Per month, per year, and what renews next.
private struct SubscriptionTotalsCard: View {
    var totals: SubscriptionStore.Totals
    var next: Subscription?
    @Environment(AppModel.self) private var model

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    stat("Per month", model.money(totals.monthly).formatted())
                    stat("Per year", model.money(totals.yearly).formatted(cents: false))
                    stat("Active", "\(totals.active)")
                }
                if let next, let date = next.renewsOn {
                    Text("Next: \(next.displayName) · \(model.money(next.price).formatted()) on \(date.formatted(.dateTime.day().month(.abbreviated)))")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(TidePalette.secondaryText)
            Text(value).font(.tideNumber(20, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Logo, name, schedule, status and price.
struct SubscriptionRow: View {
    @ObservedObject var subscription: Subscription
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            PlaceLogo(place: subscription.place, fallbackSymbol: subscription.category?.symbol ?? "repeat.circle.fill",
                      fallbackColor: subscription.category?.color ?? .gray, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(subscription.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(SubscriptionText.status(subscription))
                    .font(.caption)
                    .foregroundStyle(SubscriptionText.isSoon(subscription) ? TidePalette.accent(for: .watch) : TidePalette.secondaryText)
                if let flag = SubscriptionStore.flags(subscription).first {
                    Text(SubscriptionText.flag(flag, currency: model.currency))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(TidePalette.accent(for: .watch))
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(model.money(subscription.price).formatted()).font(.subheadline.weight(.semibold)).monospacedDigit()
                Text(subscription.scheduleTitle).font(.caption2).foregroundStyle(TidePalette.secondaryText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(.rect)
    }
}

/// Wording shared by the list and the detail page.
@MainActor
enum SubscriptionText {
    static func days(until date: Date, now: Date = .now) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    static func relative(_ date: Date) -> String {
        let days = days(until: date)
        switch days {
        case ..<0: return date.formatted(.dateTime.day().month(.abbreviated))
        case 0: return "today"
        case 1: return "tomorrow"
        case 2...7: return "in \(days) days"
        default: return "on " + date.formatted(.dateTime.day().month(.abbreviated).year())
        }
    }

    static func status(_ subscription: Subscription) -> String {
        switch subscription.status() {
        case .active:
            guard let date = subscription.renewsOn else { return "Renewal date not set" }
            return days(until: date) < 0 ? "Was due \(relative(date))" : "Renews \(relative(date))"
        case .ending(let date):
            return "Cancelled · ends \(relative(date))"
        case .ended:
            return "Ended \(subscription.endsOn.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "")"
        }
    }

    static func isSoon(_ subscription: Subscription) -> Bool {
        switch subscription.status() {
        case .active: subscription.renewsOn.map { (0...3).contains(days(until: $0)) } ?? false
        case .ending(let date): days(until: date) <= 7
        case .ended: false
        }
    }

    static func flag(_ flag: SubscriptionStore.Flag, currency: CurrencyCode) -> String {
        switch flag {
        case .priceChanged(let from): "Price changed from \(Money(from, currency).formatted())"
        case .missing: "Expected charge hasn't come"
        case .chargedAfterCancelling: "Charged after cancelling"
        }
    }
}

/// A suggested subscription with Add, Separate (the place has several) and dismiss.
private struct SuggestionRow: View {
    var suggestion: SubscriptionStore.Suggestion
    var add: () -> Void
    var separate: () -> Void
    var dismiss: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let group = suggestion.group
        HStack(spacing: 10) {
            PlaceLogo(place: suggestion.place, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.place.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("\(model.money(group.amount).formatted()) · \(group.cadence?.title(every: group.interval) ?? "") · \(group.charges.count) charges")
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Menu {
                Button("Add as subscription", systemImage: "plus", action: add)
                Button("Separate \(suggestion.place.displayName)'s subscriptions…", systemImage: "square.split.2x1", action: separate)
                Button("Not a subscription", systemImage: "xmark", role: .destructive, action: dismiss)
            } label: {
                Text("Add").font(.subheadline.weight(.semibold))
            } primaryAction: {
                add()
            }
            .buttonStyle(.glass)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// One subscription: price, renewal or expiry, every charge, price history,
/// details, cancel or resume.
struct SubscriptionDetailView: View {
    @ObservedObject var subscription: Subscription
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var cancelling = false
    @State private var confirmingDelete = false
    @State private var renewal = Date.now
    @State private var editingRenewal = false

    var body: some View {
        let _ = model.dataVersion
        let charges = subscription.charges
        let paid = charges.reduce(Decimal(0)) { $0 + $1.base }
        let siblings = (subscription.place?.value(forKey: "subscriptions") as? Set<Subscription> ?? []).filter { $0 != subscription }

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 6) {
                    PlaceLogo(place: subscription.place, fallbackSymbol: subscription.category?.symbol ?? "repeat.circle.fill",
                              fallbackColor: subscription.category?.color ?? .gray, size: 72)
                    Text(subscription.displayName).font(.title2.weight(.bold))
                    Text(model.money(subscription.price).formatted()).font(.tideNumber(34, weight: .bold))
                    Text("\(subscription.scheduleTitle) · ≈ \(model.money(subscription.monthly).formatted())/month")
                        .font(.subheadline).foregroundStyle(TidePalette.secondaryText)
                    ForEach(SubscriptionStore.flags(subscription), id: \.self) { flag in
                        Label(SubscriptionText.flag(flag, currency: model.currency), systemImage: "exclamationmark.circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(TidePalette.accent(for: .watch))
                    }
                }
                .frame(maxWidth: .infinity)

                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        dateRow
                        Divider().padding(.leading, 12)
                        info("Total paid", "\(model.money(paid).formatted()) · \(charges.count) \(charges.count == 1 ? "charge" : "charges")")
                        if let category = subscription.category {
                            Divider().padding(.leading, 12)
                            info("Category", category.path)
                        }
                        if let account = subscription.account {
                            Divider().padding(.leading, 12)
                            info("Account", account.shortLabel)
                        }
                        if let payer = subscription.payer {
                            Divider().padding(.leading, 12)
                            info("Paid by", payer.displayName)
                        }
                    }
                }

                SubscriptionPriceHistory(charges: charges)

                SectionHeader(title: "Charges", detail: charges.isEmpty ? nil : "\(charges.count)")
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        if charges.isEmpty {
                            Text("Charges at \(subscription.place?.displayName ?? "this place") join automatically when they come in.")
                                .font(.subheadline).foregroundStyle(TidePalette.secondaryText).padding(14)
                        }
                        ForEach(charges, id: \.objectID) { entry in
                            chargeRow(entry, siblings: Array(siblings))
                        }
                    }
                }

                VStack(spacing: 10) {
                    if subscription.isCancelled {
                        Button {
                            SubscriptionStore.resume(subscription, context: context)
                        } label: {
                            Label("Not cancelled after all", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    } else {
                        Button {
                            cancelling = true
                        } label: {
                            Label("Mark as cancelled", systemImage: "xmark.circle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    }
                    Button(role: .destructive) {
                        confirmingDelete = true
                    } label: {
                        Label("Delete subscription", systemImage: "trash").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .tideBackground(model.snapshot.summary.health)
        .inlineTitle()
        .tideToolbar {
            ToolbarItem(placement: .tideTrailing) {
                Button("Edit") { editing = true }
            }
        }
        .sheet(isPresented: $editing) { SubscriptionEditorView(subscription: subscription) }
        .sheet(isPresented: $cancelling) { SubscriptionCancelSheet(subscription: subscription) }
        .sheet(isPresented: $editingRenewal) {
            SubscriptionDateSheet(title: subscription.isCancelled ? "Ends on" : "Renews on", date: renewal) { date in
                if subscription.isCancelled {
                    subscription.endsOn = date
                    context.saveReporting()
                } else {
                    SubscriptionStore.setRenewal(date, for: subscription, context: context)
                }
            }
        }
        .confirmationDialog("Delete \(subscription.displayName)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete subscription", role: .destructive) {
                UndoCenter.shared.delete([subscription], named: "Delete Subscription", context: context) {
                    for entry in subscription.charges { entry.subscriptionChecked = true }
                    context.delete(subscription)
                }
                dismiss()
            }
        } message: {
            Text("Its charges stay as transactions.")
        }
    }

    private var dateRow: some View {
        Button {
            renewal = (subscription.isCancelled ? subscription.endsOn : subscription.renewsOn) ?? .now
            editingRenewal = true
        } label: {
            HStack {
                Text(subscription.isCancelled ? "Ends on" : "Renews on").foregroundStyle(TidePalette.secondaryText)
                Spacer()
                let date = subscription.isCancelled ? subscription.endsOn : subscription.renewsOn
                Text(date?.formatted(date: .abbreviated, time: .omitted) ?? "Set date")
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(TidePalette.secondaryText)
            }
            .font(.subheadline)
            .padding(12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func info(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(TidePalette.secondaryText)
            Spacer()
            Text(value).lineLimit(1)
        }
        .font(.subheadline)
        .padding(12)
    }

    private func chargeRow(_ entry: LedgerEntry, siblings: [Subscription]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            NavigationLink {
                EntryDetailView(entry: entry)
            } label: {
                EntryRow(entry: entry, showsDate: true)
            }
            .buttonStyle(.plain)
            if SubscriptionStore.chargedAfterCancelling(entry) {
                Text("Charged after cancelling").font(.caption2.weight(.semibold)).foregroundStyle(TidePalette.accent(for: .watch))
                    .padding(.leading, 56)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contextMenu {
            ForEach(siblings, id: \.objectID) { other in
                Button("Move to \(other.displayName)", systemImage: "arrow.right") {
                    SubscriptionStore.move(entry, to: other, context: context)
                }
            }
            Button("Remove from subscription", systemImage: "minus.circle", role: .destructive) {
                SubscriptionStore.remove(entry, context: context)
            }
        }
    }
}

/// Prices over time, when the price changed.
private struct SubscriptionPriceHistory: View {
    var charges: [LedgerEntry]
    @Environment(AppModel.self) private var model

    var body: some View {
        let changes = Self.changes(charges)
        if changes.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Price history", detail: nil)
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                            HStack {
                                Text("Since \(change.date.formatted(.dateTime.month(.abbreviated).year()))").foregroundStyle(TidePalette.secondaryText)
                                Spacer()
                                Text(model.money(change.amount).formatted()).monospacedDigit()
                            }
                            .font(.subheadline)
                            .padding(12)
                        }
                    }
                }
            }
        }
    }

    /// Newest first: each price and the first charge at it.
    static func changes(_ charges: [LedgerEntry]) -> [(date: Date, amount: Decimal)] {
        var result: [(date: Date, amount: Decimal)] = []
        for entry in charges.reversed() {
            guard let date = entry.date else { continue }
            if result.last?.amount != entry.base { result.append((date, entry.base)) }
        }
        return result.reversed()
    }
}

/// Picks a date (renewal or end).
private struct SubscriptionDateSheet: View {
    var title: String
    @State var date: Date
    var onSave: (Date) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TideForm {
                DatePicker(title, selection: $date, displayedComponents: .date)
                    .datePickerStyle(.graphical)
            }
            .navigationTitle(title)
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        onSave(date)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.large])
    }
}

/// Marks a subscription as cancelled, with the day access ends.
private struct SubscriptionCancelSheet: View {
    @ObservedObject var subscription: Subscription
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var endsOn = Date.now

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    DatePicker("Access ends", selection: $endsOn, displayedComponents: .date)
                } footer: {
                    Text("Usually the end of the period you've paid for. It stays in the list until then, without counting as an upcoming charge. If it's charged again anyway, Tides flags it.")
                }
            }
            .navigationTitle("Cancelled")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        SubscriptionStore.cancel(subscription, endsOn: endsOn, context: context)
                        dismiss()
                    }
                }
            }
            .onAppear { endsOn = subscription.renewsOn ?? .now }
        }
        .presentationDetents([.medium])
    }
}

/// Adds or edits a subscription.
struct SubscriptionEditorView: View {
    var subscription: Subscription?
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var place: Place?
    @State private var amount: Decimal = 0
    @State private var cadence: Cadence = .monthly
    @State private var interval = 1
    @State private var hasRenewal = true
    @State private var renewsOn = Date.now
    @State private var category: BudgetCategory?
    @State private var account: Account?
    @State private var payer: Member?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    TextField(place?.displayName ?? "Name (e.g. iCloud+)", text: $name)
                        .font(.title3.weight(.semibold))
                    NavigationLink {
                        PlaceChooser(selection: $place)
                    } label: {
                        LabeledContent("Place", value: place?.displayName ?? "Choose")
                    }
                }
                Section {
                    AmountTextField(title: "Price", value: $amount, currency: model.currency)
                    Picker("Every", selection: $cadence) {
                        Text("Week").tag(Cadence.weekly)
                        Text("Month").tag(Cadence.monthly)
                        Text("Year").tag(Cadence.yearly)
                    }
                    Stepper(cadence.title(every: interval), value: $interval, in: 1...12)
                    Toggle("Renewal date", isOn: $hasRenewal)
                    if hasRenewal {
                        DatePicker("Renews on", selection: $renewsOn, displayedComponents: .date)
                    }
                } footer: {
                    Text("After each charge the renewal moves on by one period, keeping the day you set.")
                }
                Section {
                    Picker("Category", selection: $category) {
                        Text("None").tag(BudgetCategory?.none)
                        ForEach(model.household.pickableCategories([.expense]), id: \.objectID) { Text($0.path).tag(Optional($0)) }
                    }
                    Picker("Account", selection: $account) {
                        Text("None").tag(Account?.none)
                        ForEach(model.household.accountList, id: \.objectID) { Text($0.shortLabel).tag(Optional($0)) }
                    }
                    Picker("Paid by", selection: $payer) {
                        Text("None").tag(Member?.none)
                        ForEach(model.household.memberList, id: \.objectID) { Text($0.displayName).tag(Optional($0)) }
                    }
                } footer: {
                    Text("Changing the category also changes it on this subscription's charges.")
                }
            }
            .navigationTitle(subscription == nil ? "New subscription" : "Edit subscription")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save)
                        .disabled(amount <= 0 || (name.trimmingCharacters(in: .whitespaces).isEmpty && place == nil))
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let subscription else { return }
        name = subscription.name ?? ""
        place = subscription.place
        amount = subscription.price
        cadence = subscription.cadence
        interval = subscription.every
        hasRenewal = subscription.renewsOn != nil
        renewsOn = subscription.renewsOn ?? .now
        category = subscription.category
        account = subscription.account
        payer = subscription.payer
    }

    private func save() {
        let date = hasRenewal ? Calendar.current.startOfDay(for: renewsOn) : nil
        if let subscription {
            let keep = subscription.renewsOn.map { Calendar.current.isDate($0, inSameDayAs: renewsOn) } ?? false
            SubscriptionStore.apply(to: subscription, name: name, place: place, amount: amount, cadence: cadence, interval: interval,
                                    renewsOn: keep ? subscription.renewsOn : date, category: category, account: account, payer: payer)
            context.saveReporting()
        } else {
            SubscriptionStore.add(name: name, place: place, amount: amount, cadence: cadence, interval: interval, renewsOn: date,
                                  category: category ?? place.flatMap { PlaceStore.mostUsedCategory(for: $0) }, account: account, payer: payer,
                                  household: model.household, context: context)
        }
        dismiss()
    }
}

/// Splits a place's charges (Apple: iCloud+, Music…) into subscriptions by
/// amount and schedule. Name each group you want to keep.
struct SubscriptionSeparateView: View {
    var place: Place
    var onDone: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [Draft] = []

    struct Draft: Identifiable {
        var group: ChargeGroup
        var name = ""
        var include: Bool
        var cadence: Cadence
        var interval: Int
        var id: String { group.id }
    }

    var body: some View {
        NavigationStack {
            TideForm {
                if drafts.isEmpty {
                    Text("No charges at \(place.displayName) that aren't part of a subscription yet.")
                        .foregroundStyle(TidePalette.secondaryText)
                }
                ForEach($drafts) { $draft in
                    Section {
                        Toggle(isOn: $draft.include) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(model.money(draft.group.amount).formatted()) · \(draft.group.charges.count) \(draft.group.charges.count == 1 ? "charge" : "charges")")
                                    .font(.headline)
                                Text(chargeDates(draft.group)).font(.caption).foregroundStyle(TidePalette.secondaryText)
                            }
                        }
                        if draft.include {
                            TextField("Name (e.g. iCloud+)", text: $draft.name)
                            Picker("Every", selection: $draft.cadence) {
                                Text("Week").tag(Cadence.weekly)
                                Text("Month").tag(Cadence.monthly)
                                Text("Year").tag(Cadence.yearly)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Separate \(place.displayName)")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", systemImage: "checkmark") {
                        for draft in drafts where draft.include {
                            SubscriptionStore.create(from: draft.group, at: place, name: draft.name.isEmpty ? nil : draft.name,
                                                     cadence: draft.cadence,
                                                     interval: draft.group.cadence == draft.cadence ? draft.group.interval : 1,
                                                     household: model.household, context: context)
                        }
                        onDone()
                        dismiss()
                    }
                    .disabled(!drafts.contains(where: \.include))
                }
            }
            .onAppear {
                guard drafts.isEmpty else { return }
                drafts = SubscriptionStore.groups(at: place).map { group in
                    Draft(group: group, include: group.charges.count >= 2 && group.cadence != nil,
                          cadence: group.cadence ?? .monthly, interval: group.interval)
                }
            }
        }
    }

    private func chargeDates(_ group: ChargeGroup) -> String {
        let schedule = group.cadence.map { $0.title(every: group.interval) } ?? "No regular schedule"
        let dates = group.charges.suffix(3).map { $0.date.formatted(.dateTime.day().month(.abbreviated)) }.joined(separator: ", ")
        return "\(schedule) · latest \(dates)"
    }
}
