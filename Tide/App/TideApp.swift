import CoreSpotlight
import SwiftUI
import TideKit

#if os(iOS)
@main
struct TideApp: App {
    /// Nil while a new device still looks for its budget in iCloud.
    @State private var model: AppModel?
    @State private var lock = AppLock()
    @Environment(\.scenePhase) private var scenePhase
    @UIApplicationDelegateAdaptor(TideAppDelegate.self) private var appDelegate

    init() {
        let persistence = PersistenceController.shared
        if LaunchOptions.isDemo {
            DemoData.populate(persistence.viewContext, mode: LaunchOptions.budgetMode ?? .limits)
        }
        let waits = ICloudSync.needsWait(persistence.viewContext)
        _model = State(initialValue: waits ? nil : AppModel(context: persistence.viewContext))
    }

    private func root(_ model: AppModel) -> some View {
        RootView()
            .environment(model)
            .environment(\.managedObjectContext, model.context)
            .overlay {
                if lock.isLocked {
                    LockScreen(lock: lock)
                } else if scenePhase != .active, AppLock.isEnabled {
                    PrivacyCover()
                }
            }
            .onChange(of: lock.isLocked, initial: true) { coverScreen() }
            .onChange(of: scenePhase) { coverScreen() }
            .onOpenURL { url in model.open(url) }
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String { model.openSpotlight(identifier: id) }
            }
    }

    private func coverScreen() {
        LockCover.update(lock, hidden: scenePhase != .active && AppLock.isEnabled)
    }

    var body: some Scene {
        WindowGroup {
            if let model {
                root(model)
            } else {
                CloudWaitView(context: PersistenceController.shared.viewContext) {
                    model = AppModel(context: PersistenceController.shared.viewContext)
                    model?.becameActive()
                }
            }
        }
        .onChange(of: scenePhase) {
            switch scenePhase {
            case .active:
                lock.willBecomeActive()
                model?.becameActive()
            case .background:
                lock.didEnterBackground()
                model?.syncWriteOnExit()
            default:
                break
            }
        }
    }
}
#endif
