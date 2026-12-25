import CommonCrypto
import CryptoKit
import Foundation
import LocalAuthentication
import Security

enum VaultError: LocalizedError, Equatable {
    case wrongPassword
    case damaged
    case randomUnavailable
    case touchIDUnavailable
    case keychainUnavailable

    var errorDescription: String? {
        switch self {
        case .wrongPassword: "That password is not correct."
        case .damaged: "The encrypted data is damaged and cannot be opened."
        case .randomUnavailable: "macOS could not create a secure key. Try again."
        case .touchIDUnavailable: "Touch ID is not available. Use your password."
        case .keychainUnavailable: "The key could not be saved in iCloud Keychain."
        }
    }
}

/// One encrypted file: a marker, then AES-256-GCM data. GCM also detects changes.
/// The marker starts with a byte that no UTF-8 text can contain, so a readable
/// note is never mistaken for an encrypted one.
enum SealedData {
    private static let marker = Data([0xFF, 0x42, 0x54, 0x45, 0x4E, 0x43, 0x01])

    static func isSealed(_ data: Data) -> Bool { data.starts(with: marker) }

    static func seal(_ data: Data, with key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.seal(data, using: key, authenticating: marker)
        guard let combined = box.combined else { throw VaultError.damaged }
        return marker + combined
    }

    static func open(_ data: Data, with key: SymmetricKey) throws -> Data {
        guard isSealed(data),
              let box = try? AES.GCM.SealedBox(combined: data.dropFirst(marker.count)),
              let opened = try? AES.GCM.open(box, using: key, authenticating: marker) else {
            throw VaultError.damaged
        }
        return opened
    }
}

/// `vault.json`: the random key that encrypts the notes, itself encrypted with the
/// password. Nothing in here opens a note without the password, this Mac's Touch ID or
/// the person's iCloud Keychain.
struct VaultFile: Codable, Equatable, Sendable {
    static let fileName = "vault.json"
    static let minimumPasswordLength = 8
    static let defaultRounds: UInt32 = 1_000_000

    /// The key again, encrypted for a Secure Enclave key that only works after Touch ID.
    struct TouchIDKey: Codable, Equatable, Sendable {
        let enclaveKey: Data
        let publicKey: Data
        let wrappedKey: Data
    }

    private(set) var schemaVersion = 1
    private(set) var salt: Data
    private(set) var rounds: UInt32
    private(set) var wrappedKey: Data
    var touchID: TouchIDKey?
    /// The name of the key in iCloud Keychain, or nil when it is not kept there.
    var keychainID: String?
    /// Set before the files are decrypted, so a crash part way can finish later.
    var isTurningOff = false

    static func create(
        password: String,
        rounds: UInt32 = defaultRounds
    ) throws -> (file: VaultFile, key: SymmetricKey) {
        let key = SymmetricKey(size: .bits256)
        return (try VaultFile(password: password, key: key, rounds: rounds), key)
    }

    private init(password: String, key: SymmetricKey, rounds: UInt32) throws {
        salt = try Self.randomBytes(16)
        self.rounds = rounds
        let passwordKey = try Self.passwordKey(password, salt: salt, rounds: rounds)
        wrappedKey = try SealedData.seal(key.withUnsafeBytes { Data($0) }, with: passwordKey)
    }

    func unlock(password: String) throws -> SymmetricKey {
        let passwordKey = try Self.passwordKey(password, salt: salt, rounds: rounds)
        guard let key = try? SealedData.open(wrappedKey, with: passwordKey) else {
            throw VaultError.wrongPassword
        }
        return SymmetricKey(data: key)
    }

    /// The notes keep their key, so changing the password rewrites only this file.
    func changingPassword(to password: String, key: SymmetricKey) throws -> VaultFile {
        var changed = try VaultFile(password: password, key: key, rounds: rounds)
        changed.touchID = touchID
        changed.keychainID = keychainID
        return changed
    }

    /// The copy stored in backups. Touch ID keys only work on this Mac.
    var forBackup: VaultFile {
        var copy = self
        copy.touchID = nil
        copy.isTurningOff = false
        return copy
    }

    private static func randomBytes(_ count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else {
            throw VaultError.randomUnavailable
        }
        return Data(bytes)
    }

    private static func passwordKey(
        _ password: String,
        salt: Data,
        rounds: UInt32
    ) throws -> SymmetricKey {
        // The same accented password can be typed as different bytes.
        let password = Array(password.precomposedStringWithCanonicalMapping.utf8CString.dropLast())
        // A damaged or hostile file must not make the app work for hours.
        guard (1...10_000_000).contains(rounds) else { throw VaultError.damaged }
        var derived = [UInt8](repeating: 0, count: kCCKeySizeAES256)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            password, password.count,
            [UInt8](salt), salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
            &derived, derived.count
        )
        guard status == kCCSuccess else { throw VaultError.damaged }
        return SymmetricKey(data: derived)
    }
}

extension VaultFile.TouchIDKey {
    static var isAvailable: Bool {
        SecureEnclave.isAvailable
            && LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// Adding or removing a fingerprint in System Settings makes this key useless,
    /// so someone who adds their own finger still needs the password.
    static func create(for key: SymmetricKey) throws -> Self {
        guard isAvailable, let access = SecAccessControlCreateWithFlags(
            nil,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            [.privateKeyUsage, .biometryCurrentSet],
            nil
        ) else { throw VaultError.touchIDUnavailable }
        let enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
        let sender = P256.KeyAgreement.PrivateKey()
        let wrapping = try sender.sharedSecretFromKeyAgreement(with: enclaveKey.publicKey)
        return Self(
            enclaveKey: enclaveKey.dataRepresentation,
            publicKey: sender.publicKey.rawRepresentation,
            wrappedKey: try SealedData.seal(
                key.withUnsafeBytes { Data($0) },
                with: wrappingKey(wrapping)
            )
        )
    }

    /// Shows the Touch ID prompt and blocks until it closes. Call it off the main thread.
    func unlock() throws -> SymmetricKey {
        let context = LAContext()
        context.localizedReason = "unlock your notes"
        let enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(
            dataRepresentation: enclaveKey,
            authenticationContext: context
        )
        let sender = try P256.KeyAgreement.PublicKey(rawRepresentation: publicKey)
        let shared = try enclaveKey.sharedSecretFromKeyAgreement(with: sender)
        return SymmetricKey(data: try SealedData.open(wrappedKey, with: Self.wrappingKey(shared)))
    }

    private static func wrappingKey(_ secret: SharedSecret) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data(),
            sharedInfo: Data("org.bettertot.touch-id".utf8),
            outputByteCount: 32
        )
    }
}
