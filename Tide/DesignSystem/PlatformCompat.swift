import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// Tide runs on the iPhone and, natively, on the Mac (0.6). Views stay shared;
// the few iPhone-only modifiers go through these Tide-named wrappers, which
// do nothing on the Mac. Image and color code keeps UIKit's names; on the Mac
// they mean the AppKit types, with the handful of UIKit helpers Tide uses.

/// Keyboards for amount and text fields (the Mac has a real keyboard).
enum TideKeyboard {
    case decimal, number, numbersAndPunctuation, url
}

/// Capitalization for text fields on the iPhone.
enum TideCapitalization {
    case never, words, characters
}

extension View {
    /// The small centered title of a pushed screen or sheet on the iPhone.
    @ViewBuilder
    func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    @ViewBuilder
    func tideKeyboard(_ keyboard: TideKeyboard) -> some View {
        #if os(iOS)
        switch keyboard {
        case .decimal: keyboardType(.decimalPad)
        case .number: keyboardType(.numberPad)
        case .numbersAndPunctuation: keyboardType(.numbersAndPunctuation)
        case .url: keyboardType(.URL)
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func tideCapitalization(_ capitalization: TideCapitalization) -> some View {
        #if os(iOS)
        switch capitalization {
        case .never: textInputAutocapitalization(.never)
        case .words: textInputAutocapitalization(.words)
        case .characters: textInputAutocapitalization(.characters)
        }
        #else
        self
        #endif
    }

    /// Full screen on the iPhone, a sheet on the Mac.
    @ViewBuilder
    func tideFullScreenCover<Content: View>(isPresented: Binding<Bool>,
                                            @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: isPresented, content: content)
        #else
        sheet(isPresented: isPresented) {
            content().frame(minWidth: 560, minHeight: 640)
        }
        #endif
    }

    /// Space between list sections (iPhone only).
    @ViewBuilder
    func tideListSectionSpacing(_ spacing: CGFloat) -> some View {
        #if os(iOS)
        listSectionSpacing(spacing)
        #else
        self
        #endif
    }
}

// MARK: - Screen layout

/// Marks a section that spans the whole width in `TideSections` on the Mac
/// (a headline, a month stepper). Ignored on the iPhone.
struct SpansColumns: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    func spansColumns() -> some View {
        layoutValue(key: SpansColumns.self, value: true)
    }

    /// Mac: a soft outline and a touch of lift while the pointer is over it.
    @ViewBuilder func tideHover(cornerRadius: CGFloat = 24) -> some View {
        #if os(macOS)
        modifier(TideHoverModifier(cornerRadius: cornerRadius))
        #else
        self
        #endif
    }

    /// Full width on the Mac (where sections sit in columns); unchanged on the iPhone.
    @ViewBuilder func spansColumnsOnMac() -> some View {
        #if os(macOS)
        spansColumns()
        #else
        self
        #endif
    }

    /// Side padding of a scrolling screen: narrow on the iPhone, roomier on the Mac.
    func tideContentPadding() -> some View {
        #if os(macOS)
        padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 32)
            .frame(maxWidth: 1800)
            .frame(maxWidth: .infinity)
        #else
        padding(.horizontal, 16).padding(.bottom, 32)
        #endif
    }
}

/// Places its children in as many columns as fit (a column is at least
/// `minColumnWidth` wide, at most three): each child goes under the
/// shortest column so far, children marked `spansColumns()` take the full
/// width. With one column it stacks like a VStack.
struct AdaptiveColumns: Layout {
    var spacing: CGFloat = 24
    var minColumnWidth: CGFloat = 440
    var maxColumns = 3

    struct Item {
        var origin: CGPoint
        var size: CGSize
    }

