import CloudKit
import CoreData
import Foundation
import Observation

/// iCloud sync between your own devices (0.8.0), through Core Data's CloudKit
/// mirroring in your private iCloud database. Off until you switch it on in
/// Settings ▸ iCloud sync; it takes effect the next time Tide starts, because
/// the data store is opened with or without it.
///
/// Needs the iCloud capability (container `iCloud.app.tide.Tide.v2`), which
/// comes with a paid Apple Developer account, and a build signed with it.
enum ICloudSync {
    /// The second container: 0.8 set up the first one with unencrypted fields,
    /// which iCloud can't change afterwards. Never point back at it.
    static let containerID = "iCloud.app.tide.Tide.v2"
    private static let key = SettingsKey.iCloudSync

    /// Whether the switch is on.
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) && !LaunchOptions.isDemo }

    /// Whether this launch opened the store with iCloud (the switch can change
    /// later; it applies at the next start).
    nonisolated(unsafe) static var activeThisLaunch = false

    static func set(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: key)
        if !on {
            UserDefaults.standard.removeObject(forKey: roleKey)
        }
    }

    private static let roleKey = SettingsKey.iCloudRole

    /// This device uses a budget a partner shared with you (set when you accept
    /// an invitation); its shared store is then the one new data goes into.
    static var isParticipant: Bool { UserDefaults.standard.string(forKey: roleKey) == "participant" }

    /// Called when an invitation is accepted: sync is on from now, the next
    /// start opens the shared budget, and the device looks for it first.
    static func becomeParticipant() {
        UserDefaults.standard.set(true, forKey: key)
        UserDefaults.standard.set("participant", forKey: roleKey)
    }

    /// What looking for the budget in iCloud came to.
    enum WaitResult { case found, nothingThere, noAnswer }

    /// A fresh device with sync on looks for the budget in iCloud before
    /// anything else, so two devices don't end up with two budgets. Waits
    /// (without freezing the screen) until it arrives, iCloud turns out to be
    /// empty, or `seconds` pass.
    @MainActor
    static func waitForBudget(in context: NSManagedObjectContext, seconds: TimeInterval = 45) async -> WaitResult {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if (try? HouseholdBootstrap.existing(in: context)) != nil { return .found }
            // A shared budget comes from another place than your own data:
            // that one being empty says nothing about it.
            if !isParticipant, ICloudStatus.shared.importedThisLaunch { return .nothingThere }
            guard (try? await Task.sleep(for: .milliseconds(250))) != nil else { return .noAnswer }
        }
        return .noAnswer
    }

    /// Back to a budget of your own, after a shared one is gone.
    static func stopParticipating() {
        UserDefaults.standard.removeObject(forKey: roleKey)
    }

    /// An iCloud error with the reason for the first record that failed
    /// ("Failed to modify some records" alone doesn't say why).
    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        var text = ns.localizedDescription
        if let partial = ns.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Error],
           let first = partial.values.map({ ($0 as NSError).localizedDescription }).sorted().first {
            text += ": " + first
        }
        return text
    }

    /// Every layer of an error (domain, code, underlying errors, detail), for
    /// the rare failures whose first line says nothing.
    static func describeFully(_ error: Error, depth: Int = 0) -> String {
        let ns = error as NSError
        var text = "\(ns.localizedDescription) [\(ns.domain) \(ns.code)]"
        if let reason = ns.userInfo[NSLocalizedFailureReasonErrorKey] as? String { text += " " + reason }
        if let detail = ns.userInfo["NSDetailedErrors"] as? [NSError] {
            text += " {" + detail.prefix(3).map { describeFully($0, depth: depth + 1) }.joined(separator: "; ") + "}"
        }
        if depth < 3, let under = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            text += " ← " + describeFully(under, depth: depth + 1)
        }
        return text
    }

    /// How many budgets (households) are in the store. More than one means
    /// two devices each started their own before they met.
    static func householdCount(_ context: NSManagedObjectContext) -> Int {
        context.countAll(NSFetchRequest<NSManagedObject>(entityName: "Household"))
    }
}

