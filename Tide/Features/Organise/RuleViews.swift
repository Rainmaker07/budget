import CoreData
import SwiftUI
import TideKit

/// Settings ▸ Rules: "place contains REWE → category Groceries". Rules never
/// change anything by themselves; matching transactions are offered as
/// suggestions you Apply or Skip.
struct RulesScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(sortDescriptors: [NSSortDescriptor(keyPath: \OrganiseRule.sortOrder, ascending: true)])
    private var rules: FetchedResults<OrganiseRule>
    @State private var editing: RuleTarget?
    @State private var suggestionCount = 0

    var body: some View {
        TideList {
            if !rules.isEmpty {
                Section {
                    NavigationLink {
                        SuggestionsScreen()
                    } label: {
                        Label(suggestionCount == 0 ? "No suggested changes" : "\(suggestionCount) suggested \(suggestionCount == 1 ? "change" : "changes")",
                              systemImage: "wand.and.stars")
                            .contentShape(.rect)
                    }
                } footer: {
                    Text("Nothing changes until you Apply a suggestion.")
                }
            }
            Section {
                ForEach(rules, id: \.objectID) { rule in
                    Button {
                        editing = .edit(rule)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.summary)
                                Text(rule.isPaused ? "Paused" : "Place contains “\(rule.matchText ?? "")”")
                                    .font(.caption)
                                    .foregroundStyle(TidePalette.secondaryText)
                            }
                            Spacer()
                        }
                        .opacity(rule.isPaused ? 0.5 : 1)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(rule.isPaused ? "Resume" : "Pause", systemImage: rule.isPaused ? "play" : "pause") {
                            rule.isPaused.toggle()
                            context.saveReporting()
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) { delete(rule) }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { delete(rule) }
                    }
                }
                Button("New rule", systemImage: "plus") { editing = .new }
            } footer: {
                if rules.isEmpty {
                    Text("A rule says: when the place contains some text, suggest a category, a new place name and/or a tag. Words don't need to be in order; case and accents don't matter.")
                }
            }
        }
        .navigationTitle("Rules")
        .inlineTitle()
        .sheet(item: $editing) { RuleEditorSheet(target: $0) }
        .task(id: "\(rules.count)|\(model.dataVersion)") { reloadCount() }
    }

    private func reloadCount() {
        suggestionCount = OrganiseStore.suggestions(in: model.household, context: context).count
    }

    private func delete(_ rule: OrganiseRule) {
        UndoCenter.shared.delete([rule], named: "Delete Rule", context: context)
    }
}

enum RuleTarget: Identifiable {
    case new
    case edit(OrganiseRule)
    var id: String {
        switch self {
        case .new: "new"
        case .edit(let rule): rule.objectID.uriRepresentation().absoluteString
        }
    }
}

struct RuleEditorSheet: View {
    let target: RuleTarget
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss
    @FetchRequest(sortDescriptors: [NSSortDescriptor(keyPath: \Tag.name, ascending: true)]) private var tags: FetchedResults<Tag>

    @State private var matchText = ""
    @State private var renameTo = ""
    @State private var category: BudgetCategory?
    @State private var tag: Tag?

