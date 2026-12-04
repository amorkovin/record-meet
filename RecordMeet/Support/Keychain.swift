import Foundation
import Security

/// API keys live in the login keychain, never in the preferences file.
enum Keychain {
    private static let service = "com.andreymorkovin.recordmeet"
    private static var cache: [String: String] = [:]
    private static let lock = NSLock()

    static func get(_ account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[account] { return cached.isEmpty ? nil : cached }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        // A refused or failed read is not remembered: the next attempt may be allowed.
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let value = (item as? Data).flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
        cache[account] = value
        return value.isEmpty ? nil : value
    }

    static func set(_ value: String, for account: String) {
        lock.lock()
        defer { lock.unlock() }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        cache[account] = trimmed
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard !trimmed.isEmpty else { return }
        var item = query
        item[kSecValueData as String] = Data(trimmed.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess { Log.write("Keychain: saving \(account) failed (\(status))") }
    }
}
