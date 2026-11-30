import Foundation

/// Removes a plain background from a downloaded logo.
///
/// Works on RGBA pixels (8 bits per channel, row by row). If the image's
/// edges are one solid color, every pixel of that color connected to the edge
/// becomes transparent; the same color inside the logo (e.g. white letters)
/// stays. Pixels at the border of the logo get partial transparency so edges
/// stay smooth.
public enum LogoCutout {
    public enum Outcome: Equatable, Sendable {
        /// The background was removed; `pixels` are premultiplied RGBA.
        case removed
        /// The edges already were transparent.
        case alreadyTransparent
        /// The edges aren't one color (or nothing would be left), so the logo is kept as is.
        case notApplicable
    }

    public struct Result: Sendable {
        public var outcome: Outcome
        /// Premultiplied RGBA, same size as the input. Unchanged unless `outcome == .removed`.
        public var pixels: [UInt8]
        /// The visible part of the logo is dark (needs a light backing on dark backgrounds).
        public var isDark: Bool
    }

    /// - Parameters:
    ///   - pixels: RGBA, `width * height * 4` bytes, premultiplied or straight (opaque pixels are the same either way).
    ///   - tolerance: how far (0–255 per channel) a pixel may be from the background color and still count as background.
    public static func process(pixels input: [UInt8], width: Int, height: Int, tolerance: Int = 28) -> Result {
        let count = width * height
        guard width > 2, height > 2, input.count >= count * 4 else {
            return Result(outcome: .notApplicable, pixels: input, isDark: false)
        }
        var pixels = input

        func index(_ x: Int, _ y: Int) -> Int { (y * width + x) * 4 }

        // Edge pixels.
        var edge: [Int] = []
        for x in 0..<width { edge.append(index(x, 0)); edge.append(index(x, height - 1)) }
        for y in 1..<(height - 1) { edge.append(index(0, y)); edge.append(index(width - 1, y)) }

        let transparentEdge = edge.filter { pixels[$0 + 3] < 16 }.count
        if Double(transparentEdge) / Double(edge.count) > 0.9 {
            return Result(outcome: .alreadyTransparent, pixels: pixels, isDark: darkness(pixels, count: count))
        }

        // The most common edge color (bucketed), then check how many edges match it.
        var buckets: [Int: Int] = [:]
        func bucket(_ i: Int) -> Int {
            let r: Int = Int(pixels[i]) / 16
            let g: Int = Int(pixels[i + 1]) / 16
            let b: Int = Int(pixels[i + 2]) / 16
            return (r << 8) | (g << 4) | b
        }
        for i in edge where pixels[i + 3] > 200 {
            buckets[bucket(i), default: 0] += 1
        }
        guard let top = buckets.max(by: { $0.value < $1.value })?.key else {
            return Result(outcome: .notApplicable, pixels: pixels, isDark: false)
        }
        let members: [Int] = edge.filter { pixels[$0 + 3] > 200 && bucket($0) == top }
        var background: [Int] = [0, 0, 0]
        for channel in 0..<3 {
            var sum = 0
            for i in members { sum += Int(pixels[i + channel]) }
            background[channel] = sum / max(members.count, 1)
        }

        func distance(_ i: Int) -> Int {
            let r: Int = abs(Int(pixels[i]) - background[0])
            let g: Int = abs(Int(pixels[i + 1]) - background[1])
            let b: Int = abs(Int(pixels[i + 2]) - background[2])
            return max(r, max(g, b))
        }

        let matching = edge.filter { distance($0) <= tolerance }.count
        guard Double(matching) / Double(edge.count) >= 0.92 else {
            return Result(outcome: .notApplicable, pixels: pixels, isDark: darkness(pixels, count: count))
        }

        // Flood fill from the edges.
        var cleared = [Bool](repeating: false, count: count)
        var stack: [Int] = []
        for i in edge where distance(i) <= tolerance {
            let p = i / 4
            if !cleared[p] { cleared[p] = true; stack.append(p) }
        }
        /// The pixel indexes left, right, above and below `p` that are inside the image.
        func neighbors(_ p: Int) -> [Int] {
            let x: Int = p % width
            let y: Int = p / width
            var result: [Int] = []
            if x > 0 { result.append(p - 1) }
            if x < width - 1 { result.append(p + 1) }
            if y > 0 { result.append(p - width) }
            if y < height - 1 { result.append(p + width) }
            return result
        }

        while let p = stack.popLast() {
            for n in neighbors(p) where !cleared[n] && distance(n * 4) <= tolerance {
                cleared[n] = true
                stack.append(n)
            }
        }

        let remaining = cleared.filter { !$0 }.count
        guard Double(remaining) / Double(count) >= 0.03 else {
            return Result(outcome: .notApplicable, pixels: input, isDark: darkness(input, count: count))
        }

        // Clear the background; fade pixels next to it that are close to its color.
        for p in 0..<count {
            let i = p * 4
            if cleared[p] {
                pixels[i] = 0; pixels[i + 1] = 0; pixels[i + 2] = 0; pixels[i + 3] = 0
                continue
            }
            let touches: Bool = neighbors(p).contains { cleared[$0] }
            guard touches else { continue }
            let d: Int = distance(i)
            let excess: Double = Double(max(0, d - tolerance))
            let fade: Double = min(1.0, excess / Double(tolerance * 3))
            let alpha: Double = Double(pixels[i + 3]) / 255.0 * max(fade, 0.35)
            // Remove the background's share from the color, then premultiply.
            for c in 0..<3 {
                let mixed: Double = Double(pixels[i + c])
                let share: Double = Double(background[c]) * (1.0 - fade)
                let original: Double = fade > 0 ? (mixed - share) / fade : mixed
                let value: Double = max(0.0, min(255.0, original * alpha))
                pixels[i + c] = UInt8(value)
            }
            pixels[i + 3] = UInt8(max(0.0, min(255.0, alpha * 255.0)))
        }

        return Result(outcome: .removed, pixels: pixels, isDark: darkness(pixels, count: count))
    }

