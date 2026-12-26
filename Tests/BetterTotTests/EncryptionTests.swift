import AppKit
import CryptoKit
import XCTest
@testable import BetterTot

@MainActor
final class EncryptionTests: XCTestCase {
    private var root: URL!
    private var statusItem: NSStatusItem!
    private let secret = "the launch code is heron"
    private let password = "correct horse"
    private let rounds: UInt32 = 1_000

    override func setUp() async throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("bettertot-encryption-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    }

    override func tearDown() async throws {
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        try? FileManager.default.removeItem(at: root)
    }

    func testTurningOnLeavesNoReadableNoteAndOnlyThePasswordOpensIt() async throws {
        let (store, pad) = try await encryptedStore()
        try Data(secret.utf8).write(to: recovered("before.txt"))
        try await store.turnOffEncryption(password: password)
        try await store.turnOnEncryption(password: password, touchID: false, rounds: rounds)
        await store.journal(pad, text: secret + " again", revision: 2)
        let backup = await store.createBackup(.manual)
        XCTAssertNotNil(backup)
        XCTAssertEqual(try filesContainingSecret(), [])

        let reopened = WorkspaceStore(root: root)
        let lock = await reopened.lockState()
        XCTAssertEqual(lock, .locked(touchID: false))
        await assertThrows(VaultError.damaged) { _ = try await reopened.load() }
        await assertThrows(VaultError.wrongPassword) {
            try await reopened.unlock(password: "wrong horse")
        }
        try await reopened.unlock(password: password)
        let snapshot = try await reopened.load()
        XCTAssertEqual(snapshot.texts[pad], secret + " again", "the journaled edit is recovered")
        XCTAssertEqual(try filesContainingSecret(), [])
    }

    func testCrashWhileTurningOnFinishesAtTheNextUnlock() async throws {
        let (_, pad) = try await encryptedStore()
        try Data(secret.utf8).write(to: padFile(pad))

        let reopened = WorkspaceStore(root: root)
        try await reopened.unlock(password: password)
        let snapshot = try await reopened.load()
        XCTAssertEqual(snapshot.texts[pad], secret)
        XCTAssertEqual(try filesContainingSecret(), [])
    }

    func testCrashWhileTurningOffFinishesAtTheNextUnlock() async throws {
        let (store, pad) = try await encryptedStore()
        var vault = try await XCTUnwrapAsync(await store.vault)
        vault.isTurningOff = true
        try JSONEncoder().encode(vault).write(to: root.appendingPathComponent("vault.json"))

        let reopened = WorkspaceStore(root: root)
        try await reopened.unlock(password: password)
        let lock = await WorkspaceStore(root: root).lockState()
        XCTAssertEqual(lock, .open)
        XCTAssertEqual(try String(contentsOf: padFile(pad), encoding: .utf8), secret)
        let snapshot = try await reopened.load()
        XCTAssertEqual(snapshot.texts[pad], secret)
    }

    func testMissingKeyFileNeverLoadsEncryptedNotesAsEmpty() async throws {
        let (_, pad) = try await encryptedStore()
        let before = try Data(contentsOf: padFile(pad))
        try FileManager.default.removeItem(at: root.appendingPathComponent("vault.json"))

        let reopened = WorkspaceStore(root: root)
        let lock = await reopened.lockState()
        XCTAssertEqual(lock, .damaged)
        await assertThrows(VaultError.damaged) { _ = try await reopened.load() }
        XCTAssertEqual(try Data(contentsOf: padFile(pad)), before)
    }

    func testDamagedNoteIsKeptAndDoesNotBlockTurningOff() async throws {
        let (store, pad) = try await encryptedStore()
        var data = try Data(contentsOf: padFile(pad))
        data[data.count - 1] ^= 1
        try data.write(to: padFile(pad))

        try await store.turnOffEncryption(password: password)
        let kept = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("Journal/recovered"),
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "corrupt" }
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [data])
        _ = try await WorkspaceStore(root: root).load()
    }

    func testChangingThePasswordRejectsTheOldOne() async throws {
        let (store, pad) = try await encryptedStore()
        await assertThrows(VaultError.wrongPassword) {
            try await store.changePassword(from: "wrong horse", to: "new password")
        }
        try await store.changePassword(from: password, to: "new password")

        let reopened = WorkspaceStore(root: root)
        await assertThrows(VaultError.wrongPassword) {
            try await reopened.unlock(password: password)
        }
        try await reopened.unlock(password: "new password")
        let snapshot = try await reopened.load()
        XCTAssertEqual(snapshot.texts[pad], secret)
    }

    func testEncryptedBackupRestoresOnAnotherMacWithItsPassword() async throws {
        let (store, _) = try await encryptedStore()
        let backup = try await XCTUnwrapAsync(await store.createBackup(.manual))

        let otherRoot = root.appendingPathComponent("other-mac")
        let other = WorkspaceStore(root: otherRoot)
        let snapshot = try await other.load()
        let controller = PanelController(statusItem: statusItem, store: other, snapshot: snapshot)
        var result = await controller.restoreWorkspace(from: backup)
        XCTAssertEqual(result, .needsPassword)
        result = await controller.restoreWorkspace(from: backup, password: "wrong horse")
        XCTAssertEqual(result, .needsPassword)
        XCTAssertEqual(controller.currentSourceText, "", "a wrong password changes nothing")
        result = await controller.restoreWorkspace(from: backup, password: password)
        XCTAssertEqual(result, .restored(skipped: []))
        XCTAssertEqual(controller.currentSourceText, secret)
    }

    func testEncryptedBackupIsNotTreatedAsAForeignFile() async throws {
        let (store, _) = try await encryptedStore()
        _ = await store.createBackup(.manual)
        let summary = await store.backupRepositorySummary()
        XCTAssertEqual(summary.health, .ready)
    }

    func testReplacingReadableBackupsKeepsEncryptedOnes() async throws {
        let store = WorkspaceStore(root: root)
        let pad = try await store.load().metadata.pads[0].id
        await store.commit(pad, text: secret, revision: 1)
        let readable = await store.readableBackups().count
        XCTAssertGreaterThan(readable, 0)
        try await store.turnOnEncryption(password: password, touchID: false, rounds: rounds)
        try await store.replaceReadableBackups()

        let left = await store.readableBackups()
        XCTAssertEqual(left, [])
        let counts = await store.backupCounts()
        XCTAssertEqual(counts[.manual], 1)
        XCTAssertEqual(try filesContainingSecret(), [])
    }

    func testExportIsReadable() async throws {
        let (store, _) = try await encryptedStore()
        let target = root.appendingPathComponent("export")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try await store.exportAllPads(to: target)
        XCTAssertEqual(
            try String(contentsOf: target.appendingPathComponent("Pad 1.txt"), encoding: .utf8),
            secret
        )
    }

    func testResetMovesLockedNotesAwayAndStartsEmpty() async throws {
        let (_, pad) = try await encryptedStore()
        let trash = root.deletingLastPathComponent().appendingPathComponent("trash-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: trash) }

        let locked = WorkspaceStore(root: root)
        try await locked.reset { try FileManager.default.moveItem(at: $0, to: trash) }
        let fresh = WorkspaceStore(root: root)
        let lock = await fresh.lockState()
        XCTAssertEqual(lock, .open)
        let snapshot = try await fresh.load()
        XCTAssertTrue(snapshot.texts.values.allSatisfy(\.isEmpty))

        let trashed = WorkspaceStore(root: trash)
        try await trashed.unlock(password: password)
        let old = try await trashed.load()
        XCTAssertEqual(old.texts[pad], secret, "the old password still opens the trashed notes")
    }

    // MARK: - iCloud Keychain

    func testKeychainOpensTheNotesUntilThePersonLocksThem() async throws {
        let keychain = FakeKeychain()
        let (store, pad) = try await encryptedStore(keychain)
        try await store.setKeychain(true)
        XCTAssertEqual(keychain.count, 1)
        try await store.changePassword(from: password, to: "new password")

        let reopened = WorkspaceStore(root: root, keychain: keychain.access)
        let opened = await reopened.unlockWithKeychain()
        XCTAssertTrue(opened)
        let snapshot = try await reopened.load()
        XCTAssertEqual(snapshot.texts[pad], secret)

        await reopened.lockKeychain()
        let locked = WorkspaceStore(root: root, keychain: keychain.access)
        let openedAfterLock = await locked.unlockWithKeychain()
        XCTAssertFalse(openedAfterLock)
        XCTAssertEqual(keychain.count, 1, "the key stays for the person's other Macs")
        try await locked.unlock(password: "new password")
        let openedAfterUnlock = await WorkspaceStore(root: root, keychain: keychain.access)
            .unlockWithKeychain()
        XCTAssertTrue(openedAfterUnlock, "the password ends the lock")

        try await locked.setKeychain(false)
        XCTAssertEqual(keychain.count, 0)
        let last = WorkspaceStore(root: root, keychain: keychain.access)
        let openedWhenOff = await last.unlockWithKeychain()
        XCTAssertFalse(openedWhenOff)
        try await last.unlock(password: "new password")
        XCTAssertEqual(keychain.count, 0)
    }

    func testPasswordWorksWhenTheKeychainDoesNot() async throws {
        let keychain = FakeKeychain()
        let (store, pad) = try await encryptedStore(keychain)
        keychain.isBroken = true
        await assertThrows(VaultError.keychainUnavailable) { try await store.setKeychain(true) }
        let id = await store.vault?.keychainID
        XCTAssertNil(id, "a failed change leaves the setting off")

        keychain.isBroken = false
        try await store.setKeychain(true)
        keychain.isBroken = true
        let reopened = WorkspaceStore(root: root, keychain: keychain.access)
        let opened = await reopened.unlockWithKeychain()
        XCTAssertFalse(opened)
        try await reopened.unlock(password: password)
        let snapshot = try await reopened.load()
        XCTAssertEqual(snapshot.texts[pad], secret)
    }

    func testTurningOffDeletesTheKeyAndResetKeepsItForOtherMacs() async throws {
        let keychain = FakeKeychain()
        let (store, _) = try await encryptedStore(keychain)
        try await store.turnOffEncryption(password: password)
        try await store.turnOnEncryption(
            password: password, touchID: false, keychain: true, rounds: rounds
        )
        XCTAssertEqual(keychain.count, 1)
        try await store.turnOffEncryption(password: password)
        XCTAssertEqual(keychain.count, 0)

        try await store.turnOnEncryption(
            password: password, touchID: false, keychain: true, rounds: rounds
        )
        let backup = try await XCTUnwrapAsync(await store.createBackup(.manual))
        let kept = FileManager.default.temporaryDirectory
            .appendingPathComponent("bettertot-kept-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: kept) }
        try FileManager.default.copyItem(at: backup, to: kept)
        try await store.reset { try FileManager.default.removeItem(at: $0) }

        await assertThrows(VaultError.wrongPassword) {
            _ = try await store.backupKey(for: kept, password: nil)
        }
        let other = WorkspaceStore(root: root, keychain: keychain.access(on: "new Mac"))
        let key = try await other.backupKey(for: kept, password: nil)
        XCTAssertNotNil(key)
    }

    func testBackupOpensOnAnotherMacWithTheSameKeychain() async throws {
        let keychain = FakeKeychain()
        let (store, _) = try await encryptedStore(keychain)
        try await store.setKeychain(true)
        let backup = try await XCTUnwrapAsync(await store.createBackup(.manual))

        let other = WorkspaceStore(
            root: root.appendingPathComponent("other-mac"),
            keychain: keychain.access(on: "new Mac")
        )
        let snapshot = try await other.load()
        let controller = PanelController(statusItem: statusItem, store: other, snapshot: snapshot)
        await store.lockKeychain()
        let result = await controller.restoreWorkspace(from: backup)
        XCTAssertEqual(result, .restored(skipped: []), "Lock Notes locks only its own Mac")
        XCTAssertEqual(controller.currentSourceText, secret)
    }

    func testOnlyAnUnusedWorkspaceTakesABackup() async throws {
        let (store, pad) = try await encryptedStore()
        _ = try await XCTUnwrapAsync(await store.createBackup(.manual))
        let location = BackupRepositoryLocation.available(await store.backupsDirectory)
        let newRoot = root.appendingPathComponent("new-mac")
        let new = WorkspaceStore(root: newRoot, backupRepositoryLocation: location)

        // iCloud Drive may bring the backup only after the first launch.
        _ = try await new.load()
        let backup = try await XCTUnwrapAsync(await new.backupForUnusedWorkspace())
        try FileManager.default.removeItem(
            at: backup.directory.appendingPathComponent("Pad 2.txt")
        )
        do {
            try await new.adoptBackup(backup.directory)
            XCTFail("an incomplete backup must not be used")
        } catch {}
        let stillUnused = await new.backupForUnusedWorkspace()
        XCTAssertNotNil(stillUnused, "a failed restore changes nothing")

        _ = try await XCTUnwrapAsync(await store.createBackup(.daily))
        let complete = try FileManager.default.contentsOfDirectory(
            at: location.directory.appendingPathComponent("daily"), includingPropertiesForKeys: nil
        )
        try await new.adoptBackup(XCTUnwrap(complete.first))
        let lock = await new.lockState()
        XCTAssertEqual(lock, .locked(touchID: false))
        try await new.unlock(password: password)
        let snapshot = try await new.load()
        XCTAssertEqual(snapshot.texts[pad], secret)

        let offered = await new.backupForUnusedWorkspace()
        XCTAssertNil(offered)
        let used = WorkspaceStore(
            root: root.appendingPathComponent("used"), backupRepositoryLocation: location
        )
        let usedPad = try await used.load().metadata.pads[0].id
        await used.journal(usedPad, text: "mine", revision: 1)
        let offeredToUsed = await used.backupForUnusedWorkspace()
        XCTAssertNil(offeredToUsed, "one typed word is enough to keep these notes")
    }

    /// Test builds are not signed for the keychain, like a copy built from source.
    func testUnsignedBuildsReportNoKeychain() {
        XCTAssertFalse(NotesKeychain.live.isAvailable())
        XCTAssertNil(NotesKeychain.live.read("none"))
        XCTAssertThrowsError(try NotesKeychain.live.save(.init(size: .bits256), "none"))
        NotesKeychain.live.remove("none")
    }

    func testUnlockPanelStaysAfterAWrongPassword() async throws {
        _ = try await encryptedStore()
        let store = WorkspaceStore(root: root)
        var unlocks = 0
        let panel = UnlockPanelController(
            statusItem: statusItem,
            store: store,
            lock: await store.lockState(),
            onUnlock: { unlocks += 1 },
            onReset: {}
        )
        XCTAssertTrue(panel.touchIDButton.isHidden)
        await panel.unlock { try await $0.unlock(password: "wrong horse") }
        XCTAssertEqual(unlocks, 0)
        XCTAssertEqual(panel.message.stringValue, "That password is not correct.")
        await panel.unlock { try await $0.unlock(password: "correct horse") }
        XCTAssertEqual(unlocks, 1)
    }

    func testNewPasswordIsAskedAgainUntilBothEntriesMatch() throws {
        let original = PasswordPrompt.run
        defer { PasswordPrompt.run = original }
        let entries = [("short", "short"), (password, "correct house"), (password, password)]
        var messages: [String] = []
        PasswordPrompt.run = { alert in
            let fields = (alert.accessoryView as? NSStackView)?.arrangedSubviews
                .compactMap { $0 as? NSSecureTextField } ?? []
            let entry = entries[messages.count]
            messages.append(alert.informativeText)
            fields.first?.stringValue = entry.0
            fields.last?.stringValue = entry.1
            return true
        }
        let choice = try XCTUnwrap(
            PasswordPrompt.choose(title: "Encrypt", message: "Keep it safe.", button: "Encrypt")
        )
        XCTAssertEqual(choice.password, password)
        XCTAssertEqual(messages, [
            "Keep it safe.",
            "Use at least 8 characters.\n\nKeep it safe.",
            "The two passwords are different.\n\nKeep it safe.",
        ])

        PasswordPrompt.run = { _ in false }
        XCTAssertNil(PasswordPrompt.choose(title: "", message: "", button: "OK"))
        XCTAssertNil(PasswordPrompt.ask(title: "", message: "", button: "OK"))
    }

    // MARK: - Helpers

    /// A workspace whose first pad holds the secret, with encryption on and no old backups.
    private func encryptedStore(
        _ keychain: FakeKeychain = FakeKeychain()
    ) async throws -> (WorkspaceStore, PadID) {
        let store = WorkspaceStore(root: root, keychain: keychain.access)
        let pad = try await store.load().metadata.pads[0].id
        await store.commit(pad, text: secret, revision: 1)
        try FileManager.default.removeItem(at: root.appendingPathComponent("Backups"))
        try await store.turnOnEncryption(password: password, touchID: false, rounds: rounds)
        return (store, pad)
    }

    private func padFile(_ id: PadID) -> URL {
        root.appendingPathComponent("Pads/\(id.rawValue.uuidString).txt")
    }

    private func recovered(_ name: String) -> URL {
        root.appendingPathComponent("Journal/recovered/\(name)")
    }

    private func filesContainingSecret() throws -> [String] {
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        return try (files?.allObjects as? [URL] ?? []).filter { !$0.hasDirectoryPath }.filter {
            try Data(contentsOf: $0).range(of: Data(secret.utf8)) != nil
        }.map(\.lastPathComponent)
    }

    private func XCTUnwrapAsync<T>(_ value: T?) async throws -> T { try XCTUnwrap(value) }

    private func assertThrows(
        _ expected: VaultError,
        line: UInt = #line,
        _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? VaultError, expected, line: line)
        }
    }
}

/// One person's iCloud Keychain, shared by every store that gets its `access`.
final class FakeKeychain: @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: SymmetricKey] = [:]
    private var locks: Set<String> = []
    var isBroken = false
    var count: Int { lock.withLock { keys.count } }

    var access: NotesKeychain { access(on: "first Mac") }

    func access(on mac: String) -> NotesKeychain {
        NotesKeychain(
            isAvailable: { !self.isBroken },
            read: { id in
                self.lock.withLock {
                    self.isBroken || self.locks.contains(mac + id) ? nil : self.keys[id]
                }
            },
            save: { key, id in
                if self.isBroken { throw VaultError.keychainUnavailable }
                self.lock.withLock {
                    self.keys[id] = key
                    self.locks.remove(mac + id)
                }
            },
            lock: { id in self.lock.withLock { _ = self.locks.insert(mac + id) } },
            remove: { id in self.lock.withLock { self.keys[id] = nil } }
        )
    }
}
