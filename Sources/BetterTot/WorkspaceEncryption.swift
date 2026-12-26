import CryptoKit
import Foundation

enum WorkspaceLock: Equatable, Sendable {
    case open
    case locked(touchID: Bool)
    /// Encrypted notes exist, but the file that holds their key is missing or unreadable.
    case damaged
}

extension WorkspaceStore {
    var vaultURL: URL { root.appendingPathComponent(VaultFile.fileName) }

    /// Call before `load()`. A locked workspace must be unlocked first.
    func lockState() -> WorkspaceLock {
        guard key == nil else { return .open }
        if FileManager.default.fileExists(atPath: vaultURL.path) {
            guard let file = try? Self.readVault(at: vaultURL) else { return .damaged }
            return .locked(touchID: file.touchID != nil)
        }
        return files(in: padsDir).contains(where: Self.isSealedFile) ? .damaged : .open
    }

    func unlock(password: String) throws {
        let file = try Self.readVault(at: vaultURL)
        finishUnlock(file, key: try file.unlock(password: password))
    }

    func unlockWithTouchID() throws {
        let file = try Self.readVault(at: vaultURL)
        guard let touchID = file.touchID else { throw VaultError.touchIDUnavailable }
        finishUnlock(file, key: try touchID.unlock())
    }

    /// Returns false when the notes need the password or Touch ID.
    func unlockWithKeychain() -> Bool {
        guard let file = try? Self.readVault(at: vaultURL), let id = file.keychainID,
              let key = keychain.read(id) else { return false }
        finishUnlock(file, key: key)
        return true
    }

    private func finishUnlock(_ file: VaultFile, key: SymmetricKey) {
        vault = file
        self.key = key
        // Ends a lock on this Mac.
        if let id = file.keychainID { try? keychain.save(key, id) }
        do {
            // The app may have closed while encryption was being switched on or off.
            if file.isTurningOff {
                try decryptFiles()
            } else {
                try encryptFiles()
            }
        } catch {
            // Both kinds of file can be read, so this must not keep the notes locked.
            let diagnostic = error as NSError
            NSLog("BetterTot: encryption change is not finished (%@:%ld)",
                  diagnostic.domain, diagnostic.code)
        }
    }

    // MARK: - Settings

    /// Save every pad first. The password file is written before any note changes, so
    /// a crash at any point leaves files that the password can open.
    func turnOnEncryption(
        password: String,
        touchID: Bool,
        keychain usesKeychain: Bool = false,
        rounds: UInt32 = VaultFile.defaultRounds
    ) throws {
        guard key == nil else { return }
        var (file, newKey) = try VaultFile.create(password: password, rounds: rounds)
        if touchID { file.touchID = try .create(for: newKey) }
        if usesKeychain { file.keychainID = try saveInKeychain(newKey) }
        try write(file)
        key = newKey
        try encryptFiles()
    }

    func turnOffEncryption(password: String) throws {
        guard var file = vault else { return }
        _ = try file.unlock(password: password)
        file.isTurningOff = true
        try write(file)
        try decryptFiles()
    }

    func changePassword(from current: String, to new: String) throws {
        guard let file = vault else { return }
        try write(file.changingPassword(to: new, key: file.unlock(password: current)))
    }

    func setTouchID(_ enabled: Bool) throws {
        guard var file = vault, let key else { return }
        file.touchID = enabled ? try .create(for: key) : nil
        try write(file)
    }

    func setKeychain(_ enabled: Bool) throws {
        guard var file = vault, let key else { return }
        let old = file.keychainID
        file.keychainID = enabled ? try saveInKeychain(key) : nil
        try write(file)
        if let old { keychain.remove(old) }
    }

    private func saveInKeychain(_ key: SymmetricKey) throws -> String {
        let id = UUID().uuidString
        try keychain.save(key, id)
        return id
    }

    /// Call when the person locks the notes. Otherwise a restart would open them again.
    func lockKeychain() {
        if let id = vault?.keychainID { keychain.lock(id) }
    }

    /// For a forgotten password. The locked notes go to the Trash, where the password
    /// still opens them if the person remembers it. iCloud backups stay, and so does
    /// their key in iCloud Keychain, but not for use on this Mac.
    func reset(
        trash: (URL) throws -> Void = {
            try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
        }
    ) throws {
        let file = try? Self.readVault(at: vaultURL)
        try trash(root)
        if let id = file?.keychainID { keychain.lock(id) }
        vault = nil
        key = nil
    }

    // MARK: - Backups

