import AppKit
import XCTest
@testable import BetterTot

@MainActor
final class AppDelegateTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var originalMainMenu: NSMenu?
    private var delegate: AppDelegate?
    private let quickBarShortcut = ShortcutServiceSpy()
    private let keychain = FakeKeychain()

    override func setUpWithError() throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("bettertot-app-delegate-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suiteName = "BetterTot.AppDelegateTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        originalMainMenu = NSApp.mainMenu
    }

    override func tearDown() async throws {
        delegate?.panelController?.dismiss(reason: .explicitClose)
        await Task.yield()
        if let store = delegate?.store {
            _ = await store.currentMetadata()
        }
        delegate?.shortcutFailureAlert?.window.close()
        if let statusItem = delegate?.statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        delegate = nil
        NSApp.mainMenu = originalMainMenu
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }

    func testSuccessfulLaunchInstallsMainAndStatusMenus() async throws {
        let shortcut = ShortcutServiceSpy()
        delegate = makeDelegate(shortcutService: shortcut)

        delegate?.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        await delegate?.launchTask?.value

        XCTAssertTrue(defaults.bool(forKey: SettingsKeys.spellChecking))
        XCTAssertNotNil(delegate?.store)
        XCTAssertNotNil(delegate?.panelController)
        XCTAssertTrue(delegate?.shortcutService === shortcut)
        XCTAssertEqual(shortcut.registeredShortcuts, [.defaultShortcut])

        let statusItem = try XCTUnwrap(delegate?.statusItem)
        XCTAssertEqual(statusItem.button?.action, #selector(AppDelegate.statusItemClicked))
        XCTAssertTrue(statusItem.button?.target === delegate)
        let statusImage = try XCTUnwrap(statusItem.button?.image)
        XCTAssertTrue(statusImage.isTemplate)
        XCTAssertEqual(statusImage.size, NSSize(width: 18, height: 18))
        XCTAssertEqual(statusImage.accessibilityDescription, "BetterTot scratchpad")
        XCTAssertTrue(statusImage.representations.contains { $0.pixelsWide == 240 })
        let bitmap = try XCTUnwrap(
            statusImage.representations.compactMap { $0 as? NSBitmapImageRep }.first
        )
        XCTAssertEqual(bitmap.colorAt(x: 0, y: 0)?.alphaComponent, 0)
        XCTAssertGreaterThan(bitmap.colorAt(x: 120, y: 120)?.alphaComponent ?? 0, 0.9)
        let centroid = alphaCentroid(of: bitmap)
        XCTAssertEqual(centroid.x, 119.5, accuracy: 2)
        XCTAssertEqual(centroid.y, 119.5, accuracy: 2)

        let appMenu = try XCTUnwrap(NSApp.mainMenu?.items.first?.submenu)
        XCTAssertEqual(appMenu.items.map(\.title), ["Settings…", "", "Quit BetterTot"])
        XCTAssertTrue(appMenu.items[0].target === delegate)
        XCTAssertEqual(appMenu.items[0].keyEquivalent, ",")
        XCTAssertEqual(appMenu.items[2].keyEquivalent, "q")

        let editMenu = try XCTUnwrap(NSApp.mainMenu?.items.last?.submenu)
        XCTAssertEqual(editMenu.title, "Edit")
        XCTAssertEqual(
            editMenu.items.map(\.title),
            ["Undo", "Redo", "", "Cut", "Copy", "Paste", "Select All"])

        let statusMenu = try XCTUnwrap(delegate?.statusMenu)
        XCTAssertEqual(statusMenu.items.map(\.title), [
            "Import Into Current Pad…", "Export Current Pad…", "Export All Pads…", "",
            "Settings…", "", "Quit BetterTot",
        ])
        XCTAssertTrue(statusMenu.items[0].target === delegate?.panelController)
        XCTAssertTrue(statusMenu.items[4].target === delegate)
        XCTAssertTrue(statusMenu.items.last?.target === NSApp)
    }

    private func alphaCentroid(of bitmap: NSBitmapImageRep) -> NSPoint {
        var weightedX = 0.0
        var weightedY = 0.0
        var totalAlpha = 0.0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                weightedX += Double(x) * alpha
                weightedY += Double(y) * alpha
                totalAlpha += alpha
            }
        }
        return NSPoint(x: weightedX / totalAlpha, y: weightedY / totalAlpha)
    }

    func testShortcutRegistrationFailureReportsNonblockingAlertAndCompletesSetup() async throws {
        let shortcut = ShortcutServiceSpy(error: TestError.shortcutUnavailable)
        var presentedAlerts: [NSAlert] = []
        delegate = makeDelegate(
            shortcutService: shortcut,
            presentShortcutFailureAlert: { presentedAlerts.append($0) })

        delegate?.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        await delegate?.launchTask?.value

        XCTAssertEqual(shortcut.registeredShortcuts, [.defaultShortcut])
        XCTAssertNotNil(delegate?.store)
        XCTAssertNotNil(delegate?.panelController)
        XCTAssertTrue(delegate?.shortcutService === shortcut)
        let alert = try XCTUnwrap(presentedAlerts.first)
        XCTAssertTrue(delegate?.shortcutFailureAlert === alert)
        XCTAssertEqual(alert.messageText, "Global shortcut unavailable")
        XCTAssertTrue(alert.informativeText.contains("test shortcut unavailable"))
        XCTAssertFalse(alert.window.isVisible, "the injected presenter must not block or display UI")
    }

    func testStatusItemLeftClickTogglesPanelAndRightClickPresentsMenu() async throws {
        var event: NSEvent?
        var presentedItem: NSStatusItem?
        var presentedMenu: NSMenu?
        delegate = makeDelegate(
            currentEvent: { event },
            presentStatusMenu: { item in
                presentedItem = item
                presentedMenu = item.menu
            })
        delegate?.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        await delegate?.launchTask?.value

        let panel = try XCTUnwrap(delegate?.panelController?.textView.window)
        XCTAssertFalse(panel.isVisible)
        if StatusItemSession.isSupported {
            delegate?.beginStatusItemSession()
            XCTAssertTrue(panel.isVisible)
            delegate?.beginStatusItemSession()
            XCTAssertTrue(panel.isVisible, "the session of an open panel changes nothing")
            delegate?.endStatusItemSession()
        } else {
            delegate?.statusItemClicked()
            XCTAssertTrue(panel.isVisible)
            delegate?.statusItemClicked()
        }
        XCTAssertFalse(panel.isVisible)

        event = try mouseEvent(type: .rightMouseUp)
        delegate?.statusItemClicked()
        XCTAssertTrue(presentedItem === delegate?.statusItem)
        XCTAssertTrue(presentedMenu === delegate?.statusMenu)
        XCTAssertNil(delegate?.statusItem?.menu, "menu attachment must remain temporary")
        XCTAssertFalse(panel.isVisible)

        event = try mouseEvent(type: .leftMouseUp, modifiers: [.control])
        delegate?.statusItemClicked()
        XCTAssertTrue(presentedMenu === delegate?.statusMenu)
        XCTAssertFalse(panel.isVisible)

        (delegate?.shortcutService as? ShortcutServiceSpy)?.press()
        XCTAssertTrue(panel.isVisible)
    }

    func testQuickBarHasItsOwnShortcut() async throws {
        delegate = makeDelegate()
        delegate?.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        await delegate?.launchTask?.value
        XCTAssertEqual(quickBarShortcut.registeredShortcuts, [.defaultQuickBarShortcut])

        let quickBar = try XCTUnwrap(delegate?.quickBar)
        quickBarShortcut.press()
        XCTAssertTrue(quickBar.panel.isVisible)
        XCTAssertEqual(delegate?.panelController?.isVisible, false)
        quickBarShortcut.press()
        XCTAssertFalse(quickBar.panel.isVisible)
    }

    func testSettingsAreBuiltOnceAndCanBeOpenedFromPanelCallback() async {
        let settings = SettingsPresenterSpy()
        var factoryCalls = 0
        delegate = makeDelegate(makeSettingsController: { _, _ in
            factoryCalls += 1
            return settings
        })

        delegate?.openSettings(nil)
        XCTAssertEqual(factoryCalls, 0, "settings require completed application setup")

        delegate?.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        await delegate?.launchTask?.value
        delegate?.openSettings(nil)
        delegate?.panelController?.onOpenSettings?()

        XCTAssertEqual(factoryCalls, 1)
        XCTAssertEqual(settings.presentationCount, 2)
        XCTAssertTrue(delegate?.settingsController === settings)
        XCTAssertTrue(settings.padCustomizationManager === delegate?.panelController)
    }

    func testBundledReleaseChecksAutomaticallyAndAddsUpdateMenuAction() async throws {
        let checked = expectation(description: "automatic update checked")
        let releaseURL = try XCTUnwrap(
            URL(string: "https://github.com/saaivignesh20/BetterTot/releases/tag/v0.3.0")
        )
        var opened: [URL] = []
        delegate = makeDelegate(
            isBundledApp: { true },
            currentVersion: { "0.2.0" },
            automaticUpdateCheck: {
                checked.fulfill()
                return .updateAvailable(AvailableRelease(
                    version: AppVersion("0.3.0")!,
                    pageURL: releaseURL
                ))
            },
            openURL: { opened.append($0) }
        )

        delegate?.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification)
        )
        await delegate?.launchTask?.value
        await fulfillment(of: [checked], timeout: 1)
        await delegate?.automaticUpdateTask?.value

        let update = try XCTUnwrap(delegate?.statusMenu?.items.first {
            $0.title == "Update to BetterTot 0.3.0..."
        })
        let action = try XCTUnwrap(update.action)
        XCTAssertTrue(NSApp.sendAction(action, to: update.target, from: update))
        XCTAssertEqual(opened, [releaseURL])
        XCTAssertNotNil(
            AutomaticUpdateCheckState(defaults: defaults).lastSuccessfulCheckDate
        )
    }

    func testInvalidBackupRepositoryAddsPersistentAttentionMenuItem() async throws {
        let repository = root.appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        let foreign = repository.appendingPathComponent("not-bettertot.txt")
        try Data("keep me".utf8).write(to: foreign)
        delegate = makeDelegate()

        delegate?.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification)
        )
        await delegate?.launchTask?.value
        await delegate?.backupPreflightTask?.value

        XCTAssertTrue(delegate?.statusMenu?.items.contains {
            $0.title == "iCloud Backup Needs Attention..."
        } == true)
        XCTAssertEqual(try Data(contentsOf: foreign), Data("keep me".utf8))
    }

    func testSettingsRepositoryChangeRefreshesAttentionMenu() async throws {
        let settings = SettingsPresenterSpy()
        delegate = makeDelegate(makeSettingsController: { _, _ in settings })
        delegate?.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification)
        )
        await delegate?.launchTask?.value
        await delegate?.backupPreflightTask?.value
        delegate?.openSettings(nil)

        let repository = root.appendingPathComponent("Backups", isDirectory: true)
        let foreign = repository.appendingPathComponent("not-bettertot.txt")
        try Data("keep me".utf8).write(to: foreign)
        settings.signalBackupRepositoryDidChange()
        await delegate?.backupPreflightTask?.value

        XCTAssertTrue(delegate?.statusMenu?.items.contains {
            $0.title == "iCloud Backup Needs Attention..."
        } == true)

        try FileManager.default.removeItem(at: foreign)
        settings.signalBackupRepositoryDidChange()
        await delegate?.backupPreflightTask?.value

        XCTAssertFalse(delegate?.statusMenu?.items.contains {
            $0.title == "iCloud Backup Needs Attention..."
        } == true)
    }

    func testTerminationWithoutSetupIsImmediate() {
        delegate = makeDelegate()

        XCTAssertEqual(delegate?.applicationShouldTerminate(NSApp), .terminateNow)
    }

    func testTerminationFlushesThenMarksCleanAndRepliesOnce() async {
        var lifecycleEvents: [String] = []
        let replied = expectation(description: "termination reply")
        delegate = makeDelegate(
            flushPanel: { _ in
                lifecycleEvents.append("flush")
                return .committed
            },
            markCleanShutdown: { _ in lifecycleEvents.append("clean") },
            replyToTermination: { application, shouldTerminate in
                XCTAssertTrue(application === NSApp)
                XCTAssertTrue(shouldTerminate)
                lifecycleEvents.append("reply")
                replied.fulfill()
            })
        delegate?.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        await delegate?.launchTask?.value

        XCTAssertEqual(delegate?.applicationShouldTerminate(NSApp), .terminateLater)
        XCTAssertEqual(delegate?.applicationShouldTerminate(NSApp), .terminateCancel)
        await fulfillment(of: [replied], timeout: 1)

        XCTAssertEqual(lifecycleEvents, ["flush", "clean", "reply"])
    }

    func testTerminationCancelsWhenNothingCanBePersisted() async {
        var cleanMarkerCount = 0
        var replies: [Bool] = []
        let replied = expectation(description: "termination cancellation reply")
        delegate = makeDelegate(
            flushPanel: { _ in .failed },
            markCleanShutdown: { _ in cleanMarkerCount += 1 },
            replyToTermination: { _, shouldTerminate in
                replies.append(shouldTerminate)
                replied.fulfill()
            }
        )
        delegate?.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        await delegate?.launchTask?.value

        XCTAssertEqual(delegate?.applicationShouldTerminate(NSApp), .terminateLater)
        await fulfillment(of: [replied], timeout: 1)

        XCTAssertEqual(replies, [false])
        XCTAssertEqual(cleanMarkerCount, 0)
    }

    func testJournaledTerminationDoesNotWriteCleanMarker() async {
        var cleanMarkerCount = 0
        let replied = expectation(description: "recoverable termination reply")
        delegate = makeDelegate(
            flushPanel: { _ in .journaled },
            markCleanShutdown: { _ in cleanMarkerCount += 1 },
            replyToTermination: { _, shouldTerminate in
                XCTAssertTrue(shouldTerminate)
                replied.fulfill()
            }
        )
        delegate?.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        await delegate?.launchTask?.value

        XCTAssertEqual(delegate?.applicationShouldTerminate(NSApp), .terminateLater)
        await fulfillment(of: [replied], timeout: 1)

        XCTAssertEqual(cleanMarkerCount, 0)
    }

    func testLockingSavesTheEditAndOnlyUnlockingShowsTheNotesAgain() async throws {
        delegate = makeDelegate()
        let delegate = try XCTUnwrap(delegate)
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        await delegate.launchTask?.value
        await delegate.lockAndWait()
        XCTAssertNotNil(delegate.panelController, "readable notes never lock")

        let store = try XCTUnwrap(delegate.store)
        try await store.turnOnEncryption(password: "correct horse", touchID: false, rounds: 1_000)
        delegate.openSettings(nil)
        delegate.settingsController?.onEncryptionDidChange?(true)
        XCTAssertTrue(try XCTUnwrap(delegate.statusMenu).items.contains { $0.title == "Lock Notes" })
        delegate.panelController?.applyToCurrentPad("typed just before the lock", replacing: true)
        await delegate.lockForScreen()

        XCTAssertNil(delegate.panelController)
        XCTAssertNil(delegate.store)
        XCTAssertNil(delegate.settingsController)
        XCTAssertEqual(delegate.statusMenu?.items.first?.title, "Unlock Notes…")
        let unlockPanel = try XCTUnwrap(delegate.unlockPanel)
        await unlockPanel.unlock { try await $0.unlock(password: "correct horse") }
        XCTAssertNil(delegate.unlockPanel)
        XCTAssertEqual(delegate.panelController?.currentSourceText, "typed just before the lock")
    }

    func testKeychainSwitchSavesAndTheNextLaunchOpensByItself() async throws {
        let store = WorkspaceStore(root: root, keychain: keychain.access)
        _ = try await store.load()
        try await store.turnOnEncryption(password: "correct horse", touchID: false, rounds: 1_000)

        let delegate = makeDelegate()
        self.delegate = delegate
        delegate.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification)
        )
        await delegate.launchTask?.value
        let unlockPanel = try XCTUnwrap(delegate.unlockPanel)
        await unlockPanel.unlock { try await $0.unlock(password: "correct horse") }

        delegate.openSettings(nil)
        let settings = try XCTUnwrap(delegate.settingsController as? SettingsWindowController)
        defer { settings.close() }
        await settings.refreshEncryption()
        XCTAssertTrue(settings.settingsView.keychainUnlock.isEnabled)
        settings.settingsView.keychainUnlock.performClick(nil)
        await settings.waitForEncryptionChange()

        XCTAssertEqual(settings.settingsView.keychainUnlock.state, .on)
        let vaultURL = await store.vaultURL
        XCTAssertNotNil(try WorkspaceStore.readVault(at: vaultURL).keychainID)
        let restarted = WorkspaceStore(root: root, keychain: keychain.access)
        let opened = await restarted.unlockWithKeychain()
        XCTAssertTrue(opened)
    }

    func testKeychainNotesOpenAtLaunchAndLockOnlyWhenThePersonAsks() async throws {
        let original = PasswordPrompt.run
        defer { PasswordPrompt.run = original }
        let store = WorkspaceStore(root: root, keychain: keychain.access)
        _ = try await store.load()
        try await store.turnOnEncryption(
            password: "correct horse", touchID: false, keychain: true, rounds: 1_000
        )

        delegate = makeDelegate()
        let delegate = try XCTUnwrap(delegate)
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        await delegate.launchTask?.value
        XCTAssertNil(delegate.unlockPanel)
        XCTAssertNotNil(delegate.panelController)

        await delegate.lockForScreen()
        XCTAssertNotNil(delegate.panelController, "the Mac's own lock protects the notes")
        PasswordPrompt.run = { _ in false }
        await delegate.askAndLock()
        XCTAssertNotNil(delegate.panelController, "Cancel keeps the notes open")
        XCTAssertEqual(keychain.count, 1)
        PasswordPrompt.run = { _ in true }
        await delegate.askAndLock()
        XCTAssertNil(delegate.panelController)
        XCTAssertNotNil(delegate.unlockPanel)
        XCTAssertEqual(keychain.count, 1, "the key stays for the person's other Macs")
        let restarted = WorkspaceStore(root: root, keychain: keychain.access)
        let opened = await restarted.unlockWithKeychain()
        XCTAssertFalse(opened, "a restart must not open locked notes")
    }

    /// The first Mac is gone, and its notes were locked. Only iCloud is left.
    func testNewMacRestoresLockedNotesFromICloud() async throws {
        let original = PasswordPrompt.run
        defer { PasswordPrompt.run = original }
        let backups = root.appendingPathComponent("iCloud Backups", isDirectory: true)
        let lost = WorkspaceStore(
            root: root.appendingPathComponent("lost"),
            backupRepositoryLocation: .available(backups),
            keychain: keychain.access
        )
        let pad = try await lost.load().metadata.pads[0].id
        _ = try await lost.updatePadAppearance(pad, name: "Plans", colorIdentifier: nil)
        try await lost.turnOnEncryption(
            password: "correct horse", touchID: false, keychain: true, rounds: 1_000
        )
        await lost.commit(pad, text: "first", revision: 1)
        await lost.commit(pad, text: "typed just before the loss", revision: 2)
        await lost.markCleanShutdown()
        await lost.lockKeychain()
        try FileManager.default.removeItem(at: root.appendingPathComponent("lost"))

        func launch(_ mac: String, keychain: NotesKeychain) async throws -> AppDelegate {
            let delegate = makeDelegate(makeStore: {
                WorkspaceStore(
                    root: self.root.appendingPathComponent(mac),
                    backupRepositoryLocation: .available(backups),
                    keychain: keychain
                )
            })
            delegate.applicationDidFinishLaunching(
                Notification(name: NSApplication.didFinishLaunchingNotification)
            )
            await delegate.launchTask?.value
            return delegate
        }
        var questions: [String] = []
        PasswordPrompt.run = { questions.append($0.messageText); return true }

        let restored = try await launch("new", keychain: keychain.access(on: "new"))
        XCTAssertEqual(questions, ["Restore Your Notes?"], "nothing asks for a password")
        XCTAssertEqual(restored.panelController?.currentSourceText, "typed just before the loss")
        let metadata = await restored.store?.currentMetadata()
        XCTAssertEqual(metadata?.pads.first?.name, "Plans")
        let file = root.appendingPathComponent("new/Pads/\(pad.rawValue.uuidString).txt")
        XCTAssertTrue(SealedData.isSealed(try Data(contentsOf: file)), "notes stay encrypted")
        if let item = restored.statusItem { NSStatusBar.system.removeStatusItem(item) }

        // Without the key from iCloud Keychain, the password opens them.
        defaults.removeObject(forKey: SettingsKeys.restoreOfferAnswered)
        let withoutKey = try await launch("no key", keychain: FakeKeychain().access)
        XCTAssertNil(withoutKey.panelController)
        await withoutKey.unlockPanel?.unlock { try await $0.unlock(password: "correct horse") }
        XCTAssertEqual(withoutKey.panelController?.currentSourceText, "typed just before the loss")
        if let item = withoutKey.statusItem { NSStatusBar.system.removeStatusItem(item) }

        // Not Now starts empty and does not ask again.
        defaults.removeObject(forKey: SettingsKeys.restoreOfferAnswered)
        questions = []
        PasswordPrompt.run = { questions.append($0.messageText); return false }
        for _ in 1...2 {
            let empty = try await launch("declined", keychain: keychain.access(on: "declined"))
            XCTAssertEqual(empty.panelController?.currentSourceText, "")
            if let item = empty.statusItem { NSStatusBar.system.removeStatusItem(item) }
        }
        XCTAssertEqual(questions, ["Restore Your Notes?"])
    }

    func testLaunchFailureTerminatesThroughInjectedBoundaryWithoutSettingUpUI() async {
        var terminationCount = 0
        delegate = makeDelegate(
            loadStore: { _ in throw TestError.storageUnavailable },
            terminateApplication: { terminationCount += 1 })

        delegate?.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        await delegate?.launchTask?.value

        XCTAssertEqual(terminationCount, 1)
        XCTAssertNil(delegate?.statusItem)
        XCTAssertNil(delegate?.panelController)
        XCTAssertNil(delegate?.store)
    }

    private func makeDelegate(
        shortcutService: ShortcutServiceSpy = ShortcutServiceSpy(),
        makeStore: (@MainActor () -> WorkspaceStore)? = nil,
        loadStore: @escaping @MainActor (WorkspaceStore) async throws -> WorkspaceSnapshot = {
            try $0.load()
        },
        currentEvent: @escaping @MainActor () -> NSEvent? = { nil },
        presentStatusMenu: @escaping @MainActor (NSStatusItem) -> Void = { _ in },
        presentShortcutFailureAlert: @escaping @MainActor (NSAlert) -> Void = { _ in },
        isBundledApp: @escaping @MainActor () -> Bool = { false },
        currentVersion: @escaping @MainActor () -> String = { "Development" },
        automaticUpdateCheck: @escaping @MainActor () async throws -> UpdateCheckOutcome = {
            .noPublishedReleases
        },
        openURL: @escaping @MainActor (URL) -> Void = { _ in },
        makeSettingsController: @escaping @MainActor (
            WorkspaceStore,
            GlobalShortcutService
        ) -> SettingsPresenting = {
            SettingsWindowController(store: $0, shortcutService: $1)
        },
        terminateApplication: @escaping @MainActor () -> Void = {},
        flushPanel: @escaping @MainActor (PanelController) async -> FlushResult = { await $0.flushAll() },
        markCleanShutdown: @escaping @MainActor (WorkspaceStore) async -> Void = { $0.markCleanShutdown() },
        replyToTermination: @escaping @MainActor (NSApplication, Bool) -> Void = { _, _ in }
    ) -> AppDelegate {
        AppDelegate(dependencies: .init(
            defaults: defaults,
            makeStore: makeStore
                ?? { WorkspaceStore(root: self.root, keychain: self.keychain.access) },
            loadStore: loadStore,
            makeShortcutService: { callback in
                shortcutService.onPress = callback
                return shortcutService
            },
            makeQuickBarShortcutService: { callback in
                self.quickBarShortcut.onPress = callback
                return self.quickBarShortcut
            },
            scheduleMainAction: { $0() },
            makeSettingsController: makeSettingsController,
            currentEvent: currentEvent,
            presentStatusMenu: presentStatusMenu,
            presentShortcutFailureAlert: presentShortcutFailureAlert,
            isBundledApp: isBundledApp,
            currentVersion: currentVersion,
            automaticUpdateCheck: automaticUpdateCheck,
            openURL: openURL,
            terminateApplication: terminateApplication,
            flushPanel: flushPanel,
            markCleanShutdown: markCleanShutdown,
            replyToTermination: replyToTermination
        ))
    }

    private func mouseEvent(
        type: NSEvent.EventType,
        modifiers: NSEvent.ModifierFlags = []
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        ))
    }
}

