import Foundation
import TideKit

/// Every key Tides keeps on this device (UserDefaults), in one place, so a
/// name can't be mistyped or used twice. The texts must never change: they
/// are what's stored on people's devices. Keys made from a name (each kind of
/// notification, one seed per household) are put together where they're used.
enum SettingsKey {
    // Entering transactions
    static let centsFirst = "settings.centsFirst"
    static let opensPad = "settings.quickAdd.pad"
    static let rememberDateMinutes = "settings.rememberDateMinutes"
    static let verifyEnabled = "settings.verify.enabled"
    static let suggestsPoints = "settings.points.suggest"
    static let eurosPerPoint = "settings.points.eurosPerPoint"
    static let recentCurrencies = "settings.recentCurrencies"
    static let csvMappings = "settings.csvMappings"
    static let lastDate = "editor.lastDate"
    static let lastSavedAt = "editor.lastSavedAt"
    static let lastCountry = "editor.lastCountry"
    static let recentAccounts = "editor.recentAccounts"
    static let lastPayer = "quickAdd.lastPayer"

    // Screens
    static let accountTransactions = "settings.accountTransactions"
    static let macPageSize = "settings.mac.pageSize"
    static let backgroundMood = "settings.background.mood"
    static let macLiquidGlass = "mac.liquidGlass"
    static let macHiddenSidebars = "mac.sidebar.hidden"
    static let planCompact = "plan.compact"
    static let soldByPercent = "investments.soldByPercent"
    static let investmentChartRange = "investments.chartRange"
    static let investmentChartProfit = "investments.chartProfit"
    static let tripMaxGap = "trips.maxGap"
    static let monthStartDay = "settings.monthStartDay"

    // Privacy and data
    static let hideAmounts = "settings.hideAmounts"
    static let widgetAmounts = "settings.widgets.amounts"
    static let spotlight = "settings.spotlight"
    static let lockEnabled = "settings.lock.enabled"
    static let lockAfter = "settings.lock.after"
    static let weeklyBackup = "settings.weeklyBackup"
    static let autoLogos = "settings.autoLogos"

    // Notifications
    static let subscriptionReminders = "settings.subscriptions.remind"
    static let checkInMonths = "settings.subscriptions.checkInMonths"
    static let notificationsSent = "notify.sent"
    static let notificationsSeeded = "notify.seeded"

    // iCloud and the sync folder
    static let iCloudSync = "sync.icloud"
    static let iCloudRole = "sync.role"
    static let pendingShare = "sync.pendingShare"
    static let folderBookmark = "sync.folder.bookmark"
    static let folderName = "sync.folder.name"
    static let folderSeen = "sync.seen"
    static let folderLastWrite = "sync.lastWrite"
    static let deviceID = "sync.device"
    static let folderWritten = "sync.written"

    // Answers and one-time steps
    static let recapsSeen = "recap.seen"
    static let partnerSeen = "partner.seen"
    static let dataCheckIgnored = "dataCheck.ignored"
    static let savingsSuggestionIgnored = "savings.suggestion.ignoredMonth"
    static let reimbursementsDismissed = "reimbursement.dismissed"
    static let subscriptionsDismissed = "subscriptions.dismissed"
    static let revolutNotMine = "revolut.notMine"
    static let askedRedemptionOwners = "points.askedRedemptionOwners056"
    static let fixedRevolutDates = "fix.revolutStartedDates"
    static let addedCategories050 = "fix.categories050"
    static let roundedPoints055 = "fix.points055"

    // Services
    static let walletPassType = "wallet.passTypeID"
    static let walletTeam = "wallet.teamID"
    static let walletCertificate = "wallet.wwdr"
    static let marketDataFetched = "eodhd.fetched"
}

/// App settings stored on this device.
enum AppSettings {
    private static var defaults: UserDefaults { .standard }

    /// Card-terminal entry: 8 → 0,08 €.
    static var centsFirst: Bool {
        get { defaults.bool(forKey: SettingsKey.centsFirst) }
        set { defaults.set(newValue, forKey: SettingsKey.centsFirst) }
    }

    /// The number pad is up as soon as Add opens. Off by default.
    static var opensPad: Bool { defaults.bool(forKey: SettingsKey.opensPad) }

    /// Minutes to remember the last transaction date (0 = off). Default 5.
    static var rememberDateMinutes: Int {
        get { defaults.object(forKey: SettingsKey.rememberDateMinutes) as? Int ?? 5 }
        set { defaults.set(newValue, forKey: SettingsKey.rememberDateMinutes) }
    }

    /// How many transactions an account screen lists before "Show all" (0 = all). Default 15.
    static var accountTransactionLimit: Int {
        get { defaults.object(forKey: SettingsKey.accountTransactions) as? Int ?? 15 }
        set { defaults.set(newValue, forKey: SettingsKey.accountTransactions) }
    }

    /// Pre-fill RevPoints on card payments from a rate.
    static var suggestsPoints: Bool {
        get { defaults.bool(forKey: SettingsKey.suggestsPoints) }
        set { defaults.set(newValue, forKey: SettingsKey.suggestsPoints) }
    }

    /// Euros spent per point (e.g. 10 = one point per 10 €): the rate new
    /// accounts that collect points start with.
    static var eurosPerPoint: Decimal {
        get {
            defaults.string(forKey: SettingsKey.eurosPerPoint)
                .flatMap { Decimal(string: $0.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX")) } ?? 10
        }
        set { defaults.set(NSDecimalNumber(decimal: newValue).stringValue, forKey: SettingsKey.eurosPerPoint) }
    }

    static var weeklyBackup: Bool {
        get { defaults.object(forKey: SettingsKey.weeklyBackup) as? Bool ?? true }
        set { defaults.set(newValue, forKey: SettingsKey.weeklyBackup) }
    }

    static var recentCurrencies: [String] {
        get { defaults.stringArray(forKey: SettingsKey.recentCurrencies) ?? [] }
        set { defaults.set(Array(newValue.prefix(5)), forKey: SettingsKey.recentCurrencies) }
    }

    static func noteCurrencyUsed(_ code: CurrencyCode) {
        recentCurrencies = [code.rawValue] + recentCurrencies.filter { $0 != code.rawValue }
    }

    static var csvMappings: [String: CSVService.Mapping] {
        get {
            guard let data = defaults.data(forKey: SettingsKey.csvMappings) else { return [:] }
            return (try? JSONDecoder().decode([String: CSVService.Mapping].self, from: data)) ?? [:]
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: SettingsKey.csvMappings) }
    }

    // MARK: Remembered date

    /// The date to start a new transaction on: the last one entered if it was
    /// saved within the last few minutes, else now.
    static func startDate(now: Date = .now) -> (date: Date, remembered: Bool) {
        let minutes = rememberDateMinutes
        guard minutes > 0,
              let saved = defaults.object(forKey: SettingsKey.lastSavedAt) as? Date,
              let date = defaults.object(forKey: SettingsKey.lastDate) as? Date,
              now.timeIntervalSince(saved) < TimeInterval(minutes * 60),
              !Calendar.current.isDate(date, inSameDayAs: now)
        else { return (now, false) }
        return (date, true)
    }

    static func rememberDate(_ date: Date, now: Date = .now) {
        defaults.set(date, forKey: SettingsKey.lastDate)
        defaults.set(now, forKey: SettingsKey.lastSavedAt)
    }
}
