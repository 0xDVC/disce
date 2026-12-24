import Foundation
import Security

/// The keys saved in Settings, one for each provider. They live in this Mac's Keychain, never in the app or a file
/// beside the books.
nonisolated enum Keychain {
    private static func item(_ provider: ModelConfig.Provider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: provider == .anthropic ? "com.neilohene.disce.anthropic" : "com.neilohene.disce.openrouter"]
    }

    static func key(_ provider: ModelConfig.Provider) -> String? {
        var query = item(provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    /// Saves `key`, or removes the saved one when it is empty. Says whether the Keychain took it.
    @discardableResult
    static func set(_ key: String, for provider: ModelConfig.Provider) -> Bool {
        SecItemDelete(item(provider) as CFDictionary)
        guard !key.isEmpty else { return true }
        var add = item(provider)
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrLabel as String] = "Disce: \(provider.name) API key"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
