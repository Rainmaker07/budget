import SwiftUI
import TideKit

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var sheet: HomeSheet? = HomeSheet(launchValue: LaunchOptions.sheet)
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    @State private var showsReinstall = false

    private var snapshot: MonthSnapshot { model.snapshot }

    enum HomeSheet: String, Identifiable {
        case settings, categories
        var id: String { rawValue }

        init?(launchValue: String?) {
            guard let launchValue, let sheet = HomeSheet(rawValue: launchValue) else { return nil }
            self = sheet
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                TideSections(spacing: 28) {
                    Button {
                        model.activityRequest = .month(model.month)
                        model.selectedTab = .activity
                    } label: {
                        HeroSummary(summary: snapshot.summary, currency: model.currency)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows this month's transactions")
                    .macPageActions {
                        MonthSwitcher()
                            .help("Choose month")
                        HouseholdButton { openTideSettings() }
                            .help("Settings")
                    }
                    .spansColumns()

                    if !snapshot.pendingEntries.isEmpty {
                        PendingCard(entries: snapshot.pendingEntries)
                    }

                    DoubledCard()
                    RecapCard()
                    PartnerCard()

                    ComparisonCard()
                        .monthSwipe(latest: MonthKey(date: .now))
                        .spansColumnsOnMac()

                    OwedCard()

                    if snapshot.summary.mode == .limits, !snapshot.summary.hasExpenseBudget {
                        BudgetSetupCard { model.selectedTab = .plan }
                    }

                    if !snapshot.expenseCategories.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(title: "Budgets", detail: spentDetail)
                            CategoryGrid(items: snapshot.expenseCategories, currency: model.currency)
                        }
                        .spansColumnsOnMac()
                    }

                    if !snapshot.transferCategories.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(title: "Saving & paying off",
                                          detail: model.money(snapshot.summary.totalTransferred).formatted(cents: false))
                            TransferStrip(items: snapshot.transferCategories, currency: model.currency)
                        }
                    }

                    if !snapshot.goals.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(title: "Goals")
                            GoalStrip(goals: snapshot.goals, currency: model.currency)
                        }
                        .spansColumnsOnMac()
                    }

                    if AppExpiry.isSoon(), let expiry = AppExpiry.date {
                        Button { showsReinstall = true } label: {
                        GlassCard(padding: 14, tint: TidePalette.accent(for: .watch)) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Reinstall Tides by \(expiry.formatted(.dateTime.weekday(.wide).hour().minute()))")
                                        .font(.subheadline.weight(.semibold))
                                    Text("Apps from Xcode with a free Apple ID stop opening after 7 days. Your data stays.")
                                        .font(.caption)
                                        .foregroundStyle(TidePalette.secondaryText)
                                }
                            } icon: {
                                Image(systemName: "hammer.fill").foregroundStyle(TidePalette.accent(for: .watch))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(.rect(cornerRadius: 28))
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Recent")
                        RecentList(entries: snapshot.recentEntries)
                    }
                    .spansColumnsOnMac()

                    Text(AppInfo.fullVersion)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                        .spansColumns()
                }
                .tideContentPadding()
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(LaunchOptions.scrollsToBottom ? .bottom : .top)
            .tideBackground(snapshot.summary.health)
            .navigationTitle(monthTitle)
            .tidePhoneToolbar {
                ToolbarItem(placement: .tideLeading) {
                    AddButton()
                }
                ToolbarItem(placement: .tideTrailing) {
                    MonthSwitcher()
                }
                ToolbarSpacer(.fixed, placement: .tideTrailing)
                ToolbarItem(placement: .tideTrailing) {
                    Button(PrivacyMode.shared.isOn ? "Show amounts" : "Hide amounts",
                           systemImage: PrivacyMode.shared.isOn ? "eye.slash" : "eye") { PrivacyMode.shared.toggle() }
                }
                ToolbarItem(placement: .tideTrailing) {
                    HouseholdButton { openTideSettings() }
                }
            }
            .sheet(isPresented: $showsReinstall) { ReinstallSheet() }
            .sheet(item: Binding(get: { model.recapRequest }, set: { model.recapRequest = $0 })) { period in
                NavigationStack {
                    RecapView(period: period)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close", systemImage: "xmark") { model.recapRequest = nil }
                            }
                        }
                }
                .tideSheetSize(minWidth: 520, minHeight: 640)
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .settings:
                    SettingsView()
                case .categories:
                    NavigationStack { CategoriesView() }
                }
            }
        }
    }

    /// The Mac has one Settings: the window behind ⌘, .
    private func openTideSettings() {
        #if os(macOS)
        openSettings()
        #else
        sheet = .settings
        #endif
    }

    private var monthTitle: String {
        snapshot.month.labelDate().formatted(.dateTime.month(.wide))
    }

    private var spentDetail: String {
        let spent = model.money(snapshot.summary.expenseSpent).formatted(cents: false)
        let budget = model.money(snapshot.summary.expenseBudgeted).formatted(cents: false)
        return "\(spent) of \(budget)"
    }
}

