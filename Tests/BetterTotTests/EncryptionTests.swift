import AppKit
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
    private func encryptedStore() async throws -> (WorkspaceStore, PadID) {
        let store = WorkspaceStore(root: root)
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
