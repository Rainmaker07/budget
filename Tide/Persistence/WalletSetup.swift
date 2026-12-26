import Foundation
import Security
import TideKit

/// What adding a card to Apple Wallet needs, which only exists with a paid
/// Apple Developer account: a Pass Type ID, your Team ID, the Pass Type ID
/// certificate (.p12, with its password) and Apple's WWDR certificate. They
/// are set up in Settings ▸ Apple Wallet; the .p12 and its password stay in
/// the Keychain of this device.
///
/// Not yet run against a real certificate (there was none to test with):
/// the file format and signature are covered by unit tests only.
struct WalletSetup {
    var passTypeIdentifier: String
    var teamIdentifier: String

    private static let typeKey = SettingsKey.walletPassType
    private static let teamKey = SettingsKey.walletTeam
    private static let wwdrKey = SettingsKey.walletCertificate
    private static let service = "app.tide.wallet"

    /// nil until every piece is in place.
    static var current: WalletSetup? {
        let defaults = UserDefaults.standard
        guard let type = defaults.string(forKey: typeKey), !type.isEmpty,
              let team = defaults.string(forKey: teamKey), !team.isEmpty,
              defaults.data(forKey: wwdrKey) != nil,
              keychainData("p12") != nil, keychainData("p12password") != nil else { return nil }
        return WalletSetup(passTypeIdentifier: type, teamIdentifier: team)
    }

    static var savedPassTypeID: String { UserDefaults.standard.string(forKey: typeKey) ?? "" }
    static var savedTeamID: String { UserDefaults.standard.string(forKey: teamKey) ?? "" }
    static var hasCertificate: Bool { keychainData("p12") != nil }
    static var hasWWDR: Bool { UserDefaults.standard.data(forKey: wwdrKey) != nil }

    static func save(passTypeID: String, teamID: String) {
        UserDefaults.standard.set(passTypeID.trimmingCharacters(in: .whitespaces), forKey: typeKey)
        UserDefaults.standard.set(teamID.trimmingCharacters(in: .whitespaces), forKey: teamKey)
    }

    /// Checks the .p12 opens with this password before keeping it.
    static func importIdentity(_ p12: Data, password: String) throws {
        _ = try identity(p12: p12, password: password)
        setKeychain("p12", p12)
        setKeychain("p12password", Data(password.utf8))
    }

    static func importWWDR(_ certificate: Data) throws {
        guard SecCertificateCreateWithData(nil, certificate as CFData) != nil else { throw WalletError.badCertificate }
        UserDefaults.standard.set(certificate, forKey: wwdrKey)
    }

    static func reset() {
        for key in [typeKey, teamKey, wwdrKey] { UserDefaults.standard.removeObject(forKey: key) }
        deleteKeychain("p12")
        deleteKeychain("p12password")
    }

    enum WalletError: LocalizedError {
        case badCertificate, noIdentity, signingFailed, notSetUp

        var errorDescription: String? {
            switch self {
            case .badCertificate: "That file isn't a certificate Tides can read. Use the .cer file from Apple."
            case .noIdentity: "The .p12 file didn't open. Check its password."
            case .signingFailed: "The pass couldn't be signed with this certificate."
            case .notSetUp: "Apple Wallet isn't set up yet (Settings ▸ Apple Wallet)."
            }
        }
    }

    /// The finished, signed .pkpass for a card.
    static func makePass(_ info: WalletPassInfo) throws -> Data {
        guard let p12 = keychainData("p12"), let passwordData = keychainData("p12password"),
              let wwdr = UserDefaults.standard.data(forKey: wwdrKey) else { throw WalletError.notSetUp }
        let identity = try identity(p12: p12, password: String(decoding: passwordData, as: UTF8.self))
        var certificateRef: SecCertificate?
        var keyRef: SecKey?
        SecIdentityCopyCertificate(identity, &certificateRef)
        SecIdentityCopyPrivateKey(identity, &keyRef)
        guard let certificateRef, let keyRef else { throw WalletError.noIdentity }
        let certificate = SecCertificateCopyData(certificateRef) as Data

        let files = try WalletPass.files(info)
        let manifest = try WalletPass.manifest(for: files)
        let signature = try CMSSignature.detached(content: manifest, certificate: certificate, intermediates: [wwdr]) { bytes in
            var error: Unmanaged<CFError>?
            guard let signed = SecKeyCreateSignature(keyRef, .rsaSignatureMessagePKCS1v15SHA256, bytes as CFData, &error) as Data? else {
                throw WalletError.signingFailed
            }
            return signed
        }
        return WalletPass.bundle(files: files, manifest: manifest, signature: signature)
    }

    private static func identity(p12: Data, password: String) throws -> SecIdentity {
        var items: CFArray?
        let status = SecPKCS12Import(p12 as CFData, [kSecImportExportPassphrase as String: password] as CFDictionary, &items)
        guard status == errSecSuccess, let first = (items as? [[String: Any]])?.first,
              let identity = first[kSecImportItemIdentity as String] else { throw WalletError.noIdentity }
        return identity as! SecIdentity   // swiftlint:disable:this force_cast
    }

    // MARK: Keychain

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private static func setKeychain(_ account: String, _ data: Data) {
        deleteKeychain(account)
        var item = query(account)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    private static func keychainData(_ account: String) -> Data? {
        var item = query(account)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func deleteKeychain(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
