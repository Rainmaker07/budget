import CoreData
import SwiftUI
import TideKit

/// One goal: the jar, saved of target, pace, target date and every payment
/// into it, with Edit.
struct GoalDetailView: View {
    @ObservedObject var goal: SavingsGoal
    @Environment(AppModel.self) private var model
    @State private var editing = false

    var body: some View {
        let _ = model.dataVersion
        if goal.isDeleted || goal.managedObjectContext == nil {
            ContentUnavailableView("Goal deleted", systemImage: "star")
                .tideBackground(model.snapshot.summary.health)
        } else {
            content
        }
    }

    private var content: some View {
        let progress = GoalStore.progress(for: goal)
        let payments = GoalStore.payments(for: goal)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 10) {
                    GoalJar(progress: progress.fraction, color: goal.color)
                        .frame(width: 64, height: 98)
                    Text(goal.displayName).font(.title2.weight(.bold))
                    Text("\(model.money(progress.saved).formatted(cents: false)) of \(model.money(progress.target).formatted(cents: false))")
                        .font(.tideNumber(28, weight: .bold))
                    Text(progress.fraction.formatted(.percent.precision(.fractionLength(0))) + " there")
                        .font(.subheadline)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                .frame(maxWidth: .infinity)

                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        row("Still to go", model.money(progress.remaining).formatted(cents: false))
                        if let deadline = goal.targetDate {
                            Divider().padding(.leading, 12)
                            row("Target date", deadline.formatted(.dateTime.month(.wide).year()))
                        }
                        if let monthly = progress.monthlyNeeded(from: .now) {
                            Divider().padding(.leading, 12)
                            row("Needed per month", model.money(monthly).formatted(cents: false))
                        }
                        Divider().padding(.leading, 12)
                        row("Pace", paceText(progress))
                        if let category = goal.category {
                            Divider().padding(.leading, 12)
                            row("Counts money moved to", category.path)
                        }
                    }
                }

                SectionHeader(title: "Payments", detail: payments.isEmpty ? nil : "\(payments.count)")
                GlassCard(padding: 4) {
                    VStack(spacing: 0) {
                        if payments.isEmpty {
                            Text(goal.category == nil
                                 ? "Link a category in Edit and money you move there counts towards this goal."
                                 : "Money you move to \(goal.category?.displayName ?? "its category") shows up here.")
                                .font(.subheadline)
                                .foregroundStyle(TidePalette.secondaryText)
                                .padding(14)
                        }
                        ForEach(payments, id: \.entry.objectID) { payment in
                            NavigationLink {
                                EntryDetailView(entry: payment.entry)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(payment.entry.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        Text(payment.entry.date?.formatted(date: .abbreviated, time: .omitted) ?? "")
                                            .font(.caption).foregroundStyle(TidePalette.secondaryText)
                                    }
                                    Spacer()
                                    Text(model.money(payment.amount).formatted(signed: true))
                                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .tideBackground(model.snapshot.summary.health)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { editing = true }
            }
        }
        .sheet(isPresented: $editing) { GoalEditorView(target: .edit(goal)) }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(TidePalette.secondaryText)
            Spacer()
            Text(value).lineLimit(1)
        }
        .font(.subheadline)
        .padding(12)
    }

    private func paceText(_ progress: GoalProgress) -> String {
        switch progress.pace(at: .now) {
        case .done: "Reached 🎉"
        case .ahead: "Ahead"
        case .onPace: "On pace"
        case .behind: "Behind"
        case .noDeadline: "No target date"
        }
    }
}

/// Exactly when the app stops opening, and how to get a fresh 7 days.
struct ReinstallSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TideForm {
                Section {
                    if let date = AppExpiry.date {
                        LabeledContent("Expires", value: date.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))
                    }
                    Text(AppExpiry.note()).font(.footnote).foregroundStyle(TidePalette.secondaryText)
                }
                Section("Reinstall") {
                    Text("1. Connect your iPhone to your Mac and open Tide in Xcode.")
                    Text("2. Press Run (⌘R). Tide is installed over the old one; your data stays.")
                }
                Section {
                    Text("A new build keeps the same date: Xcode reuses its signing profile until it runs out. To get a fresh 7 days early:")
                    Text("1. On your Mac, open ~/Library/Developer/Xcode/UserData/Provisioning Profiles (Finder → Go → Go to Folder…).")
                    Text("2. Delete Tide's profile (or all of them; Xcode makes what it needs).")
                    Text("3. Run Tide again. Xcode makes a new profile valid for 7 days, and this date moves.")
                } header: {
                    Text("Why the date didn't move")
                } footer: {
                    Text("Don't delete Tide from the iPhone: that deletes its data. Make a backup first in Settings → Export, import & backups if you're unsure.")
                }
            }
            .font(.subheadline)
            .navigationTitle("Reinstall Tide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }
}

/// The bills still to come this month (recurring items not posted yet).
struct UpcomingBillsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let month = MonthKey(date: .now)
        let end = month.next.firstDay()
        let items = ReportsStore.upcoming(model.household, context: context, months: 1)
            .filter { $0.kind == .expense && $0.date < end }
        NavigationStack {
            TideList {
                if items.isEmpty {
                    Text("No bills left this month.").foregroundStyle(TidePalette.secondaryText)
                }
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        IconBadge(systemName: item.symbol, color: item.color, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.subheadline.weight(.semibold))
                            Text(item.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                                .font(.caption).foregroundStyle(TidePalette.secondaryText)
                        }
                        Spacer()
                        Text(model.money(item.amount).formatted()).font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                }
            }
            .navigationTitle("Bills still to come")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
