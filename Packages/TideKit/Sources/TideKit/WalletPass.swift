import CryptoKit
import Foundation

// MARK: - Loyalty card codes

/// The code types a card can show.
public enum CardCodeType: String, CaseIterable, Sendable, Identifiable {
    case qr, code128, ean13, pdf417, aztec

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .qr: "QR code"
        case .code128: "Barcode (Code 128)"
        case .ean13: "Barcode (EAN-13)"
        case .pdf417: "PDF417"
        case .aztec: "Aztec code"
        }
    }

    /// The format name Apple Wallet expects (it has no EAN-13: Code 128
    /// draws the same digits).
    public var walletFormat: String {
        switch self {
        case .qr: "PKBarcodeFormatQR"
        case .code128, .ean13: "PKBarcodeFormatCode128"
        case .pdf417: "PKBarcodeFormatPDF417"
        case .aztec: "PKBarcodeFormatAztec"
        }
    }

    /// Whether this value can be drawn as this code (EAN-13 needs 12 or 13 digits).
    public func accepts(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        switch self {
        case .ean13: return value.allSatisfy(\.isNumber) && (12...13).contains(value.count)
        case .code128: return value.allSatisfy { $0.isASCII }
        default: return true
        }
    }
}

// MARK: - Zip

/// A minimal zip writer (stored, no compression) for .pkpass files.
public enum ZipWriter {
    public static func archive(_ files: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var central = Data()
        for file in files {
            let name = Data(file.name.utf8)
            let crc = crc32(file.data)
            let offset = UInt32(out.count)
            out.append(le32(0x04034b50)); out.append(le16(20)); out.append(le16(0x0800)); out.append(le16(0))
            out.append(le16(0)); out.append(le16(0x21)); out.append(le32(crc))
            out.append(le32(UInt32(file.data.count))); out.append(le32(UInt32(file.data.count)))
            out.append(le16(UInt16(name.count))); out.append(le16(0)); out.append(name); out.append(file.data)

            central.append(le32(0x02014b50)); central.append(le16(20)); central.append(le16(20)); central.append(le16(0x0800))
            central.append(le16(0)); central.append(le16(0)); central.append(le16(0x21)); central.append(le32(crc))
            central.append(le32(UInt32(file.data.count))); central.append(le32(UInt32(file.data.count)))
            central.append(le16(UInt16(name.count))); central.append(le16(0)); central.append(le16(0))
            central.append(le16(0)); central.append(le16(0)); central.append(le32(0)); central.append(le32(offset)); central.append(name)
        }
        let start = UInt32(out.count)
        out.append(central)
        out.append(le32(0x06054b50)); out.append(le16(0)); out.append(le16(0))
        out.append(le16(UInt16(files.count))); out.append(le16(UInt16(files.count)))
        out.append(le32(UInt32(central.count))); out.append(le32(start)); out.append(le16(0))
        return out
    }

    /// The names in an archive made by `archive` (for tests and checks).
    public static func names(in archive: Data) -> [String] {
        var names: [String] = []
        let bytes = [UInt8](archive)
        var i = 0
        while i + 30 <= bytes.count, bytes[i] == 0x50, bytes[i + 1] == 0x4b, bytes[i + 2] == 3, bytes[i + 3] == 4 {
            let size = Int(bytes[i + 18]) | Int(bytes[i + 19]) << 8 | Int(bytes[i + 20]) << 16 | Int(bytes[i + 21]) << 24
            let nameLength = Int(bytes[i + 26]) | Int(bytes[i + 27]) << 8
            let extra = Int(bytes[i + 28]) | Int(bytes[i + 29]) << 8
            guard i + 30 + nameLength <= bytes.count else { break }
            names.append(String(decoding: bytes[(i + 30)..<(i + 30 + nameLength)], as: UTF8.self))
            i += 30 + nameLength + extra + size
        }
        return names
    }

    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }

    private static func le16(_ v: UInt16) -> Data { Data([UInt8(v & 0xFF), UInt8(v >> 8)]) }
    private static func le32(_ v: UInt32) -> Data { Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)]) }
}

// MARK: - Pass

/// What Apple Wallet needs to know to make a store card.
public struct WalletPassInfo: Sendable {
    public var passTypeIdentifier: String
    public var teamIdentifier: String
    public var serialNumber: String
    public var name: String
    public var number: String
    public var codeType: CardCodeType
    /// "rgb(r, g, b)" strings.
    public var backgroundColor: String
    public var foregroundColor: String

    public init(passTypeIdentifier: String, teamIdentifier: String, serialNumber: String, name: String, number: String,
                codeType: CardCodeType, backgroundColor: String = "rgb(40, 110, 180)", foregroundColor: String = "rgb(255, 255, 255)") {
        self.passTypeIdentifier = passTypeIdentifier
        self.teamIdentifier = teamIdentifier
        self.serialNumber = serialNumber
        self.name = name
        self.number = number
        self.codeType = codeType
        self.backgroundColor = backgroundColor
        self.foregroundColor = foregroundColor
    }
}

public enum WalletPass {
    /// pass.json for a store card with a barcode.
    public static func passJSON(_ info: WalletPassInfo) throws -> Data {
        let barcode: [String: Any] = [
            "format": info.codeType.walletFormat,
            "message": info.number,
            "messageEncoding": "iso-8859-1",
            "altText": info.number,
        ]
        let object: [String: Any] = [
            "formatVersion": 1,
            "passTypeIdentifier": info.passTypeIdentifier,
            "teamIdentifier": info.teamIdentifier,
            "serialNumber": info.serialNumber,
            "organizationName": info.name,
            "description": "\(info.name) card",
            "logoText": info.name,
            "backgroundColor": info.backgroundColor,
            "foregroundColor": info.foregroundColor,
            "labelColor": info.foregroundColor,
            "barcodes": [barcode],
            "storeCard": [
                "primaryFields": [["key": "number", "label": "CARD NUMBER", "value": info.number]],
            ],
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    /// manifest.json: the SHA-1 of every file (Wallet's format).
    public static func manifest(for files: [(name: String, data: Data)]) throws -> Data {
        var map: [String: String] = [:]
        for file in files {
            map[file.name] = Insecure.SHA1.hash(data: file.data).map { String(format: "%02x", $0) }.joined()
        }
        return try JSONSerialization.data(withJSONObject: map, options: [.sortedKeys])
    }

    /// The files of the pass before signing (pass.json and any images).
    public static func files(_ info: WalletPassInfo, images: [(name: String, data: Data)] = []) throws -> [(name: String, data: Data)] {
        [(name: "pass.json", data: try passJSON(info))] + images
    }

    /// The finished .pkpass: files, manifest and the signature over it.
    public static func bundle(files: [(name: String, data: Data)], manifest: Data, signature: Data) -> Data {
        ZipWriter.archive(files + [(name: "manifest.json", data: manifest), (name: "signature", data: signature)])
    }
}