    private func columnCount(for width: CGFloat) -> Int {
        let fit = Int(((width + spacing) / (minColumnWidth + spacing)).rounded(.down))
        return max(1, min(maxColumns, fit))
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (items: [Item], height: CGFloat) {
        let columns = columnCount(for: width)
        let columnWidth = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        var bottoms = Array(repeating: CGFloat(0), count: columns)
        var items: [Item] = []
        for subview in subviews {
            let full = columns == 1 || subview[SpansColumns.self]
            let itemWidth = full ? width : columnWidth
            let size = subview.sizeThatFits(ProposedViewSize(width: itemWidth, height: nil))
            if full {
                let top = bottoms.max() ?? 0
                let y = top > 0 ? top + spacing : 0
                items.append(Item(origin: CGPoint(x: 0, y: y), size: CGSize(width: itemWidth, height: size.height)))
                bottoms = Array(repeating: y + size.height, count: columns)
            } else {
                var shortest = 0
                for index in 1..<columns where bottoms[index] < bottoms[shortest] { shortest = index }
                let y = bottoms[shortest] > 0 ? bottoms[shortest] + spacing : 0
                let x = CGFloat(shortest) * (columnWidth + spacing)
                items.append(Item(origin: CGPoint(x: x, y: y), size: CGSize(width: itemWidth, height: size.height)))
                bottoms[shortest] = y + size.height
            }
        }
        return (items, bottoms.max() ?? 0)
    }

    /// The arrangements worked out so far, by width. SwiftUI asks for the
    /// size at more than one width (the scroll view's width, and an open
    /// width for the ideal size) before it places the children, so one
    /// remembered width kept being thrown away and every card was measured
    /// again. Cleared whenever the children change.
    struct Cache {
        var count = -1
        var results: [CGFloat: (items: [Item], height: CGFloat)] = [:]
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    private func arranged(width: CGFloat, subviews: Subviews, cache: inout Cache) -> (items: [Item], height: CGFloat) {
        if cache.count == subviews.count, let result = cache.results[width] { return result }
        if cache.count != subviews.count || cache.results.count >= 4 { cache = Cache(count: subviews.count) }
        let result = arrange(width: width, subviews: subviews)
        cache.results[width] = result
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? minColumnWidth
        return CGSize(width: width, height: arranged(width: width, subviews: subviews, cache: &cache).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let layout = arranged(width: bounds.width, subviews: subviews, cache: &cache)
        for (subview, item) in zip(subviews, layout.items) {
            // The same proposal as when it was measured (width, open height),
            // so SwiftUI reuses that measurement instead of sizing it again.
            subview.place(at: CGPoint(x: bounds.minX + item.origin.x, y: bounds.minY + item.origin.y),
                          anchor: .topLeading, proposal: ProposedViewSize(width: item.size.width, height: nil))
        }
    }
}

extension View {
    /// Gives a sheet a sensible size on the Mac, where a sheet otherwise
    /// shrinks to its content (a list then shows as an empty window).
    func tideSheetSize(minWidth: CGFloat = 460, minHeight: CGFloat = 540) -> some View {
        #if os(macOS)
        frame(minWidth: minWidth, minHeight: minHeight)
        #else
        self
        #endif
    }
}

/// Settings key: draw Mac cards with Liquid Glass (prettier, slower with many
/// cards) instead of the lighter frosted material.
let tideLiquidGlassKey = "mac.liquidGlass"

private struct LiquidGlassKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// The Mac's "Liquid Glass cards" setting, read once per window
    /// (`tideLiquidGlassSetting()`) instead of by every card.
    var tideLiquidGlass: Bool {
        get { self[LiquidGlassKey.self] }
        set { self[LiquidGlassKey.self] = newValue }
    }
}

private struct LiquidGlassSetting: ViewModifier {
    @AppStorage(tideLiquidGlassKey) private var liquidGlass = true

    func body(content: Content) -> some View {
        content.environment(\.tideLiquidGlass, liquidGlass)
    }
}

extension View {
    /// Hands the Liquid Glass setting to every card below (a window's root).
    func tideLiquidGlassSetting() -> some View {
        modifier(LiquidGlassSetting())
    }
}

private struct TideCardModifier: ViewModifier {
    var cornerRadius: CGFloat
    var tint: Color?
    var interactive: Bool
    @Environment(\.tideLiquidGlass) private var liquidGlass

    func body(content: Content) -> some View {
        #if os(macOS)
        if LaunchOptions.solidCards {
            content.background(Color.gray.opacity(0.25), in: .rect(cornerRadius: cornerRadius))
        } else if liquidGlass {
            content.glassEffect(glass, in: .rect(cornerRadius: cornerRadius))
        } else {
            // A frosted material is far cheaper to draw than Liquid Glass,
            // which matters with dozens of cards on a wide screen.
            content
                .background(.ultraThinMaterial, in: .rect(cornerRadius: cornerRadius))
                .background((tint ?? .clear), in: .rect(cornerRadius: cornerRadius))
                .overlay { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.white.opacity(0.14), lineWidth: 0.8) }
        }
        #else
        content.glassEffect(glass, in: .rect(cornerRadius: cornerRadius))
        #endif
    }

    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        return interactive ? glass.interactive() : glass
    }
}

