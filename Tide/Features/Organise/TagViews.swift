import CoreData
import SwiftUI
import TideKit

/// Settings ▸ Tags: labels that cut across categories.
struct TagsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(sortDescriptors: [NSSortDescriptor(keyPath: \Tag.name, ascending: true)]) private var tags: FetchedResults<Tag>
    @State private var editing: TagTarget?

    var body: some View {
        TideList {
            Section {
                ForEach(tags, id: \.objectID) { tag in
                    NavigationLink {
                        TagDetailView(tag: tag)
                    } label: {
                        let totals = OrganiseStore.totals(for: tag)
                        HStack(spacing: 10) {
                            Circle().fill(tag.color).frame(width: 12, height: 12)
                            Text(tag.displayName)
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(model.money(totals.spent).formatted()).monospacedDigit()
                                Text("\(totals.count) \(totals.count == 1 ? "transaction" : "transactions")")
                                    .font(.caption)
                                    .foregroundStyle(TidePalette.secondaryText)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") { editing = .edit(tag) }
                        Button("Delete", systemImage: "trash", role: .destructive) { delete(tag) }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { delete(tag) }
                        Button("Edit") { editing = .edit(tag) }.tint(.blue)
                    }
                }
                Button("New tag", systemImage: "plus") { editing = .new }
            } footer: {
                Text("A transaction can carry several tags, for example “Holiday 2026” or “Tax deductible”. Tag it in the transaction editor; open a tag to see what it cost and export it.")
            }
        }
        .navigationTitle("Tags")
        .inlineTitle()
        .sheet(item: $editing) { TagEditorSheet(target: $0) }
    }

    private func delete(_ tag: Tag) {
        UndoCenter.shared.delete([tag], named: "Delete Tag", context: context)
    }
}

enum TagTarget: Identifiable {
    case new
    case edit(Tag)
    var id: String {
        switch self {
        case .new: "new"
        case .edit(let tag): tag.objectID.uriRepresentation().absoluteString
        }
    }
}

struct TagEditorSheet: View {
    let target: TagTarget
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var colorName = "teal"

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    TextField("Name", text: $name)
                        .tideCapitalization(.words)
                }
                Section("Color") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(TidePalette.names, id: \.self) { name in
                                Button {
                                    colorName = name
                                } label: {
                                    Circle().fill(TidePalette.color(named: name))
                                        .frame(width: 30, height: 30)
                                        .overlay { if colorName == name { Image(systemName: "checkmark").foregroundStyle(.white).font(.caption.bold()) } }
                                        .contentShape(.circle)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle(isNew ? "New tag" : "Edit tag")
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
                if case .edit(let tag) = target {
                    name = tag.name ?? ""
                    colorName = tag.colorName ?? "teal"
                }
            }
        }
    }

    private var isNew: Bool {
        if case .new = target { return true }
        return false
    }

    private func save() {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch target {
        case .new:
            if let tag = OrganiseStore.findOrCreateTag(named: cleaned, in: model.household, context: context) {
                tag.colorName = colorName
            }
        case .edit(let tag):
            tag.name = cleaned
            tag.colorName = colorName
        }
        context.saveReporting()
        dismiss()
    }
}

/// One tag: its transactions, what it cost, and an export of just those.
struct TagDetailView: View {
    @ObservedObject var tag: Tag
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var shared: SharedFile?
    @State private var error: String?

    var body: some View {
        EntryListPage(title: tag.displayName, subtitle: "Tag", entries: tag.entryList)
            .tideToolbar {
                ToolbarItem(placement: .tideTrailing) {
                    Button("Export", systemImage: "square.and.arrow.up") { export() }
                        .disabled(tag.entryList.isEmpty)
                }
            }
            .sheet(item: $shared) { ShareSheet(items: [$0.url]) }
            .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            }
    }

    private func export() {
        do {
            shared = SharedFile(url: try CSVService.writeExport(model.household, tag: tag, context: context))
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The tag chips in the transaction editor.
struct EntryTagsRow: View {
    @Binding var selection: Set<Tag>
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(sortDescriptors: [NSSortDescriptor(keyPath: \Tag.name, ascending: true)]) private var tags: FetchedResults<Tag>
    @State private var adding = false
    @State private var newName = ""
    @FocusState private var newFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "tag")
                .foregroundStyle(TidePalette.secondaryText)
                .frame(width: 28, height: 36)
            ChipFlow {
                ForEach(tags, id: \.objectID) { tag in
                    let on = selection.contains(tag)
                    Button {
                        if on { selection.remove(tag) } else { selection.insert(tag) }
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(tag.color).frame(width: 8, height: 8)
                            Text(tag.displayName)
                            if on { Image(systemName: "checkmark").font(.caption.bold()) }
                        }
                        .detailChip()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tag \(tag.displayName)\(on ? ", selected" : "")")
                }
                if adding {
                    TextField("Tag name", text: $newName)
                        .focused($newFocused)
                        .onSubmit(create)
                        .frame(width: 130, height: 36)
                        .padding(.horizontal, 12)
                        .glassEffect(.regular, in: .capsule)
                } else {
                    Button {
                        adding = true
                        newFocused = true
                    } label: {
                        Label(tags.isEmpty ? "Add tag" : "New", systemImage: "plus").detailChip()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
    }

    private func create() {
        if let tag = OrganiseStore.findOrCreateTag(named: newName, in: model.household, context: context) {
            context.saveReporting()
            selection.insert(tag)
        }
        newName = ""
        adding = false
    }
}
