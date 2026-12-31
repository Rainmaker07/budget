import CoreData
import SwiftUI
import TideKit

/// The Plan tab: this month's budgets per category, goals, and recurring
/// items. In Every Euro mode the header shows what's left to assign.
struct PlanView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context

    @State private var editingBudget: ObjectRef<BudgetCategory>?
    @AppStorage(SettingsKey.planCompact) private var compactCards = false
    @State private var goalTarget: GoalEditorView.Target?
    @State private var recurringTarget: RecurringEditorView.Target?
    @State private var movingMoney = false
    @State private var confirmingClear = false
    @State private var notice: String?
    @State private var opensSubscriptions = LaunchOptions.opensSubscriptions
    @State private var showsBills = false
    @State private var memo = Memo()

    private var snapshot: MonthSnapshot { model.snapshot }
    private var month: MonthKey { model.month }

    /// The page's sections. On the iPhone only what's near the screen is built
    /// (budget cards are the page's own rows), so opening Plan stays quick.
    private func sections<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        #if os(iOS)
        LazyVStack(alignment: .leading, spacing: 24) { content() }
        #else
        TideSections(spacing: 24) { content() }
        #endif
    }

    /// The main categories of a kind, looked up once per change.
    private func topCategories(_ kind: CategoryKind) -> [BudgetCategory] {
        memo("tops.\(kind.rawValue)", "\(model.dataVersion)") { model.household.topCategories(kind) }
    }

    private func card(_ top: BudgetCategory) -> some View {
        CategoryBudgetCard(top: top, snapshot: snapshot, version: model.dataVersion, currency: model.currency,
                           compact: compactCards, hidesAmounts: PrivacyMode.shared.isOn) { category in
            editingBudget = ObjectRef(object: category)
        }
        .equatable()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                sections {
                    #if os(macOS)
                    HStack(spacing: 16) {
                        MonthStepper()
                        planMenu
                            .menuIndicator(.hidden)
                            .buttonStyle(.glass)
                            .controlSize(.large)
                            .fixedSize()
                            .help("Plan options")
                    }
                    .spansColumns()
                    #else
                    MonthStepper()
                        .spansColumns()
                    #endif
                    PlanHeader(summary: snapshot.summary, currency: model.currency, month: model.month) {
                        showsBills = true
                    }
                    .spansColumns()

                    if !hasBudgets {
                        quickStartCard
                    }

                    goalsSection

                    #if os(macOS)
                    macBudgetBoard
                    #else
                    ForEach(CategoryKind.assignable) { kind in
                        let tops = topCategories(kind)
                        if !tops.isEmpty {
                            SectionHeader(title: kind.title, detail: sectionDetail(tops))
                            // Rows of the page itself, closer together than sections.
                            ForEach(tops, id: \.objectID) { top in card(top).padding(.top, -12) }
                        }
                    }

                    incomeSection
                    #endif

                    SubscriptionsCard()

                    recurringSection

                    Text(AppInfo.fullVersion)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                        .spansColumns()
                }
                .tideContentPadding()
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(LaunchOptions.scrollsToBottom ? .bottom : .top)
            .tideBackground(snapshot.summary.health)
            .navigationTitle("Plan")
            .tidePhoneToolbar {
                ToolbarItem(placement: .tideLeading) { AddButton() }
                ToolbarItem(placement: .tideTrailing) { planMenu }
            }
            .navigationDestination(isPresented: $opensSubscriptions) { SubscriptionsView() }
            .sheet(isPresented: $showsBills) { UpcomingBillsSheet() }
            .sheet(item: $editingBudget) { ref in
                BudgetEditorView(category: ref.object, month: month)
            }
            .sheet(item: $goalTarget) { target in
                GoalEditorView(target: target)
            }
            .sheet(item: $recurringTarget) { target in
                RecurringEditorView(target: target)
            }
            .sheet(isPresented: $movingMoney) {
                MoveMoneyView(month: month)
            }
            .confirmationDialog("Clear all budgets for \(monthName)?", isPresented: $confirmingClear, titleVisibility: .visible) {
                Button("Clear budgets", role: .destructive) {
                    BudgetStore.clear(month, household: model.household, context: context)
                }
            }
            .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    /// Income categories with what's planned and what came in (0.5.9).
    @ViewBuilder
    private var incomeSection: some View {
        let tops = topCategories(.income)
        if !tops.isEmpty {
            SectionHeader(title: CategoryKind.income.title, detail: incomeDetail(tops))
            ForEach(tops, id: \.objectID) { top in card(top).padding(.top, -12) }
        }
    }

    private func incomeDetail(_ tops: [BudgetCategory]) -> String? {
        let lines = tops.flatMap(\.subtree).compactMap { snapshot.lines[$0.objectID] }
        let planned = lines.reduce(Decimal(0)) { $0 + $1.budgeted }
        guard planned > 0 else { return nil }
        return "\(model.money(planned).formatted(cents: false)) planned"
    }

    private var hasBudgets: Bool {
        snapshot.lines.values.contains { $0.budgeted > 0 }
    }

    private var monthName: String {
        month.labelDate().formatted(.dateTime.month(.wide).year())
    }

    private func sectionDetail(_ tops: [BudgetCategory]) -> String? {
        let lines = tops.flatMap(\.subtree).compactMap { snapshot.lines[$0.objectID] }
        let budgeted = lines.reduce(Decimal(0)) { $0 + $1.budgeted }
        guard budgeted > 0 else { return nil }
        return "\(model.money(budgeted).formatted(cents: false)) budgeted"
    }

    private var planMenu: some View {
        @Bindable var model = model
        return StableMenu(key: ["\(model.budgetMode)", compactCards ? "compact" : "full"], accessibilityLabel: "Plan options") {
            Section {
                Button("Copy last month", systemImage: "doc.on.doc", action: copyLastMonth)
                Button("Fill with 3-month averages", systemImage: "chart.bar.fill", action: fillAverages)
                Button("Move money", systemImage: "arrow.left.arrow.right") { movingMoney = true }
            }
            Section {
                Toggle("Compact cards", systemImage: "rectangle.compress.vertical", isOn: $compactCards)
            }
            Section {
                Picker("Budgeting style", selection: $model.budgetMode) {
                    ForEach(BudgetMode.allCases) { Text($0.title).tag($0) }
                }
            }
            Section {
                Button("Clear this month", systemImage: "trash", role: .destructive) { confirmingClear = true }
            }
        }
        .equatable()
    }

    private var quickStartCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("Set your budgets for \(monthName)", systemImage: "sparkles")
                    .font(.headline)
                Text("Tap any category below to set its budget, or start from your history:")
                    .font(.subheadline)
                    .foregroundStyle(TidePalette.secondaryText)
                HStack(spacing: 10) {
                    Button("Copy last month", action: copyLastMonth)
                        .buttonStyle(.glass)
                    Button("Use averages", action: fillAverages)
                        .buttonStyle(.glassProminent)
                }
            }
        }
    }

    private func copyLastMonth() {
        let count = BudgetStore.copyPreviousMonth(into: month, household: model.household, context: context)
        notice = count == 0 ? "Last month has no budgets to copy (or they're already set)." : "Copied \(count) budgets from last month."
    }

    private func fillAverages() {
        let count = BudgetStore.fillWithAverages(month, household: model.household, context: context)
        notice = count == 0 ? "Not enough history yet: averages need spending in the last 3 months." : "Set \(count) budgets from your 3-month averages."
    }

    // MARK: - Goals

    private var goalsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Goals")
            SavingsSuggestionCard()
            #if os(macOS)
            // Wrapping rows instead of a sideways scroller on the Mac: a
            // scroll view is an AppKit view that has to go back into the
            // window every time the tab is shown.
            // New goal stays beside the goals whenever there's room (TileWrap).
            TileWrap(minTileWidth: 230, trailingWidth: 140) {
                goalLinks(fillsWidth: true)
                newGoalButton
            }
            #else
            ScrollView(.horizontal) {
                GlassEffectContainer(spacing: 12) {
                    HStack(spacing: 12) {
                        goalLinks(fillsWidth: false)
                        newGoalButton
                            .frame(width: 120, height: 96)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollClipDisabled()
            .scrollIndicators(.hidden)
            .padding(.horizontal, -16)
            #endif
        }
    }

    private func goalLinks(fillsWidth: Bool) -> some View {
        ForEach(model.household.goalList, id: \.objectID) { goal in
            NavigationLink {
                GoalDetailView(goal: goal)
            } label: {
                GoalCard(goal: goal, currency: model.currency, fillsWidth: fillsWidth)
            }
            .buttonStyle(.plain)
        }
    }

    private var newGoalButton: some View {
        Button {
            goalTarget = .new
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.title2.weight(.semibold))
                Text("New goal")
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect(cornerRadius: 24))
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Recurring

    private var recurringSection: some View {
        let (rules, monthly) = memo("recurring", "\(model.dataVersion)") {
            let rules = RecurringStore.all(in: model.household, context: context)
            let monthly = rules.filter { !$0.isPaused }.reduce(Decimal(0)) { total, rule in
                guard rule.kind == .expense else { return total }
                switch rule.cadence {
                case .monthly: return total + rule.value / Decimal(max(1, Int(rule.interval)))
                case .weekly: return total + rule.value * Decimal(52) / Decimal(12 * max(1, Int(rule.interval)))
                case .yearly: return total + rule.value / Decimal(12 * max(1, Int(rule.interval)))
                }
            }
            return (rules, monthly)
        }
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Recurring",
                          detail: monthly > 0 ? "≈ \(model.money(monthly).formatted(cents: false))/mo out" : nil)
            GlassCard(padding: 4) {
                VStack(spacing: 0) {
                    ForEach(rules, id: \.objectID) { rule in
                        Button {
                            recurringTarget = .edit(rule)
                        } label: {
                            RecurringRow(rule: rule, currency: model.currency)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 64)
                    }
                    Button {
                        recurringTarget = .new
                    } label: {
                        Label("Add recurring item", systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Salary, rent and subscriptions are added on their date: automatically, or waiting for you to confirm on Home.")
                .font(.caption)
                .foregroundStyle(TidePalette.secondaryText)
                .padding(.horizontal, 4)
        }
    }
}

#if os(macOS)
extension PlanView {
    /// The Mac's Plan: the budget bar, Income / Saving & investing / Debts side
    /// by side, then the expense cards in as many columns as fit.
    /// Every card is a direct child of the page's columns (one layout pass;
    /// a column layout inside another measured every card many times).
    @ViewBuilder
    fileprivate var macBudgetBoard: some View {
        let income = topCategories(.income)
        let saving = topCategories(.savings) + topCategories(.investment)
        let debts = topCategories(.debt)
        let expenses = topCategories(.expense)
        MacBudgetBar(items: snapshot.expenseCategories, currency: model.currency) { category in
            editingBudget = ObjectRef(object: category)
        }
        .spansColumns()
        macGroup("Income", detail: incomeDetail(income), tops: income)
        macGroup("Saving & investing", detail: sectionDetail(saving), tops: saving)
        macGroup("Debts", detail: sectionDetail(debts), tops: debts)
        if !expenses.isEmpty {
            SectionHeader(title: CategoryKind.expense.title, detail: sectionDetail(expenses))
                .spansColumns()
            ForEach(expenses, id: \.objectID) { top in card(top) }
        }
    }

    @ViewBuilder
    private func macGroup(_ title: String, detail: String?, tops: [BudgetCategory]) -> some View {
        if !tops.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: title, detail: detail)
                ForEach(tops, id: \.objectID) { top in card(top) }
            }
        }
    }
}
#endif

