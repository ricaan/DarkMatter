import Foundation

/// Almacenamiento local sin prompts de macOS Keychain para builds locales sin firma Developer ID.
enum KeychainHelper {
    private static let prefix = "com.darkmatter.localkey."

    static func save(account: String, value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            delete(account: account)
            return false
        }
        UserDefaults.standard.set(trimmed, forKey: prefix + account)
        return true
    }

    static func load(account: String) -> String? {
        guard let str = UserDefaults.standard.string(forKey: prefix + account),
              !str.isEmpty else {
            return nil
        }
        return str
    }

    @discardableResult
    static func delete(account: String) -> Bool {
        UserDefaults.standard.removeObject(forKey: prefix + account)
        return true
    }

    static func hasKey(account: String) -> Bool {
        load(account: account) != nil
    }
}
