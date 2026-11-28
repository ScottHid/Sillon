import Foundation
import CryptoKit
import Security

/// Cookies de session YouTube, conservés dans le Keychain.
/// Servent uniquement à personnaliser l'accueil et à lire la bibliothèque du compte.
enum AuthStore {
    private static let service = "app.sillon.youtube"
    private static let account = "cookies"

    static var cookieHeader: String? {
        get {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
                  let data = item as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        set {
            let base: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
            SecItemDelete(base as CFDictionary)
            guard let value = newValue, let data = value.data(using: .utf8) else { return }
            var attributes = base
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(attributes as CFDictionary, nil)
        }
    }

    static var isSignedIn: Bool { sapisid != nil }

    private static var sapisid: String? {
        guard let header = cookieHeader else { return nil }
        for pair in header.split(separator: ";") {
            let trimmed = pair.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("__Secure-3PAPISID=") { return String(trimmed.dropFirst("__Secure-3PAPISID=".count)) }
        }
        for pair in header.split(separator: ";") {
            let trimmed = pair.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("SAPISID=") { return String(trimmed.dropFirst("SAPISID=".count)) }
        }
        return nil
    }

    /// En-têtes d'authentification pour music.youtube.com.
    static func headers(origin: String) -> [String: String] {
        guard let cookies = cookieHeader, let sid = sapisid else { return [:] }
        let timestamp = Int(Date().timeIntervalSince1970)
        let input = "\(timestamp) \(sid) \(origin)"
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return [
            "Cookie": cookies,
            "Authorization": "SAPISIDHASH \(timestamp)_\(digest)",
            "X-Goog-AuthUser": "0",
            "X-Origin": origin
        ]
    }

    static func signOut() { cookieHeader = nil }
}
