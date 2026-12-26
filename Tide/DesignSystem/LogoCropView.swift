import SwiftUI
import TideKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension LogoImage {
    /// Keeps the chosen photo (at most 1024 px) so the crop can be changed later.
    static func original(from data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        guard longest > 1024 else { return image.pngData() }
        let scale = 1024 / longest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.drawUpright(in: CGRect(origin: .zero, size: size))
        }.pngData()
    }

    /// The average color along the image's edges.
    static func edgeColor(of image: UIImage) -> UIColor {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let cgImage = image.cgImage,
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return .white }
        var r = 0, g = 0, b = 0, n = 0
        for y in 0..<side {
            for x in 0..<side where x == 0 || y == 0 || x == side - 1 || y == side - 1 {
                let i = (y * side + x) * 4
                guard pixels[i + 3] > 128 else { continue }
                r += Int(pixels[i]); g += Int(pixels[i + 1]); b += Int(pixels[i + 2]); n += 1
            }
        }
        guard n > 0 else { return .white }
        return UIColor(red: CGFloat(r / n) / 255, green: CGFloat(g / n) / 255, blue: CGFloat(b / n) / 255, alpha: 1)
    }

    static func fillColor(_ background: LogoCrop.Background, for image: UIImage) -> UIColor {
        switch background {
        case .white: .white
        case .black: .black
        case .edge: edgeColor(of: image)
        case .clear: .clear
        }
    }

    /// The cropped logo as a 512 px square (PNG, transparent around it when
    /// the background is clear).
    static func render(_ image: UIImage, crop: LogoCrop, side: CGFloat = 512) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = crop.background != .clear
        let rect = crop.rect(imageWidth: image.size.width, imageHeight: image.size.height, side: side)
        let rendered = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            fillColor(crop.background, for: image).setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            image.drawUpright(in: CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height))
        }
        return rendered.pngData()
    }
}

/// Pinch to zoom and drag to place a photo inside the logo circle, with a
/// background for the space around it.
struct LogoCropView: View {
    let image: UIImage
    @Binding var crop: LogoCrop

    @State private var startCrop: LogoCrop?
    private let side: CGFloat = 220

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Color(fillColor)
                    .background(.regularMaterial)
                let rect = crop.rect(imageWidth: image.size.width, imageHeight: image.size.height, side: side)
                Image(uiImage: image)
                    .resizable()
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
            }
            .frame(width: side, height: side)
            .clipShape(.circle)
            .overlay(Circle().strokeBorder(.white.opacity(0.4), lineWidth: 1))
            .contentShape(.circle)
            .gesture(
                SimultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            let start = startCrop ?? crop
                            startCrop = start
                            crop.scale = start.scale * value.magnification
                            crop = crop.clamped()
                        }
                        .onEnded { _ in startCrop = nil },
                    DragGesture()
                        .onChanged { value in
                            let start = startCrop ?? crop
                            startCrop = start
                            crop.x = start.x + value.translation.width / side
                            crop.y = start.y + value.translation.height / side
                            crop = crop.clamped()
                        }
                        .onEnded { _ in startCrop = nil }
                )
            )
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Logo crop. Pinch to zoom, drag to move.")

            HStack(spacing: 8) {
                Button("Fit") { withTideAnimation(.snappy) { crop.scale = 1; crop.x = 0; crop.y = 0 } }
                Button("Fill") {
                    withTideAnimation(.snappy) {
                        crop.scale = LogoCrop.fillScale(width: image.size.width, height: image.size.height)
                        crop.x = 0
                        crop.y = 0
                    }
                }
                Button("Reset") { withTideAnimation(.snappy) { crop = LogoCrop(background: crop.background) } }
            }
            .buttonStyle(.glass)

            Picker("Background", selection: $crop.background) {
                Text("White").tag(LogoCrop.Background.white)
                Text("Black").tag(LogoCrop.Background.black)
                Text("Edge").tag(LogoCrop.Background.edge)
                Text("None").tag(LogoCrop.Background.clear)
            }
            .pickerStyle(.segmented)
            Text("Pinch to zoom, drag to move. The background fills the space around the image; None puts it on glass.")
                .font(.caption)
                .foregroundStyle(TidePalette.secondaryText)
        }
        .padding(.vertical, 6)
    }

    private var fillColor: UIColor { LogoImage.fillColor(crop.background, for: image) }
}
