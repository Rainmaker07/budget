import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import TideKit

/// Draws a card's code: QR, Code 128, PDF417 and Aztec through CoreImage,
/// EAN-13 from its own bars.
struct CardCodeView: View {
    let type: CardCodeType
    let value: String

    var body: some View {
        Group {
            if type == .ean13, let modules = EAN13.modules(value) {
                EAN13Bars(modules: modules)
            } else if let image = Self.image(type: type, value: value) {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            } else {
                Label("This number can't be shown as \(type.title).", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel("\(type.title) for \(value)")
    }

    /// Making one is slow; one serves every code.
    private static let renderer = CIContext()

    static func image(type: CardCodeType, value: String) -> CGImage? {
        guard type.accepts(value) else { return nil }
        let data = Data(value.utf8)
        let output: CIImage?
        switch type {
        case .qr:
            let filter = CIFilter.qrCodeGenerator()
            filter.message = data
            filter.correctionLevel = "M"
            output = filter.outputImage
        case .code128, .ean13:
            let filter = CIFilter.code128BarcodeGenerator()
            filter.message = data
            filter.quietSpace = 10
            output = filter.outputImage
        case .pdf417:
            let filter = CIFilter.pdf417BarcodeGenerator()
            filter.message = data
            output = filter.outputImage
        case .aztec:
            let filter = CIFilter.aztecCodeGenerator()
            filter.message = data
            output = filter.outputImage
        }
        guard let output else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        return renderer.createCGImage(scaled, from: scaled.extent)
    }
}

private struct EAN13Bars: View {
    let modules: [Bool]

    var body: some View {
        Canvas { context, size in
            let quiet = 9.0
            let unit = size.width / (Double(modules.count) + quiet * 2)
            for (index, dark) in modules.enumerated() where dark {
                context.fill(Path(CGRect(x: (quiet + Double(index)) * unit, y: 0, width: unit, height: size.height)), with: .color(.black))
            }
        }
        .aspectRatio(CGFloat(modules.count + 18) / 50, contentMode: .fit)
        .background(Color.white)
    }
}
