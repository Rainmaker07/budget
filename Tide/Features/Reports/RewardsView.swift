import CoreData
import SwiftUI
import TideKit

/// The RevPoints card that opens Rewards: what the balance buys.
struct RewardsTeaser: View {
    var balance: Decimal
    @Environment(AppModel.self) private var model

    var body: some View {
        GlassCard {
            HStack(spacing: 12) {
                Image(systemName: "gift.fill")
                    .font(.title2)
                    .foregroundStyle(TidePalette.accent(for: .calm))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Rewards").font(.headline)
                    Text("Worth \(model.money(RevRewards.worth(balance, pointsPerEuro: RevRewards.defaultPointsPerEuro)).formatted()) in vouchers")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
    }
}

/// What your RevPoints get you at each shop.
struct RewardsView: View {
    @State var scope: PointsStore.Scope
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var shops: [RewardShop] = []
    @State private var editing: ShopEdit?
    @State private var redeeming: Redeeming?
    @State private var done: String?

    private enum ShopEdit: Identifiable {
        case new
        case shop(RewardShop)
        var id: String {
            switch self {
            case .new: "new"
            case .shop(let shop): shop.objectID.uriRepresentation().absoluteString
            }
        }
    }

    private struct Redeeming: Identifiable {
        var shop: RewardShop
        var voucher: RevRewards.Voucher
        var id: String { "\(shop.objectID)-\(voucher.amount)" }
    }

    var body: some View {
        let members = model.household.memberList
        let balance = PointsStore.balance(model.household, context: context, scope: scope)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if members.count > 1 {
                    Picker("Whose points", selection: $scope) {
                        ForEach(members, id: \.objectID) { Text($0.displayName).tag(PointsStore.Scope.person($0)) }
                        Text("Both").tag(PointsStore.Scope.both)
                    }
                    .pickerStyle(.segmented)
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(scope.member.map { "\($0.displayName)'s balance" } ?? "Balance")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(TidePalette.secondaryText)
                        Text("\(RevPoints.format(balance)) points")
                            .font(.tideNumber(30, weight: .bold))
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if shops.isEmpty {
                    GlassCard {
                        Text("Add a shop to see what your points buy there.")
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                ForEach(shops, id: \.objectID) { shop in
                    ShopCard(shop: shop, balance: balance) { voucher in
                        redeeming = Redeeming(shop: shop, voucher: voucher)
                    }
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") { editing = .shop(shop) }
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            context.delete(shop)
                            try? context.save()
                            reload()
                        }
                    }
                }

                Text("Tap a voucher you've redeemed in Revolut to take its points off the balance. Touch and hold a shop to edit it.")
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .tideBackground(model.snapshot.summary.health)
        .navigationTitle("Rewards")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add shop", systemImage: "plus") { editing = .new }
            }
        }
        .sheet(item: $editing, onDismiss: reload) { edit in
            switch edit {
            case .new: RewardShopEditor(shop: nil)
            case .shop(let shop): RewardShopEditor(shop: shop)
            }
        }
        .confirmationDialog(redeemTitle, isPresented: Binding(get: { redeeming != nil }, set: { if !$0 { redeeming = nil } }),
                            titleVisibility: .visible, presenting: redeeming) { item in
            if let member = scope.member {
                Button("Use \(member.displayName)'s points") { redeem(item, member: member) }
            } else {
                ForEach(members, id: \.objectID) { member in
                    Button("Use \(member.displayName)'s points") { redeem(item, member: member) }
                }
                if members.count <= 1 {
                    Button("Redeem") { redeem(item, member: members.first) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("Takes \(RevPoints.format(item.voucher.points)) points off the balance.")
        }
        .alert(done ?? "", isPresented: Binding(get: { done != nil }, set: { if !$0 { done = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .onAppear(perform: reload)
    }

    private var redeemTitle: String {
        guard let redeeming else { return "" }
        return "Redeemed \(model.money(redeeming.voucher.amount).formatted(cents: false)) at \(redeeming.shop.displayName)?"
    }

    private func redeem(_ item: Redeeming, member: Member?) {
        RewardStore.redeem(item.voucher, at: item.shop, member: member, household: model.household, context: context)
        done = "\(RevPoints.format(item.voucher.points)) points taken off\(member.map { " \($0.displayName)'s balance" } ?? "")."
    }

    private func reload() {
        shops = RewardStore.seedIfNeeded(model.household, context: context)
    }
}

/// One shop's vouchers: affordable ones bright, the best highlighted, the
/// rest with the points still missing.
private struct ShopCard: View {
    @ObservedObject var shop: RewardShop
    var balance: Decimal
    var onRedeem: (RevRewards.Voucher) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let vouchers = RevRewards.vouchers(amounts: shop.amountList, pointsPerEuro: shop.rate, balance: balance)
        let best = RevRewards.best(vouchers)
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(shop.displayName).font(.headline)
                    Spacer()
                    Text("Worth \(model.money(RevRewards.worth(balance, pointsPerEuro: shop.rate)).formatted())")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                          spacing: 10) {
                    ForEach(vouchers) { voucher in
                        VoucherTile(voucher: voucher, isBest: voucher == best) { onRedeem(voucher) }
                    }
                }
                Text("\(RevPoints.format(shop.rate)) points per 1 \(model.currency.symbol())")
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
            }
        }
    }
}

private struct VoucherTile: View {
    var voucher: RevRewards.Voucher
    var isBest: Bool
    var action: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let accent = TidePalette.accent(for: .calm)
        Button(action: action) {
            VStack(spacing: 4) {
                if isBest {
                    Text("Best").font(.caption2.weight(.bold)).foregroundStyle(accent)
                }
                Text(model.money(voucher.amount).formatted(cents: false))
                    .font(.tideNumber(20, weight: .bold))
                    .monospacedDigit()
                Text(voucher.isAffordable ? "\(RevPoints.format(voucher.points)) pts" : "\(RevPoints.format(voucher.missing)) to go")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(TidePalette.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 70)
            .padding(.vertical, 6)
            .background(voucher.isAffordable ? accent.opacity(isBest ? 0.28 : 0.14) : Color.clear, in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(isBest ? accent : Color.secondary.opacity(0.2), lineWidth: isBest ? 2 : 1)
            }
            .opacity(voucher.isAffordable ? 1 : 0.45)
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(!voucher.isAffordable)
        .accessibilityLabel("\(model.money(voucher.amount).formatted(cents: false)) voucher, \(voucher.isAffordable ? "\(RevPoints.format(voucher.points)) points" : "\(RevPoints.format(voucher.missing)) points missing")")
    }
}

/// Adds or edits a reward shop.
struct RewardShopEditor: View {
    var shop: RewardShop?
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var rateText = ""
    @State private var amountsText = ""
    @State private var loaded = false

    private var amounts: [Decimal] {
        amountsText.split(whereSeparator: { $0 == " " || $0 == ";" || $0 == "/" })
            .compactMap { RevPoints.parse(String($0)) }
            .filter { $0 > 0 }
    }

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    TextField("Shop", text: $name)
                    HStack {
                        TextField("140", text: $rateText)
                            .keyboardType(.decimalPad)
                            .frame(maxWidth: 80)
                        Text("points per 1 \(model.currency.symbol())")
                    }
                } footer: {
                    Text("What one euro of voucher costs in points.")
                }
                Section {
                    TextField("5 10 15 25 50 100", text: $amountsText)
                        .keyboardType(.numbersAndPunctuation)
                } header: {
                    Text("Vouchers (\(model.currency.symbol()))")
                } footer: {
                    Text("Separate the values with spaces, e.g. 5 10 25.")
                }
            }
            .navigationTitle(shop == nil ? "New shop" : "Edit shop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        RewardStore.save(shop, name: name, pointsPerEuro: RevPoints.parse(rateText) ?? RevRewards.defaultPointsPerEuro,
                                         amounts: amounts, household: model.household, context: context)
                        try? context.save()
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || amounts.isEmpty || (RevPoints.parse(rateText) ?? 0) <= 0)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                name = shop?.name ?? ""
                rateText = NSDecimalNumber(decimal: shop?.rate ?? RevRewards.defaultPointsPerEuro).stringValue
                amountsText = (shop?.amountList ?? RevRewards.defaultAmounts).map { NSDecimalNumber(decimal: $0).stringValue }.joined(separator: " ")
            }
        }
        .presentationDetents([.medium, .large])
    }
}