extension View {
    /// A glass card: Liquid Glass on the iPhone, a lighter frosted card on the
    /// Mac unless Settings turns Liquid Glass on.
    func tideCard(cornerRadius: CGFloat, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(TideCardModifier(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }
}

#if os(macOS)
private struct TideHoverModifier: ViewModifier {
    var cornerRadius: CGFloat
    @State private var hovering = false

    func body(content: Content) -> some View {
        if LaunchOptions.heavyHover {
            content
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(TidePalette.accent(for: .calm).opacity(hovering ? 0.55 : 0), lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
                .scaleEffect(hovering ? 1.006 : 1)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .onHover { hovering = $0 }
        } else {
            // The outline exists only while the pointer is over the card: an
            // invisible outline on every card was still laid out and drawn.
            content
                .overlay {
                    if hovering {
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .strokeBorder(TidePalette.accent(for: .calm).opacity(0.55), lineWidth: 1.5)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
                .scaleEffect(hovering ? 1.006 : 1)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}
#endif

/// The sections of a scrolling screen: one column on the iPhone, a masonry
/// of columns on the Mac.
struct TideSections<Content: View>: View {
    var spacing: CGFloat = 24
    @ViewBuilder var content: Content
    #if os(macOS)
    @Environment(\.tideTabActive) private var tabActive
    /// Staged drawing (`-staged YES`): right after the tab is shown only the
    /// first sections are drawn; the rest follow a frame later.
    @State private var showsAll = true
    #endif

    var body: some View {
        #if os(macOS)
        if LaunchOptions.stagedReveal {
            Group(subviews: content) { sections in
                glass {
                    AdaptiveColumns(spacing: spacing, minColumnWidth: 340) {
                        ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                            section.opacity(showsAll || index < Self.firstDrawn ? 1 : 0)
                        }
                    }
                }
            }
            .onChange(of: tabActive) {
                guard tabActive else { return }
                showsAll = false
                Task {
                    try? await Task.sleep(for: .milliseconds(24))
                    showsAll = true
                }
            }
        } else {
            glass { AdaptiveColumns(spacing: spacing, minColumnWidth: 340) { content } }
        }
        #else
        VStack(alignment: .leading, spacing: spacing) { content }
        #endif
    }

    #if os(macOS)
    /// Sections drawn at once when a tab is shown (the top of the page).
    private static var firstDrawn: Int { 6 }

    /// One glass container per page: the cards' Liquid Glass is drawn
    /// together instead of card by card. Spacing 0: cards never blend.
    @ViewBuilder
    private func glass<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        if LaunchOptions.separateGlass {
            inner()
        } else {
            GlassEffectContainer(spacing: 0) { inner() }
        }
    }
    #endif
}

/// The iPhone's Edit button for reordering lists; Mac lists reorder by
/// dragging without one.
struct TideEditButton: View {
    var body: some View {
        #if os(iOS)
        EditButton()
        #else
        EmptyView()
        #endif
    }
}

extension ToolbarItemPlacement {
    /// Top left of a screen on the iPhone; the leading toolbar on the Mac.
    static var tideLeading: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .navigation
        #endif
    }

    /// Top right of a screen on the iPhone; the trailing toolbar on the Mac.
    static var tideTrailing: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }
}

extension UIImage {
    /// Draws the image right side up inside the current image context.
    func drawUpright(in rect: CGRect) {
        #if os(iOS)
        draw(in: rect)
        #else
        draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        #endif
    }
}

#if os(macOS)
typealias UIImage = NSImage
typealias UIColor = NSColor
typealias UIFont = NSFont

extension NSImage {
    /// Points to pixels: NSImage sizes here are already in pixels.
    var scale: CGFloat { 1 }

    var cgImage: CGImage? {
        cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    convenience init(cgImage: CGImage) {
        self.init(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    func pngData() -> Data? {
        cgImage.map { NSBitmapImageRep(cgImage: $0) }?.representation(using: .png, properties: [:])
    }

    func jpegData(compressionQuality: CGFloat) -> Data? {
        cgImage.map { NSBitmapImageRep(cgImage: $0) }?
            .representation(using: .jpeg, properties: [.compressionFactor: compressionQuality])
    }
}

extension Image {
    init(uiImage: NSImage) {
        self.init(nsImage: uiImage)
    }
}

/// The small part of UIKit's image renderer Tide uses, drawn with AppKit in
/// UIKit's top-left coordinates.
final class UIGraphicsImageRendererFormat {
    var scale: CGFloat = 1
    var opaque = false
}

final class UIGraphicsImageRendererContext {
    let cgContext: CGContext
    init(cgContext: CGContext) { self.cgContext = cgContext }
    func fill(_ rect: CGRect) { NSBezierPath(rect: rect).fill() }
}

final class UIGraphicsImageRenderer {
    let size: CGSize
    let format: UIGraphicsImageRendererFormat

    init(size: CGSize, format: UIGraphicsImageRendererFormat) {
        self.size = size
        self.format = format
    }

    func image(actions: (UIGraphicsImageRendererContext) -> Void) -> NSImage {
        let scale = max(format.scale, 1)
        let width = max(Int((size.width * scale).rounded()), 1)
        let height = max(Int((size.height * scale).rounded()), 1)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return NSImage(size: size) }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        actions(UIGraphicsImageRendererContext(cgContext: context))
        NSGraphicsContext.restoreGraphicsState()
        guard let cgImage = context.makeImage() else { return NSImage(size: size) }
        return NSImage(cgImage: cgImage, size: size)
    }
}

/// Lets shared code keep its iPhone edit-mode state; the Mac selects rows
/// without an edit mode.
enum EditMode: Hashable {
    case inactive, transient, active
    var isEditing: Bool { self != .inactive }
}

/// Saves an exported file: to Downloads, shown in the Finder, or shared.
struct ShareSheet: View {
    var items: [Any]
    @Environment(\.dismiss) private var dismiss
    @State private var saved: URL?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.fill")
                .font(.system(size: 36))
                .foregroundStyle(TidePalette.accent(for: .calm))
            if let url = items.first as? URL {
                Text(url.lastPathComponent).font(.headline)
                if let saved {
                    Text("Saved to \(saved.deletingLastPathComponent().lastPathComponent)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    ShareLink(item: url)
                    Button("Save to Downloads") { save(url) }
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                Button("Done") { dismiss() }
            }
        }
        .padding(28)
        .frame(minWidth: 420)
    }

    private func save(_ url: URL) {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        var target = downloads.appendingPathComponent(url.lastPathComponent)
        var copy = 2
        while FileManager.default.fileExists(atPath: target.path) {
            let base = url.deletingPathExtension().lastPathComponent
            target = downloads.appendingPathComponent("\(base) \(copy)").appendingPathExtension(url.pathExtension)
            copy += 1
        }
        do {
            try FileManager.default.copyItem(at: url, to: target)
            saved = target
            NSWorkspace.shared.activateFileViewerSelecting([target])
        } catch {
            saved = nil
        }
    }
}
#endif

// MARK: - Tabs kept alive (Mac, 0.7.8)

private struct TabActiveKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// False inside a Mac tab that is built but hidden (the window keeps each
    /// visited tab alive so switching back is instant). Hidden tabs give the
    /// window no toolbar items or search field.
    var tideTabActive: Bool {
        get { self[TabActiveKey.self] }
        set { self[TabActiveKey.self] = newValue }
    }
}

private struct TabToolbar<Items: ToolbarContent>: ViewModifier {
    @Environment(\.tideTabActive) private var active
    let items: Items

    func body(content: Content) -> some View {
        content.toolbar {
            if active { items }
        }
    }
}

private struct TabToolbarViews<Items: View>: ViewModifier {
    @Environment(\.tideTabActive) private var active
    let items: Items

    func body(content: Content) -> some View {
        content.toolbar {
            if active { items }
        }
    }
}

private struct TabSearchable: ViewModifier {
    @Environment(\.tideTabActive) private var active
    @Binding var text: String
    let prompt: Text

    func body(content: Content) -> some View {
        if active {
            content.searchable(text: $text, prompt: prompt)
        } else {
            content
        }
    }
}

extension View {
    /// `.toolbar` that steps aside while its tab is hidden (see `tideTabActive`).
    func tideToolbar<Items: ToolbarContent>(@ToolbarContentBuilder _ items: () -> Items) -> some View {
        modifier(TabToolbar(items: items()))
    }

    /// `.toolbar` with plain views, stepping aside while its tab is hidden.
    func tideToolbar<Items: View>(@ViewBuilder _ items: () -> Items) -> some View {
        modifier(TabToolbarViews(items: items()))
    }

    /// `.searchable` whose field leaves the toolbar while its tab is hidden.
    func tideSearchable(text: Binding<String>, prompt: String) -> some View {
        modifier(TabSearchable(text: text, prompt: Text(prompt)))
    }
}

private struct TabShortcut: ViewModifier {
    @Environment(\.tideTabActive) private var active
    let shortcut: KeyboardShortcut

    func body(content: Content) -> some View {
        content.keyboardShortcut(active ? shortcut : nil)
    }
}

extension View {
    /// A keyboard shortcut that only works while its tab is the one shown.
    func tideShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View {
        modifier(TabShortcut(shortcut: KeyboardShortcut(key, modifiers: modifiers)))
    }
}

extension View {
    /// Toolbar items of a tab's first screen on the iPhone. On the Mac those
    /// actions sit in the page (`macPageActions`) so the window's toolbar is
    /// the same on every tab: changing its items on each switch made AppKit
    /// lay the whole toolbar out again, a large part of a tab switch's cost.
    @ViewBuilder
    func tidePhoneToolbar<Items: ToolbarContent>(@ToolbarContentBuilder _ items: () -> Items) -> some View {
        #if os(iOS)
        toolbar(content: items)
        #else
        self
        #endif
    }
}

extension View {
    /// A tab's own actions in the top-right corner of its first section, on
    /// the Mac (where they'd otherwise sit in the toolbar; see `tidePhoneToolbar`).
    @ViewBuilder
    func macPageActions<Actions: View>(@ViewBuilder _ actions: () -> Actions) -> some View {
        #if os(macOS)
        overlay(alignment: .topTrailing) {
            HStack(spacing: 10) { actions() }
                .buttonStyle(.glass)
                .controlSize(.large)
        }
        #else
        self
        #endif
    }
}
