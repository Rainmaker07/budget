import SwiftUI

/// Settings-style screens in Tide's look: the tinted background shows
/// through, and rows are frosted glass instead of plain white.
struct TideForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form {
            Group { content }
                .listRowBackground(GlassRowBackground())
        }
        #if os(macOS)
        // Mac forms: grouped sections, labels left and controls right, switches
        // and menus instead of iPhone-style wheels, and a readable width.
        .formStyle(.grouped)
        .controlSize(.regular)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        #endif
        .tideListChrome()
    }
}

/// A `List` with the same glass rows.
struct TideList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List {
            Group { content }
                .listRowBackground(GlassRowBackground())
        }
        .tideListChrome()
    }
}

/// Frosted row background: light frost in light mode, dark frost in dark mode.
struct GlassRowBackground: View {
    var body: some View {
        Rectangle().fill(.ultraThinMaterial)
    }
}

private struct ListChrome: ViewModifier {
    /// Nil on the start screens, before a budget is open.
    @Environment(AppModel.self) private var model: AppModel?

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background { TideBackground(health: model?.snapshot.summary.health ?? .calm) }
    }
}

extension View {
    func tideListChrome() -> some View { modifier(ListChrome()) }
}
