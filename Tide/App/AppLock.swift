import LocalAuthentication
import Observation
import SwiftUI
import TideKit

/// Face ID lock: asks when Tide opens, and again after it's been away for
/// longer than the chosen time. Falls back to the iPhone passcode.
@MainActor
@Observable
final class AppLock {
    private(set) var isLocked: Bool
    private(set) var isAuthenticating = false
    @ObservationIgnored private var leftAt: Date?

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: SettingsKey.lockEnabled) }
        set { UserDefaults.standard.set(newValue, forKey: SettingsKey.lockEnabled) }
    }

    /// Seconds away before locking again; default 1 minute.
    static var lockAfter: Int {
        get { UserDefaults.standard.object(forKey: SettingsKey.lockAfter) as? Int ?? 60 }
        set { UserDefaults.standard.set(newValue, forKey: SettingsKey.lockAfter) }
    }

    init() {
        isLocked = AppLock.isEnabled && !LaunchOptions.isDemo
    }

    /// Whether this iPhone can use Face ID / Touch ID or the passcode.
    nonisolated static let biometryName: String = {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Passcode"
        }
    }()

    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    func didEnterBackground(now: Date = .now) {
        leftAt = now
    }

    func willBecomeActive(now: Date = .now) {
        guard !isLocked, !LaunchOptions.isDemo else { return }
        if let leftAt, AppLockTiming.shouldLock(enabled: AppLock.isEnabled, leftAt: leftAt, now: now, after: AppLock.lockAfter) {
            isLocked = true
        }
        leftAt = nil
    }

    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your budget")) ?? false
        if ok { isLocked = false }
    }

    /// Turning the lock on asks once, so you know it works.
    static func enable() async -> Bool {
        let context = LAContext()
        let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Turn on the lock for Tides")) ?? false
        if ok { AppLock.isEnabled = true }
        return ok
    }
}

/// Covers the app while locked (and blurs it in the app switcher).
struct LockScreen: View {
    var lock: AppLock

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(TidePalette.accent(for: .calm))
                Text("Tides is locked").font(.title2.weight(.bold))
                Button {
                    Task { await lock.unlock() }
                } label: {
                    Label("Unlock with \(AppLock.biometryName)", systemImage: AppLock.biometryName == "Face ID" ? "faceid" : "lock.open")
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            }
        }
        .task { await lock.unlock() }
    }
}

/// Hides balances in the app switcher when the lock is on.
struct PrivacyCover: View {
    var body: some View {
        Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            .overlay {
                Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(TidePalette.secondaryText)
            }
    }
}
