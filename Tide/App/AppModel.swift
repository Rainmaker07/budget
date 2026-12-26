import CoreData
import Observation
import SwiftUI
import TideKit
#if canImport(UIKit)
import UIKit
#endif

/// App-wide state: the household, the month being viewed, and that month's
/// computed snapshot. Recomputes whenever the data changes.
@MainActor
@Observable
final class AppModel {
    let context: NSManagedObjectContext
    private(set) var household: Household
    private(set) var snapshot: MonthSnapshot
    /// Changing the month updates the title at once; the numbers follow
    /// right after (cached history makes that quick).
    var month: MonthKey {
        didSet { if month != oldValue { scheduleRefresh() } }
    }
    /// Goes up after each burst of data changes; screens that cache their
    /// own calculations recompute when it changes.
    /// Never the same number twice, in any window: screens keep figures by it.
    private(set) var dataVersion = AppModel.nextVersion()
    private static var versions = 0
    private static func nextVersion() -> Int {
        versions += 1
        return versions
    }
    /// The selected tab, so screens can send you elsewhere (e.g. Home → Plan).
    var selectedTab: AppTab = LaunchOptions.initialTab
    /// The Quick Add sheet is open.
    var showsQuickAdd = false
    /// Import & Export (the Mac's toolbar and ⇧⌘I).
    var showsDataSheet = false
    /// The account (and pocket) picked in the Mac sidebar: Activity shows only its transactions.
    var accountFilter: NSManagedObjectID?
    /// A backup or CSV file dropped on the Mac window; Import & Export picks it up.
    var droppedFile: URL?
    /// The Mac table sheet being shown (accounts, budgets, places).
    var macTableName: String?
    /// A newer backup from another device found in the sync folder, waiting for a choice.
    var pendingSync: RestoreRequest?
    var pocketFilter: NSManagedObjectID?
    /// An account Wealth should open (a Spotlight result).
    var accountRequest: NSManagedObjectID?
    /// A recap to show over Home (its card there, or a tapped notification).
    var recapRequest: RecapPeriod?
    /// "Sam added 3 and changed 1": news from a shared budget, until looked at.
    var partnerSummary: String?
    @ObservationIgnored private var partnerTask: Task<Void, Never>?
    /// Something asked Activity to filter (a tapped card on Home).
    var activityRequest: ActivityRequest?
    /// Quick Add opens with the receipt scanner (Control Center → Scan receipt).
    var startsWithScan = false
    /// A one-time message after an update (e.g. dates corrected).
    var notice: String?

    /// Closing one of the Mac's extra windows stops its watching, too.
    @ObservationIgnored private let observers = ObserverBag()
    /// The current month when the app was last looked at.
    @ObservationIgnored private var lastCurrentMonth = MonthKey(date: .now)
    @ObservationIgnored private var refreshPending = false
    @ObservationIgnored private var dataChanged = false
    /// What the changes since the last rebuild touched.
    @ObservationIgnored private var pendingScope = ChangeScope()
    /// Roll-over and Every Euro history per month, until the data changes.
    @ObservationIgnored let history: MonthSnapshot.HistoryCache

    /// The first model does the launch upkeep and answers Control Center; the
    /// Mac's extra windows (0.7) each have their own month, tab and filters.
    let isPrimary: Bool

