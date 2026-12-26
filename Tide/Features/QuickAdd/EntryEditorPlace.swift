import SwiftUI
import TideKit

/// The place field with its suggestions, and what a scanned receipt fills in.
extension EntryEditorView {
    var placeField: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let place {
                    PlaceLogo(place: place, size: 28)
                } else if !PlaceName.clean(placeText).isEmpty {
                    PlaceLogo(appearance: LogoAppearance(name: placeText), size: 28)
                } else {
                    Image(systemName: kind == .income ? "person.crop.circle" : "storefront")
                        .foregroundStyle(TidePalette.secondaryText)
                        .frame(width: 28)
                }
                TextField(kind == .income ? "From (employer, client…)" : "Place (shop, vendor…)", text: $placeText)
                    .font(.body.weight(.medium))
                    .focused($focusedField, equals: .place)
                    .tideCapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(commitTypedPlace)
                if !placeText.isEmpty {
                    Button {
                        placeText = ""
                        place = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear place")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .glassEffect(.regular.interactive(), in: .capsule)

            if focusedField == .place {
                placeSuggestions
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .tideAnimation(.snappy, value: focusedField == .place)
    }

    @ViewBuilder
    var placeSuggestions: some View {
        let query = PlaceName.clean(placeText)
        if query.isEmpty {
            if !recentPlaces.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(recentPlaces, id: \.objectID) { candidate in
                            Button {
                                select(candidate)
                            } label: {
                                HStack(spacing: 6) {
                                    PlaceLogo(place: candidate, size: 22)
                                    Text(candidate.displayName)
                                        .font(.subheadline.weight(.medium))
                                }
                                .padding(.leading, 6)
                                .padding(.trailing, 12)
                                .frame(height: 34)
                                .glassEffect(.regular.interactive(), in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.hidden)
            }
        } else {
            let names = PlaceName.suggestions(for: query, in: rankedPlaces.map(\.displayName), limit: 4)
            let matches = names.compactMap { name in rankedPlaces.first { $0.displayName == name } }
                .filter { PlaceName.key($0.displayName) != PlaceName.key(query) || place == nil }
            if !matches.isEmpty {
                VStack(spacing: 0) {
                    ForEach(matches, id: \.objectID) { candidate in
                        Button {
                            select(candidate)
                        } label: {
                            HStack(spacing: 10) {
                                PlaceLogo(place: candidate, size: 30)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(candidate.displayName)
                                        .font(.subheadline.weight(.semibold))
                                    if let usual = PlaceStore.usualCategory(for: candidate, kind: kind) {
                                        Text(usual.path)
                                            .font(.caption)
                                            .foregroundStyle(TidePalette.secondaryText)
                                    }
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
            }
        }
    }

    /// Fills in what was read from a receipt; everything stays editable.
    func apply(_ scan: ScannedReceipt) {
        receiptData = scan.imageData ?? receiptData
        let details = scan.details
        if !mode.isEditing { kind = .expense }
        if let scanned = details.currency, scanned != currency { currency = scanned }
        if let total = details.total, total > 0 {
            input = AmountInput(value: total, currency: currency, centsFirst: AppSettings.centsFirst)
        }
        if let scannedDate = details.date { date = scannedDate }
        if let name = details.merchant {
            let key = PlaceName.key(name)
            let match = rankedPlaces.first { PlaceName.key($0.displayName) == key }
                ?? rankedPlaces.first { let placeKey = PlaceName.key($0.displayName); return placeKey.count >= 3 && key.hasPrefix(placeKey) }
            if let match {
                select(match)
            } else {
                placeText = PlaceName.clean(name.capitalized)
            }
        }
    }

    func select(_ candidate: Place) {
        place = candidate
        placeText = candidate.displayName
        focusedField = nil
        if !countryChosenByUser { suggestCountry() }
        if !categoryChosenByUser || category == nil,
           let usual = PlaceStore.usualCategory(for: candidate, kind: kind) {
            withTideAnimation(.snappy) { category = usual }
        }
    }

    /// On Return: if the typed name matches a known place, use it.
    func commitTypedPlace() {
        if place == nil, let match = rankedPlaces.first(where: { PlaceName.key($0.displayName) == PlaceName.key(placeText) }) {
            select(match)
        }
        focusedField = nil
    }
}
