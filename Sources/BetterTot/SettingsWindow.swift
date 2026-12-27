import AppKit
import ServiceManagement

enum SettingsKeys {
    static let spellChecking = "spellChecking"
    static let smartQuotes = "smartQuotes"
    static let smartDashes = "smartDashes"
    static let writingTools = "writingTools"
    static let fontName = "editorFontName"
    static let fontSize = "editorFontSize"
    static let globalShortcut = "globalShortcut"
    static let quickBarShortcut = "quickBarShortcut"
    static let restoreOfferAnswered = "restoreOfferAnswered"
    // Read-only compatibility key used to migrate the pre-0.3 mirror once.
    static let legacyBackupDirectoryKey = "backupMirrorDirectory"

    static func loadShortcut(
        from defaults: UserDefaults = .standard,
        key: String = globalShortcut
    ) -> Shortcut {
        guard let data = defaults.data(forKey: key),
              let shortcut = try? JSONDecoder().decode(Shortcut.self, from: data),
              Shortcut.isValid(
                keyCode: shortcut.keyCode,
                carbonModifiers: shortcut.carbonModifiers
              ) else {
            return key == quickBarShortcut ? .defaultQuickBarShortcut : .defaultShortcut
        }
        return shortcut
    }

    static func save(
        _ shortcut: Shortcut,
        to defaults: UserDefaults = .standard,
        key: String = globalShortcut
    ) {
        if let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: key)
        }
    }

    static func save(_ font: NSFont, to defaults: UserDefaults = .standard) {
        // System font names are private and cannot be loaded again, so save none.
        defaults.set(font.fontName.hasPrefix(".") ? "" : font.fontName, forKey: fontName)
        defaults.set(Double(font.pointSize), forKey: fontSize)
    }

    static func saveLegacyBackupDirectory(
        _ directory: URL,
        to defaults: UserDefaults = .standard
    ) {
        guard directory.isFileURL, directory.path != "/" else {
            defaults.removeObject(forKey: legacyBackupDirectoryKey)
            return
        }
        defaults.set(directory.standardizedFileURL.path, forKey: legacyBackupDirectoryKey)
    }

    static func storedLegacyBackupDirectory(
        in defaults: UserDefaults = .standard
    ) -> URL? {
        guard let path = defaults.string(forKey: legacyBackupDirectoryKey),
              !path.isEmpty,
              path != "/" else {
            return nil
        }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    }

    static let defaults: [String: Any] = [
        spellChecking: true,
        smartQuotes: false,
        smartDashes: false,
        writingTools: false,
        fontName: "AmericanTypewriter",
        fontSize: 14.0,
    ]

    static var editorFont: NSFont {
        editorFont(in: .standard)
    }

    static func editorFont(in defaults: UserDefaults) -> NSFont {
        let size = defaults.double(forKey: fontSize)
        if let name = defaults.string(forKey: fontName), !name.isEmpty,
           let font = NSFont(name: name, size: size) {
            return font
        }
        return .systemFont(ofSize: size)
    }
}

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private static let contentSize = SettingsContentView.size
    private static let idleUpdateStatus =
        "Updates are checked automatically. You can also check now."

    private let store: WorkspaceStore
    private let shortcutService: GlobalShortcutService
    private let defaults: UserDefaults
    private let bundledApp: Bool
    private let launchAtLoginEnabled: @MainActor () -> Bool
    private let setLaunchAtLogin: @MainActor (Bool) throws -> Void
    private let openURL: @MainActor (URL) -> Void
    private let showError: @MainActor (String, String) -> Void
    private let checkForUpdates: @MainActor () async throws -> UpdateCheckOutcome
    private let currentVersion: String
    private let currentBuild: String
    let settingsView = SettingsContentView()

    private var quickBarShortcutService: GlobalShortcutService?
    private var recordingMonitor: Any?
    private var isRecordingQuickBar = false
    private var updateTask: Task<Void, Never>?
    private var padUpdateTask: Task<Void, Never>?
    private var backupTask: Task<Void, Never>?
    private var encryptionTask: Task<Void, Never>?
    private var backupSummary: BackupRepositorySummary?
    private var availableReleaseURL: URL?
    private var isPresented = false
    private weak var padCustomizationManager: (any PadCustomizationManaging)?
    private weak var workspaceManager: (any SettingsWorkspaceManaging)?
    var onBackupRepositoryDidChange: (@MainActor () -> Void)?
    var onEncryptionDidChange: (@MainActor (Bool) -> Void)?

    init(
        store: WorkspaceStore,
        shortcutService: GlobalShortcutService,
        defaults: UserDefaults = .standard,
        bundledApp: Bool? = nil,
        launchAtLoginEnabled: @escaping @MainActor () -> Bool = {
            SMAppService.mainApp.status == .enabled
        },
        setLaunchAtLogin: @escaping @MainActor (Bool) throws -> Void = { enabled in
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        },
        openURL: @escaping @MainActor (URL) -> Void = { _ = NSWorkspace.shared.open($0) },
        showError: @escaping @MainActor (String, String) -> Void = { message, details in
            let alert = NSAlert()
            alert.messageText = message
            alert.informativeText = details
            alert.runModal()
        },
        currentVersion: String? = nil,
        currentBuild: String? = nil,
        checkForUpdates: (@MainActor () async throws -> UpdateCheckOutcome)? = nil
    ) {
        self.store = store
        self.shortcutService = shortcutService
        self.defaults = defaults
        self.bundledApp = bundledApp ?? Self.isBundledApp
        self.launchAtLoginEnabled = launchAtLoginEnabled
        self.setLaunchAtLogin = setLaunchAtLogin
        self.openURL = openURL
        self.showError = showError
        let resolvedVersion = currentVersion ?? Self.bundleVersion
        self.currentVersion = resolvedVersion
        self.currentBuild = currentBuild ?? Self.bundleBuild

        if let checkForUpdates {
            self.checkForUpdates = checkForUpdates
        } else if let version = AppVersion(resolvedVersion) {
            let checker = GitHubUpdateChecker.live()
            self.checkForUpdates = {
                try await checker.check(currentVersion: version)
            }
        } else {
            self.checkForUpdates = {
                throw UpdateCheckError.invalidResponse
            }
        }

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.contentSize),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "BetterTot Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.contentMinSize = Self.contentSize
        window.contentMaxSize = Self.contentSize
        window.isMovableByWindowBackground = true
        super.init(window: window)
        window.delegate = self
        buildContent()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        updateTask?.cancel()
        padUpdateTask?.cancel()
        backupTask?.cancel()
        if let recordingMonitor {
            NSEvent.removeMonitor(recordingMonitor)
        }
    }

    func present() {
        isPresented = true
        endRecording()
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    func present(_ page: SettingsContentView.Page) {
        present()
        settingsView.show(page)
    }

    func connectPadCustomizationManager(_ manager: any PadCustomizationManaging) {
        padCustomizationManager = manager
        workspaceManager = manager as? any SettingsWorkspaceManaging
        settingsView.padCustomizationView.updatePads(manager.padMetadata)
        settingsView.padCustomizationView.setEditingEnabled(true)
    }

    func connectQuickBarShortcut(_ service: GlobalShortcutService) {
        quickBarShortcutService = service
        showShortcuts()
    }

    private func buildContent() {
        for (control, key) in preferenceSwitchKeys {
            control.target = self
            control.action = #selector(editorSwitchChanged(_:))
            control.identifier = NSUserInterfaceItemIdentifier(key)
        }

        settingsView.launchAtLogin.target = self
        settingsView.launchAtLogin.action = #selector(launchAtLoginChanged)
        settingsView.shortcutButton.target = self
        settingsView.shortcutButton.action = #selector(recordShortcut(_:))
        settingsView.quickBarShortcutButton.target = self
        settingsView.quickBarShortcutButton.action = #selector(recordShortcut(_:))
        for button in [settingsView.fontFamilyButton, settingsView.fontSizeButton] {
            button.target = self
            button.action = #selector(editorFontChanged)
        }
        for (control, action) in [
            (settingsView.encryptNotes, #selector(encryptNotesChanged)),
            (settingsView.keychainUnlock, #selector(keychainUnlockChanged)),
            (settingsView.touchIDUnlock, #selector(touchIDUnlockChanged)),
            (settingsView.changePasswordButton, #selector(changePasswordPressed)),
        ] as [(NSControl, Selector)] {
            control.target = self
            control.action = action
        }
        settingsView.checkUpdatesButton.target = self
        settingsView.checkUpdatesButton.action = #selector(checkForUpdatesPressed)
        settingsView.viewUpdateButton.target = self
        settingsView.viewUpdateButton.action = #selector(viewUpdatePressed)
        settingsView.onNavigate = { [weak self] _ in self?.endRecording() }
        settingsView.onBackUpNow = { [weak self] in self?.backUpNow() }
        settingsView.onRestoreBackup = { [weak self] in self?.restoreBackup() }
        settingsView.onOpenICloudBackups = { [weak self] in self?.openICloudBackups() }
        settingsView.padCustomizationView.onUpdateRequested = {
            [weak self] id, name, colorIdentifier in
            self?.updatePadAppearance(id, name: name, colorIdentifier: colorIdentifier)
        }
        window?.contentView = settingsView
        window?.setContentSize(Self.contentSize)
    }

    private var preferenceSwitchKeys: [(NSSwitch, String)] {
        [
            (settingsView.spellChecking, SettingsKeys.spellChecking),
            (settingsView.smartQuotes, SettingsKeys.smartQuotes),
            (settingsView.smartDashes, SettingsKeys.smartDashes),
            (settingsView.writingTools, SettingsKeys.writingTools),
        ]
    }

    private func refresh() {
        for (control, key) in preferenceSwitchKeys {
            control.state = defaults.bool(forKey: key) ? .on : .off
        }
        showShortcuts()

        showEditorFont()
        settingsView.currentVersionLabel.stringValue =
            "Version \(currentVersion) (\(currentBuild))"

        if bundledApp {
            settingsView.launchAtLogin.isEnabled = true
            settingsView.launchAtLogin.state = launchAtLoginEnabled() ? .on : .off
            settingsView.launchAtLogin.toolTip = nil
        } else {
            settingsView.launchAtLogin.isEnabled = false
            settingsView.launchAtLogin.toolTip =
                "Requires an app bundle — build one with scripts/bundle.sh"
        }

        if AppVersion(currentVersion) == nil {
            settingsView.checkUpdatesButton.isEnabled = false
            settingsView.updateStatus.stringValue = "Update checks require a bundled build."
        }

        if #available(macOS 15.1, *) {
            settingsView.writingTools.isEnabled = true
            settingsView.writingTools.toolTip = nil
        } else {
            settingsView.writingTools.isEnabled = false
            settingsView.writingTools.state = .off
            settingsView.writingTools.toolTip = "Requires macOS 15.1 or later"
        }

        if let padCustomizationManager {
            settingsView.padCustomizationView.updatePads(padCustomizationManager.padMetadata)
            settingsView.padCustomizationView.setEditingEnabled(padUpdateTask == nil)
        } else {
            settingsView.padCustomizationView.setEditingEnabled(false)
        }

        Task { @MainActor [weak self] in
            await self?.refreshEncryption()
            await self?.refreshBackupSummary()
        }
    }

    func refreshEncryption() async {
        let vault = await store.vault
        settingsView.setEncryption(
            isOn: vault != nil,
            keychain: vault?.keychainID != nil,
            keychainAvailable: store.keychain.isAvailable(),
            touchID: vault?.touchID != nil,
            touchIDAvailable: VaultFile.TouchIDKey.isAvailable,
            busy: encryptionTask != nil
        )
    }

    func refreshBackupSummary() async {
        let summary = await store.backupRepositorySummary()
        applyBackupSummary(summary, busy: backupTask != nil)
    }

    static var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    static var bundleVersion: String {
        Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "Development"
    }

    static var bundleBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "local"
    }

    // MARK: - Settings actions

    @objc private func editorSwitchChanged(_ sender: NSSwitch) {
        guard let key = sender.identifier?.rawValue else { return }
        defaults.set(sender.state == .on, forKey: key)
    }

    @objc private func launchAtLoginChanged() {
        do {
            try setLaunchAtLogin(settingsView.launchAtLogin.state == .on)
        } catch {
            let diagnostic = error as NSError
            NSLog(
                "BetterTot: login item change failed (%@:%ld)",
                diagnostic.domain,
                diagnostic.code
            )
            settingsView.launchAtLogin.state =
                settingsView.launchAtLogin.state == .on ? .off : .on
            showError("Could not update the login item.", error.localizedDescription)
        }
    }

    // MARK: - Shortcut recording

    @objc private func recordShortcut(_ sender: NSButton) {
        let isQuickBar = sender === settingsView.quickBarShortcutButton
        if recordingMonitor != nil {
            endRecording()
            guard isQuickBar != isRecordingQuickBar else { return }
        }
        isRecordingQuickBar = isQuickBar
        sender.title = "Type new shortcut… (⎋ cancels)"
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            guard let self, self.recordingMonitor != nil else { return event }
            guard event.window === self.window else { return event }
            self.handleShortcutEvent(event)
            return nil
        }
    }

    func handleShortcutEvent(_ event: NSEvent) {
        let modifiers = Shortcut.carbonModifiers(from: event.modifierFlags)
        if event.keyCode == 53, modifiers == 0 {
            endRecording()
            return
        }
        let candidate = Shortcut.from(event: event)
        guard Shortcut.isValid(
            keyCode: candidate.keyCode,
            carbonModifiers: candidate.carbonModifiers
        ) else {
            NSSound.beep()
            return
        }
        let service = isRecordingQuickBar ? quickBarShortcutService ?? shortcutService
            : shortcutService
        let previous = service.currentShortcut
        do {
            try service.register(candidate)
            SettingsKeys.save(
                candidate,
                to: defaults,
                key: isRecordingQuickBar ? SettingsKeys.quickBarShortcut
                    : SettingsKeys.globalShortcut
            )
            endRecording()
        } catch {
            if let previous {
                try? service.register(previous)
            }
            endRecording()
            showError("That shortcut is unavailable.", error.localizedDescription)
        }
    }

    private func endRecording() {
        if let recordingMonitor {
            NSEvent.removeMonitor(recordingMonitor)
        }
        recordingMonitor = nil
        showShortcuts()
    }

    private func showShortcuts() {
        for (button, service) in [
            (settingsView.shortcutButton, shortcutService),
            (settingsView.quickBarShortcutButton, quickBarShortcutService),
        ] as [(NSButton, GlobalShortcutService?)] {
            button.title = service?.currentShortcut?.display ?? "None — click to set"
        }
    }

    // MARK: - Font and storage

    @objc private func editorFontChanged() {
        let current = SettingsKeys.editorFont(in: defaults)
        let size = CGFloat(settingsView.fontSizeButton.selectedTag())
        let family = settingsView.fontFamilyButton.selectedItem?.representedObject as? String
        // Keep the saved face (for example a bold one) when only the size changes.
        var font: NSFont? = NSFontManager.shared.convert(current, toSize: size)
        if let family, family != currentFontFamily {
            font = EditorFonts.font(family: family, size: size)
        }
        if let font { SettingsKeys.save(font, to: defaults) }
        showEditorFont()
    }

    private var currentFontFamily: String? {
        let font = SettingsKeys.editorFont(in: defaults)
        return font.fontName.hasPrefix(".") ? EditorFonts.systemFamily : font.familyName
    }

    private func showEditorFont() {
        settingsView.showEditorFont(
            SettingsKeys.editorFont(in: defaults),
            family: currentFontFamily
        )
    }

    private func backUpNow() {
        guard backupTask == nil else { return }
        if let backupSummary {
            settingsView.setBackupSummary(backupSummary, busy: true)
        }
        backupTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { backupTask = nil }
            let created = await workspaceManager?.createSettingsBackup() ?? false
            guard !Task.isCancelled else { return }
            let summary = await store.backupRepositorySummary()
            applyBackupSummary(summary)
            guard isPresented else { return }
            if !created {
                showError(
                    "Could not back up to iCloud Drive.",
                    "Check that iCloud Drive is available, then try again."
                )
            }
        }
    }

    private func restoreBackup() {
        workspaceManager?.restoreBackupFromSettings()
    }

    // MARK: - Encryption

    @objc private func encryptNotesChanged() {
        if settingsView.encryptNotes.state == .on {
            changeEncryption(failure: "Could not finish encrypting your notes.") {
                [store] in
                let readable = await store.readableBackups().count
                let backups = readable == 1 ? "1 readable backup" : "\(readable) readable backups"
                guard let choice = PasswordPrompt.choose(
                    title: "Encrypt Your Notes",
                    message: "Your password cannot be recovered. Save it in a password manager.",
                    button: "Encrypt",
                    checkbox: readable == 0 ? nil : "Permanently delete \(backups)"
                ) else { return nil }
                return {
                    try await store.turnOnEncryption(
                        password: choice.password,
                        touchID: VaultFile.TouchIDKey.isAvailable,
                        keychain: store.keychain.isAvailable()
                    )
                    if choice.isChecked { try await store.replaceReadableBackups() }
                }
            }
        } else {
            changeEncryption(failure: "Could not turn off encryption.") { [store] in
                guard let password = PasswordPrompt.ask(
                    title: "Turn Off Encryption?",
                    message: "Your notes and new backups will be readable files again.",
                    button: "Turn Off"
                ) else { return nil }
                return { try await store.turnOffEncryption(password: password) }
            }
        }
    }

    @objc private func keychainUnlockChanged() {
        let isOn = settingsView.keychainUnlock.state == .on
        changeEncryption(failure: "Could not change iCloud Keychain.") { [store] in
            { try await store.setKeychain(isOn) }
        }
    }

    @objc private func touchIDUnlockChanged() {
        let isOn = settingsView.touchIDUnlock.state == .on
        changeEncryption(failure: "Could not change Touch ID.") { [store] in
            { try await store.setTouchID(isOn) }
        }
    }

    @objc private func changePasswordPressed() {
        changeEncryption(failure: "Could not change your password.") { [store] in
            guard let choice = PasswordPrompt.choose(
                title: "Change Password",
                message: "Older backups still need the password they were made with.",
                button: "Change",
                asksCurrent: true
            ) else { return nil }
            return { try await store.changePassword(from: choice.current, to: choice.password) }
        }
    }

    /// `prepare` asks the person and returns the change to make, or nil after Cancel.
    func changeEncryption(
        failure: String,
        prepare: @escaping @MainActor () async -> (@MainActor () async throws -> Void)?
    ) {
        guard encryptionTask == nil, let workspaceManager else {
            // The switch already moved. Show what is really saved.
            Task { await refreshEncryption() }
            return
        }
        encryptionTask = Task { @MainActor [weak self] in
            if let change = await prepare() {
                await self?.refreshEncryption()
                do {
                    try await workspaceManager.changeEncryption(change)
                } catch {
                    self?.showError(failure, error.localizedDescription)
                }
            }
            guard let self else { return }
            encryptionTask = nil
            await refreshEncryption()
            await onEncryptionDidChange?(store.vault != nil)
            await refreshBackupSummary()
        }
    }

    func waitForEncryptionChange() async {
        await encryptionTask?.value
    }

    private func openICloudBackups() {
        guard backupSummary?.canOpenDirectory == true else { return }
        openURL(store.backupsDirectory)
    }


    private func applyBackupSummary(
        _ summary: BackupRepositorySummary,
        busy: Bool = false
    ) {
        backupSummary = summary
        onBackupRepositoryDidChange?()
        if isPresented {
            settingsView.setBackupSummary(summary, busy: busy)
        }
    }

    func waitForBackupOperation() async {
        await backupTask?.value
    }

    private func updatePadAppearance(
        _ id: PadID,
        name: String?,
        colorIdentifier: String?
    ) {
        guard padUpdateTask == nil, let manager = padCustomizationManager else { return }
        settingsView.padCustomizationView.setEditingEnabled(false)
        padUpdateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if isPresented {
                    settingsView.padCustomizationView.setEditingEnabled(true)
                }
                padUpdateTask = nil
            }
            do {
                _ = try await manager.updatePadAppearance(
                    id,
                    name: name,
                    colorIdentifier: colorIdentifier
                )
                guard !Task.isCancelled else { return }
                if isPresented {
                    settingsView.padCustomizationView.updatePads(manager.padMetadata)
                }
            } catch {
                guard !Task.isCancelled else { return }
                if isPresented {
                    settingsView.padCustomizationView.updatePads(manager.padMetadata)
                    showError("Could not update the scratchpad.", error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Updates

    @objc private func checkForUpdatesPressed() {
        guard updateTask == nil else { return }
        availableReleaseURL = nil
        settingsView.setViewUpdateButtonVisible(false)
        setUpdateStatus("Checking for updates…", announce: true)
        settingsView.setCheckingForUpdates(true)

        let checkForUpdates = self.checkForUpdates
        updateTask = Task { @MainActor [weak self] in
            do {
                let outcome = try await checkForUpdates()
                guard !Task.isCancelled, let self else { return }
                self.render(outcome)
                self.finishUpdateCheck()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.setUpdateStatus(
                    "Could not check for updates. \(error.localizedDescription)",
                    announce: true
                )
                self.finishUpdateCheck()
            }
        }
    }

    private func render(_ outcome: UpdateCheckOutcome) {
        switch outcome {
        case .upToDate:
            setUpdateStatus(
                "BetterTot \(currentVersion) is up to date.",
                announce: true
            )
        case .noPublishedReleases:
            setUpdateStatus("No published updates are available.", announce: true)
        case .updateAvailable(let release):
            availableReleaseURL = release.pageURL
            setUpdateStatus(
                "Version \(release.version) is available.",
                announce: true
            )
            settingsView.setViewUpdateButtonVisible(true)
        }
    }

    private func setUpdateStatus(_ message: String, announce: Bool) {
        settingsView.updateStatus.stringValue = message
        settingsView.updateStatus.setAccessibilityValue(message)
        guard announce else { return }
        NSAccessibility.post(
            element: settingsView.updateStatus,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ]
        )
    }

    private func finishUpdateCheck() {
        settingsView.setCheckingForUpdates(false)
        updateTask = nil
    }

    @objc private func viewUpdatePressed() {
        guard let availableReleaseURL else { return }
        openURL(availableReleaseURL)
    }

    // MARK: - Window lifecycle

    func windowDidBecomeKey(_ notification: Notification) {
        guard isPresented else { return }
        Task { @MainActor [weak self] in
            await self?.refreshBackupSummary()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        endRecording()
    }

    func windowWillClose(_ notification: Notification) {
        isPresented = false
        endRecording()
        let wasCheckingForUpdates = updateTask != nil
        updateTask?.cancel()
        updateTask = nil
        settingsView.setCheckingForUpdates(false)
        if wasCheckingForUpdates {
            availableReleaseURL = nil
            settingsView.setViewUpdateButtonVisible(false)
            setUpdateStatus(Self.idleUpdateStatus, announce: false)
        }
    }
}
