import CoreData
import SwiftUI
import TideKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// A stored picture fetched on demand.
struct LazyBlob: Equatable {
    let id: NSManagedObjectID
    let load: () -> Data?

    static func == (lhs: LazyBlob, rhs: LazyBlob) -> Bool { lhs.id == rhs.id }
}

/// A logo decoded off the main thread; `placeholder` until it's ready.
private struct DecodedImage<Content: View, Placeholder: View>: View {
    let data: Data
    @ViewBuilder var content: (UIImage) -> Content
    @ViewBuilder var placeholder: () -> Placeholder
    @State fileprivate var loaded: (data: Data, image: UIImage)?

    var body: some View {
        if let image = ImageCache.shared.cached(data) ?? (loaded?.data == data ? loaded?.image : nil) {
            content(image)
        } else {
            placeholder()
                .task(id: data) {
                    if let image = await ImageCache.shared.load(data) { loaded = (data, image) }
                }
        }
    }
}

/// What a place's logo looks like.
struct LogoAppearance: Equatable {
    var name: String
    var colorName: String?
    var emoji: String?
    var symbol: String?
    var imageData: Data?
    /// A logo found automatically; used only if nothing else was chosen.
    var autoImageData: Data?
    /// The automatic logo has a transparent background (shown on glass).
    var autoIsClear = false
    /// The automatic logo is dark (gets a light backing in dark mode).
    var autoIsDark = false
    /// The automatic logo with its original background, for when the
    /// transparent one would disappear in the current mode.
    /// Read only when it's needed, which is rare.
    var autoOriginal: LazyBlob?

    init(name: String, colorName: String? = nil, emoji: String? = nil, symbol: String? = nil,
         imageData: Data? = nil, autoImageData: Data? = nil, autoIsClear: Bool = false, autoIsDark: Bool = false) {
        self.name = name
        self.colorName = colorName
        self.emoji = emoji
        self.symbol = symbol
        self.imageData = imageData
        self.autoImageData = autoImageData
        self.autoIsClear = autoIsClear
        self.autoIsDark = autoIsDark
    }

    /// Reads just the one picture the logo will show.
    init(place: Place) {
        self.init(name: place.displayName, colorName: place.colorName, emoji: place.emoji,
                  symbol: place.symbol, imageData: place.logoData)
        guard imageData == nil, (emoji ?? "").isEmpty, (symbol ?? "").isEmpty, !place.autoLogoDisabled else { return }
        let clear = place.autoLogoUseOriginal ? nil : place.autoLogoClearData
        autoImageData = clear ?? place.autoLogoData
        autoIsClear = clear != nil
        autoIsDark = place.autoLogoDark
        if clear != nil { autoOriginal = LazyBlob(id: place.objectID) { place.autoLogoData } }
    }

    /// The chosen color, or a stable one derived from the name.
    var color: Color { Self.color(named: colorName, or: name) }

    static func color(named colorName: String?, or name: String) -> Color {
        if let colorName, !colorName.isEmpty { return TidePalette.color(named: colorName) }
        let names = TidePalette.names
        return TidePalette.color(named: names[PlaceName.colorIndex(name, paletteSize: names.count)])
    }
}

/// A round logo for where money was spent. In order of preference:
/// the place's photo, its emoji, its symbol, else a colored initial.
/// Entries without a place fall back to their category icon.
struct PlaceLogo: View {
    var appearance: LogoAppearance?
    var fallbackSymbol: String = "questionmark"
    var fallbackColor: Color = .gray
    var size: CGFloat = 44
    @Environment(\.colorScheme) private var colorScheme

    init(place: Place?, fallbackSymbol: String = "questionmark", fallbackColor: Color = .gray, size: CGFloat = 44) {
        self.appearance = place.map(LogoAppearance.init(place:))
        self.fallbackSymbol = fallbackSymbol
        self.fallbackColor = fallbackColor
        self.size = size
    }

    init(appearance: LogoAppearance, size: CGFloat = 44) {
        self.appearance = appearance
        self.size = size
    }

