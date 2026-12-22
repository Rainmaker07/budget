import SwiftUI

/// Puts the lock screen above everything: sheets, alerts and the keyboard on
/// iPhone; every window, sheet and the Settings window on the Mac.
@MainActor
enum LockCover {
    #if os(iOS)
    private static var covers: [UIWindow] = []
    private static var shown: Bool?

    /// `locked` shows the lock; `private_` only hides the content (app switcher).
    static func update(_ lock: AppLock, hidden: Bool) {
        guard lock.isLocked || hidden else { return remove() }
        if shown == lock.isLocked { return }
        remove()
        shown = lock.isLocked
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            let host = UIHostingController(rootView: lock.isLocked ? AnyView(LockScreen(lock: lock)) : AnyView(PrivacyCover()))
            host.view.backgroundColor = .clear
            window.rootViewController = host
            if lock.isLocked {
                scene.windows.forEach { $0.endEditing(true) }
                window.makeKeyAndVisible()
            } else {
                window.isHidden = false
            }
            covers.append(window)
        }
    }

    private static func remove() {
        shown = nil
        guard !covers.isEmpty else { return }
        let old = covers
        covers = []
        for window in old {
            window.isHidden = true
            // Give the keyboard back to the app's window.
            window.windowScene?.windows.first { $0 !== window && !$0.isHidden && $0.windowLevel == .normal }?.makeKey()
        }
    }
    #else
    private static var covers: [NSView] = []
    private static var observer: NSObjectProtocol?

    static func update(_ lock: AppLock) {
        guard lock.isLocked else {
            covers.forEach { $0.removeFromSuperview() }
            covers = []
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            return
        }
        NSApp.windows.forEach { cover($0, lock: lock) }
        // Windows and sheets opened while locked are covered too.
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil,
                                                              queue: .main) { [weak lock] note in
                MainActor.assumeIsolated {
                    if let lock, lock.isLocked, let window = note.object as? NSWindow { cover(window, lock: lock) }
                }
            }
        }
    }

    private static func cover(_ window: NSWindow, lock: AppLock) {
        // The frame view includes the toolbar.
        guard window.isVisible, window.canBecomeKey, let frame = window.contentView?.superview,
              !covers.contains(where: { $0.superview === frame }) else { return }
        let view = NSHostingView(rootView: LockScreen(lock: lock))
        view.frame = frame.bounds
        view.autoresizingMask = [.width, .height]
        window.makeFirstResponder(nil)
        frame.addSubview(view)
        covers.append(view)
    }
    #endif
}