/// The headline: safe to spend (Limits) or ready to assign (Every Euro).
private struct HeroSummary: View {
    var summary: MonthSummary
    var currency: CurrencyCode

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(summary.headlineTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TidePalette.secondaryText)
                .textCase(.uppercase)
                .tracking(0.6)

            AmountText(money: Money(summary.headline, currency), cents: false)
                .font(.tideNumber(64, weight: .bold))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(summary.headline < 0 && summary.hasExpenseBudget ? TidePalette.over : .primary)

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(TidePalette.secondaryText)

            if summary.mode == .limits, summary.expenseBudgeted > 0 {
                ProgressCapsule(progress: summary.spentFraction, color: TidePalette.accent(for: summary.health))
                    .padding(.top, 6)
                    .accessibilityLabel("\(Int(summary.spentFraction * 100)) percent of budget spent")
            }
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var subtitle: String {
        switch summary.mode {
        case .limits where !summary.hasExpenseBudget:
            return "No budgets set yet"
        case .limits:
            let bills = summary.upcomingBills > 0
                ? ", after \(Money(summary.upcomingBills, currency).formatted(cents: false)) in upcoming bills"
                : ""
            if let daily = summary.dailyAllowance {
                return "about \(Money(daily, currency).formatted(cents: false)) a day for the rest of the month\(bills)"
            }
            return summary.headline < 0 ? "Time to slow down a little" : "left this month"
        case .everyDollar:
            let income = Money(summary.incomeReceived, currency).formatted(cents: false)
            let assigned = Money(summary.totalAssigned, currency).formatted(cents: false)
            guard summary.incomeExpected > 0 else { return "\(assigned) assigned of \(income) received" }
            let planned = Money(summary.incomeExpected, currency).formatted(cents: false)
            return "\(assigned) assigned of \(income) received + \(planned) planned"
        }
    }
}

/// Two-column grid of glass tiles, one per expense category.
private struct CategoryGrid: View {
    var items: [MonthSnapshot.CategoryProgress]
    var currency: CurrencyCode

    /// Two tiles across on the iPhone; as many as fit on the Mac.
    private var columns: [GridItem] {
        #if os(macOS)
        [GridItem(.adaptive(minimum: 190, maximum: 280), spacing: 12)]
        #else
        [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        #endif
    }

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(items) { item in
                    NavigationLink {
                        CategoryMonthView(category: item.category)
                    } label: {
                        CategoryTile(item: item, currency: currency)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct CategoryTile: View {
    var item: MonthSnapshot.CategoryProgress
    var currency: CurrencyCode

    var body: some View {
        let line = item.line
        let color = TidePalette.status(line.status, base: item.category.color)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                IconBadge(systemName: item.category.symbol, color: item.category.color)
                Spacer()
                ProgressRing(progress: line.progress, color: color, lineWidth: 5)
                    .frame(width: 30, height: 30)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.category.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Group {
                    if line.available > 0 {
                        Text(remainingText(line))
                    } else {
                        Text("\(Money(line.actual, currency).formatted(cents: false)) spent")
                    }
                }
                .font(.caption)
                .foregroundStyle(line.status == .over ? color : .secondary)
                .lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The whole tile is the tap target, not just its text and icons.
        .contentShape(.rect(cornerRadius: 24))
        .tideCard(cornerRadius: 24, tint: item.category.color.opacity(0.08), interactive: true)
        .tideHover()
        .accessibilityElement(children: .combine)
    }

    private func remainingText(_ line: CategoryBudgetLine) -> String {
        let remaining = Money(abs(line.remaining), currency).formatted(cents: false)
        return line.remaining >= 0 ? "\(remaining) left" : "\(remaining) over"
    }
}

/// Savings, investments and debt payments made this month.
private struct TransferStrip: View {
    var items: [MonthSnapshot.CategoryProgress]
    var currency: CurrencyCode

    var body: some View {
        GlassCard(padding: 4) {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    NavigationLink {
                        CategoryMonthView(category: item.category)
                    } label: {
                    HStack(spacing: 12) {
                        IconBadge(systemName: item.category.symbol, color: item.category.color, size: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.category.displayName).font(.subheadline.weight(.semibold))
                            Text(item.category.kind.title).font(.caption).foregroundStyle(TidePalette.secondaryText)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            AmountText(money: Money(item.line.actual, currency), cents: false)
                                .font(.subheadline.weight(.semibold))
                            if item.line.budgeted > 0 {
                                Text("of \(Money(item.line.budgeted, currency).formatted(cents: false))")
                                    .font(.caption).foregroundStyle(TidePalette.secondaryText)
                            }
                        }
                    }
                    .padding(12)
                    .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if index < items.count - 1 {
                        Divider().padding(.leading, 56)
                    }
                }
            }
        }
    }
}

/// Horizontally scrolling goal cards with a filling "jar".
private struct GoalStrip: View {
    var goals: [SavingsGoal]
    var currency: CurrencyCode

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    ForEach(goals, id: \.objectID) { goal in
                        NavigationLink {
                            GoalDetailView(goal: goal)
                        } label: {
                            GoalCard(goal: goal, currency: currency)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .padding(.horizontal, -16)
    }
}

/// A small capsule that fills with liquid as a goal progresses.
struct GoalJar: View {
    var progress: Double
    var color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                Capsule().fill(color.opacity(0.15))
                Capsule()
                    .fill(LinearGradient(colors: [color.opacity(0.65), color], startPoint: .top, endPoint: .bottom))
                    .frame(height: max(6, proxy.size.height * progress))
                    .shadow(color: color.opacity(0.5), radius: 4)
            }
            .overlay(Capsule().stroke(.white.opacity(0.3), lineWidth: 1))
        }
        .tideAnimation(.spring(duration: 1, bounce: 0.25), value: progress)
    }
}

