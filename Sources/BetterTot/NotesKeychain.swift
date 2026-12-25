import CryptoKit
import Foundation
import Security

/// Keeps the notes key in iCloud Keychain, so the person's Macs open the notes without
/// asking. It needs a Developer ID signature with a provisioning profile. Other builds
/// have no access, and then the password opens the notes.
struct NotesKeychain: Sendable {
    let isAvailable: @Sendable () -> Bool
    let read: @Sendable (_ id: String) -> SymmetricKey?
    let save: @Sendable (_ key: SymmetricKey, _ id: String) throws -> Void
    let remove: @Sendable (_ id: String) -> Void

    static let live = NotesKeychain(
        isAvailable: {
            // A search cannot tell: without access it also just finds nothing.
            SecTaskCreateFromSelf(nil).flatMap {
                SecTaskCopyValueForEntitlement($0, "keychain-access-groups" as CFString, nil)
            } != nil
        },
        read: { id in
            var search = query(id)
            search[kSecReturnData] = true
            var result: CFTypeRef?
            guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data, data.count == 32 else { return nil }
            return SymmetricKey(data: data)
        },
        save: { key, id in
            var item = query(id)
            item[kSecAttrLabel] = "BetterTot notes key"
            // BetterTot can start again while the screen is locked, after an update.
            item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
            item[kSecValueData] = key.withUnsafeBytes { Data($0) }
            let status = SecItemAdd(item as CFDictionary, nil)
            // An ID belongs to one key, so an existing item is already the right one.
            guard status == errSecSuccess || status == errSecDuplicateItem else {
                throw VaultError.keychainUnavailable
            }
        },
        remove: { id in
            let status = SecItemDelete(query(id) as CFDictionary)
            if status != errSecSuccess, status != errSecItemNotFound {
                NSLog("BetterTot: notes key could not be removed from the keychain (%d)", status)
            }
        }
    )

    private static func query(_ id: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "org.bettertot.notes-key",
            kSecAttrAccount: id,
            kSecAttrSynchronizable: true,
            kSecUseDataProtectionKeychain: true,
        ]
    }
}
