import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Animations that respect the system's Reduce Motion: with it on, things
/// change at once instead of sliding, growing or rolling.
@MainActor
enum Motion {
    static var isReduced: Bool {
        #if os(iOS)
        UIAccessibility.isReduceMotionEnabled
        #else
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #endif
    }
}

/// `withAnimation`, without the animation when Reduce Motion is on.
@MainActor
func withTideAnimation<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(Motion.isReduced ? nil : animation, body)
}

private struct TideAnimation<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var animation: Animation?
    var value: Value

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

extension View {
    /// `.animation(_:value:)`, without the animation when Reduce Motion is on.
    func tideAnimation<Value: Equatable>(_ animation: Animation?, value: Value) -> some View {
        modifier(TideAnimation(animation: animation, value: value))
    }
}