private enum TestError: LocalizedError {
    case shortcutUnavailable
    case storageUnavailable

    var errorDescription: String? {
        switch self {
        case .shortcutUnavailable: "test shortcut unavailable"
        case .storageUnavailable: "test storage unavailable"
        }
    }
}

private final class ShortcutServiceSpy: GlobalShortcutService {
    private(set) var currentShortcut: Shortcut?
    private(set) var registeredShortcuts: [Shortcut] = []
    private let error: Error?
    fileprivate var onPress: (() -> Void)?

    init(error: Error? = nil) {
        self.error = error
    }

    func register(_ shortcut: Shortcut) throws {
        registeredShortcuts.append(shortcut)
        if let error { throw error }
        currentShortcut = shortcut
    }

    func unregister() {
        currentShortcut = nil
    }

    func press() {
        onPress?()
    }
}

@MainActor
private final class SettingsPresenterSpy: SettingsPresenting {
    private(set) var presentationCount = 0
    private(set) weak var padCustomizationManager: (any PadCustomizationManaging)?
    var onBackupRepositoryDidChange: (@MainActor () -> Void)?
    var onEncryptionDidChange: (@MainActor (Bool) -> Void)?

    func close() {}

    func present() {
        presentationCount += 1
    }

    func connectPadCustomizationManager(_ manager: any PadCustomizationManaging) {
        padCustomizationManager = manager
    }

    func signalBackupRepositoryDidChange() {
        onBackupRepositoryDidChange?()
    }
}
