import Foundation
import Security

/// The key that lets this app receive the driver's sound. The installer makes a new one
/// each time and leaves the driver's copy where only root and Core Audio can read it.
enum ReceiverKey {
    private static var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "org.zen-labs.UnifyAudio.Everywhere",
            kSecAttrAccount: "receiver-key",
        ]
    }

    static func load() -> Data? {
        var result: CFTypeRef?
        let request = query.merging([kSecReturnData: true]) { $1 }
        return SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
    }

    static func save(_ key: Data) -> Bool {
        delete()
        let item = query.merging([kSecValueData: key, kSecAttrLabel: "UnifyAudio Everywhere"]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete() { SecItemDelete(query as CFDictionary) }

    /// Reads a key from the 64 hexadecimal digits that the installer prints.
    static func parse(_ text: String) -> Data? {
        let digits = text.compactMap(\.hexDigitValue)
        guard text.count == 64, digits.count == 64 else { return nil }
        return Data(stride(from: 0, to: 64, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) })
    }
}
