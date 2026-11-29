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
        for i in edge where pixels[i + 3] > 200 {
            let key = (Int(pixels[i]) / 16) << 8 | (Int(pixels[i + 1]) / 16) << 4 | (Int(pixels[i + 2]) / 16)
            buckets[key, default: 0] += 1
        }
        guard let top = buckets.max(by: { $0.value < $1.value })?.key else {
            return Result(outcome: .notApplicable, pixels: pixels, isDark: false)
        }
        let members = edge.filter { i in
            pixels[i + 3] > 200
                && ((Int(pixels[i]) / 16) << 8 | (Int(pixels[i + 1]) / 16) << 4 | (Int(pixels[i + 2]) / 16)) == top
        }
        let background = (0..<3).map { channel in members.reduce(0) { $0 + Int(pixels[$1 + channel]) } / max(members.count, 1) }

        func distance(_ i: Int) -> Int {
            max(abs(Int(pixels[i]) - background[0]), abs(Int(pixels[i + 1]) - background[1]), abs(Int(pixels[i + 2]) - background[2]))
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
        while let p = stack.popLast() {
            let x = p % width, y = p / width
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < width && ny < height {
                let n = ny * width + nx
                if !cleared[n] && distance(n * 4) <= tolerance {
                    cleared[n] = true
                    stack.append(n)
                }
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
            let x = p % width, y = p / width
            let touches = [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)].contains { nx, ny in
                nx >= 0 && ny >= 0 && nx < width && ny < height && cleared[ny * width + nx]
            }
            guard touches else { continue }
            let d = distance(i)
            let fade = min(1.0, Double(max(0, d - tolerance)) / Double(tolerance * 3))
            let alpha = Double(pixels[i + 3]) / 255 * max(fade, 0.35)
            // Remove the background's share from the color, then premultiply.
            for c in 0..<3 {
                let mixed = Double(pixels[i + c])
                let original = fade > 0 ? (mixed - Double(background[c]) * (1 - fade)) / fade : mixed
                pixels[i + c] = UInt8(max(0, min(255, original * alpha)))
            }
            pixels[i + 3] = UInt8(max(0, min(255, alpha * 255)))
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
            let r = Double(pixels[i]) / 255 / a, g = Double(pixels[i + 1]) / 255 / a, b = Double(pixels[i + 2]) / 255 / a
            light += (0.2126 * r + 0.7152 * g + 0.0722 * b) * a
            weight += a
        }
        return weight > 0 && light / weight < 0.3
    }
}
