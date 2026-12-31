import CoreData
import SwiftUI
import TideKit

/// Wealth ▸ Other assets: a house, a car or anything else whose value you
/// update yourself. Counted in net worth.
struct AssetsSection: View {
    @Environment(AppModel.self) private var model
    @FetchRequest(sortDescriptors: [NSSortDescriptor(keyPath: \Asset.sortOrder, ascending: true)]) private var assets: FetchedResults<Asset>
    @State private var editing: AssetTarget?

    var body: some View {
        let visible = assets.filter { !$0.isArchived }
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Other assets",
                          detail: visible.isEmpty ? nil : model.money(AssetStore.total(model.household)).formatted(cents: false))
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(Array(visible.enumerated()), id: \.element.objectID) { index, asset in
                        NavigationLink {
                            AssetDetailView(asset: asset)
                        } label: {
                            AssetRow(asset: asset)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        if index < visible.count - 1 { Divider().padding(.leading, 64) }
                    }
                    Button {
                        editing = .new
                    } label: {
                        Label("Add an asset", systemImage: "plus.circle")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if visible.isEmpty {
                        Text("A house, a car, a collection: anything you own whose value you update yourself. It counts in your net worth.")
                            .font(.caption)
                            .foregroundStyle(TidePalette.secondaryText)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 12)
                    }
                }
            }
        }
        .sheet(item: $editing) { AssetEditorSheet(target: $0) }
    }
}

struct AssetRow: View {
    @ObservedObject var asset: Asset
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: asset.symbol)
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(asset.color.gradient, in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(asset.displayName).font(.subheadline.weight(.semibold))
                if let date = asset.valueList.first?.date {
                    Text("Updated \(date.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
            }
            Spacer()
            Text(model.money(AssetStore.value(of: asset)).formatted(cents: false))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
    }
}

enum AssetTarget: Identifiable {
    case new
    case edit(Asset)
    var id: String {
        switch self {
        case .new: "new"
        case .edit(let asset): asset.objectID.uriRepresentation().absoluteString
        }
    }
}

private let assetIcons = ["house.fill", "car.fill", "bicycle", "sailboat.fill", "building.2.fill", "paintpalette.fill",
                          "diamond.fill", "guitars.fill", "camera.fill", "briefcase.fill", "tree.fill", "shippingbox.fill"]

struct AssetEditorSheet: View {
    let target: AssetTarget
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var icon = "house.fill"
    @State private var colorName = "green"
    @State private var value: Decimal = 0
    @State private var date = Date.now

    private var isNew: Bool {
        if case .new = target { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    TextField("Name", text: $name).tideCapitalization(.words)
                }
                Section("Icon") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 8) {
                        ForEach(assetIcons, id: \.self) { symbol in
                            Button {
                                icon = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .frame(width: 40, height: 40)
                                    .background(icon == symbol ? TidePalette.color(named: colorName).opacity(0.25) : .clear, in: .rect(cornerRadius: 10))
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Section("Color") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(TidePalette.names, id: \.self) { color in
                                Button { colorName = color } label: {
                                    Circle().fill(TidePalette.color(named: color)).frame(width: 30, height: 30)
                                        .overlay { if colorName == color { Image(systemName: "checkmark").foregroundStyle(.white).font(.caption.bold()) } }
                                        .contentShape(.circle)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                if isNew {
                    Section {
                        AmountTextField(title: "Worth", value: $value, currency: model.currency)
                        DatePicker("As of", selection: $date, in: ...Date.now, displayedComponents: .date)
                    } footer: {
                        Text("You update the value yourself later, as often as you like; Tides keeps the history.")
                    }
                }
            }
            .navigationTitle(isNew ? "New asset" : "Edit asset")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if case .edit(let asset) = target {
                    name = asset.name ?? ""
                    icon = asset.symbol
                    colorName = asset.colorName ?? "green"
                }
            }
        }
    }

    private func save() {
        switch target {
        case .new:
            AssetStore.add(name: name, icon: icon, colorName: colorName, value: value, on: date,
                           household: model.household, context: context)
        case .edit(let asset):
            asset.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            asset.icon = icon
            asset.colorName = colorName
            context.saveReporting()
        }
        dismiss()
    }
}

/// One asset: what it is worth now, its history, and a way to update it.
struct AssetDetailView: View {
    @ObservedObject var asset: Asset
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var updating = false
    @State private var editing: AssetTarget?
    @State private var confirmingDelete = false

    var body: some View {
        let values = asset.valueList
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: asset.symbol).foregroundStyle(asset.color)
                            Text(asset.displayName).font(.headline)
                        }
                        AmountText(money: model.money(AssetStore.value(of: asset)), cents: false)
                            .font(.tideNumber(40, weight: .bold))
                        if values.count >= 2, let latest = values.first, let first = values.last {
                            let change = latest.value - first.value
                            Text("\(model.money(change).formatted(cents: false, signed: true)) since \(first.date?.formatted(date: .abbreviated, time: .omitted) ?? "the start")")
                                .font(.footnote)
                                .foregroundStyle(change >= 0 ? TidePalette.income : TidePalette.accent(for: .over))
                        }
                        Button("Update value", systemImage: "arrow.triangle.2.circlepath") { updating = true }
                            .buttonStyle(.glass)
                    }
                }

                SectionHeader(title: "History", detail: values.isEmpty ? nil : "\(values.count)")
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(values, id: \.objectID) { item in
                            HStack {
                                Text(item.date?.formatted(date: .abbreviated, time: .omitted) ?? "")
                                    .foregroundStyle(TidePalette.secondaryText)
                                Spacer()
                                Text(model.money(item.value).formatted(cents: false)).monospacedDigit()
                            }
                            .font(.subheadline)
                            .padding(12)
                            .contextMenu {
                                Button("Delete this value", systemImage: "trash", role: .destructive) {
                                    UndoCenter.shared.delete([item], named: "Delete Value", context: context)
                                }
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
        .navigationTitle(asset.displayName)
        .inlineTitle()
        .tideToolbar {
            ToolbarItem(placement: .tideTrailing) {
                Menu {
                    Button("Edit", systemImage: "pencil") { editing = .edit(asset) }
                    Button("Remove…", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $updating) { AssetValueSheet(asset: asset) }
        .sheet(item: $editing) { AssetEditorSheet(target: $0) }
        .confirmationDialog("Remove \(asset.displayName)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Sold or gone") {
                dismiss()
                AssetStore.close(asset, context: context)
            }
            Button("Delete with its history", role: .destructive) {
                dismiss()
                UndoCenter.shared.delete([asset], named: "Delete Asset", context: context)
            }
        } message: {
            Text("\"Sold or gone\" takes it out of your net worth from today; earlier months keep it. Deleting removes it everywhere, and you can undo that right after.")
        }
    }
}

struct AssetValueSheet: View {
    @ObservedObject var asset: Asset
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var value: Decimal = 0
    @State private var date = Date.now

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    AmountTextField(title: "Worth now", value: $value, currency: model.currency)
                    DatePicker("As of", selection: $date, in: ...Date.now, displayedComponents: .date)
                } footer: {
                    Text("A value on a day you already gave replaces it.")
                }
            }
            .navigationTitle("Update value")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        AssetStore.record(value, on: date, for: asset, context: context)
                        dismiss()
                    }
                }
            }
            .onAppear { value = AssetStore.value(of: asset) }
        }
    }
}