    /// Backups made before encryption was on. Only encrypted backups have a key file.
    func readableBackups() -> [URL] {
        ([backupsDirectory] + legacyBackupDirectories).flatMap { root in
            BackupKind.allCases.flatMap {
                backupDirectories(in: root.appendingPathComponent($0.rawValue, isDirectory: true))
            }
        }.filter {
            !FileManager.default.fileExists(
                atPath: $0.appendingPathComponent(VaultFile.fileName).path
            )
        }
    }

    /// Deletes readable backups only after a new encrypted one was made and opened again.
    func replaceReadableBackups() throws {
        guard let key else { return }
        guard let backup = createBackup(.manual) else { throw CocoaError(.fileWriteUnknown) }
        _ = try Self.readVault(at: backup.appendingPathComponent(VaultFile.fileName))
        for file in files(in: backup) where file.pathExtension == "txt" {
            let data = try Data(contentsOf: file)
            if !data.isEmpty { _ = try SealedData.open(data, with: key) }
        }
        for readable in readableBackups() {
            try FileManager.default.removeItem(at: readable)
        }
    }

    /// The key for a backup, or nil when its files are readable. It may be from another
    /// Mac or from before a reset. Then iCloud Keychain may have its key, and otherwise it
    /// needs the password it was made with.
    func backupKey(for directory: URL, password: String?) throws -> SymmetricKey? {
        guard let sealed = files(in: directory).first(where: {
            $0.pathExtension == "txt" && Self.isSealedFile($0)
        }) else { return nil }
        if let key, (try? SealedData.open(Data(contentsOf: sealed), with: key)) != nil {
            return key
        }
        let file = try Self.readVault(at: directory.appendingPathComponent(VaultFile.fileName))
        if let key = file.keychainID.flatMap(keychain.read),
           (try? SealedData.open(Data(contentsOf: sealed), with: key)) != nil {
            return key
        }
        guard let password else { throw VaultError.wrongPassword }
        return try file.unlock(password: password)
    }

    // MARK: - Files

    func sealed(_ data: Data) throws -> Data {
        guard let key else { return data }
        return try SealedData.seal(data, with: key)
    }

    func opened(_ data: Data) throws -> Data {
        guard SealedData.isSealed(data) else { return data }
        guard let key else { throw VaultError.damaged }
        return try SealedData.open(data, with: key)
    }

    /// Journal entries are one line each, so encrypted ones are stored as Base64.
    func sealedJournalLine(_ json: Data) throws -> Data {
        guard key != nil else { return json }
        return try sealed(json).base64EncodedData()
    }

    func openedJournalLine(_ line: Data) -> Data? {
        if line.first == UInt8(ascii: "{") { return line }
        return Data(base64Encoded: line).flatMap { try? opened($0) }
    }

    private func encryptFiles() throws {
        for file in files(in: padsDir) + files(in: recoveredDir) {
            let data = try Data(contentsOf: file)
            guard !SealedData.isSealed(data) else { continue }
            try sealed(data).write(to: file, options: .atomic)
        }
        try rewriteJournals { try sealedJournalLine($0) }
    }

    private func decryptFiles() throws {
        for file in files(in: padsDir) + files(in: recoveredDir) {
            let data = try Data(contentsOf: file)
            guard SealedData.isSealed(data) else { continue }
            if let text = try? opened(data) {
                try text.write(to: file, options: .atomic)
            } else if file.deletingLastPathComponent().lastPathComponent == padsDir.lastPathComponent {
                // Damaged beyond repair. Keep the bytes, but let the workspace open.
                try FileManager.default.moveItem(
                    at: file,
                    to: recoveredDir.appendingPathComponent(
                        "\(file.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).corrupt"
                    )
                )
            }
        }
        try rewriteJournals { $0 }
        try FileManager.default.removeItem(at: vaultURL)
        if let id = vault?.keychainID { keychain.remove(id) }
        vault = nil
        key = nil
    }

    private func rewriteJournals(_ line: (Data) throws -> Data) throws {
        for file in files(in: journalDir) {
            var rewritten = Data()
            for entry in try Data(contentsOf: file).split(separator: 0x0A) {
                guard let json = openedJournalLine(Data(entry)) else { continue }
                rewritten += try line(json) + [0x0A]
            }
            try rewritten.write(to: file, options: .atomic)
        }
    }

    private func write(_ file: VaultFile) throws {
        try JSONEncoder().encode(file).write(to: vaultURL, options: .atomic)
        vault = file
    }

    static func readVault(at url: URL) throws -> VaultFile {
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(VaultFile.self, from: data) else {
            throw VaultError.damaged
        }
        return file
    }

    func files(in directory: URL) -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: .skipsHiddenFiles
        )) ?? []
        return contents.filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        }
    }

    private static func isSealedFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 16)).flatMap { $0 }.map(SealedData.isSealed) ?? false
    }
}
