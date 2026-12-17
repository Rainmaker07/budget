import CoreSpotlight
import SwiftUI
import TideKit

#if os(iOS)
@main
struct TideApp: App {
    @State private var model: AppModel
    @State private var lock = AppLock()
    @Environment(\.scenePhase) private var scenePhase
    @UIApplicationDelegateAdaptor(TideAppDelegate.self) private var appDelegate

    init() {
        let persistence = PersistenceController.shared
        if LaunchOptions.isDemo {
            DemoData.populate(persistence.viewContext, mode: LaunchOptions.budgetMode ?? .limits)
        }
        _model = State(initialValue: AppModel(context: persistence.viewContext))
    }

    var body: some Scene {
        WindowGroup {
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
                .onOpenURL { url in model.open(url) }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String { model.openSpotlight(identifier: id) }
                }
        }
        .onChange(of: scenePhase) {
            switch scenePhase {
            case .active:
                lock.willBecomeActive()
                model.becameActive()
            case .background:
                lock.didEnterBackground()
                model.syncWriteOnExit()
            default:
                break
            }
        }
    }
}
#endif
