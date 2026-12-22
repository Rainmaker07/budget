import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The app icons to choose from. nil = the default icon.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case standard = "Default", midnight = "Midnight", sunset = "Sunset", mint = "Mint", mono = "Mono", gold = "Gold",
         drop = "Drop", ripple = "Ripple"

    var id: String { rawValue }
    /// The alternate icon's asset name (nil for the default).
    var iconName: String? { self == .standard ? nil : "AppIcon-\(rawValue)" }
    var preview: String { "IconPreview-\(rawValue)" }
    var title: String { self == .standard ? "Tides" : rawValue }

    static var current: AppIconChoice {
        #if os(iOS)
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.iconName == name } ?? .standard
        #else
        return .standard
        #endif
    }
}

/// Settings → App icon: a grid of previews; tapping one switches the Home
/// Screen icon (iOS confirms with an alert).
struct AppIconView: View {
    @Environment(AppModel.self) private var model
    @State private var selected = AppIconChoice.current
    @State private var failed = false
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: 4)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(AppIconChoice.allCases) { choice in
                    Button {
                        choose(choice)
                    } label: {
                        VStack(spacing: 6) {
                            Image(choice.preview)
                                .resizable()
                                .scaledToFit()
                                .clipShape(.rect(cornerRadius: 15, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .strokeBorder(selected == choice ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 3)
                                        .padding(-4)
                                }
                                .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                            Text(choice.title)
                                .font(.caption.weight(selected == choice ? .semibold : .regular))
                                .foregroundStyle(selected == choice ? Color.primary : TidePalette.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(choice.title) icon")
                    .accessibilityAddTraits(selected == choice ? .isSelected : [])
                }
            }
            .padding(20)
            Text("Each icon has a dark and a tinted version that follow your Home Screen style.")
                .font(.footnote)
                .foregroundStyle(TidePalette.secondaryText)
                .padding(.horizontal, 20)
        }
        .tideBackground(model.snapshot.summary.health)
        .navigationTitle("App icon")
        .inlineTitle()
        .alert("The icon couldn't be changed", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func choose(_ choice: AppIconChoice) {
        #if os(iOS)
        guard choice != selected, UIApplication.shared.supportsAlternateIcons else { return }
        let previous = selected
        selected = choice
        Task { @MainActor in
            do {
                try await UIApplication.shared.setAlternateIconName(choice.iconName)
            } catch {
                selected = previous
                failed = true
            }
        }
        #endif
    }
}
