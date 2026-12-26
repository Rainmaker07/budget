import CoreData
import SwiftUI
import TideKit

/// A special RevPoints rate being edited (saved with the account).
struct PointsRuleDraft: Identifiable, Hashable {
    var id = UUID()
    var member: Member?
    var place: Place?
    var rate: Decimal
}

/// The RevPoints part of the account editor: the account's rate, a rate per
/// person (joint accounts) and places with a higher rate.
struct AccountPointsSection: View {
    @Binding var collects: Bool
    @Binding var rate: Decimal
    @Binding var rules: [PointsRuleDraft]
    /// Whose account it is (nil = joint): per-person rates only show for joint accounts.
    var owner: Member?
    /// Owned by the screen that presents the sheet (see `sheet(for:)`).
    @Binding var editing: Editing?

    @Environment(AppModel.self) private var model

    enum Editing: Identifiable {
        case account
        case member(Member)
        case rule(PointsRuleDraft)
        case newPlace
        var id: String {
            switch self {
            case .account: "account"
            case .member(let member): "member-\(member.objectID)"
            case .rule(let rule): "rule-\(rule.id)"
            case .newPlace: "new"
            }
        }
    }

    var body: some View {
        let symbol = model.currency.symbol()
        Section {
            Toggle("Collects RevPoints", isOn: $collects)
            if collects {
                rateButton("Rate", value: RevPoints.describe(rate, currencySymbol: symbol)) { editing = .account }
                if owner == nil {
                    ForEach(model.household.memberList, id: \.objectID) { member in
                        let own = rules.first { $0.member == member && $0.place == nil }
                        rateButton(member.displayName,
                                   value: own.map { RevPoints.describe($0.rate, currencySymbol: symbol) } ?? "Same as account",
                                   member: member) { editing = .member(member) }
                    }
                }
                ForEach(rules.filter { $0.place != nil }) { rule in
                    rateButton(rule.place?.displayName ?? "Place",
                               value: RevPoints.describe(rule.rate, currencySymbol: symbol),
                               detail: rule.member?.displayName) { editing = .rule(rule) }
                        .swipeActions {
                            Button("Remove", role: .destructive) { rules.removeAll { $0.id == rule.id } }
                        }
                }
                Button("Add a place with a higher rate", systemImage: "plus") { editing = .newPlace }
            }
        } header: {
            Text("RevPoints")
        } footer: {
            Text(collects
                 ? "The most specific rate wins: a person at a place, then the place, then the person, then the account. Points keep their decimals."
                 : "Transactions on this account get a RevPoints field (Settings → Adding transactions can fill it in for you).")
        }
    }

    private func rateButton(_ title: String, value: String, detail: String? = nil, member: Member? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let member { MemberAvatar(member: member, size: 22) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let detail { Text(detail).font(.caption).foregroundStyle(TidePalette.secondaryText) }
                }
                Spacer()
                Text(value).foregroundStyle(TidePalette.secondaryText)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// The editor for one rate. Attach it to the whole screen with
    /// `.sheet(item:)`: inside a Form section it closes when the keyboard
    /// scrolls the section away.
    @ViewBuilder
    static func sheet(for item: Editing, rate: Binding<Decimal>, rules: Binding<[PointsRuleDraft]>) -> some View {
        switch item {
        case .account:
            PointsRateSheet(title: "Account rate", rate: rate.wrappedValue, removable: false) { new, _, _ in
                if let new { rate.wrappedValue = new }
            }
        case .member(let member):
            let own = rules.wrappedValue.first { $0.member == member && $0.place == nil }
            PointsRateSheet(title: member.displayName, rate: own?.rate ?? rate.wrappedValue, removable: own != nil,
                            removeTitle: "Same as account") { new, _, _ in
                rules.wrappedValue.removeAll { $0.member == member && $0.place == nil }
                if let new { rules.wrappedValue.append(PointsRuleDraft(member: member, place: nil, rate: new)) }
            }
        case .rule(let rule):
            PointsRateSheet(title: "Place rate", rate: rule.rate, removable: true, choosesPlace: true,
                            member: rule.member, place: rule.place) { new, member, place in
                // One rate per place and person: a changed one replaces its twin.
                rules.wrappedValue.removeAll { $0.id == rule.id || (new != nil && $0.place == place && $0.member == member) }
                if let new, let place { rules.wrappedValue.append(PointsRuleDraft(member: member, place: place, rate: new)) }
            }
        case .newPlace:
            PointsRateSheet(title: "Place rate", rate: rate.wrappedValue, removable: false, choosesPlace: true) { new, member, place in
                guard let new, let place else { return }
                rules.wrappedValue.removeAll { $0.place == place && $0.member == member }
                rules.wrappedValue.append(PointsRuleDraft(member: member, place: place, rate: new))
            }
        }
    }
}

/// Enter a rate as "X points per Y €" (both ways work: 1 per 10 €, 3 per 1 €).
struct PointsRateSheet: View {
    let title: String
    var rate: Decimal
    var removable: Bool
    var removeTitle = "Remove"
    var choosesPlace = false
    /// Lets you pick who the rate is for (a joint account's place rate).
    var choosesMember = false
    var member: Member?
    var place: Place?
    /// nil rate = removed.
    var onSave: (Decimal?, Member?, Place?) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pointsText = ""
    @State private var eurosText = ""
    @State private var chosenMember: Member?
    @State private var chosenPlace: Place?
    @State private var loaded = false
    @FocusState private var focused: Bool

