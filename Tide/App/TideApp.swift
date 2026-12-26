import CoreSpotlight
import SwiftUI
import TideKit

#if os(iOS)
@main
struct TideApp: App {
    @State private var launcher = Launcher()
    @State private var lock = AppLock()
    @Environment(\.scenePhase) private var scenePhase
    @UIApplicationDelegateAdaptor(TideAppDelegate.self) private var appDelegate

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
            Group {
                switch launcher.stage {
                case .ready(let model):
                    if LaunchOptions.showsWidgets { WidgetGallery().environment(model) } else { root(model) }
                case .setup(let model):
                    WelcomeSetupView { launcher.finishSetup() }
                        .environment(model)
                        .environment(\.managedObjectContext, model.context)
                case .welcome: WelcomeView(launcher: launcher)
                case .waiting: CloudWaitView(launcher: launcher)
                case .problem(let problem): StartProblemView(launcher: launcher, problem: problem)
                }
            }
            .onChange(of: SharingService.shared.needsRestart, initial: true) { launcher.invitationAccepted() }
        }
        .onChange(of: scenePhase) {
            switch scenePhase {
            case .active:
                lock.willBecomeActive()
                launcher.becameActive()
            case .background:
                lock.didEnterBackground()
                launcher.model?.syncWriteOnExit()
            default:
                break
            }
        }
    }
}
#endif
