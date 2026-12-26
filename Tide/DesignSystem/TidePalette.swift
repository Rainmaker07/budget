import SwiftUI
import TideKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Named colors stored on categories, members, accounts and goals.
enum TidePalette {
    static let names = ["blue", "indigo", "purple", "pink", "red", "orange", "yellow",
                        "green", "mint", "teal", "cyan", "brown", "gray"]

    static func color(named name: String?) -> Color {
        switch name {
        case "indigo": .indigo
        case "purple": .purple
        case "pink": .pink
        case "red": .red
        case "orange": .orange
        case "yellow": .yellow
        case "green": .green
        case "mint": .mint
        case "teal": .teal
        case "cyan": .cyan
        case "brown": .brown
        case "gray": .gray
        default: .blue
        }
    }

    /// Accent for each budget mood. Light mode uses deeper shades so text in
    /// the accent color keeps WCAG AA contrast on Tide's pale background;
    /// dark mode keeps the bright ones.
    static func accent(for health: BudgetHealth) -> Color {
        // With "Background follows budget" off, the app stays calm.
        let follows = UserDefaults.standard.bool(forKey: TideBackground.moodKey)
        switch follows ? health : .calm {
        case .calm: return calm
        case .watch: return watch
        case .over: return over
        }
    }

    static let calm = adaptive(light: (0.04, 0.48, 0.52), dark: (0.36, 0.86, 0.86))
    static let watch = adaptive(light: (0.66, 0.38, 0.00), dark: (1.0, 0.72, 0.30))
    static let over = adaptive(light: (0.78, 0.22, 0.20), dark: (1.0, 0.45, 0.42))

    /// Captions and secondary labels: a little darker than the system gray in
    /// light mode, where it sits on frosted glass over a pastel background.
    #if os(iOS)
    static let secondaryText = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.secondaryLabel.resolvedColor(with: traits)
            : UIColor(white: 0.28, alpha: 1)
    })

    static func adaptive(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }
    #else
    static let secondaryText = Color(NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor.secondaryLabelColor
            : NSColor(white: 0.28, alpha: 1)
    })

    static func adaptive(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }
    #endif

    /// Ring color for a single category line.
    static func status(_ status: BudgetStatus, base: Color) -> Color {
        switch status {
        case .onTrack, .unbudgeted: base
        case .nearLimit: accent(for: .watch)
        case .over: accent(for: .over)
        }
    }

    /// Cards while the system's Reduce Transparency is on.
    static let solidCard = adaptive(light: (1, 1, 1), dark: (0.10, 0.14, 0.20))

    static let income = adaptive(light: (0.08, 0.50, 0.25), dark: (0.35, 0.85, 0.55))
}

extension Font {
    /// Big rounded numbers, used for headline amounts.
    static func tideNumber(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}
