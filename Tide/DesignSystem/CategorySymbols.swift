import SwiftUI

/// Tide's own category symbols (taxi, toiletries…), drawn like SF Symbols and
/// stored in the asset catalog as template images. A category's icon is
/// either an SF Symbol name or one of these ids ("tide.taxi").
enum CategorySymbols {
    static let prefix = "tide."

    /// id → title, in picker order.
    static let all: [(id: String, title: String)] = [
        ("tide.delivery", "Food delivery"), ("tide.taxi", "Taxi"), ("tide.toiletries", "Toiletries"), ("tide.stationery", "Stationery"),
        ("tide.pets", "Pet supplies"), ("tide.donations", "Donations"), ("tide.official", "Official fees"), ("tide.glasses", "Glasses"),
        ("tide.subscriptions", "Subscriptions"), ("tide.cloud", "Cloud storage"), ("tide.videoplayer", "Video player"),
        ("tide.assistant", "AI assistant"), ("tide.video", "Video"), ("tide.puzzles", "Puzzles"),
    ]

    static func isCustom(_ name: String) -> Bool { name.hasPrefix(prefix) }

    /// "tide.taxi" → "Symbol-taxi".
    static func assetName(_ name: String) -> String { "Symbol-" + name.dropFirst(prefix.count) }

    static func title(_ name: String) -> String {
        all.first { $0.id == name }?.title ?? name.replacingOccurrences(of: ".", with: " ")
    }
}

extension Image {
    /// An SF Symbol, or one of Tide's own category symbols (about 20 pt; make
    /// it resizable to size it).
    init(symbol name: String) {
        if CategorySymbols.isCustom(name) {
            self.init(CategorySymbols.assetName(name))
        } else {
            self.init(systemName: name)
        }
    }
}

extension Label where Title == Text, Icon == Image {
    /// A label with an SF Symbol or one of Tide's own symbols.
    init<S: StringProtocol>(_ title: S, symbol: String) {
        self.init { Text(title) } icon: { Image(symbol: symbol) }
    }
}

/// A category symbol at a given size: SF Symbols by font size, Tide's own
/// symbols scaled to match.
struct SymbolImage: View {
    var name: String
    var size: CGFloat
    var weight: Font.Weight = .semibold

    var body: some View {
        if CategorySymbols.isCustom(name) {
            Image(symbol: name)
                .resizable()
                .scaledToFit()
                .frame(width: size * 1.15, height: size * 1.15)
        } else {
            Image(systemName: name)
                .font(.system(size: size, weight: weight))
        }
    }
}
