// Asks App Store Connect whether it accepts the upload key, and says why not.
// Prints only status codes and Apple's error text: never the key or the token.
import CryptoKit
import Foundation

let env = ProcessInfo.processInfo.environment
func base64url(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

do {
    let keyID = env["ASC_KEY_ID"] ?? "", issuer = env["ASC_ISSUER_ID"] ?? "", pem = env["ASC_KEY_P8"] ?? ""
    for (name, value) in [("ASC_KEY_ID", keyID), ("ASC_ISSUER_ID", issuer)]
    where value != value.trimmingCharacters(in: .whitespacesAndNewlines) {
        print("ASC check: \(name) has spaces or a line break around it")
    }
    let key = try P256.Signing.PrivateKey(pemRepresentation: pem)
    let now = Int(Date().timeIntervalSince1970)
    let header = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyID, "typ": "JWT"])
    let claims = try JSONSerialization.data(withJSONObject: ["iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"])
    let body = base64url(header) + "." + base64url(claims)
    let token = body + "." + base64url(try key.signature(for: Data(body.utf8)).rawRepresentation)
    for path in ["apps", "bundleIds", "profiles", "certificates"] {
        var request = URLRequest(url: URL(string: "https://api.appstoreconnect.apple.com/v1/\(path)?limit=1")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            var reason = error?.localizedDescription ?? ""
            if status != 200, let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let first = (json["errors"] as? [[String: Any]])?.first {
                reason = "\(first["code"] ?? ""): \(first["detail"] ?? "")"
            }
            print("ASC check: \(path) -> \(status) \(reason)")
            done.signal()
        }.resume()
        done.wait()
    }
} catch {
    print("ASC check: the key in ASC_KEY_P8 can't be read (\(error.localizedDescription))")
}
