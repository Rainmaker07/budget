import CoreData
import SwiftUI
import TideKit

/// What the editor starts with, what it offers, and saving.
extension EntryEditorView {
    var currencyChoices: [CurrencyCode] {
        var codes = CurrencyCode.common
        if !codes.contains(baseCurrency) { codes.insert(baseCurrency, at: 0) }
        if !codes.contains(currency) { codes.append(currency) }
        return codes
    }

    var spendingAccounts: [Account] { household.spendingAccounts }

    /// Whether there's a cash account to pick (else the menus offer "Add cash…").
    var hasCash: Bool { household.accountList.contains { $0.kind == .cash && !$0.isArchived } }

    func linkedAccount(for category: BudgetCategory) -> Account? {
        ((category.accounts as? Set<Account>) ?? []).first { !$0.isArchived }
            ?? ((category.parent?.accounts as? Set<Account>) ?? []).first { !$0.isArchived }
    }

    func suggestCountry() {
        let lastUsed = UserDefaults.standard.string(forKey: SettingsKey.lastCountry)
        country = Country.suggest(placeCountry: place?.countryCode, currency: currency, home: household.home,
                                  homeCurrency: baseCurrency, lastUsed: lastUsed)
    }

    /// Categories for the chosen type, most recently used first. Keeps the
    /// current category even if it was hidden since.
    var orderedCategories: [BudgetCategory] {
        _ = allCategories.count
        var all = household.pickableCategories(kind.categoryKinds)
        if let category, !all.contains(category), kind.categoryKinds.contains(category.kind) {
            all.insert(category, at: 0)
        }
        let rank = Dictionary(recentCategoryIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return all.enumerated()
            .sorted { lhs, rhs in
                let left = rank[lhs.element.objectID] ?? Int.max
                let right = rank[rhs.element.objectID] ?? Int.max
                return left == right ? lhs.offset < rhs.offset : left < right
            }
            .map(\.element)
    }

    /// Points at the matching rate for what's entered so far.
    var suggestedPoints: Decimal {
        PointsStore.suggested(amount: baseAmount ?? 0, account: account, member: payer, place: place)
    }

    func prepare() {
        guard !prepared else { return }
        prepared = true
        if model.startsWithScan {
            model.startsWithScan = false
            scanning = true
        }
        if case .edit(let existing) = mode, existing.points != 0 { points = existing.points }

        rankedPlaces = PlaceStore.ranked(in: household, context: context)
        recentPlaces = PlaceStore.recent(in: household, context: context)

        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        request.fetchLimit = 60
        var seen = Set<NSManagedObjectID>()
        recentCategoryIDs = context.readAll(request).compactMap { entry in
            guard let id = entry.category?.objectID, seen.insert(id).inserted else { return nil }
            return id
        }

        let centsFirst = AppSettings.centsFirst
        if case .new = mode, !scanning {
            frequent = AddAgainRow.candidates(household, context: context)
            #if os(iOS)
            // Settings ▸ Entry: the number pad is up from the start.
            showsPad = AppSettings.opensPad
            #endif
        }
        if let source = mode.source {
            kind = source.kind
            fillPurchase(from: source)
            payer = source.payer
            // Editing keeps a transaction without an account as it is.
            account = mode.isEditing ? source.account : source.account ?? spendingAccounts.first
            note = source.note ?? ""
            tags = source.tags as? Set<Tag> ?? []
            toAccount = source.toAccount
            pocket = source.pocket
            toPocket = source.toPocket
            otherPayer = source.paidByOther ? source.paidByName : nil
            accountChosenByUser = true
            splits = source.splitList.map {
                SplitDraft(category: $0.category, amountText: NSDecimalNumber(decimal: $0.value).stringValue, note: $0.note ?? "")
            }
            if mode.isEditing {
                date = source.date ?? .now
            } else {
                let start = AppSettings.startDate()
                date = start.date
                rememberedDate = start.remembered ? start.date : nil
            }
        } else {
            currency = baseCurrency
            input = AmountInput(currency: baseCurrency, centsFirst: centsFirst)
            if case .paymentByOther(let target) = mode {
                kind = .transfer
                toAccount = target
                category = target.category
                linkedCategory = target.category
                categoryChosenByUser = target.category != nil
                otherPayer = OtherPayerStore.names(household).first
                if otherPayer == nil { addingOtherPayer = true }
            }
            payer = household.memberList.first { $0.objectID.uriRepresentation().absoluteString == lastPayerURI }
                ?? household.memberList.first
            account = payer?.defaultAccount.flatMap { $0.isArchived ? nil : $0 } ?? spendingAccounts.first
            country = household.home
            let start = AppSettings.startDate()
            date = start.date
            rememberedDate = start.remembered ? start.date : nil
        }
    }

    /// Amount, currency, category, place and country of another transaction.
    private func fillPurchase(from source: LedgerEntry) {
        currency = source.original.currency
        input = AmountInput(value: source.original.amount, currency: source.original.currency, centsFirst: AppSettings.centsFirst)
        chargedText = source.isForeign ? NSDecimalNumber(decimal: source.base).stringValue : ""
        category = source.category
        linkedCategory = source.category
        categoryChosenByUser = true
        place = source.place
        placeText = source.placeName ?? ""
        country = source.country
        countryChosenByUser = true
    }

    /// "Add again": the same purchase, today (or on the remembered date).
    func addAgain(_ source: LedgerEntry) {
        hidePad()
        withTideAnimation(.snappy) { fillPurchase(from: source) }
        if let used = source.account, !used.isArchived, !accountChosenByUser { account = used }
    }

    func save() {
        guard canSave, let baseAmount else { return }
        // A split transaction's main category is its biggest part.
        let parts = splits.map { (category: $0.category, amount: $0.amount(of: baseAmount), note: $0.note) }
        let category = isSplitting ? parts.max(by: { $0.amount < $1.amount })?.category : category
        guard category != nil || (kind == .transfer && toAccount != nil) else { return }
        let entry: LedgerEntry
        if case .edit(let existing) = mode {
            entry = existing
        } else {
            entry = LedgerEntry(context: context)
            entry.household = household
            entry.sourceRaw = EntrySource.manual.rawValue
        }

        let cleanedPlace = PlaceName.clean(placeText)
        let resolvedPlace: Place?
        if cleanedPlace.isEmpty {
            resolvedPlace = nil
        } else if let place, PlaceName.key(place.displayName) == PlaceName.key(cleanedPlace) {
            resolvedPlace = place
        } else {
            resolvedPlace = PlaceStore.findOrCreate(named: cleanedPlace, in: household, context: context)
        }

        // Points nobody set by hand follow the purchase.
        let recountsPoints = mode.isEditing && !entry.pointsManual && (points == nil || points == entry.points)
            && (entry.base != baseAmount || entry.account != account || entry.place != resolvedPlace || entry.payer != payer)

        entry.kind = kind
        entry.date = date
        entry.originalAmount = input.value.number
        entry.originalCurrency = currency.rawValue
        entry.baseAmount = baseAmount.number
        entry.category = category
        entry.account = account
        RecentAccounts.remember(account)
        if kind == .transfer { RecentAccounts.remember(toAccount) }
        entry.payer = payer
        entry.place = resolvedPlace
        entry.payee = resolvedPlace?.name
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.note = trimmedNote.isEmpty ? nil : trimmedNote
        entry.tags = NSSet(set: tags)
        if let receiptData { entry.receiptData = receiptData }
        entry.toAccount = kind == .transfer ? (toAccount ?? category.flatMap(linkedAccount(for:))) : nil
        entry.pocket = otherPayer == nil && pocket?.account == account?.balanceAccount ? pocket : nil
        entry.toPocket = kind == .transfer && toPocket?.account == entry.toAccount?.balanceAccount ? toPocket : nil
        entry.countryCode = country
        if recountsPoints {
            let collects = kind == .expense && account?.balanceAccount.collectsPoints == true
            entry.points = collects ? PointsStore.suggested(amount: baseAmount, account: account, member: payer, place: resolvedPlace) : 0
        } else if let points {
            if points != entry.points { entry.pointsManual = true }
            entry.points = points
        } else if kind == .expense, account?.balanceAccount.collectsPoints == true, !mode.isEditing {
            entry.points = PointsStore.suggested(amount: baseAmount, account: account, member: payer, place: resolvedPlace)
            entry.pointsManual = false
        }
        if let resolvedPlace, resolvedPlace.countryCode == nil || country != household.home {
            resolvedPlace.countryCode = country
        }

        for old in entry.splitList { context.delete(old) }
        if isSplitting {
            for (index, part) in parts.enumerated() {
                let split = EntrySplit(context: context)
                split.amount = part.amount.number
                split.category = part.category
                let trimmed = part.note.trimmingCharacters(in: .whitespacesAndNewlines)
                split.note = trimmed.isEmpty ? nil : trimmed
                split.sortOrder = Int16(index)
                split.entry = entry
            }
        }
        if let otherPayer {
            OtherPayerStore.mark(entry, paidBy: otherPayer)
            entry.points = 0
        } else if entry.paidByOther {
            OtherPayerStore.mark(entry, paidBy: nil)
        }
        AccountStore.splitDebtPayment(entry)
        ReimbursementStore.resettle(entry)

        do {
            try context.save()
            if !mode.isEditing { AppSettings.rememberDate(date) }
            if currency != baseCurrency { AppSettings.noteCurrencyUsed(currency) }
            UserDefaults.standard.set(country, forKey: SettingsKey.lastCountry)
            let household = household
            let context = context
            Task { await LogoService.fillMissing(household, context: context, limit: 3) }
            saveCount += 1
            dismiss()
        } catch {
            context.rollback()
            NotificationCenter.default.post(name: .tideSaveFailed,
                                            object: "Couldn't save this transaction: \(error.localizedDescription)")
        }
    }
}
