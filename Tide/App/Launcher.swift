import CoreData
import Observation
import SwiftUI
import TideKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Opens your data and decides what the app shows first: your budget, the
/// welcome screens on a new device, a moment of looking in iCloud, or what
/// went wrong and what can be done about it. A budget is only ever created
/// because you asked for one here, never because reading failed.
@MainActor
@Observable
final class Launcher {
    enum Stage {
        case ready(AppModel)
        /// Looking for the budget in iCloud.
        case waiting
        /// Nothing on this device yet.
        case welcome
        /// A new budget's setup steps.
        case setup(AppModel)
        case problem(StartProblem)
    }

    private(set) var stage: Stage = .waiting

    var model: AppModel? {
        switch stage {
        case .ready(let model), .setup(let model): model
        default: nil
        }
    }

    /// iCloud is being checked because of "Start a new budget".
    @ObservationIgnored private var startsWhenEmpty = false
    @ObservationIgnored private let observers = ObserverBag()
    private var persistence: PersistenceController { .shared }

    init() {
        #if os(iOS)
        observers.add(UIApplication.protectedDataDidBecomeAvailableNotification) { [weak self] _ in
            MainActor.assumeIsolated { self?.retryIfLocked() }
        }
        #endif
        // The budget can arrive after the welcome screen is already up.
        observers.add(.tideCloudImported) { [weak self] _ in
            MainActor.assumeIsolated { self?.openIfArrived() }
        }
        start()
    }

    /// Looks at the opened data and picks the stage.
    private func start() {
        if let problem = persistence.problem {
            stage = .problem(problem)
            return
        }
        #if os(macOS)
        // iCloud tells the Mac about changes with silent pushes.
        if ICloudSync.activeThisLaunch { NSApplication.shared.registerForRemoteNotifications() }
        #endif
        let context = persistence.viewContext
        if LaunchOptions.isDemo {
            if LaunchOptions.showsWelcome {
                stage = .welcome
                return
            }
            DemoData.populate(context, mode: LaunchOptions.budgetMode ?? .limits)
        }
        do {
            if try HouseholdBootstrap.existing(in: context) != nil {
                stage = .ready(AppModel(context: context))
            } else if ICloudSync.activeThisLaunch {
                stage = .waiting
            } else if let message = persistence.cloudError {
                stage = .problem(.cloudFailed(message))
            } else if ICloudSync.isParticipant {
                stage = .problem(.sharedMissing)
            } else {
                stage = .welcome
            }
        } catch {
            stage = .problem(.open(ICloudSync.describeFully(error)))
        }
    }

    // MARK: Moving on

    func becameActive() {
        retryIfLocked()
        model?.becameActive()
    }

    private func openIfArrived() {
        guard case .welcome = stage, ICloudSync.activeThisLaunch,
              (try? HouseholdBootstrap.existing(in: persistence.viewContext)) != nil else { return }
        start()
        model?.becameActive()
    }

    private func retryIfLocked() {
        if case .problem(.locked) = stage { tryAgain() }
    }

    /// Opens the data from scratch.
    func tryAgain() {
        PersistenceController.reopen()
        if ICloudSync.activeThisLaunch { ICloudStatus.shared.startOver() }
        start()
        model?.becameActive()
    }

    /// Runs while the waiting screen is up.
    func waitForCloud() async {
        let result = await ICloudSync.waitForBudget(in: persistence.viewContext)
        // Leaving the screen cancels the wait: decide nothing then.
        guard !Task.isCancelled, case .waiting = stage else { return }
        switch result {
        case .found:
            start()
            model?.becameActive()
        case .nothingThere:
            if startsWhenEmpty { startNewBudget() } else { stage = .welcome }
        case .noAnswer: stage = .problem(ICloudSync.isParticipant ? .sharedMissing : .cloudSilent)
        }
    }

    /// A new budget kept in iCloud from the start. If one turns up there
    /// after all, that one opens instead.
    func startNewBudgetInICloud() {
        startsWhenEmpty = true
        lookInICloud()
    }

    /// "Start a new budget" on the welcome screen.
    func startNewBudget() {
        startsWhenEmpty = false
        let context = persistence.viewContext
        _ = HouseholdBootstrap.create(in: context)
        stage = .setup(AppModel(context: context))
    }

    func finishSetup() {
        guard case .setup(let model) = stage else { return }
        stage = .ready(model)
        model.becameActive()
    }

    /// "My budget is in iCloud": nothing is on this device yet, so sync can
    /// start right away instead of after a restart.
    func lookInICloud() {
        ICloudSync.set(true)
        tryAgain()
    }

    /// Without iCloud, after it failed to start.
    func continueWithoutICloud() {
        ICloudSync.set(false)
        tryAgain()
    }

    /// A shared budget is gone or never came: back to one of your own.
    func useOwnBudget() {
        ICloudSync.stopParticipating()
        tryAgain()
    }

    /// Whether iCloud may hold a budget is unknown, and you want to start anyway.
    func stopWaiting() {
        stage = .welcome
    }

    /// An invitation was accepted before this device had a budget: open the
    /// shared one without asking for a restart. With a budget open, Settings
    /// asks instead.
    func invitationAccepted() {
        guard SharingService.shared.needsRestart, model == nil else { return }
        SharingService.shared.needsRestart = false
        if ICloudSync.activeThisLaunch {
            if case .waiting = stage { return }
            stage = .waiting
        } else {
            tryAgain()
        }
    }

    // MARK: Restoring

    /// Puts a backup in place of data that can't be opened. The damaged files
    /// are kept beside the new one.
    func restore(from url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        // Read first: a file that isn't a backup changes nothing.
        let root = try BackupService.read(Data(contentsOf: url))
        // Checked before any file is moved.
        if ICloudSync.isParticipant { throw BackupService.BackupError.sharedWithYou }
        if persistence.problem != nil { try replaceDamagedFiles() }
        if let problem = persistence.problem {
            stage = .problem(problem)
            return
        }
        try BackupService.restore(root, mode: .replace, context: persistence.viewContext)
        start()
        model?.becameActive()
    }

    /// With iCloud on, the budget comes back from there instead (restoring a
    /// backup as well would double everything).
    func downloadAgain() throws {
        try replaceDamagedFiles()
        ICloudStatus.shared.startOver()
        start()
    }

    private func replaceDamagedFiles() throws {
        let coordinator = persistence.container.persistentStoreCoordinator
        for store in coordinator.persistentStores { try? coordinator.remove(store) }
        try PersistenceController.moveAside(persistence.storeURLs)
        PersistenceController.reopen()
    }
}
