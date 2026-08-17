import Foundation
import Security

/// Minimal Keychain wrapper for storing a single secret string per account
/// name. Used to store the Gemini API key locally — never in source, never
/// in Info.plist, never in a plist/UserDefaults file on disk in plaintext.
enum KeychainStore {
    private static let service = "com.commandk.app.secrets"

    enum KeychainError: Error {
        case unexpectedStatus(OSStatus)
    }

    static func save(_ value: String, account: String) throws {
        let data = Data(value.utf8)

        // Remove any existing item first so this always behaves like an
        // "upsert" rather than failing with errSecDuplicateItem.
        try? delete(account: account)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            // Available as soon as the device is unlocked; doesn't sync to
            // other devices via iCloud Keychain, which is right for a
            // machine-local API key.
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    static func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}