    private var newRate: Decimal? {
        guard let points = RevPoints.parse(pointsText), let euros = RevPoints.parse(eurosText) else { return nil }
        return RevPoints.rate(points: points, per: euros)
    }

    var body: some View {
        NavigationStack {
            TideForm {
                if choosesPlace || choosesMember {
                    Section {
                        if choosesPlace {
                            NavigationLink {
                                PlaceChooser(selection: $chosenPlace)
                            } label: {
                                LabeledContent("Place", value: chosenPlace?.displayName ?? "Choose")
                            }
                        }
                        Picker("For", selection: $chosenMember) {
                            Text("Everyone").tag(Member?.none)
                            ForEach(model.household.memberList, id: \.objectID) { Text($0.displayName).tag(Optional($0)) }
                        }
                    }
                }
                Section {
                    HStack {
                        TextField("1", text: $pointsText)
                            .tideKeyboard(.decimal)
                            .focused($focused)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 70)
                        Text(RevPoints.parse(pointsText) == 1 ? "point per" : "points per")
                        TextField("10", text: $eurosText)
                            .tideKeyboard(.decimal)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 70)
                        Text(model.currency.symbol())
                        Spacer()
                    }
                    .font(.title3.weight(.semibold))
                } footer: {
                    if let newRate {
                        Text("100 \(model.currency.symbol()) earns \(RevPoints.format(RevPoints.points(for: 100, rate: newRate))) points.")
                    } else {
                        Text("For example 1 point per 10 \(model.currency.symbol()), or 3 points per 1 \(model.currency.symbol()) at a partner.")
                    }
                }
                if removable {
                    Section {
                        Button(removeTitle, role: .destructive) {
                            onSave(nil, chosenMember, chosenPlace)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(title)
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        onSave(newRate, chosenMember, chosenPlace)
                        dismiss()
                    }
                    .disabled(newRate == nil || (choosesPlace && chosenPlace == nil))
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                let parts = RevPoints.parts(of: rate > 0 ? rate : Decimal(string: "0.1")!)
                pointsText = RevPoints.editText(parts.points)
                eurosText = RevPoints.editText(parts.euros)
                chosenMember = member
                chosenPlace = place
                if !choosesPlace { focused = true }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Picks one of your places, most used first, with search.
struct PlaceChooser: View {
    @Binding var selection: Place?
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var places: [Place] = []

    var body: some View {
        TideList {
            ForEach(filtered, id: \.objectID) { place in
                Button {
                    selection = place
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        PlaceLogo(place: place, size: 30)
                        Text(place.displayName)
                        Spacer()
                        if place == selection { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .tideSearchable(text: $search, prompt: "Search places")
        .navigationTitle("Place")
        .inlineTitle()
        .onAppear { if places.isEmpty { places = PlaceStore.ranked(in: model.household, context: context) } }
    }

    private var filtered: [Place] {
        guard !search.isEmpty else { return places }
        let query = PlaceName.key(search)
        return places.filter { PlaceName.key($0.displayName).contains(query) }
    }
}