extension NSNotification.Name {
    /// Changes from iCloud were downloaded.
    static let tideCloudImported = NSNotification.Name("tide.cloudImported")
    /// The first download finished (or waited long enough).
    static let tideCloudCaughtUp = NSNotification.Name("tide.cloudCaughtUp")
}

/// What the last sync did, for Settings.
@MainActor
@Observable
final class ICloudStatus {
    static let shared = ICloudStatus()

    private(set) var lastSuccess: Date?
    /// The last failure of each kind (setting up, downloading, uploading):
    /// only a success of the same kind clears it.
    private var errors: [Int: String] = [:]
    var lastError: String? {
        errors.isEmpty ? nil : errors.sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n")
    }
    /// iCloud's changes have been downloaded at least once since launch.
    private(set) var importedThisLaunch = false
    /// Safe to add things automatically: without iCloud at once; with it,
    /// after the first download or half a minute (offline).
    private(set) var isCaughtUp = !ICloudSync.activeThisLaunch
    private(set) var account: String = "Checking…"
    /// A failure to open the store with iCloud (Tide then runs without it).
    var startupError: String?
    /// Debug builds only: creating the CloudKit schema failed.
    var schemaError: String?

    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {}

    func start() {
        guard observer == nil else { return }
        waitForFirstDownload()
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event, event.endDate != nil else { return }
            let succeeded = event.succeeded
            let message = event.error.map { ICloudSync.describe($0) }
            let end = event.endDate
            let kind = event.type.rawValue
            let isImport = event.type == .import
            let store = event.storeIdentifier
            MainActor.assumeIsolated {
                self?.finished(kind: kind, isImport: isImport, store: store, succeeded: succeeded, message: message, at: end)
            }
        }
        refreshAccount()
    }

    /// The data was opened again: what was downloaded before doesn't count.
    func startOver() {
        errors = [:]
        importedThisLaunch = false
        if observer == nil { start() } else { waitForFirstDownload() }
    }

    private func waitForFirstDownload() {
        isCaughtUp = false
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(30))
            caughtUp()
        }
    }

    /// Whether a finished download from `store` says anything about your
    /// budget. There are two: your own and the one a partner shares with you.
    /// The one you don't use is empty and often finishes first.
    nonisolated static func isBudgetStore(_ store: String, shared: String?, participant: Bool) -> Bool {
        guard let shared else { return true }
        return (store == shared) == participant
    }

    private func finished(kind: Int, isImport: Bool, store: String, succeeded: Bool, message: String?, at end: Date?) {
        guard succeeded else {
            errors[kind] = message
            return
        }
        errors[kind] = nil
        lastSuccess = end
        guard isImport else { return }
        let budgetArrived = Self.isBudgetStore(store, shared: PersistenceController.shared.sharedStore?.identifier,
                                               participant: ICloudSync.isParticipant)
        if budgetArrived { importedThisLaunch = true }
        NotificationCenter.default.post(name: .tideCloudImported, object: nil)
        if budgetArrived { caughtUp() }
        SharingService.adoptSharedBudget()
    }

    private func caughtUp() {
        guard !isCaughtUp else { return }
        isCaughtUp = true
        NotificationCenter.default.post(name: .tideCloudCaughtUp, object: nil)
    }

    func refreshAccount() {
        Task { @MainActor in
            do {
                let status = try await CKContainer(identifier: ICloudSync.containerID).accountStatus()
                switch status {
                case .available: account = "Signed in to iCloud"
                case .noAccount: account = "Not signed in to iCloud (Settings ▸ your name)"
                case .restricted: account = "iCloud is restricted on this device"
                case .couldNotDetermine: account = "Couldn't reach iCloud"
                case .temporarilyUnavailable: account = "iCloud is temporarily unavailable"
                @unknown default: account = "Unknown"
                }
            } catch {
                account = "Couldn't check iCloud: \(error.localizedDescription)"
            }
        }
    }
}
