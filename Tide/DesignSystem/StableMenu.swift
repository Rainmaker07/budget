import SwiftUI

/// A toolbar ⋯ menu that only rebuilds when `key` changes. Pages that redraw
/// often (logos loading, saves, stats) otherwise rebuild the menu while it
/// opens, and iOS cancels it: the button lights up but nothing opens.
/// Put everything the menu shows into `key`.
struct StableMenu<Content: View>: View, Equatable {
    let key: AnyHashable
    var systemImage = "ellipsis"
    var accessibilityLabel: String
    @ViewBuilder let content: () -> Content

    init(key: AnyHashable, systemImage: String = "ellipsis", accessibilityLabel: String,
         @ViewBuilder content: @escaping () -> Content) {
        self.key = key
        self.systemImage = systemImage
        self.accessibilityLabel = accessibilityLabel
        self.content = content
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.key == rhs.key && lhs.systemImage == rhs.systemImage
    }

    var body: some View {
        Menu {
            content()
        } label: {
            Image(systemName: systemImage)
        }
        .accessibilityLabel(accessibilityLabel)
    }
}

