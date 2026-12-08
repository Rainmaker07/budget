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
