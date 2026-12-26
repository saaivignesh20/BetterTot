import CryptoKit
import Foundation
import Security

/// Keeps the notes key in iCloud Keychain, so the person's Macs open the notes without
/// asking. It needs a Developer ID signature with a provisioning profile. Other builds
/// have no access, and then the password opens the notes.
struct NotesKeychain: Sendable {
    let isAvailable: @Sendable () -> Bool
    /// Returns nil while the key is locked on this Mac.
    let read: @Sendable (_ id: String) -> SymmetricKey?
    /// Also ends a lock on this Mac.
    let save: @Sendable (_ key: SymmetricKey, _ id: String) throws -> Void
    /// Stops this Mac from using the key, also after a restart. The key stays in iCloud
    /// Keychain, so losing this Mac does not cost the person their notes.
    let lock: @Sendable (_ id: String) -> Void
    /// Deletes the key on every Mac.
    let remove: @Sendable (_ id: String) -> Void

    static let live = NotesKeychain(
        isAvailable: {
            // A search cannot tell: without access it also just finds nothing.
            SecTaskCreateFromSelf(nil).flatMap {
                SecTaskCopyValueForEntitlement($0, "keychain-access-groups" as CFString, nil)
            } != nil
        },
        read: { id in
            // Any answer but "no lock" counts as locked.
            guard SecItemCopyMatching(lockQuery(id) as CFDictionary, nil)
                == errSecItemNotFound else { return nil }
            var search = query(id)
            search[kSecReturnData] = true
            var result: CFTypeRef?
            guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data, data.count == 32 else { return nil }
            return SymmetricKey(data: data)
        },
        save: { key, id in
            SecItemDelete(lockQuery(id) as CFDictionary)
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
        lock: { id in
            var item = lockQuery(id)
            item[kSecAttrLabel] = "BetterTot notes are locked on this Mac"
            item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            item[kSecValueData] = Data([1])
            let status = SecItemAdd(item as CFDictionary, nil)
            if status != errSecSuccess, status != errSecDuplicateItem {
                NSLog("BetterTot: notes key could not be locked (%d)", status)
            }
        },
        remove: { id in
            SecItemDelete(lockQuery(id) as CFDictionary)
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

    /// A keychain item and not a file, so that only BetterTot can end the lock.
    private static func lockQuery(_ id: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "org.bettertot.notes-lock",
            kSecAttrAccount: id,
            kSecAttrSynchronizable: false,
            kSecUseDataProtectionKeychain: true,
        ]
    }
}
