import CoreData
import SwiftUI
import TideKit

/// Who added or changed what in the last month, newest first.
struct PartnerActivityView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var report: PartnerActivity.Report?
    @State private var onlyOthers = false
    @State private var isShared = true

    var body: some View {
        let changes = (report?.changes ?? []).filter { !onlyOthers || !$0.isMine }
        let days = Dictionary(grouping: changes) { Calendar.current.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }
        TideList {
            if isShared {
                Picker("Show", selection: $onlyOthers) {
                    Text("Everyone").tag(false)
                    Text("Only my partner").tag(true)
                }
                .pickerStyle(.segmented)
                if report == nil {
                    HStack(spacing: 10) { ProgressView(); Text("Looking through the last month…") }
                        .foregroundStyle(TidePalette.secondaryText)
                } else if changes.isEmpty {
                    Text("Nothing was added or changed in the last \(PartnerActivity.days) days.")
                        .foregroundStyle(TidePalette.secondaryText)
                }
                ForEach(days, id: \.key) { day, list in
                    Section(title(day)) {
                        ForEach(list) { change in row(change) }
                    }
                }
                if let deleted = report?.deletedElsewhere, deleted > 0 {
                    Section {
                        Label("\(deleted) \(deleted == 1 ? "item was" : "items were") deleted on another device", systemImage: "trash")
                            .foregroundStyle(TidePalette.secondaryText)
                    } footer: {
                        Text("iCloud doesn't keep who deleted something, or what it was. A saved backup still has it (Settings → Data & iCloud).")
                    }
                }
            } else {
                Section {
                    Label("This budget isn't shared yet", systemImage: "person.2.slash")
                } footer: {
                    Text("Once you share it with your partner (Settings → Data & iCloud → iCloud sync), you see here who added or changed what.")
                }
            }
        }
        .navigationTitle("Who changed what")
        .inlineTitle()
        .task(id: model.dataVersion) {
            isShared = PartnerActivity.isShared(model.household)
            guard isShared else { return }
            report = await PartnerActivity.load(model.household, context: context)
            PartnerActivity.lastSeen = .now
            model.partnerSummary = nil
        }
    }

    @ViewBuilder
    private func row(_ change: PartnerActivity.Change) -> some View {
        if let entry = try? context.existingObject(with: change.id) as? LedgerEntry {
            NavigationLink { EntryDetailView(entry: entry) } label: { words(change) }
        } else {
            words(change)
        }
    }

    private func words(_ change: PartnerActivity.Change) -> some View {
        HStack(spacing: 12) {
            IconBadge(systemName: change.symbol, color: change.isMine ? TidePalette.calm : .pink, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(change.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(change.detail).font(.caption).foregroundStyle(TidePalette.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(change.who) \(change.verb.rawValue)").font(.caption.weight(.semibold))
                Text(change.date.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(TidePalette.secondaryText)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func title(_ day: Date) -> String {
        Calendar.current.isDateInToday(day) ? "Today" : Calendar.current.isDateInYesterday(day) ? "Yesterday"
            : day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

/// Home: what your partner did since you last looked (`AppModel` finds out).
struct PartnerCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let summary = model.partnerSummary {
            NavigationLink { PartnerActivityView() } label: {
                HStack(spacing: 12) {
                    IconBadge(systemName: "person.2.fill", color: .pink, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                        Text("Since you last looked").font(.caption).foregroundStyle(TidePalette.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(14)
                .contentShape(.rect)
                .tideCard(cornerRadius: 24, interactive: true)
            }
            .buttonStyle(.plain)
        }
    }
}
