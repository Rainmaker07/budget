import SwiftUI

/// The "Deleted … Undo" bar at the bottom of a window.
struct UndoToastHost: ViewModifier {
    @Environment(\.undoManager) private var undoManager
    private let center = UndoCenter.shared
    #if os(macOS)
    @Environment(\.controlActiveState) private var activeState
    #endif

    func body(content: Content) -> some View {
        content
            .onAppear { center.undoManager = undoManager }
            .onChange(of: undoManager) { _, new in center.undoManager = new }
            #if os(macOS)
            .onChange(of: activeState) { if activeState == .key { center.undoManager = undoManager } }
            #endif
            .overlay(alignment: .bottom) {
                if let toast = center.toast {
                    HStack(spacing: 14) {
                        Text(toast.message).lineLimit(1)
                        Button("Undo") { center.undoFromToast() }
                            .fontWeight(.semibold)
                            .contentShape(Rectangle())
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
                    .padding(.bottom, 70)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .id(toast.id)
                }
            }
            .tideAnimation(.snappy, value: center.toast)
    }
}

extension View {
    /// Shows the Undo bar and hands the window's undo manager to `UndoCenter`.
    func undoToast() -> some View { modifier(UndoToastHost()) }
}
