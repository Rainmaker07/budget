import CryptoKit
import Foundation

/// Builds the detached PKCS#7 / CMS signature Apple Wallet wants next to a
/// pass's manifest. The RSA signing itself is a closure (the app uses the
/// key from the imported .p12), so this stays pure and testable.
public enum CMSSignature {
    public enum Failure: Error { case notACertificate }

    /// - Parameters:
    ///   - content: the bytes signed (manifest.json).
    ///   - certificate: the Pass Type ID certificate (DER).
    ///   - intermediates: the Apple WWDR certificate (DER), included in the signature.
    ///   - signingTime: when it was signed.
    ///   - sign: RSA PKCS#1 v1.5 with SHA-256 over the bytes given.
    public static func detached(content: Data, certificate: Data, intermediates: [Data], signingTime: Date = .now,
                                sign: (Data) throws -> Data) throws -> Data {
        let (issuer, serial) = try issuerAndSerial(of: certificate)
        let sha256 = DER.sequence(DER.oid([2, 16, 840, 1, 101, 3, 4, 2, 1]) + DER.null)
        let digest = Data(SHA256.hash(data: content))

        let attributes = [
            attribute([1, 2, 840, 113549, 1, 9, 3], DER.oid([1, 2, 840, 113549, 1, 7, 1])),
            attribute([1, 2, 840, 113549, 1, 9, 5], DER.utcTime(signingTime)),
            attribute([1, 2, 840, 113549, 1, 9, 4], DER.octetString(digest)),
        ].sorted { $0.lexicographicallyPrecedes($1) }   // DER: SET OF is sorted
        let attributeBytes = attributes.reduce(Data(), +)
        // The signature covers the attributes as a SET (tag 0x31) …
        let signature = try sign(DER.tlv(0x31, attributeBytes))

        let signerInfo = DER.sequence(
            DER.integer(1)
            + DER.sequence(issuer + serial)
            + sha256
            + DER.tlv(0xA0, attributeBytes)          // … but are stored as [0] IMPLICIT.
            + DER.sequence(DER.oid([1, 2, 840, 113549, 1, 1, 1]) + DER.null)
            + DER.octetString(signature))

        let certificates = ([certificate] + intermediates).reduce(Data(), +)
        let signedData = DER.sequence(
            DER.integer(1)
            + DER.tlv(0x31, sha256)
            + DER.sequence(DER.oid([1, 2, 840, 113549, 1, 7, 1]))
            + DER.tlv(0xA0, certificates)
            + DER.tlv(0x31, signerInfo))

        return DER.sequence(DER.oid([1, 2, 840, 113549, 1, 7, 2]) + DER.tlv(0xA0, signedData))
    }

    private static func attribute(_ oid: [UInt], _ value: Data) -> Data {
        DER.sequence(DER.oid(oid) + DER.tlv(0x31, value))
    }

    /// The issuer name and serial number of a certificate, each as its full DER element.
    public static func issuerAndSerial(of certificate: Data) throws -> (issuer: Data, serial: Data) {
        guard let cert = DER.read(certificate, at: 0), cert.tag == 0x30,
              let tbs = DER.read(certificate, at: cert.contentStart), tbs.tag == 0x30 else { throw Failure.notACertificate }
        var position = tbs.contentStart
        guard var element = DER.read(certificate, at: position) else { throw Failure.notACertificate }
        if element.tag == 0xA0 {                       // optional version
            position = element.end
            guard let next = DER.read(certificate, at: position) else { throw Failure.notACertificate }
            element = next
        }
        guard element.tag == 0x02 else { throw Failure.notACertificate }
        let serial = certificate[element.start..<element.end]
        position = element.end
        guard let algorithm = DER.read(certificate, at: position), algorithm.tag == 0x30,
              let issuer = DER.read(certificate, at: algorithm.end), issuer.tag == 0x30 else { throw Failure.notACertificate }
        return (Data(certificate[issuer.start..<issuer.end]), Data(serial))
    }
}

/// Just enough DER to build and read a signature.
enum DER {
    static func tlv(_ tag: UInt8, _ content: Data) -> Data {
        var out = Data([tag])
        let count = content.count
        if count < 128 {
            out.append(UInt8(count))
        } else {
            var bytes: [UInt8] = []
            var value = count
            while value > 0 { bytes.insert(UInt8(value & 0xFF), at: 0); value >>= 8 }
            out.append(0x80 | UInt8(bytes.count))
            out.append(contentsOf: bytes)
        }
        return out + content
    }

    static func sequence(_ content: Data) -> Data { tlv(0x30, content) }
    static func octetString(_ content: Data) -> Data { tlv(0x04, content) }
    static let null = Data([0x05, 0x00])

    static func integer(_ value: Int) -> Data {
        var bytes: [UInt8] = []
        var v = value
        repeat { bytes.insert(UInt8(v & 0xFF), at: 0); v >>= 8 } while v > 0
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return tlv(0x02, Data(bytes))
    }

    static func oid(_ parts: [UInt]) -> Data {
        var bytes: [UInt8] = [UInt8(parts[0] * 40 + parts[1])]
        for part in parts.dropFirst(2) {
            var chunk: [UInt8] = [UInt8(part & 0x7F)]
            var v = part >> 7
            while v > 0 { chunk.insert(UInt8(v & 0x7F) | 0x80, at: 0); v >>= 7 }
            bytes.append(contentsOf: chunk)
        }
        return tlv(0x06, Data(bytes))
    }

    /// UTCTime in UTC, "yyMMddHHmmssZ".
    static func utcTime(_ date: Date) -> Data {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let text = String(format: "%02d%02d%02d%02d%02d%02dZ", (c.year ?? 2000) % 100, c.month ?? 1, c.day ?? 1,
                          c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        return tlv(0x17, Data(text.utf8))
    }

    struct Element {
        var tag: UInt8
        var start: Int
        var contentStart: Int
        var end: Int
    }

    /// The element starting at `offset` of `data` (indices are of `data`).
    static func read(_ data: Data, at offset: Int) -> Element? {
        let base = data.startIndex
        guard offset >= 0, base + offset + 2 <= data.endIndex else { return nil }
        let tag = data[base + offset]
        var length = Int(data[base + offset + 1])
        var contentStart = offset + 2
        if length & 0x80 != 0 {
            let count = length & 0x7F
            guard count > 0, count <= 4, base + offset + 2 + count <= data.endIndex else { return nil }
            length = 0
            for i in 0..<count { length = length << 8 | Int(data[base + offset + 2 + i]) }
            contentStart = offset + 2 + count
        }
        let end = contentStart + length
        guard base + end <= data.endIndex else { return nil }
        return Element(tag: tag, start: offset, contentStart: contentStart, end: end)
    }
}