/// Previous / next month with the month name.
struct MonthStepper: View {
    @Environment(AppModel.self) private var model
    @State private var showsMonths = false

    var body: some View {
        HStack {
            Button {
                withTideAnimation(.snappy) { model.month = model.month.previous }
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Previous month")

            Spacer()
            Button {
                showsMonths = true
            } label: {
                VStack(spacing: 0) {
                    Text(model.month.labelDate().formatted(.dateTime.month(.wide)))
                        .font(.title3.weight(.semibold))
                    Text(model.month.labelDate().formatted(.dateTime.year()))
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                }
                .contentTransition(.numericText())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows all months")
            .sheet(isPresented: $showsMonths) { MonthHistorySheet() }
            Spacer()

            Button {
                withTideAnimation(.snappy) { model.month = model.month.next }
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Next month")
        }
        .contentShape(.rect)
        .monthSwipe()
    }
}

/// Limits: what's safe to spend, with a bar of spent (and bills still to
/// come) against the budget and a tick for today. Every Euro: ready to assign.
/// The figures come from the month's summary; the bar is one Canvas.
private struct PlanHeader: View {
    var summary: MonthSummary
    var currency: CurrencyCode
    var month: MonthKey
    var onBills: () -> Void

    var body: some View {
        GlassCard(tint: TidePalette.accent(for: summary.health)) {
            switch summary.mode {
            case .limits where summary.hasExpenseBudget:
                VStack(alignment: .leading, spacing: 0) {
                    NavigationLink { BudgetHistoryReportView() } label: {
                        limits.contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if summary.upcomingBills > 0 {
                        Button(action: onBills) {
                            HStack(spacing: 6) {
                                Image(systemName: "calendar.badge.clock")
                                Text("\(money(summary.upcomingBills)) in bills still to come")
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                            }
                            .font(.footnote)
                            .foregroundStyle(TidePalette.secondaryText)
                            .padding(.top, 10)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            case .limits:
                NavigationLink { BudgetHistoryReportView() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SPENT THIS MONTH")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(TidePalette.secondaryText)
                        AmountText(money: Money(summary.expenseSpent, currency), cents: false)
                            .font(.tideNumber(40, weight: .bold))
                        Text("Set budgets below to see what's left to spend.")
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            case .everyDollar:
                NavigationLink { BudgetHistoryReportView() } label: {
                    everyDollar.contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func money(_ value: Decimal) -> String {
        Money(value, currency).formatted(cents: false)
    }

    private var pace: BudgetPace {
        BudgetPace(summary: summary, monthProgress: month.progress(at: .now))
    }

    /// The status has its own colour, whatever the background does.
    private func color(_ status: BudgetPace.Status) -> Color {
        switch status {
        case .onTrack, .slightlyAhead: TidePalette.calm
        case .ahead, .short: TidePalette.watch
        case .over: TidePalette.over
        }
    }

    private var dailyText: String? {
        let days = month.daysRemaining(from: .now)
        guard pace.today != nil, days > 0 else { return nil }
        guard let daily = summary.dailyAllowance else {
            return summary.headline <= 0 ? "Nothing left for the \(days) days to go" : nil
        }
        return "\(Money(daily, currency).formatted(cents: false)) a day for the \(days) \(days == 1 ? "day" : "days") left"
    }

    private func budgetedLine(_ font: Font) -> some View {
        Text("\(money(summary.expenseSpent)) spent of \(money(summary.expenseBudgeted)) budgeted")
            .font(font)
            .foregroundStyle(TidePalette.secondaryText)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private var limits: some View {
        let pace = pace
        let accent = color(pace.status)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    // The same number as Home: what's left after upcoming bills.
                    Text(summary.headlineTitle)
                        .textCase(.uppercase)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TidePalette.secondaryText)
                    AmountText(money: Money(summary.headline, currency), cents: false)
                        .font(.tideNumber(40, weight: .bold))
                        .foregroundStyle(summary.headline < 0 ? accent : .primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(pace.status.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(accent.opacity(0.14), in: .capsule)
                    #if os(macOS)
                    if let dailyText {
                        Text(dailyText)
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                    #endif
                }
            }
            // One line at the full width of the tile; a little smaller if it
            // must, and only then split between "budgeted" and "spent".
            ViewThatFits(in: .horizontal) {
                budgetedLine(.subheadline)
                budgetedLine(.footnote)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(money(summary.expenseSpent)) spent")
                    Text("of \(money(summary.expenseBudgeted)) budgeted")
                }
                .font(.footnote)
                .foregroundStyle(TidePalette.secondaryText)
                .monospacedDigit()
            }
            .padding(.top, 2)
            #if os(iOS)
            if let dailyText {
                Text(dailyText)
                    .font(.subheadline)
                    .foregroundStyle(TidePalette.secondaryText)
                    .padding(.top, 2)
            }
            #endif
            PaceBar(pace: pace, color: accent)
                .padding(.top, 6)
            HStack {
                Text("\(pace.spentPercent)% spent")
                Spacer()
                if let today = pace.today {
                    Text("\(Int((today * 100).rounded()))% of the month gone")
                }
            }
            .font(.footnote)
            .foregroundStyle(TidePalette.secondaryText)
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var everyDollar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(summary.headlineTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TidePalette.secondaryText)
                .textCase(.uppercase)
            AmountText(money: Money(summary.headline, currency), cents: false)
                .font(.tideNumber(44, weight: .bold))
                .foregroundStyle(summary.headline < 0 ? TidePalette.accent(for: .over) : .primary)
            Text(summary.headline > 0 ? "Give it a job: tap a category below."
                 : summary.headline < 0 ? "More is assigned than you've received. Lower a budget."
                 : "Every euro has a job.")
                .font(.subheadline)
                .foregroundStyle(TidePalette.secondaryText)
            if summary.incomeExpected > 0 {
                Text("Includes \(Money(summary.incomeExpected, currency).formatted(cents: false)) planned income still to come.")
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Spent (solid) and bills still to come (striped) against the budget, with
/// a tick and "today" over where an even month would be. One Canvas, so it
/// costs a single drawing however it changes.
private struct PaceBar: View {
    var pace: BudgetPace
    var color: Color
    /// Room for the bar, the tick and "today" above it (it follows the text size).
    @ScaledMetric(relativeTo: .caption2) private var labelHeight: CGFloat = 16
    static let barSpace: CGFloat = 24

    var body: some View {
        Canvas { context, size in
            let barHeight: CGFloat = 10
            let top = size.height - barHeight - 5
            let track = CGRect(x: 0, y: top, width: size.width, height: barHeight)
            context.fill(Path(roundedRect: track, cornerRadius: barHeight / 2), with: .color(.primary.opacity(0.09)))
            if pace.spent > 0 {
                let fill = CGRect(x: 0, y: top, width: max(barHeight, size.width * pace.spent), height: barHeight)
                context.fill(Path(roundedRect: fill, cornerRadius: barHeight / 2), with: .color(color))
            }
            if pace.bills > 0 {
                let rect = CGRect(x: size.width * pace.spent, y: top, width: size.width * pace.bills, height: barHeight)
                var bills = context
                bills.clip(to: Path(roundedRect: track, cornerRadius: barHeight / 2))
                bills.fill(Path(rect), with: .color(color.opacity(0.18)))
                var stripes = Path()
                var x = rect.minX - barHeight
                while x < rect.maxX {
                    stripes.move(to: CGPoint(x: x, y: rect.maxY))
                    stripes.addLine(to: CGPoint(x: x + barHeight, y: rect.minY))
                    x += 5
                }
                bills.clip(to: Path(rect))
                bills.stroke(stripes, with: .color(color.opacity(0.45)), lineWidth: 1.5)
            }
            if let today = pace.today {
                let x = min(size.width - 1, max(1, size.width * today))
                let tick = CGRect(x: x - 1, y: top - 5, width: 2, height: barHeight + 10)
                context.fill(Path(roundedRect: tick, cornerRadius: 1), with: .color(.primary))
                let label = context.resolve(Text("today").font(.caption2).foregroundStyle(.secondary))
                let labelSize = label.measure(in: size)
                let labelX = min(size.width - labelSize.width / 2, max(labelSize.width / 2, x))
                context.draw(label, at: CGPoint(x: labelX, y: top - 7 - labelSize.height / 2))
            }
        }
        .frame(height: Self.barSpace + labelHeight)
        .accessibilityHidden(true)
    }
}

/// One category with its subcategories' budgets.
private struct CategoryBudgetCard: View, Equatable {
    let top: BudgetCategory
    let snapshot: MonthSnapshot
    /// The data the snapshot was built from: with the same version and month
    /// the card looks the same and isn't built again.
    let version: Int
    let currency: CurrencyCode
    /// Plan ▸ Compact cards (read once by the page, not by every card).
    var compact = false
    var hidesAmounts = false
    var onSelect: (BudgetCategory) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.top === rhs.top && lhs.version == rhs.version && lhs.snapshot.month == rhs.snapshot.month
            && lhs.currency == rhs.currency && lhs.compact == rhs.compact && lhs.hidesAmounts == rhs.hidesAmounts
    }

    var body: some View {
        let children = top.childList
        let rows = children.isEmpty ? [top] : children
        let total = rows.compactMap { snapshot.lines[$0.objectID] }
        let available = total.reduce(Decimal(0)) { $0 + $1.available }
        let actual = total.reduce(Decimal(0)) { $0 + $1.actual }

        GlassCard(padding: 4) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    IconBadge(systemName: top.symbol, color: top.color, size: 34)
                    Text(top.displayName)
                        .font(.headline)
                    Spacer()
                    if available > 0 || actual > 0 {
                        Text("\(Money(actual, currency).formatted(cents: false)) of \(Money(available, currency).formatted(cents: false))")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
                .padding(12)

                ForEach(compact && !children.isEmpty ? [] : rows, id: \.objectID) { category in
                    Divider().padding(.leading, 12)
                    Button {
                        onSelect(category)
                    } label: {
                        BudgetRow(category: category, line: snapshot.lines[category.objectID],
                                  rollsOver: snapshot.rollsOver.contains(category.objectID), currency: currency,
                                  showsName: !children.isEmpty)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .tideHover(cornerRadius: 28)
    }
}

private struct BudgetRow: View {
    let category: BudgetCategory
    let line: CategoryBudgetLine?
    let rollsOver: Bool
    let currency: CurrencyCode
    var showsName = true

    var body: some View {
        let line = self.line ?? CategoryBudgetLine(kind: category.kind, budgeted: 0, actual: 0)
        let isIncome = category.kind == .income
        // More income than planned is good news, never "over".
        let color = isIncome ? TidePalette.income : TidePalette.status(line.status, base: category.color)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if showsName {
                    SymbolImage(name: category.symbol, size: 12, weight: .regular)
                        .foregroundStyle(category.color)
                        .frame(width: 20)
                    Text(category.displayName)
                        .font(.subheadline.weight(.medium))
                } else {
                    Text("Budget")
                        .font(.subheadline.weight(.medium))
                }
                if rollsOver {
                    Image(systemName: "arrow.uturn.forward.circle.fill")
                        .font(.caption)
                        .foregroundStyle(TidePalette.secondaryText)
                        .accessibilityLabel("Rolls over")
                }
                Spacer()
                Text(rightText(line))
                    .font(.subheadline.weight(line.isBudgeted ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(line.status == .over && !isIncome ? color : (line.isBudgeted ? .primary : .secondary))
            }
            if line.isBudgeted {
                ProgressCapsule(progress: isIncome ? min(line.progress, 1) : line.progress, color: color, height: 6)
                HStack {
                    Text("\(Money(line.actual, currency).formatted(cents: false)) \(isIncome ? "received" : category.kind == .expense ? "spent" : "moved")")
                    if line.carryover != 0 {
                        Text("· \(Money(line.carryover, currency).formatted(cents: false, signed: true)) carried over")
                    }
                    Spacer()
                    Text("\(Money(line.available, currency).formatted(cents: false)) \(isIncome ? "planned" : "budget")")
                }
                .font(.caption)
                .foregroundStyle(TidePalette.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(category.kind == .income ? "Edit planned income" : "Edit budget")
    }

    private func rightText(_ line: CategoryBudgetLine) -> String {
        guard line.isBudgeted else {
            return line.actual > 0 ? "\(Money(line.actual, currency).formatted(cents: false)) · no budget" : "Set budget"
        }
        let remaining = Money(abs(line.remaining), currency).formatted(cents: false)
        if category.kind == .income {
            return line.remaining > 0 ? "\(remaining) to come" : line.remaining == 0 ? "All in" : "\(remaining) more"
        }
        return line.remaining >= 0 ? "\(remaining) left" : "\(remaining) over"
    }
}

/// A goal with its jar, progress and pace.
struct GoalCard: View {
    @ObservedObject var goal: SavingsGoal
    var currency: CurrencyCode
    /// Fills its grid cell (Mac) instead of a fixed width (iPhone scroller).
    var fillsWidth = false

    var body: some View {
        let progress = GoalStore.progress(for: goal)
        HStack(spacing: 14) {
            GoalJar(progress: progress.fraction, color: goal.color)
                .frame(width: 34, height: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(goal.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(Money(progress.saved, currency).formatted(cents: false)) of \(Money(progress.target, currency).formatted(cents: false))")
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
                Text(paceText(progress))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(paceColor(progress))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(width: fillsWidth ? nil : 250, alignment: .leading)
        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
        .contentShape(.rect(cornerRadius: 24))
        .glassEffect(.regular.tint(goal.color.opacity(0.08)).interactive(), in: .rect(cornerRadius: 24))
    }

    private func paceText(_ progress: GoalProgress) -> String {
        let monthly = progress.monthlyNeeded(from: .now).map { Money($0, currency).formatted(cents: false) }
        switch progress.pace(at: .now) {
        case .done: return "Reached 🎉"
        case .ahead: return monthly.map { "Ahead · \($0)/mo" } ?? "Ahead"
        case .onPace: return monthly.map { "On pace · \($0)/mo" } ?? "On pace"
        case .behind: return monthly.map { "Behind · \($0)/mo needed" } ?? "Behind"
        case .noDeadline: return "\(Int(progress.fraction * 100))% there"
        }
    }

    private func paceColor(_ progress: GoalProgress) -> Color {
        switch progress.pace(at: .now) {
        case .behind: TidePalette.accent(for: .watch)
        case .noDeadline: .secondary
        default: goal.color
        }
    }
}

private struct RecurringRow: View {
    @ObservedObject var rule: RecurringRule
    var currency: CurrencyCode

    var body: some View {
        HStack(spacing: 12) {
            PlaceLogo(place: rule.place, fallbackSymbol: rule.category?.symbol ?? "repeat",
                      fallbackColor: rule.category?.color ?? .gray, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(TidePalette.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(amount)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(rule.kind == .income ? TidePalette.income : .primary)
                Image(systemName: rule.autoPost ? "bolt.fill" : "hand.tap.fill")
                    .font(.caption2)
                    .foregroundStyle(TidePalette.secondaryText)
                    .accessibilityLabel(rule.autoPost ? "Added automatically" : "Asks to confirm")
            }
        }
        .opacity(rule.isPaused ? 0.5 : 1)
    }

    private var detail: String {
        if rule.isPaused { return "Paused · \(rule.scheduleTitle)" }
        let next = rule.upcomingDate.map { "Next \($0.formatted(.dateTime.day().month(.abbreviated)))" }
        return [rule.scheduleTitle, next].compactMap { $0 }.joined(separator: " · ")
    }

    private var amount: String {
        let money = Money(rule.value, currency)
        switch rule.kind {
        case .income: return money.formatted(signed: true)
        case .expense: return (-money).formatted(signed: true)
        case .transfer: return money.formatted()
        }
    }
}
