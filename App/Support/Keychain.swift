import Foundation
import Security

/// Keeps a short secret on this device, out of backups and other devices.
struct Keychain {
    let account: String

    private var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Bundle.main.bundleIdentifier ?? "Lined",
            kSecAttrAccount: account,
        ]
    }

    func read() -> String? {
        var result: CFTypeRef?
        let request = query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Replaces the secret, or removes it when it is `nil`.
    func write(_ secret: String?) {
        SecItemDelete(query as CFDictionary)
        guard let secret else { return }
        let item = query.merging([
            kSecValueData: Data(secret.utf8),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        SecItemAdd(item as CFDictionary, nil)
    }
}
