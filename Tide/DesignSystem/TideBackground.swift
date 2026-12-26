import SwiftUI
import TideKit

/// The gradient behind every screen. By default it is always the calm
/// blue-teal. With Settings → Appearance → "Background follows budget" on, it drifts toward
/// amber when spending runs ahead of the month and toward a soft coral when
/// over budget, only part of the way, so it never turns harsh. Liquid Glass
/// refracts it. It's still on purpose: an animated background makes every
/// glass element redraw constantly.
struct TideBackground: View {
    var health: BudgetHealth

    /// UserDefaults key of the Settings toggle (off by default).
    static let moodKey = SettingsKey.backgroundMood
    /// How far each mood moves away from calm (0 = calm, 1 = full color).
    static let strength: [BudgetHealth: Double] = [.calm: 0, .watch: 0.35, .over: 0.4]

    @AppStorage(TideBackground.moodKey) private var followsBudget = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let points: [SIMD2<Float>] = [
        SIMD2(0, 0), SIMD2(0.56, 0), SIMD2(1, 0),
        SIMD2(0, 0.5), SIMD2(0.6, 0.55), SIMD2(1, 0.48),
        SIMD2(0, 1), SIMD2(0.45, 1), SIMD2(1, 1),
    ]

    /// The Mac window draws the gradient once behind every screen; the
    /// screens then skip their own (several full-window mesh gradients make
    /// switching tabs slow).
    @Environment(\.tideBackdropProvided) private var provided

    var body: some View {
        if provided {
            Color.clear
        } else if reduceTransparency {
            // One even colour behind everything.
            colors[0].ignoresSafeArea()
        } else {
            MeshGradient(width: 3, height: 3, points: Self.points, colors: colors)
                .tideAnimation(.easeInOut(duration: 1.2), value: shown)
                .ignoresSafeArea()
        }
    }

    private var shown: BudgetHealth { followsBudget ? health : .calm }

    private var colors: [Color] {
        let dark = colorScheme == .dark
        let calm = palette(.calm, dark: dark)
        let amount = Self.strength[shown] ?? 0
        guard amount > 0 else { return calm.map(hex) }
        let target = palette(shown, dark: dark)
        return zip(calm, target).map { hex(mix($0, $1, amount)) }
    }

    private func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
            return UInt32((x + (y - x) * t).rounded())
        }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }

    private func palette(_ health: BudgetHealth, dark: Bool) -> [UInt32] {
        switch health {
        case .calm:
            return dark
                ? [0x07122B, 0x0B2A4A, 0x0A1F3D,
                   0x0C3B57, 0x0E6470, 0x103B6B,
                   0x050B1C, 0x0B2C47, 0x07122B]
                : [0xDCEBFF, 0xCFF3F1, 0xE6EEFF,
                   0xBFE6F2, 0x9EDDE0, 0xC9DAFF,
                   0xEEF5FF, 0xD5F1EC, 0xE0E8FF]
        case .watch:
            return dark
                ? [0x1A1024, 0x3A2412, 0x161433,
                   0x4A2A10, 0x7A4A12, 0x2B1C3F,
                   0x0E0A18, 0x3D2712, 0x15102A]
                : [0xFFF1DC, 0xFFE3BA, 0xF5E9FF,
                   0xFFD9A0, 0xFFC97A, 0xEFE0FF,
                   0xFFF6EA, 0xFFE6C4, 0xF8EEFF]
        case .over:
            return dark
                ? [0x1C0B16, 0x3D1220, 0x1A1030,
                   0x52161F, 0x7F2A2A, 0x2E1238,
                   0x10060E, 0x421420, 0x170C22]
                : [0xFFE5E3, 0xFFD0CC, 0xF5E6FF,
                   0xFFC1B8, 0xFFA89E, 0xF0DCFF,
                   0xFFF0EE, 0xFFD8D2, 0xF8EBFF]
        }
    }

    private func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255,
              green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255)
    }
}

private struct BackdropProvidedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var tideBackdropProvided: Bool {
        get { self[BackdropProvidedKey.self] }
        set { self[BackdropProvidedKey.self] = newValue }
    }
}

extension View {
    /// Puts the Tide gradient behind a screen.
    func tideBackground(_ health: BudgetHealth) -> some View {
        background { TideBackground(health: health) }
    }
}

#Preview {
    TideBackground(health: .calm)
}