    init(context: NSManagedObjectContext, isPrimary: Bool = true) {
        self.context = context
        self.isPrimary = isPrimary
        PrivacyMode.install()
        MonthStart.install()
        // Start watching changes before anything is changed at launch.
        _ = MonthTotalsCache.shared
        let household = HouseholdBootstrap.ensureHousehold(in: context)
        // Only what the first screen needs runs before it appears; upkeep
        // follows right after (see `launchUpkeep`).
        // With iCloud, another device may have added them already: wait for
        // its changes first.
        if ICloudStatus.shared.isCaughtUp { RecurringStore.postDue(in: household, context: context) }
        let month = MonthKey(date: .now)
        self.household = household
        self.month = month
        let history = MonthSnapshot.HistoryCache()
        self.history = history
        self.snapshot = MonthSnapshot.build(for: month, household: household, context: context, history: history)
        refreshedAt = .now
        if isPrimary {
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.launchUpkeep() }
            }
        }

        observers.add(.NSManagedObjectContextObjectsDidChange, object: context) { [weak self] notification in
            let scope = ChangeScope(notification)
            MainActor.assumeIsolated {
                self?.pendingScope.merge(scope)
                self?.scheduleRefresh(dataChanged: true)
            }
        }
        observers.add(.tideSaveFailed) { [weak self] note in
            let message = note.object as? String
            MainActor.assumeIsolated { self?.notice = message }
        }
        observers.add(.tideCloudImported) { [weak self] _ in
            MainActor.assumeIsolated { self?.cloudImported() }
        }
        observers.add(.tideCloudCaughtUp) { [weak self] _ in
            MainActor.assumeIsolated { self?.cloudCaughtUp() }
        }
        // The app stays open past midnight.
        observers.add(.NSCalendarDayChanged) { [weak self] _ in
            MainActor.assumeIsolated { self?.dayChanged() }
        }
        // Balances in other currencies are worked out again.
        observers.add(.tideRatesChanged) { [weak self] _ in
            MainActor.assumeIsolated { self?.ratesChanged() }
        }
        observers.add(.tideMonthStartChanged) { [weak self] _ in
            MainActor.assumeIsolated { self?.monthStartChanged() }
        }
        if isPrimary {
            observers.add(.tidePrivacyChanged) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self {
                        SpotlightIndexer.shared.scheduleReindex(context: self.context)
                        WidgetFeed.scheduleUpdate(self)
                    }
                }
            }
            observers.add(.tideNotificationTapped) { [weak self] _ in
                MainActor.assumeIsolated { self?.openTappedNotification() }
            }
            observers.add(.tideControlAction) { [weak self] note in
                let action = (note.userInfo?["action"] as? String).flatMap(ControlAction.init(rawValue:))
                MainActor.assumeIsolated { self?.handleControlAction(action) }
            }
        }
    }

    /// Budget months now start on another day: every month total is worked out
    /// again and the current month is shown.
    func monthStartChanged() {
        history.clear()
        month = MonthKey(date: .now)
        lastCurrentMonth = month
        dataVersion = Self.nextVersion()
        snapshot = MonthSnapshot.build(for: month, household: household, context: context, history: history)
    }

    /// A Control Center button asked for Quick Add or the scanner.
    func handleControlAction(_ requested: ControlAction? = nil) {
        let pending = PendingControlAction.take()
        switch requested ?? pending {
        case .add?:
            showsQuickAdd = true
        case .scan?:
            startsWithScan = true
            showsQuickAdd = true
        case nil:
            break
        }
    }

    /// One-time upgrades and tidying after launch, once the first screen is up.
    /// Each is cheap when there's nothing to do.
    func launchUpkeep() {
        // Runs again from `cloudCaughtUp`: these add places, categories and
        // points that another device may already have.
        guard ICloudStatus.shared.isCaughtUp else { return }
        MarketData.removeOldSettings()
        PlaceStore.backfill(household, context: context)
        PointsStore.upgrade(household, context: context)
        StarterCategories.addNew050(household, context: context)
        let fixedPoints = PointsStore.fixRounding055(household, context: context)
        if fixedPoints > 0 {
            notice = "Rounded \(fixedPoints) suggested RevPoints \(fixedPoints == 1 ? "amount" : "amounts") down by 0,01, the way Revolut counts them."
        }
        if !LaunchOptions.isDemo, !UserDefaults.standard.bool(forKey: SettingsKey.fixedRevolutDates) {
            UserDefaults.standard.set(true, forKey: SettingsKey.fixedRevolutDates)
            let fixed = RevolutImport.fixStartedDates(household, context: context)
            if fixed > 0 {
                notice = "Updated the date on \(fixed) Revolut \(fixed == 1 ? "transaction" : "transactions") to when it started (not when Revolut completed it)."
            }
        }
    }

    /// Changes arrived from another device: nothing remembered is trusted.
    func cloudImported() {
        MonthTotalsCache.shared.clear()
        AccountStore.invalidateCache()
        DataStamp.bump()
        pendingScope.everything = true
        scheduleRefresh(dataChanged: true)
    }

    private func ratesChanged() {
        AccountStore.invalidateCache()
        ModelCache.clear()
        DataStamp.bump()
        dataVersion = Self.nextVersion()
        scheduleRefresh()
    }

    private func cloudCaughtUp() {
        RecurringStore.postDue(in: household, context: context)
        if isPrimary { launchUpkeep() }
        refresh()
    }

    var currency: CurrencyCode { household.currency }

    var budgetMode: BudgetMode {
        get { household.budgetMode }
        set {
            household.budgetMode = newValue
            context.saveReporting()
        }
    }

    @ObservationIgnored private var syncing = false
    /// When the month was last worked out.
    @ObservationIgnored private var refreshedAt = Date.distantPast

    /// When the app comes to the foreground: post recurring items that came
    /// due, move to the new month if one started, refresh exchange rates.
    func becameActive() {
        handleControlAction()
        openTappedNotification()
        if !ICloudSync.activeThisLaunch {
            RecurringStore.postDue(in: household, context: context)
        } else if ICloudStatus.shared.isCaughtUp {
            // A moment for changes from your other devices to arrive.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                if let self { RecurringStore.postDue(in: self.household, context: self.context) }
            }
        }
        followNewMonth()
        // Only if something changed or it's a new day.
        if dataChanged || !Calendar.current.isDateInToday(refreshedAt) { refresh() }
        AutoBackup.runIfDue(context: context)
        NotificationService.scheduleCheck(self)
        lookForPartnerChanges()
        WidgetFeed.scheduleUpdate(self)
        syncWithFolder()
        let household = household
        let context = context
        Task {
            await ExchangeRateService.shared.refreshIfNeeded()
            await MarketData.shared.refresh(household, context: context)
            await AppExpiry.scheduleReminders()
            await SubscriptionStore.scheduleReminders(household, context: context)
            LogoService.processExisting(household, context: context)
            await LogoService.fillMissing(household, context: context)
        }
    }

    /// Moves on when a new month started while the current one was shown; a
    /// past month you chose stays.
    private func followNewMonth() {
        let current = MonthKey(date: .now)
        if month == lastCurrentMonth, month != current { month = current }
        lastCurrentMonth = current
    }

    /// Midnight passed with the app open: what's due today is added, and
    /// everything that counts from "today" is worked out again.
    private func dayChanged() {
        if ICloudStatus.shared.isCaughtUp { RecurringStore.postDue(in: household, context: context) }
        AccountStore.invalidateCache()
        ModelCache.clear()
        DataStamp.bump()
        followNewMonth()
        dataVersion = Self.nextVersion()
        refresh()
    }

    /// With a sync folder: offers a newer backup from another device, otherwise
    /// writes this device's file. `force` writes even if the last save is recent.
    @discardableResult
    func syncWithFolder(force: Bool = false) -> Task<Void, Never>? {
        guard SyncFolder.isOn, !LaunchOptions.isDemo, pendingSync == nil, !syncing else { return nil }
        syncing = true
        return Task { [weak self] in
            guard let self else { return }
            defer { self.syncing = false }
            if let request = await SyncFolder.newerBackup(context: self.context) {
                if self.pendingSync == nil { self.pendingSync = request }
            } else {
                await SyncFolder.write(context: self.context, force: force)
            }
        }
    }

    /// Leaving the app: save this device's file unless a choice is still open.
    func syncWriteOnExit() {
        guard SyncFolder.isOn, !LaunchOptions.isDemo, pendingSync == nil else { return }
        #if os(iOS)
        // Asks iOS for the few seconds the write needs.
        let assertion = BackgroundAssertion()
        let context = context
        Task {
            await SyncFolder.write(context: context, force: true)
            assertion.end()
        }
        #else
        SyncFolder.writeBeforeQuitting(context: context)
        #endif
    }

    /// After restoring a backup the household object may have changed.
    func reload() {
        do {
            household = try HouseholdBootstrap.existing(in: context) ?? HouseholdBootstrap.create(in: context)
        } catch {
            notice = "Your data couldn't be read: \(error.localizedDescription)"
            return
        }
        PlaceStore.backfill(household, context: context)
        refresh()
    }

    /// Rebuilds the month now.
    func refresh() {
        refreshPending = false
        refreshedAt = .now
        if dataChanged {
            dataChanged = false
            let scope = pendingScope
            pendingScope = ChangeScope()
            // New charges at places with subscriptions join them (saving
            // causes one more, quiet, refresh).
            if scope.insertedEntries || scope.everything {
                SubscriptionStore.assignNew(household, context: context)
            }
            // Only the months a change touches (and the ones after, which
            // carry them forward) are worked out again.
            if scope.everything {
                history.clear()
            } else if let earliest = scope.earliestMonth {
                history.invalidate(from: earliest)
            }
            dataVersion = Self.nextVersion()
            if isPrimary { SpotlightIndexer.shared.scheduleReindex(context: context) }
            NotificationService.scheduleCheck(self)
            lookForPartnerChanges()
        }
        snapshot = MonthSnapshot.build(for: month, household: household, context: context, history: history)
        if isPrimary { WidgetFeed.scheduleUpdate(self) }
    }

    /// Finds out what your partner did, once changes have settled.
    private func lookForPartnerChanges() {
        guard isPrimary, ICloudSync.activeThisLaunch || LaunchOptions.isDemo else { return }
        partnerTask?.cancel()
        partnerTask = Task { [weak self] in
            if !LaunchOptions.isDemo { try? await Task.sleep(for: .seconds(3)) }
            guard !Task.isCancelled, let self, PartnerActivity.isShared(self.household) else { return }
            let report = await PartnerActivity.load(self.household, since: PartnerActivity.lastSeen, context: self.context)
            guard !Task.isCancelled else { return }
            self.partnerSummary = PartnerActivity.summary(report.changes)
        }
    }

    /// Many changes in a row (an import, a bulk edit, typing) cause one
    /// rebuild, just after they're done.
    func scheduleRefresh(dataChanged changed: Bool = false) {
        if changed { dataChanged = true }
        guard !refreshPending else { return }
        refreshPending = true
        // After an edit, wait a moment so the tap (closing a sheet, a
        // button's highlight) is drawn before the month is worked out.
        let delay: TimeInterval = changed ? 0.08 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.refreshPending else { return }
                self.refresh()
            }
        }
    }

    /// tide://add opens Quick Add, tide://scan the receipt scanner
    /// (Control Center buttons).
    func open(_ url: URL) {
        guard url.scheme == "tide" else { return }
        switch url.host() {
        case "add":
            showsQuickAdd = true
        case "spotlight":
            break
        case "scan":
            startsWithScan = true
            showsQuickAdd = true
        default:
            break
        }
    }

    /// A notification was tapped: show what it's about.
    func openTappedNotification() {
        guard let id = NotificationPresenter.tapped else { return }
        NotificationPresenter.tapped = nil
        if id.hasPrefix("tide.n.large."), let entry = entry(withID: String(id.dropFirst("tide.n.large.".count))) {
            selectedTab = .activity
            activityRequest = .entry(entry.objectID)
        } else if id.hasPrefix("tide.recap."), let period = RecapPeriod(id: String(id.dropFirst("tide.recap.".count))) {
            selectedTab = .home
            recapRequest = period
        } else if id.hasPrefix("tide.bill.") {
            selectedTab = .home
        } else if id.hasPrefix("tide.n.") {
            selectedTab = .plan
        }
    }

    private func entry(withID text: String) -> LedgerEntry? {
        guard let id = UUID(uuidString: text) else { return nil }
        let request = NSFetchRequest<LedgerEntry>(entityName: "LedgerEntry")
        request.predicate = NSPredicate(format: "id == %@", id as NSUUID)
        request.fetchLimit = 1
        return context.readAll(request).first
    }

    /// A Spotlight result was tapped: open the transaction or account, or
    /// list a place's transactions.
    func openSpotlight(identifier: String) {
        selectedTab = .activity
        if let text = SpotlightIndexer.searchText(for: identifier) {
            activityRequest = .search(text)
        } else if identifier.hasPrefix("tx:"), let entry = object(String(identifier.dropFirst(3))) as? LedgerEntry {
            activityRequest = .entry(entry.objectID)
        } else if identifier.hasPrefix("account:"), let account = object(String(identifier.dropFirst(8))) as? Account {
            selectedTab = .wealth
            accountRequest = account.objectID
        }
    }

    /// The object behind a saved address, if it still exists.
    func object(_ address: String) -> NSManagedObject? {
        guard let url = URL(string: address),
              let id = context.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url) else { return nil }
        return try? context.existingObject(with: id)
    }

    func money(_ amount: Decimal) -> Money {
        Money(amount, currency)
    }
}

/// Notification observers that stop when their owner goes away.
final class ObserverBag: @unchecked Sendable {
    private var tokens: [NSObjectProtocol] = []

    func add(_ name: Notification.Name, object: AnyObject? = nil, using block: @escaping @Sendable (Notification) -> Void) {
        tokens.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main, using: block))
    }

    deinit {
        for token in tokens { NotificationCenter.default.removeObserver(token) }
    }
}

/// Filters another screen can ask Activity to show.
enum ActivityRequest: Equatable {
    case month(MonthKey)
    case reimbursements
    /// Income received in a month.
    case monthIncome(MonthKey)
    /// A Spotlight result: search for its name.
    case search(String)
    /// Open one transaction.
    case entry(NSManagedObjectID)
}

#if os(iOS)
/// Keeps the app running a little after it's left.
@MainActor
private final class BackgroundAssertion {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif
