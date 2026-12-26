import AppKit

/// Takes the place of the scratchpad while the notes are locked.
@MainActor
final class UnlockPanelController: NSObject, NSTextFieldDelegate {
    private static let size = NSSize(width: 300, height: 196)

    let passwordField = NSSecureTextField()
    let message = NSTextField(wrappingLabelWithString: "")
    let unlockButton = NSButton(title: "Unlock", target: nil, action: nil)
    let touchIDButton = NSButton(title: "Use Touch ID", target: nil, action: nil)
    let resetButton = NSButton(title: "Forgot password?", target: nil, action: nil)

    private let panel: ScratchpadPanel
    private let statusItem: NSStatusItem
    private let store: WorkspaceStore
    private let lock: WorkspaceLock
    private let confirmReset: @MainActor () -> Bool
    private let onUnlock: @MainActor () async -> Void
    private let onReset: @MainActor () async -> Void
    private var isBusy = false

    init(
        statusItem: NSStatusItem,
        store: WorkspaceStore,
        lock: WorkspaceLock,
        confirmReset: @escaping @MainActor () -> Bool = UnlockPanelController.askToReset,
        onUnlock: @escaping @MainActor () async -> Void,
        onReset: @escaping @MainActor () async -> Void
    ) {
        self.statusItem = statusItem
        self.store = store
        self.lock = lock
        self.confirmReset = confirmReset
        self.onUnlock = onUnlock
        self.onReset = onReset
        panel = ScratchpadPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onClose = { [weak self] in self?.hide() }
        panel.contentView = PanelContentView.glass(around: makeContent())
    }

    func toggle() {
        if panel.isVisible { hide() } else { show() }
    }

    func show() {
        if let origin = PanelController.origin(for: panel, under: statusItem) {
            panel.setFrameOrigin(origin)
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(passwordField)
        StatusItemSession.begin(on: statusItem)
        if lock == .locked(touchID: true) { unlockWithTouchID() }
    }

    func hide() {
        passwordField.stringValue = ""
        panel.orderOut(nil)
        StatusItemSession.end(on: statusItem)
    }

    var isVisible: Bool { panel.isVisible }

    private func makeContent() -> NSView {
        let icon = NSImageView(image: NSImage(
            systemSymbolName: "lock.fill",
            accessibilityDescription: nil
        ) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 26, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor

        let title = NSTextField(labelWithString: "BetterTot is locked")
        title.font = .systemFont(ofSize: 15, weight: .semibold)

        message.alignment = .center
        message.font = .systemFont(ofSize: 12)
        message.textColor = .secondaryLabelColor
        message.stringValue = lock == .damaged
            ? "The file that unlocks your notes is damaged. Reset BetterTot, then restore a backup."
            : "Enter your password to open your notes."

        passwordField.placeholderString = "Password"
        passwordField.controlSize = .large
        passwordField.delegate = self
        passwordField.setAccessibilityLabel("Password")

        for (button, action) in [
            (unlockButton, #selector(unlockPressed)),
            (touchIDButton, #selector(unlockWithTouchID)),
            (resetButton, #selector(resetPressed)),
        ] {
            button.target = self
            button.action = action
        }
        unlockButton.keyEquivalent = "\r"
        unlockButton.bezelStyle = .rounded
        touchIDButton.bezelStyle = .rounded
        resetButton.isBordered = false
        resetButton.contentTintColor = .secondaryLabelColor
        resetButton.font = .systemFont(ofSize: 11)

        passwordField.isHidden = lock == .damaged
        unlockButton.isHidden = lock == .damaged
        touchIDButton.isHidden = lock != .locked(touchID: true)
        if lock == .damaged { resetButton.title = "Reset BetterTot…" }

        let buttons = NSStackView(views: [touchIDButton, unlockButton])
        let stack = NSStackView(views: [icon, title, message, passwordField, buttons, resetButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.setCustomSpacing(4, after: title)
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 24, bottom: 14, right: 24)
        passwordField.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48).isActive = true
        message.widthAnchor.constraint(equalTo: passwordField.widthAnchor).isActive = true
        return stack
    }

    func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy selector: Selector
    ) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        hide()
        return true
    }

    @objc private func unlockPressed() {
        let password = passwordField.stringValue
        guard !password.isEmpty else { return }
        run { try await $0.unlock(password: password) }
    }

    @objc private func unlockWithTouchID() {
        run { try await $0.unlockWithTouchID() }
    }

    private func run(_ unlock: @escaping (WorkspaceStore) async throws -> Void) {
        Task { @MainActor in await self.unlock(unlock) }
    }

    func unlock(_ unlock: (WorkspaceStore) async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        unlockButton.isEnabled = false
        defer {
            isBusy = false
            unlockButton.isEnabled = true
        }
        do {
            try await unlock(store)
            hide()
            await onUnlock()
        } catch let error as VaultError {
            show(error.errorDescription ?? "")
        } catch {
            // Touch ID was cancelled or no longer matches. The password still works.
            show("Enter your password to open your notes.")
        }
    }

    private func show(_ text: String) {
        message.stringValue = text
        passwordField.selectText(nil)
        NSAccessibility.post(
            element: panel,
            notification: .announcementRequested,
            userInfo: [.announcement: text]
        )
    }

    @objc private func resetPressed() {
        guard !isBusy, confirmReset() else { return }
        Task { @MainActor in
            do {
                try await store.reset()
                hide()
                await onReset()
            } catch {
                show("BetterTot could not be reset. \(error.localizedDescription)")
            }
        }
    }

    static func askToReset() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Reset BetterTot?"
        alert.informativeText = "Your password cannot be recovered. A reset starts you with empty "
            + "notes and no password.\n\nYour locked notes move to the Trash. Encrypted backups stay "
            + "in iCloud Drive. On this Mac, both open only with the old password."
        alert.addButton(withTitle: "Cancel")
        let reset = alert.addButton(withTitle: "Reset")
        reset.hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }
}
