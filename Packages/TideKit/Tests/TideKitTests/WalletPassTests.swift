import CryptoKit
import Foundation
import Testing
@testable import TideKit

@Suite("WalletPass")
struct WalletPassTests {
    /// A made-up certificate with just the parts the signature reads.
    private func fakeCertificate() -> (Data, issuer: Data, serial: Data) {
        let issuer = DER.sequence(DER.tlv(0x31, DER.sequence(DER.oid([2, 5, 4, 3]) + DER.tlv(0x0C, Data("Test CA".utf8)))))
        let serial = DER.integer(0x1234)
        let algorithm = DER.sequence(DER.oid([1, 2, 840, 113549, 1, 1, 11]) + DER.null)
        let version = DER.tlv(0xA0, DER.integer(2))
        let tbs = DER.sequence(version + serial + algorithm + issuer + DER.sequence(Data()))
        return (DER.sequence(tbs + algorithm + Data([0x03, 0x01, 0x00])), issuer, serial)
    }

    @Test func readsIssuerAndSerial() throws {
        let (certificate, issuer, serial) = fakeCertificate()
        let result = try CMSSignature.issuerAndSerial(of: certificate)
        #expect(result.issuer == issuer)
        #expect(result.serial == serial)
    }

    @Test func notACertificateIsRefused() {
        #expect(throws: CMSSignature.Failure.self) { try CMSSignature.issuerAndSerial(of: Data([1, 2, 3])) }
    }

    @Test func signatureWrapsTheSignedAttributes() throws {
        let (certificate, _, _) = fakeCertificate()
        let content = Data("{\"pass.json\":\"abc\"}".utf8)
        var signedBytes = Data()
        let result = try CMSSignature.detached(content: content, certificate: certificate, intermediates: [certificate],
                                               signingTime: Date(timeIntervalSince1970: 1_700_000_000)) { bytes in
            signedBytes = bytes
            return Data(repeating: 7, count: 256)
        }
        // ContentInfo SEQUENCE starting with the signedData OID.
        #expect(result.first == 0x30)
        #expect(result.range(of: DER.oid([1, 2, 840, 113549, 1, 7, 2])) != nil)
        // What was signed is a SET holding the message digest of the content.
        #expect(signedBytes.first == 0x31)
        let digest = Data(SHA256.hash(data: content))
        #expect(signedBytes.range(of: digest) != nil)
        #expect(result.range(of: Data(repeating: 7, count: 256)) != nil)
        // The signed attributes are stored with the [0] tag, same bytes.
        #expect(result.range(of: DER.tlv(0xA0, signedBytes.dropFirst(DER.read(signedBytes, at: 0)!.contentStart - 0))) != nil)
    }

    @Test func derLengthsAndIntegers() {
        #expect(DER.tlv(0x04, Data(count: 200)).prefix(3) == Data([0x04, 0x81, 200]))
        #expect(DER.integer(128) == Data([0x02, 0x02, 0x00, 0x80]))
        #expect(DER.integer(1) == Data([0x02, 0x01, 0x01]))
        #expect(DER.oid([1, 2, 840, 113549]) == Data([0x06, 0x05, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D]))
    }

    @Test func zipHoldsTheFilesInOrder() {
        let zip = ZipWriter.archive([(name: "pass.json", data: Data("{}".utf8)), (name: "manifest.json", data: Data("{}".utf8)), (name: "signature", data: Data([1, 2]))])
        #expect(ZipWriter.names(in: zip) == ["pass.json", "manifest.json", "signature"])
        #expect(ZipWriter.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
        #expect(zip.suffix(22).prefix(4) == Data([0x50, 0x4b, 0x05, 0x06]))
    }

    @Test func passJSONHasTheBarcodeAndTeam() throws {
        let info = WalletPassInfo(passTypeIdentifier: "pass.example.cards", teamIdentifier: "ABCDE12345", serialNumber: "s1",
                                  name: "Coffee Club", number: "4006381333931", codeType: .ean13)
        let json = try #require(JSONSerialization.jsonObject(with: WalletPass.passJSON(info)) as? [String: Any])
        #expect(json["passTypeIdentifier"] as? String == "pass.example.cards")
        #expect(json["teamIdentifier"] as? String == "ABCDE12345")
        let barcode = try #require((json["barcodes"] as? [[String: Any]])?.first)
        #expect(barcode["format"] as? String == "PKBarcodeFormatCode128")
        #expect(barcode["message"] as? String == "4006381333931")
        #expect(json["storeCard"] != nil)
    }

    @Test func manifestListsSHA1OfEveryFile() throws {
        let files = [(name: "pass.json", data: Data("abc".utf8))]
        let manifest = try JSONSerialization.jsonObject(with: WalletPass.manifest(for: files)) as? [String: String]
        #expect(manifest?["pass.json"] == "a9993e364706816aba3e25717850c26c9cd0d89d")
    }

    @Test func codesAcceptOnlyWhatTheyCanDraw() {
        #expect(CardCodeType.ean13.accepts("4006381333931"))
        #expect(!CardCodeType.ean13.accepts("ABC"))
        #expect(!CardCodeType.code128.accepts("Müller"))
        #expect(CardCodeType.qr.accepts("anything at all"))
        #expect(!CardCodeType.qr.accepts(""))
    }
}

@Suite("EAN13")
struct EAN13Tests {
    @Test func checkDigitsAndLength() {
        #expect(EAN13.digits("400638133393")?.last == 1)
        #expect(EAN13.digits("4006381333931")?.count == 13)
        #expect(EAN13.digits("4006381333930") == nil)
        #expect(EAN13.digits("12ab") == nil)
        #expect(EAN13.modules("4006381333931")?.count == 95)
    }

    @Test func guardsAreInPlace() throws {
        let modules = try #require(EAN13.modules("4006381333931"))
        #expect(Array(modules.prefix(3)) == [true, false, true])
        #expect(Array(modules.suffix(3)) == [true, false, true])
        #expect(Array(modules[45..<50]) == [false, true, false, true, false])
    }
}