    private var canSave: Bool {
        !matchText.trimmingCharacters(in: .whitespaces).isEmpty
            && (category != nil || tag != nil || !renameTo.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    TextField("Place contains…", text: $matchText)
                        .tideCapitalization(.never)
                } header: {
                    Text("When")
                } footer: {
                    Text("For example “rewe” matches REWE Markt and Rewe City.")
                }
                Section {
                    Picker("Category", selection: $category) {
                        Text("Leave as is").tag(BudgetCategory?.none)
                        ForEach([CategoryKind.expense, .income], id: \.self) { kind in
                            Section(kind.title) {
                                ForEach(model.household.pickableCategories([kind]), id: \.objectID) { category in
                                    Text(category.parent.map { "\($0.displayName) › \(category.displayName)" } ?? category.displayName)
                                        .tag(Optional(category))
                                }
                            }
                        }
                    }
                    TextField("Rename place to (optional)", text: $renameTo)
                    Picker("Tag", selection: $tag) {
                        Text("None").tag(Tag?.none)
                        ForEach(tags, id: \.objectID) { tag in Text(tag.displayName).tag(Optional(tag)) }
                    }
                } header: {
                    Text("Suggest")
                }
            }
            .navigationTitle(isNew ? "New rule" : "Edit rule")
            .inlineTitle()
            .tideToolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { save() }.disabled(!canSave)
                }
            }
            .onAppear {
                if case .edit(let rule) = target {
                    matchText = rule.matchText ?? ""
                    renameTo = rule.renameTo ?? ""
                    category = rule.category
                    tag = rule.tag
                }
            }
        }
    }

    private var isNew: Bool {
        if case .new = target { return true }
        return false
    }

    private func save() {
        let rule: OrganiseRule
        switch target {
        case .new:
            rule = OrganiseRule(context: context)
            rule.household = model.household
            rule.sortOrder = Int16(min(OrganiseStore.rules(in: model.household).count, Int(Int16.max)))
        case .edit(let existing):
            rule = existing
            // A changed rule may deserve a fresh look at what it skipped.
        }
        rule.matchText = matchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let rename = renameTo.trimmingCharacters(in: .whitespacesAndNewlines)
        rule.renameTo = rename.isEmpty ? nil : rename
        rule.category = category
        rule.tag = tag
        context.saveReporting()
        dismiss()
    }
}

/// "N suggested changes": each one is Applied or Skipped by you.
struct SuggestionsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var suggestions: [OrganiseStore.Suggestion] = []
    @State private var confirmingAll = false
    @State private var loaded = false

    var body: some View {
        TideList {
            if suggestions.isEmpty {
                Section {
                    Text(loaded ? "No suggested changes. New and imported transactions that match a rule show up here." : "Looking…")
                        .foregroundStyle(TidePalette.secondaryText)
                }
            } else {
                Section {
                    HStack {
                        Text("\(suggestions.count) \(suggestions.count == 1 ? "change" : "changes")")
                        Spacer()
                        Button("Skip all") { skip(suggestions) }
                        Button("Apply all") { confirmingAll = true }
                    }
                    .buttonStyle(.borderless)
                }
                Section {
                    ForEach(suggestions) { suggestion in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(suggestion.entry.placeName ?? "—").font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(model.money(suggestion.entry.kind == .expense ? -suggestion.entry.base : suggestion.entry.base).formatted(signed: true))
                                    .monospacedDigit()
                            }
                            if let date = suggestion.entry.date {
                                Text(date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption).foregroundStyle(TidePalette.secondaryText)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                if let place = suggestion.newPlace {
                                    Text("Place: \(suggestion.entry.placeName ?? "—") → \(place)")
                                }
                                if let category = suggestion.newCategory {
                                    Text("Category: \(suggestion.entry.category?.displayName ?? "none") → \(category.displayName)")
                                }
                                if let tag = suggestion.newTag { Text("Tag: add \(tag.displayName)") }
                            }
                            .font(.caption)
                            HStack {
                                Button("Skip") { skip([suggestion]) }
                                Button("Apply") { apply([suggestion]) }.fontWeight(.semibold)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .navigationTitle("Suggested changes")
        .inlineTitle()
        .task { reload() }
        .confirmationDialog("Apply \(suggestions.count) changes?", isPresented: $confirmingAll, titleVisibility: .visible) {
            Button("Apply all") { apply(suggestions) }
        }
    }

    private func reload() {
        suggestions = OrganiseStore.suggestions(in: model.household, context: context)
        loaded = true
    }

    private func apply(_ items: [OrganiseStore.Suggestion]) {
        OrganiseStore.apply(items, in: model.household, context: context)
        reload()
    }

    private func skip(_ items: [OrganiseStore.Suggestion]) {
        OrganiseStore.skip(items, context: context)
        reload()
    }
}

/// The Rules row in Settings, with "N suggested changes" when rules match.
struct RulesRowLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(sortDescriptors: []) private var rules: FetchedResults<OrganiseRule>
    @State private var count = 0

    var body: some View {
        HStack {
            Label("Rules", systemImage: "wand.and.stars")
            Spacer()
            if count > 0 {
                Text("\(count) suggested")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(TidePalette.accent(for: .watch))
            }
        }
        .task(id: "\(rules.count)|\(model.dataVersion)") {
            count = rules.isEmpty ? 0 : OrganiseStore.suggestions(in: model.household, context: context).count
        }
    }
}
