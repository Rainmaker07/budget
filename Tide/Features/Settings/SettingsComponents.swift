import SwiftUI

/// A setting's symbol on a softly tinted rounded square, one colour per topic.
struct SettingsIcon: View {
    var symbol: String
    var color: Color
    var size: CGFloat = 30

    var body: some View {
        SymbolImage(name: symbol, size: size * 0.48)
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.16), in: .rect(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// How every setting reads: symbol, name, a short line, and what it's set to.
struct SettingsRow: View {
    var title: String
    var symbol: String
    var color: Color
    var detail: String?
    var value: String?

    init(_ title: String, _ symbol: String, _ color: Color, detail: String? = nil, value: String? = nil) {
        self.title = title
        self.symbol = symbol
        self.color = color
        self.detail = detail
        self.value = value
    }

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Color.primary)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(TidePalette.secondaryText)
                }
            }
            if let value {
                Spacer(minLength: 8)
                Text(value).foregroundStyle(TidePalette.secondaryText).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}

/// The longer explanation behind an ⓘ.
struct SettingsInfoButton: View {
    var text: String
    @State private var shows = false

    var body: some View {
        Button("About this", systemImage: "info.circle") { shows = true }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .popover(isPresented: $shows) {
                Text(text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 290, alignment: .leading)
                    .padding(16)
                    .presentationCompactAdaptation(.popover)
            }
    }
}

/// A group's heading, with its ⓘ when there's more to say.
struct SettingsSectionHeader: View {
    var title: String
    var info: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            if let info { SettingsInfoButton(text: info) }
        }
    }
}

/// The heading of a topic's first group. The Mac already shows the topic's
/// name above, so there only the ⓘ is left.
struct TopicHeader: View {
    var group: SettingsGroup
    var info: String?

    var body: some View {
        #if os(macOS)
        if let info {
            HStack { Spacer(); SettingsInfoButton(text: info) }
        }
        #else
        SettingsSectionHeader(title: group.title, info: info)
        #endif
    }
}

/// The top of every settings page: its symbol, name and one line about it.
struct SettingsPageHeader: View {
    var title: String
    var symbol: String
    var color: Color
    var subtitle: String

    var body: some View {
        Section {
            VStack(spacing: 6) {
                SettingsIcon(symbol: symbol, color: color, size: 52)
                Text(title).font(.title2.weight(.bold))
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(TidePalette.secondaryText)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .listRowBackground(Color.clear)
            #if os(iOS)
            .listRowSeparator(.hidden)
            #endif
        }
    }
}

extension View {
    /// The navigation title of a page that shows its name in its header: kept
    /// for the back button and VoiceOver, not shown twice on the iPhone.
    func settingsPageTitle(_ title: String) -> some View {
        #if os(iOS)
        navigationTitle(title)
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .principal) { Text("") } }
        #else
        navigationTitle(title)
        #endif
    }
}
