import Foundation

/// EAN-13 barcodes (CoreImage has no generator for them): the 95 modules,
/// dark (true) or light.
public enum EAN13 {
    private static let left = ["0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011", "0110111", "0001011"]
    private static let guided = ["0100111", "0110011", "0011011", "0100001", "0011101", "0111001", "0000101", "0010001", "0001001", "0010111"]
    private static let parity = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"]

    /// The check digit for the first 12 digits.
    public static func checkDigit(_ digits: [Int]) -> Int {
        let sum = digits.prefix(12).enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 1 : 3) }
        return (10 - sum % 10) % 10
    }

    /// 12 digits get their check digit added; 13 must have a right one.
    public static func digits(_ text: String) -> [Int]? {
        let digits = text.compactMap { $0.wholeNumberValue }
        guard digits.count == text.count else { return nil }
        if digits.count == 12 { return digits + [checkDigit(digits)] }
        if digits.count == 13, checkDigit(digits) == digits[12] { return digits }
        return nil
    }

    public static func modules(_ text: String) -> [Bool]? {
        guard let digits = digits(text) else { return nil }
        var pattern = "101"
        let pattern1 = Array(parity[digits[0]])
        for i in 0..<6 {
            pattern += pattern1[i] == "L" ? left[digits[i + 1]] : guided[digits[i + 1]]
        }
        pattern += "01010"
        for i in 7..<13 {
            pattern += left[digits[i]].map { $0 == "0" ? "1" : "0" }.joined()
        }
        pattern += "101"
        return pattern.map { $0 == "1" }
    }
}