private struct RecentList: View {
    var entries: [LedgerEntry]

    var body: some View {
        #if os(macOS)
        if !entries.isEmpty { MacRecentTable(entries: entries) } else { emptyOrList }
        #else
        emptyOrList
        #endif
    }

    private var emptyOrList: some View {
        GlassCard(padding: 4) {
            if entries.isEmpty {
                ContentUnavailableView("No transactions yet", systemImage: "drop",
                                       description: Text("Tap Add transaction to log your first one."))
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.objectID) { index, entry in
                        NavigationLink {
                            EntryDetailView(entry: entry)
                        } label: {
                            EntryRow(entry: entry)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        if index < entries.count - 1 {
                            Divider().padding(.leading, 60)
                        }
                    }
                }
            }
        }
    }
}

/// Picks the month shown on Home.
private struct MonthSwitcher: View {
    @State private var showsMonths = false

    var body: some View {
        Button {
            showsMonths = true
        } label: {
            Image(systemName: "calendar")
        }
        .accessibilityLabel("Choose month")
        .sheet(isPresented: $showsMonths) { MonthHistorySheet() }
    }
}

/// The people sharing the budget; opens Settings.
private struct HouseholdButton: View {
    @Environment(AppModel.self) private var model
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: -6) {
                ForEach(model.household.memberList.prefix(2), id: \.objectID) { member in
                    MemberAvatar(member: member, size: 26)
                }
            }
        }
        .accessibilityLabel("Settings")
    }
}

/// Shown in Limits mode while no budgets exist yet.
private struct BudgetSetupCard: View {
    var action: () -> Void

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "chart.pie.fill")
                        .font(.title2)
                        .foregroundStyle(TidePalette.accent(for: .calm))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Set up your budgets")
                            .font(.headline)
                        Text("Give each category a monthly budget and Tides shows what's safe to spend.")
                            .font(.subheadline)
                            .foregroundStyle(TidePalette.secondaryText)
                    }
                }
                Button("Set up budgets", action: action)
                    .buttonStyle(.glassProminent)
            }
        }
    }
}

/// Recurring items that came due and wait for a confirm or skip.
private struct PendingCard: View {
    var entries: [LedgerEntry]
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "To confirm", detail: "\(entries.count)")
            GlassCard(padding: 4, tint: TidePalette.accent(for: .watch)) {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.objectID) { index, entry in
                        VStack(alignment: .trailing, spacing: 10) {
                            NavigationLink {
                                EntryDetailView(entry: entry)
                            } label: {
                                EntryRow(entry: entry, showsDate: true)
                            }
                            .buttonStyle(.plain)
                            HStack(spacing: 8) {
                                Button {
                                    withTideAnimation(.snappy) { RecurringStore.skip(entry, context: context) }
                                } label: {
                                    Label("Skip", systemImage: "xmark")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .buttonStyle(.glass)
                                Button {
                                    withTideAnimation(.snappy) { RecurringStore.confirm(entry, context: context) }
                                } label: {
                                    Label("Confirm", systemImage: "checkmark")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .buttonStyle(.glassProminent)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        if index < entries.count - 1 {
                            Divider().padding(.leading, 68)
                        }
                    }
                }
            }
        }
    }
}

#Preview {
    HomeView()
        .environment(AppModel(context: PersistenceController.preview.viewContext))
}
