import Foundation
import Observation
import TideKit

/// "Hide amounts": every figure shows as "•••" until it is switched off, so
/// the screen can be shown or shared without the numbers. The flag is saved
/// on the device and observable, so views that show an amount redraw when it
/// changes.
@Observable
final class PrivacyMode: @unchecked Sendable {
    static let shared = PrivacyMode()
    static let key = SettingsKey.hideAmounts

    private(set) var isOn: Bool

    private init() {
        isOn = UserDefaults.standard.bool(forKey: Self.key)
    }

    func set(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        UserDefaults.standard.set(on, forKey: Self.key)
        NotificationCenter.default.post(name: .tidePrivacyChanged, object: nil)
    }

    func toggle() { set(!isOn) }

    /// Connects the mask in TideKit's money formatting to this switch.
    static func install() {
        PrivacyMask.isHidden = { PrivacyMode.shared.isOn }
    }
}

extension Notification.Name {
    /// "Hide amounts" was switched: Spotlight's texts follow.
    static let tidePrivacyChanged = Notification.Name("tide.privacyChanged")
}
