import CoreData
import SwiftUI
import TideKit

/// Setting up a new budget: who, which accounts, a few budgets, and an
/// invitation for your partner. Every step can be skipped and changed later.
struct WelcomeSetupView: View {
    var done: () -> Void

    enum Step: Int, CaseIterable {
        case people, accounts, budgets, partner

        var title: String {
            switch self {
            case .people: "Who is this for?"
            case .accounts: "Your accounts"
            case .budgets: "Your first budgets"
            case .partner: "Share it"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.managedObjectContext) private var context
    @State private var step: Step = .people

    @State private var name = ""
    @State private var withPartner = false
    @State private var partnerName = ""
    @State private var currency: CurrencyCode = .eur
    @State private var picksCurrency = false

    @State private var accounts: [WelcomeSetup.AccountDraft] = WelcomeSetup.suggestedAccounts
    @State private var budgets: [WelcomeSetup.BudgetDraft] = []

    var body: some View {
        NavigationStack {
            TideForm {
                switch step {
                case .people: people
                case .accounts: accountList
                case .budgets: budgetList
                case .partner: partner
                }
            }
            .navigationTitle(step.title)
            .inlineTitle()
            .toolbar {
                if step != .people {
                    ToolbarItem(placement: .tideLeading) {
                        Button("Back", systemImage: "chevron.left") { move(-1) }
                    }
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        ForEach(steps, id: \.self) { item in
                            Capsule()
                                .fill(item.rawValue <= step.rawValue ? AnyShapeStyle(TidePalette.calm) : AnyShapeStyle(.quaternary))
                                .frame(width: 22, height: 5)
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Step \((steps.firstIndex(of: step) ?? 0) + 1) of \(steps.count)")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: next) {
                    Text(step == steps.last ? "Open Tides" : "Continue")
                        .font(.headline)
                        .frame(maxWidth: 460)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }
        .tint(TidePalette.calm)
        .sheet(isPresented: $picksCurrency) { CurrencyPicker(selection: $currency) }
        .onAppear {
            currency = model.currency
            if budgets.isEmpty { budgets = WelcomeSetup.suggestedBudgets(model.household) }
        }
    }

    /// Sharing is only a step when there's somebody to share with.
    private var steps: [Step] { withPartner ? Step.allCases : [.people, .accounts, .budgets] }

    // MARK: Steps

    @ViewBuilder
    private var people: some View {
        Section {
            TextField("Your name", text: $name).tideCapitalization(.words)
            Toggle("I share it with a partner", isOn: $withPartner.animation())
            if withPartner {
                TextField("Partner's name", text: $partnerName).tideCapitalization(.words)
            }
        } footer: {
            Text("Names show who paid. More people can be added in Settings.")
        }
        Section {
            Button { picksCurrency = true } label: {
                LabeledContent("Main currency", value: "\(currency.rawValue) · \(currency.localizedName())")
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } footer: {
            Text("Everything is counted in this currency. Paying in others works, too.")
        }
    }

    @ViewBuilder
    private var accountList: some View {
        Section {
            ForEach($accounts) { $draft in
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $draft.isOn.animation()) {
                        Label(draft.kind.title, systemImage: draft.kind.defaultIcon)
                    }
                    if draft.isOn {
                        TextField("Name", text: $draft.name).tideCapitalization(.words)
                        AmountTextField(title: draft.kind.isLiability ? "You owe" : "Balance now", value: $draft.balance, currency: currency,
                                        allowsNegative: draft.kind == .current)
                    }
                }
            }
        } footer: {
            Text("Today's balances are enough; Tides counts on from there. Add more accounts, cards, investments and loans in Wealth.")
        }
    }

    @ViewBuilder
    private var budgetList: some View {
        Section {
            ForEach($budgets) { $draft in
                AmountTextField(title: draft.name, value: $draft.amount, currency: currency)
            }
        } header: {
            Text("A month")
        } footer: {
            let total = budgets.reduce(Decimal(0)) { $0 + $1.amount }
            Text(total > 0 ? "\(Money(total, currency).formatted(cents: false)) a month in all. Leave out what you don't know: Plan can fill budgets from your spending later."
                 : "A rough guess is fine, and so is leaving all of it empty: Plan can fill budgets from your spending later.")
        }
    }

    @ViewBuilder
    private var partner: some View {
        Section {
            if ICloudSync.activeThisLaunch {
                InvitePartnerButton(household: model.household)
            } else {
                Label("Turn on iCloud sync first", systemImage: "icloud")
            }
        } footer: {
            Text(ICloudSync.activeThisLaunch
                 ? "\(partnerTitle) gets a link. When they open it in Tides, you both see and edit this budget. They need Tides installed and shouldn't start a budget of their own."
                 : "This budget is only on this device for now. In Settings ▸ Data & iCloud ▸ iCloud sync you can turn sync on and then invite \(partnerTitle).")
        }
    }

    private var partnerTitle: String {
        let name = PlaceName.clean(partnerName)
        return name.isEmpty ? "your partner" : name
    }

    // MARK: Moving

    private func move(_ by: Int) {
        guard let index = steps.firstIndex(of: step), steps.indices.contains(index + by) else { return }
        withTideAnimation(.snappy) { step = steps[index + by] }
    }

    private func next() {
        switch step {
        case .people:
            WelcomeSetup.savePeople(name: name, partner: withPartner ? partnerName : nil, currency: currency,
                                    household: model.household, context: context)
        case .accounts:
            WelcomeSetup.saveAccounts(&accounts, currency: currency, household: model.household, context: context)
        case .budgets:
            WelcomeSetup.saveBudgets(budgets, month: model.month, household: model.household, context: context)
        case .partner: break
        }
        if step == steps.last { done() } else { move(1) }
    }
}

/// What the setup steps write. Going back and forward again changes the same
/// records instead of adding more.
@MainActor
enum WelcomeSetup {
    struct AccountDraft: Identifiable {
        let kind: AccountKind
        var name: String
        var balance: Decimal = 0
        var isOn = false
        /// The account it became.
        var saved: Account?
        var id: String { kind.rawValue }
    }

    struct BudgetDraft: Identifiable {
        let category: BudgetCategory
        let name: String
        var amount: Decimal = 0
        var id: NSManagedObjectID { category.objectID }
    }

    static var suggestedAccounts: [AccountDraft] {
        [AccountDraft(kind: .current, name: "Current account", isOn: true),
         AccountDraft(kind: .cash, name: "Cash"),
         AccountDraft(kind: .savings, name: "Savings"),
         AccountDraft(kind: .creditCard, name: "Credit card")]
    }

    /// The categories most households budget first.
    static func suggestedBudgets(_ household: Household) -> [BudgetDraft] {
        let budgetable = BudgetStore.budgetableCategories(household)
        return ["Rent", "Utilities", "Internet & phone", "Groceries", "Restaurants", "Public transport", "Fuel & charging",
                "Clothes", "Going out", "Subscriptions"].compactMap { name in
            budgetable.first { $0.kind == .expense && $0.displayName == name }.map { BudgetDraft(category: $0, name: name) }
        }
    }

    /// `partner`: nil when you budget alone, "" when no name was typed.
    static func savePeople(name: String, partner: String?, currency: CurrencyCode, household: Household,
                           context: NSManagedObjectContext) {
        let members = household.memberList
        let clean = PlaceName.clean(name)
        if !clean.isEmpty { members.first?.name = clean }
        household.baseCurrency = currency.rawValue
        if let partner {
            let second: Member
            if members.count > 1 {
                second = members[1]
            } else {
                second = Member(context: context)
                second.colorName = "pink"
                second.sortOrder = 1
                second.household = household
            }
            let cleanPartner = PlaceName.clean(partner)
            second.name = cleanPartner.isEmpty ? "Partner" : cleanPartner
        } else if members.count > 1 {
            // Switched off again before the setup was finished.
            context.delete(members[1])
        }
        context.saveReporting()
    }

    static func saveAccounts(_ drafts: inout [AccountDraft], currency: CurrencyCode, household: Household,
                             context: NSManagedObjectContext) {
        for index in drafts.indices {
            let draft = drafts[index]
            // The current account a new budget comes with is this one.
            var account = draft.saved ?? (draft.kind == .current ? household.accountList.first { $0.kind == .current } : nil)
            guard draft.isOn else {
                if let account { context.delete(account) }
                drafts[index].saved = nil
                continue
            }
            if account == nil {
                account = Account(context: context)
                account?.household = household
                account?.sortOrder = Int16(index)
            }
            guard let account else { continue }
            let name = PlaceName.clean(draft.name)
            account.name = name.isEmpty ? draft.kind.title : name
            account.kind = draft.kind
            account.icon = draft.kind.defaultIcon
            account.currencyCode = currency.rawValue
            account.openingBalance = (draft.kind.isLiability ? -abs(draft.balance) : draft.balance).number
            drafts[index].saved = account
        }
        context.saveReporting()
        AccountStore.invalidateCache()
    }

    static func saveBudgets(_ drafts: [BudgetDraft], month: MonthKey, household: Household, context: NSManagedObjectContext) {
        for draft in drafts {
            BudgetStore.setBudget(draft.amount, rollsOver: false, for: draft.category, month: month, context: context, save: false)
        }
        context.saveReporting()
    }
}
