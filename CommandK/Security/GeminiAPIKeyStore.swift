import Foundation

/// Thin, purpose-specific wrapper around `KeychainStore` for the Gemini API
/// key, so callers never have to know the account-name string constant.
enum GeminiAPIKeyStore {
    private static let account = "gemini-api-key"

    static var current: String? {
        KeychainStore.load(account: account)
    }

    static var isConfigured: Bool {
        guard let key = current else { return false }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func save(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try KeychainStore.save(trimmed, account: account)
    }

    static func clear() throws {
        try KeychainStore.delete(account: account)
    }
}
