import AppIntents
import Foundation

/// What a Control Center button asked Tide to open.
enum ControlAction: String {
    case add, scan
}

/// The Control Center buttons' actions run inside the app (they open it),
/// so they leave the request here; the app picks it up straight away, or
/// when it becomes active.
enum PendingControlAction {
    static let key = "control.pendingAction"

    static func set(_ action: ControlAction) {
        UserDefaults.standard.set(action.rawValue, forKey: key)
        NotificationCenter.default.post(name: .tideControlAction, object: nil, userInfo: ["action": action.rawValue])
    }

    /// The waiting request, removed once taken.
    static func take() -> ControlAction? {
        guard let raw = UserDefaults.standard.string(forKey: key) else { return nil }
        UserDefaults.standard.removeObject(forKey: key)
        return ControlAction(rawValue: raw)
    }
}

extension Notification.Name {
    static let tideControlAction = Notification.Name("app.tide.controlAction")
}

/// Opens Quick Add. Compiled into the app and the Control Center extension;
/// `openAppWhenRun` makes iOS launch Tide and run it there.
struct AddTransactionIntent: AppIntent {
    static let title: LocalizedStringResource = "Add transaction"
    static let description = IntentDescription("Opens Quick Add in Tides.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingControlAction.set(.add)
        return .result()
    }
}

/// Opens Quick Add with the receipt scanner.
struct ScanReceiptIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan receipt"
    static let description = IntentDescription("Opens Tides' receipt scanner.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingControlAction.set(.scan)
        return .result()
    }
}