    var body: some View {
        content
            .frame(width: size, height: size)
            .clipShape(.circle)
            .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var content: some View {
        if let logo = appearance {
            if let data = logo.imageData {
                // Own logos may be transparent around the crop: glass behind.
                DecodedImage(data: data) { image in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .background(Rectangle().fill(.regularMaterial))
                } placeholder: {
                    Rectangle().fill(.regularMaterial)
                }
            } else if let emoji = logo.emoji, !emoji.isEmpty {
                Text(emoji)
                    .font(.system(size: size * 0.52))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(logo.color.opacity(0.22))
            } else if let symbol = logo.symbol, !symbol.isEmpty {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(logo.color.gradient)
            } else if let data = logo.autoImageData {
                DecodedImage(data: data) { image in
                    automatic(logo, data: data, image: image)
                } placeholder: {
                    Rectangle().fill(.regularMaterial)
                }
            } else {
                Text(PlaceName.initial(logo.name))
                    .font(.system(size: size * 0.44, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(logo.color.gradient)
            }
        } else {
            SymbolImage(name: fallbackSymbol, size: size * 0.42)
                .foregroundStyle(fallbackColor)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(fallbackColor.opacity(0.18))
        }
    }
}

extension PlaceLogo {
    @ViewBuilder
    private func automatic(_ logo: LogoAppearance, data: Data, image: UIImage) -> some View {
        if logo.autoIsClear, lowContrast(data), let original = logo.autoOriginal?.load(),
           let full = ImageCache.shared.image(for: original) {
            // A light logo in light mode (or dark in dark mode) would
            // vanish on glass: show it on its own background.
            Image(uiImage: full)
                .resizable()
                .scaledToFill()
        } else if logo.autoIsClear {
            // Transparent logo on frosted glass; dark logos get a light
            // backing in dark mode so they don't disappear.
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .padding(size * 0.14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if logo.autoIsDark && colorScheme == .dark {
                        Color.white.opacity(0.82)
                    } else {
                        Rectangle().fill(.regularMaterial)
                    }
                }
        } else {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .padding(size * 0.12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white)
        }
    }

    /// The transparent logo is too close to the background in this mode.
    func lowContrast(_ data: Data) -> Bool {
        guard let luminance = ImageCache.shared.luminance(for: data) else { return false }
        return colorScheme == .dark ? luminance < 0.3 : luminance > 0.7
    }
}

/// The logo for a transaction: its place, or its category icon.
struct EntryLogo: View {
    @ObservedObject var entry: LedgerEntry
    var size: CGFloat = 44

    var body: some View {
        PlaceLogo(place: entry.isExchange ? nil : entry.place,
                  fallbackSymbol: entry.isExchange ? "dollarsign.arrow.circlepath" : (entry.category?.symbol ?? "questionmark"),
                  fallbackColor: entry.isExchange ? TidePalette.accent(for: .calm) : (entry.category?.color ?? .gray),
                  size: size)
    }
}

enum LogoImage {
    /// Removes a plain background from an automatic logo. Returns a PNG with
    /// transparency (nil if the background couldn't be removed) and whether
    /// the logo is dark.
    static func cutout(_ data: Data) -> (clear: Data?, isDark: Bool) {
        guard let cgImage = UIImage(data: data)?.cgImage else { return (nil, false) }
        let width = cgImage.width, height = cgImage.height
        guard width > 2, height > 2, width * height <= 1_048_576 else { return (nil, false) }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space, bitmapInfo: info) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return (nil, false) }
        let result = LogoCutout.process(pixels: pixels, width: width, height: height)
        let isDark = result.isDark
        switch result.outcome {
        case .notApplicable: return (nil, isDark)
        case .alreadyTransparent: return (data, isDark)
        case .removed:
            var output = result.pixels
            let image = output.withUnsafeMutableBytes { buffer -> CGImage? in
                CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                          bytesPerRow: width * 4, space: space, bitmapInfo: info)?.makeImage()
            }
            return (image.flatMap { UIImage(cgImage: $0).pngData() }, isDark)
        }
    }

    /// Fills in the transparent version of a place's automatic logo.
    static func process(_ place: Place) {
        guard let data = place.autoLogoData else {
            place.autoLogoClearData = nil
            place.autoLogoDark = false
            place.autoLogoProcessed = true
            return
        }
        let result = cutout(data)
        place.autoLogoClearData = result.clear
        place.autoLogoDark = result.isDark
        place.autoLogoProcessed = true
    }

    /// Downscales a picked photo to a small square JPEG for storage.
    static func thumbnail(from data: Data, side: CGFloat = 256) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let scale = side / min(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let square = renderer.image { _ in
            image.drawUpright(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                                  width: size.width, height: size.height))
        }
        return square.jpegData(compressionQuality: 0.8)
    }
}