    /// True when the visible pixels are, on average, dark (luminance below 0.3).
    static func darkness(_ pixels: [UInt8], count: Int) -> Bool {
        var weight = 0.0, light = 0.0
        for p in 0..<count {
            let i = p * 4
            let a = Double(pixels[i + 3]) / 255
            guard a > 0.1 else { continue }
            // Un-premultiply for luminance.
            let r: Double = Double(pixels[i]) / 255.0 / a
            let g: Double = Double(pixels[i + 1]) / 255.0 / a
            let b: Double = Double(pixels[i + 2]) / 255.0 / a
            let luminance: Double = 0.2126 * r + 0.7152 * g + 0.0722 * b
            light += luminance * a
            weight += a
        }
        return weight > 0 && light / weight < 0.3
    }
}

/// How a chosen logo photo is placed in its circle: zoom relative to
/// "whole image fits", an offset as a share of the circle's width, and what
/// fills the space around it.
public struct LogoCrop: Hashable, Sendable {
    public enum Background: String, CaseIterable, Sendable {
        case white, black, edge, clear
    }

    /// 1 = the whole image fits inside the square; larger zooms in.
    public var scale: Double
    /// Movement of the image center, as a share of the square's side.
    public var x: Double
    public var y: Double
    public var background: Background

    public init(scale: Double = 1, x: Double = 0, y: Double = 0, background: Background = .white) {
        self.scale = scale
        self.x = x
        self.y = y
        self.background = background
    }

    /// The zoom at which the image fills the square (no empty space).
    public static func fillScale(width: Double, height: Double) -> Double {
        guard width > 0, height > 0 else { return 1 }
        return max(width, height) / min(width, height)
    }

    /// Where the image is drawn in a square of `side` points.
    public func rect(imageWidth: Double, imageHeight: Double, side: Double) -> (x: Double, y: Double, width: Double, height: Double) {
        guard imageWidth > 0, imageHeight > 0 else { return (0, 0, side, side) }
        let fit = side / max(imageWidth, imageHeight)
        let width = imageWidth * fit * scale
        let height = imageHeight * fit * scale
        return ((side - width) / 2 + x * side, (side - height) / 2 + y * side, width, height)
    }

    /// Keeps values sensible: zoom between 0.3× and 8×, offsets within the square.
    public func clamped() -> LogoCrop {
        LogoCrop(scale: min(max(scale, 0.3), 8), x: min(max(x, -1), 1), y: min(max(y, -1), 1), background: background)
    }

    /// Stored as "scale,x,y,background".
    public var encoded: String {
        [scale, x, y].map { String(format: "%.4f", $0) }.joined(separator: ",") + "," + background.rawValue
    }

    public init?(encoded: String) {
        let parts = encoded.split(separator: ",").map(String.init)
        guard parts.count == 4, let scale = Double(parts[0]), let x = Double(parts[1]), let y = Double(parts[2]),
              let background = Background(rawValue: parts[3]) else { return nil }
        self.init(scale: scale, x: x, y: y, background: background)
    }
}

extension LogoCutout {
    /// Average brightness (0 black – 1 white) of the visible pixels of
    /// premultiplied RGBA data; nil when nothing is visible.
    public static func luminance(pixels: [UInt8], count: Int) -> Double? {
        var weight = 0.0, light = 0.0
        for p in 0..<min(count, pixels.count / 4) {
            let i = p * 4
            let a = Double(pixels[i + 3]) / 255
            guard a > 0.1 else { continue }
            let r: Double = Double(pixels[i]) / 255.0 / a
            let g: Double = Double(pixels[i + 1]) / 255.0 / a
            let b: Double = Double(pixels[i + 2]) / 255.0 / a
            light += (0.2126 * r + 0.7152 * g + 0.0722 * b) * a
            weight += a
        }
        return weight > 0 ? light / weight : nil
    }
}
