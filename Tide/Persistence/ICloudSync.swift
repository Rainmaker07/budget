import CloudKit
import CoreData
import Foundation
import Observation

/// iCloud sync between your own devices (0.8.0), through Core Data's CloudKit
/// mirroring in your private iCloud database. Off until you switch it on in
/// Settings ▸ iCloud sync; it takes effect the next time Tide starts, because
/// the data store is opened with or without it.
///
/// Needs the iCloud capability (container `iCloud.app.tide.Tide`), which
/// comes with a paid Apple Developer account, and a build signed with it.
enum ICloudSync {
    static let containerID = "iCloud.app.tide.Tide"
    private static let key = "sync.icloud"
    private static let waitedKey = "sync.icloud.waited"

    /// Whether the switch is on.
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) && !LaunchOptions.isDemo }

    /// Whether this launch opened the store with iCloud (the switch can change
    /// later; it applies at the next start).
    nonisolated(unsafe) static var activeThisLaunch = false

    static func set(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: key)
        if !on {
            UserDefaults.standard.removeObject(forKey: waitedKey)
            UserDefaults.standard.removeObject(forKey: roleKey)
        }
    }

    private static let roleKey = "sync.role"

    /// This device uses a budget a partner shared with you (set when you accept
    /// an invitation); its shared store is then the one new data goes into.
    static var isParticipant: Bool { UserDefaults.standard.string(forKey: roleKey) == "participant" }

    /// Called when an invitation is accepted: sync is on from now, the next
    /// start opens the shared budget, and the device looks for it first.
    static func becomeParticipant() {
        UserDefaults.standard.set(true, forKey: key)
        UserDefaults.standard.set("participant", forKey: roleKey)
        UserDefaults.standard.removeObject(forKey: waitedKey)
    }

    /// A fresh device with sync on looks for the budget in iCloud before it
    /// makes an empty one, so the two don't end up as two budgets.
    @MainActor
    static func needsWait(_ context: NSManagedObjectContext) -> Bool {
        isOn && activeThisLaunch && !UserDefaults.standard.bool(forKey: waitedKey) && householdCount(context) == 0
    }

    /// Waits (without freezing the screen) until the budget arrives, iCloud
    /// turns out to be empty, or `seconds` pass.
    @MainActor
    static func waitForBudget(in context: NSManagedObjectContext, seconds: TimeInterval = 30) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, householdCount(context) == 0, !ICloudStatus.shared.importedThisLaunch {
            guard (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
        }
        UserDefaults.standard.set(true, forKey: waitedKey)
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
        (try? context.count(for: NSFetchRequest<NSManagedObject>(entityName: "Household"))) ?? 0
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
        isCaughtUp = false
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(30))
            caughtUp()
        }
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
            MainActor.assumeIsolated {
                self?.finished(kind: kind, isImport: isImport, succeeded: succeeded, message: message, at: end)
            }
        }
        refreshAccount()
    }

    private func finished(kind: Int, isImport: Bool, succeeded: Bool, message: String?, at end: Date?) {
        guard succeeded else {
            errors[kind] = message
            return
        }
        errors[kind] = nil
        lastSuccess = end
        guard isImport else { return }
        importedThisLaunch = true
        NotificationCenter.default.post(name: .tideCloudImported, object: nil)
        caughtUp()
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
