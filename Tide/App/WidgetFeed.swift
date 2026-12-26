import CoreData
import Foundation
import SwiftUI
import TideKit
#if os(iOS)
import WidgetKit
#endif

/// Hands the widgets their figures after every change (iPhone only).
@MainActor
enum WidgetFeed {
    private static var task: Task<Void, Never>?

    /// Amounts in widgets can be read without unlocking Tides, so with the
    /// lock on they're left out unless you switch them on.
    static var showsAmounts: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.widgetAmounts) as? Bool ?? !AppLock.isEnabled
    }

    static func scheduleUpdate(_ model: AppModel) {
        #if os(iOS)
        guard !LaunchOptions.isDemo else { return }
        task?.cancel()
        task = Task { [weak model] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let model else { return }
            if snapshot(model).save() { WidgetCenter.shared.reloadAllTimelines() }
        }
        #endif
    }

    static func snapshot(_ model: AppModel, now: Date = .now) -> WidgetSnapshot {
        let month = MonthKey(date: now)
        let summary = model.month == month ? model.snapshot.summary
            : MonthSnapshot.build(for: month, household: model.household, context: model.context, history: model.history).summary
        let hides = !showsAmounts
        func text(_ amount: Decimal, cents: Bool = false) -> String { hides ? "•••" : model.money(amount).formatted(cents: cents) }

        let hasBudget = summary.mode == .limits && summary.hasExpenseBudget
        let pace = BudgetPace(summary: summary, monthProgress: month.progress(at: now))
        let mood: WidgetSnapshot.Mood = switch pace.status {
        case .onTrack, .slightlyAhead: .calm
        case .ahead, .short: .watch
        case .over: .over
        }
        let bills = ReportsStore.upcoming(model.household, context: model.context, from: now, months: 2)
            .filter { $0.kind == .expense }
            .prefix(12)
            .map { WidgetSnapshot.Bill(name: $0.name, symbol: symbol($0.symbol), date: $0.date, amount: text($0.amount)) }
        return WidgetSnapshot(
            title: summary.headlineTitle,
            amount: text(summary.headline),
            detail: hasBudget ? "\(text(summary.expenseSpent)) spent of \(text(summary.expenseBudgeted))" : "",
            status: hasBudget ? pace.status.title : "",
            mood: hasBudget ? mood : summary.headline < 0 ? .over : .calm,
            spent: hasBudget ? pace.spent : nil,
            monthEnd: month.next.firstDay(),
            month: month.labelDate().formatted(.dateTime.month(.wide)),
            bills: Array(bills))
    }

    /// Tides' own drawings aren't in the extension; a plain symbol stands in.
    private static func symbol(_ name: String) -> String { name.hasPrefix("tide.") ? "calendar" : name }
}

#if os(iOS)
/// The widgets on one page, for CI's screenshots (`-widgets YES`).
struct WidgetGallery: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let snapshot = WidgetFeed.snapshot(model)
        ScrollView {
            VStack(spacing: 18) {
                HStack(spacing: 18) {
                    frame(SafeToSpendSmall(snapshot: snapshot), 165, 165)
                    frame(UpcomingBillsList(snapshot: snapshot, limit: 3, compact: true), 165, 165)
                }
                frame(SafeToSpendMedium(snapshot: snapshot), 348, 165)
                frame(UpcomingBillsList(snapshot: snapshot, limit: 3), 348, 165)
                HStack(spacing: 18) {
                    frame(SafeToSpendSmall(snapshot: nil), 165, 165)
                    VStack {
                        SafeToSpendCircle(snapshot: snapshot).frame(width: 72, height: 72)
                        SafeToSpendRectangle(snapshot: snapshot).frame(width: 160, height: 72)
                    }
                }
            }
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
    }

    private func frame(_ view: some View, _ width: CGFloat, _ height: CGFloat) -> some View {
        view.padding(16)
            .frame(width: width, height: height)
            .background(WidgetLook.background, in: .rect(cornerRadius: 26))
    }
}
#endif
