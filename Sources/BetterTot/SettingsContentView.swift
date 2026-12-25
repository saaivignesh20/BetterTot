import AppKit

final class SettingsContentView: NSView {
    static let size = NSSize(width: 760, height: 540)
    typealias Page = SettingsPage
    let launchAtLogin = NSSwitch()
    let spellChecking = NSSwitch()
    let smartQuotes = NSSwitch()
    let smartDashes = NSSwitch()
    let writingTools = NSSwitch()
    let encryptNotes = NSSwitch()
    let keychainUnlock = NSSwitch()
    let touchIDUnlock = NSSwitch()
    let changePasswordButton = SettingsContentView.actionButton(
        title: "Change Password…",
        symbol: "key",
        identifier: "change-password"
    )
    let shortcutButton = NSButton(title: "", target: nil, action: nil)
    let quickBarShortcutButton = NSButton(title: "", target: nil, action: nil)
    let fontFamilyButton = NSPopUpButton(frame: .zero, pullsDown: false)
    let fontSizeButton = NSPopUpButton(frame: .zero, pullsDown: false)
    let fontPreview = NSTextField(labelWithString: "Buy milk, call Sam, ship the build. 0123456789")
    let backupStatus = NSTextField(labelWithString: "Checking iCloud backup...")
    let latestBackupDate = NSTextField(labelWithString: "Never")
    let latestBackupSize = NSTextField(labelWithString: "—")
    let backupNowButton = SettingsContentView.actionButton(
        title: "Back Up Now",
        symbol: "arrow.clockwise.icloud",
        identifier: "backup-now"
    )
    let restoreBackupButton = SettingsContentView.actionButton(
        title: "Restore...",
        symbol: "clock.arrow.circlepath",
        identifier: "restore-backup"
    )
    let openICloudBackupsButton = SettingsContentView.actionButton(
        title: "Open in iCloud Drive",
        symbol: "folder",
        identifier: "open-icloud-backups"
    )
    let checkUpdatesButton = SettingsContentView.actionButton(
        title: "Check for Updates",
        symbol: "arrow.clockwise",
        identifier: "check-for-updates"
    )
    let viewUpdateButton = SettingsContentView.actionButton(
        title: "View Release",
        symbol: "safari",
        identifier: "view-update"
    )
    let updateStatus = NSTextField(
        labelWithString: "Updates are checked automatically. You can also check now."
    )
    let currentVersionLabel = NSTextField(labelWithString: "")
    let padCustomizationView = PadCustomizationView()

    var onNavigate: ((Page) -> Void)?
    var onBackUpNow: (() -> Void)?
    var onRestoreBackup: (() -> Void)?
    var onOpenICloudBackups: (() -> Void)?

    private static let rowInset: CGFloat = 14

    private let pageHost = NSView()
    private let updateProgress = NSProgressIndicator()
    private var navigationButtons: [Page: SettingsSidebarButton] = [:]
    private var pages: [Page: NSView] = [:]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ page: Page) {
        for (candidate, button) in navigationButtons {
            button.state = candidate == page ? .on : .off
        }
        for (candidate, view) in pages {
            view.isHidden = candidate != page
        }
    }

    func setBackupSummary(_ summary: BackupRepositorySummary, busy: Bool = false) {
        latestBackupDate.stringValue = summary.latestBackupDate.map {
            BackupDisplayFormatting.date($0)
        } ?? "Never"
        latestBackupSize.stringValue = summary.latestBackupSizeBytes.map {
            BackupDisplayFormatting.size($0)
        } ?? "—"

        let ready: Bool
        switch summary.health {
        case .ready:
            ready = true
            backupStatus.stringValue = summary.totalCount == 0
                ? "Ready to back up to iCloud Drive."
                : "Your latest backup is stored in iCloud Drive."
        case .unavailable(let reason):
            ready = false
            backupStatus.stringValue = reason
        case .blocked(let reason):
            ready = false
            backupStatus.stringValue = "Backup needs attention. \(reason)"
        }
        backupNowButton.isEnabled = ready && !busy
        restoreBackupButton.isEnabled = summary.totalCount > 0 && !busy
        openICloudBackupsButton.isEnabled = summary.canOpenDirectory && !busy
        backupNowButton.title = busy ? "Backing Up..." : "Back Up Now"
        backupStatus.setAccessibilityValue(backupStatus.stringValue)
    }

    func setCheckingForUpdates(_ checking: Bool) {
        checkUpdatesButton.isEnabled = !checking
        checkUpdatesButton.title = checking ? "Checking..." : "Check for Updates"
        if checking {
            updateProgress.startAnimation(nil)
        } else {
            updateProgress.stopAnimation(nil)
        }
    }

    func setViewUpdateButtonVisible(_ visible: Bool) {
        viewUpdateButton.isHidden = !visible
    }

    /// Fills the font menus and shows `font` as the current choice.
    func showEditorFont(_ font: NSFont, family: String?) {
        if fontFamilyButton.numberOfItems == 0 {
            fontFamilyButton.menu?.items = EditorFonts.menuItems()
        }
        fontFamilyButton.select(fontFamilyButton.itemArray.first {
            $0.representedObject as? String == family
        })

        let size = Int(font.pointSize.rounded())
        fontSizeButton.removeAllItems()
        for option in Set(EditorFonts.sizes + [size]).sorted() {
            fontSizeButton.addItem(withTitle: "\(option) pt")
            fontSizeButton.lastItem?.tag = option
        }
        fontSizeButton.selectItem(withTag: size)
        fontPreview.font = font
    }

    private func build() {
        let sidebar = buildSidebar()
        let divider = NSBox()
        divider.boxType = .separator
        for view in [sidebar, divider, pageHost] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            sidebar.topAnchor.constraint(equalTo: topAnchor),
            sidebar.leadingAnchor.constraint(equalTo: leadingAnchor),
            sidebar.bottomAnchor.constraint(equalTo: bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 190),
            divider.topAnchor.constraint(equalTo: topAnchor),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            pageHost.topAnchor.constraint(equalTo: topAnchor),
            pageHost.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            pageHost.trailingAnchor.constraint(equalTo: trailingAnchor),
            pageHost.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        pages = [
            .general: buildGeneralPage(),
            .pads: buildPadsPage(),
            .editor: buildEditorPage(),
            .storage: buildStoragePage(),
            .security: buildSecurityPage(),
            .updates: buildUpdatesPage(),
        ]
        for (page, view) in pages {
            view.identifier = NSUserInterfaceItemIdentifier("settings-page-\(page.identifier)")
            view.translatesAutoresizingMaskIntoConstraints = false
            pageHost.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: pageHost.topAnchor),
                view.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor),
                view.bottomAnchor.constraint(equalTo: pageHost.bottomAnchor),
            ])
        }
        show(.general)
    }

    private func buildSidebar() -> NSView {
        // The system draws this material as Liquid Glass where it supports it.
        let sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow

        let navButtons = Page.allCases.map { page in
            let button = SettingsSidebarButton(page: page)
            button.target = self
            button.action = #selector(navigationPressed(_:))
            navigationButtons[page] = button
            return button
        }
        let navigation = NSStackView(views: navButtons)
        navigation.identifier = NSUserInterfaceItemIdentifier("settings-navigation")
        navigation.orientation = .vertical
        navigation.alignment = .leading
        navigation.spacing = 2
        navigation.setAccessibilityElement(true)
        navigation.setAccessibilityRole(.radioGroup)
        navigation.setAccessibilityLabel("Settings sections")
        for button in navButtons {
            button.widthAnchor.constraint(equalTo: navigation.widthAnchor).isActive = true
        }

        navigation.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(navigation)
        NSLayoutConstraint.activate([
            navigation.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 52),
            navigation.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 10),
            navigation.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -10),
        ])
        return sidebar
    }

    private func buildGeneralPage() -> NSView {
        launchAtLogin.identifier = NSUserInterfaceItemIdentifier("launch-at-login")
        launchAtLogin.setAccessibilityLabel("Launch at login")
        for (button, identifier, label) in [
            (shortcutButton, "global-shortcut", "Global shortcut"),
            (quickBarShortcutButton, "quick-bar-shortcut", "Quick bar shortcut"),
        ] {
            button.identifier = NSUserInterfaceItemIdentifier(identifier)
            Self.applyCommandButtonStyle(to: button)
            button.setAccessibilityLabel(label)
            button.setContentHuggingPriority(.required, for: .horizontal)
        }

        return page(
            .general,
            sections: [
                section(title: "Application", rows: [
                    settingRow(
                        title: "Launch at Login",
                        detail: "Open BetterTot when you sign in.",
                        control: launchAtLogin
                    ),
                ]),
                section(title: "Keyboard", rows: [
                    settingRow(
                        title: "Global Shortcut",
                        detail: "Show or hide the scratchpad.",
                        control: shortcutButton
                    ),
                    settingRow(
                        title: "Quick Bar",
                        detail: "Ask, write a note or save a link from any app.",
                        control: quickBarShortcutButton
                    ),
                ]),
            ]
        )
    }

    private func buildEditorPage() -> NSView {
        configureSwitch(spellChecking, identifier: SettingsKeys.spellChecking, label: "Check spelling")
        configureSwitch(smartQuotes, identifier: SettingsKeys.smartQuotes, label: "Smart quotes")
        configureSwitch(smartDashes, identifier: SettingsKeys.smartDashes, label: "Smart dashes")
        configureSwitch(
            writingTools,
            identifier: SettingsKeys.writingTools,
            label: "Writing Tools and Siri"
        )

        fontFamilyButton.identifier = NSUserInterfaceItemIdentifier("editor-font-family")
        fontFamilyButton.setAccessibilityLabel("Editor font")
        fontFamilyButton.widthAnchor.constraint(equalToConstant: 220).isActive = true
        fontSizeButton.identifier = NSUserInterfaceItemIdentifier("editor-font-size")
        fontSizeButton.setAccessibilityLabel("Editor font size")
        fontPreview.identifier = NSUserInterfaceItemIdentifier("editor-font-preview")
        fontPreview.setAccessibilityLabel("Font preview")
        fontPreview.lineBreakMode = .byTruncatingTail
        fontPreview.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let preview = leadingBlock(fontPreview)
        preview.heightAnchor.constraint(equalToConstant: 56).isActive = true

        return page(
            .editor,
            sections: [
                section(title: "Typography", rows: [
                    settingRow(title: "Font", detail: "Used in every pad.", control: fontFamilyButton),
                    settingRow(title: "Size", detail: nil, control: fontSizeButton),
                    preview,
                ]),
                section(title: "Writing", rows: [
                    settingRow(
                        title: "Check Spelling",
                        detail: "Mark possible misspellings as you type.",
                        control: spellChecking
                    ),
                    settingRow(
                        title: "Smart Quotes",
                        detail: "Use typographic quotation marks.",
                        control: smartQuotes
                    ),
                    settingRow(
                        title: "Smart Dashes",
                        detail: "Use typographic dashes while writing.",
                        control: smartDashes
                    ),
                    settingRow(
                        title: "Writing Tools & Siri",
                        detail: "Use Apple Intelligence writing assistance on supported Macs.",
                        control: writingTools
                    ),
                ]),
            ]
        )
    }

    private func buildPadsPage() -> NSView {
        page(
            .pads,
            sections: [
                section(title: "Scratchpads", rows: [
                    leadingBlock(padCustomizationView, fillWidth: true),
                ]),
            ]
        )
    }

    /// The other rows only matter while encryption is on.
    func setEncryption(
        isOn: Bool,
        keychain: Bool,
        keychainAvailable: Bool,
        touchID: Bool,
        touchIDAvailable: Bool,
        busy: Bool
    ) {
        encryptNotes.state = isOn ? .on : .off
        encryptNotes.isEnabled = !busy
        keychainUnlock.state = keychain ? .on : .off
        keychainUnlock.isEnabled = isOn && !busy && (keychainAvailable || keychain)
        keychainUnlock.toolTip = keychainAvailable
            ? nil
            : "This copy of BetterTot is not signed for iCloud Keychain."
        touchIDUnlock.state = touchID ? .on : .off
        touchIDUnlock.isEnabled = isOn && !busy && (touchIDAvailable || touchID)
        changePasswordButton.isEnabled = isOn && !busy
    }

    private func buildSecurityPage() -> NSView {
        configureSwitch(encryptNotes, identifier: "encrypt-notes", label: "Encrypt notes")
        configureSwitch(
            keychainUnlock,
            identifier: "keychain-unlock",
            label: "Unlock with iCloud Keychain"
        )
        configureSwitch(touchIDUnlock, identifier: "touch-id-unlock", label: "Unlock with Touch ID")
        let warning = Self.detailLabel(
            "Keep your password safe. It cannot be recovered. If you forget it, you can only "
                + "reset BetterTot and start with empty notes."
        )
        warning.maximumNumberOfLines = 3
        warning.lineBreakMode = .byWordWrapping
        warning.preferredMaxLayoutWidth = 480
        return page(
            .security,
            sections: [
                section(title: "Encryption", rows: [
                    settingRow(
                        title: "Encrypt Notes",
                        detail: "Lock notes and new backups with a password. AES-256.",
                        control: encryptNotes
                    ),
                    settingRow(
                        title: "Unlock with iCloud Keychain",
                        detail: "Notes open by themselves and stay open when your Mac locks.",
                        control: keychainUnlock
                    ),
                    settingRow(
                        title: "Unlock with Touch ID",
                        detail: "Use your fingerprint when BetterTot asks for your password.",
                        control: touchIDUnlock
                    ),
                    settingRow(
                        title: "Password",
                        detail: "Older backups keep the password they were made with.",
                        control: changePasswordButton
                    ),
                    leadingBlock(warning),
                ]),
            ]
        )
    }

    private func buildStoragePage() -> NSView {
        backupStatus.identifier = NSUserInterfaceItemIdentifier("backup-status")
        backupStatus.textColor = .secondaryLabelColor
        backupStatus.font = .systemFont(ofSize: 11, weight: .regular)
        backupStatus.maximumNumberOfLines = 2
        backupStatus.lineBreakMode = .byWordWrapping
        backupStatus.preferredMaxLayoutWidth = 480
        latestBackupDate.identifier = NSUserInterfaceItemIdentifier("backup-latest-date")
        latestBackupSize.identifier = NSUserInterfaceItemIdentifier("backup-latest-size")
        latestBackupDate.font = .systemFont(ofSize: 11, weight: .medium)
        latestBackupSize.font = .systemFont(ofSize: 11, weight: .medium)
        let latest = NSStackView(views: [Self.detailLabel("Latest Backup"), latestBackupDate])
        latest.orientation = .horizontal
        latest.alignment = .firstBaseline
        latest.spacing = 4
        let size = NSStackView(views: [Self.detailLabel("Size"), latestBackupSize])
        size.orientation = .horizontal
        size.alignment = .firstBaseline
        size.spacing = 4
        let metadata = NSStackView(views: [latest, size])
        metadata.orientation = .horizontal
        metadata.alignment = .firstBaseline
        metadata.spacing = 16
        let statusDetails = NSStackView(views: [backupStatus, metadata])
        statusDetails.orientation = .vertical
        statusDetails.alignment = .leading
        statusDetails.spacing = 2

        backupNowButton.target = self
        backupNowButton.action = #selector(backUpNowPressed)
        restoreBackupButton.target = self
        restoreBackupButton.action = #selector(restoreBackupPressed)
        openICloudBackupsButton.target = self
        openICloudBackupsButton.action = #selector(openICloudBackupsPressed)
        let actions = NSStackView(views: [
            backupNowButton,
            restoreBackupButton,
            openICloudBackupsButton,
        ])
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 8

        return page(
            .storage,
            sections: [
                section(title: "iCloud Backup", rows: [
                    settingRow(
                        title: "Backup Status",
                        detailView: statusDetails,
                        control: nil
                    ),
                    leadingBlock(actions),
                ]),
            ]
        )
    }

    private func buildUpdatesPage() -> NSView {
        currentVersionLabel.identifier = NSUserInterfaceItemIdentifier("current-version")
        currentVersionLabel.font = .systemFont(ofSize: 13, weight: .regular)
        currentVersionLabel.textColor = .secondaryLabelColor

        updateStatus.identifier = NSUserInterfaceItemIdentifier("update-status")
        updateStatus.textColor = .secondaryLabelColor
        updateStatus.maximumNumberOfLines = 2
        updateStatus.lineBreakMode = .byWordWrapping
        updateStatus.font = .systemFont(ofSize: 11)
        updateStatus.preferredMaxLayoutWidth = 280
        updateStatus.setAccessibilityLabel("Update status")

        updateProgress.style = .spinning
        updateProgress.controlSize = .small
        updateProgress.isDisplayedWhenStopped = false

        checkUpdatesButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 146).isActive = true
        viewUpdateButton.isHidden = true
        let viewUpdateControl = viewUpdateButton
        viewUpdateControl.isHidden = true
        let actionRow = NSStackView(views: [
            updateProgress,
            viewUpdateControl,
            checkUpdatesButton,
        ])
        actionRow.orientation = .horizontal
        actionRow.alignment = .centerY
        actionRow.spacing = 10

        let icon = NSImageView(image: BetterTotAppIcon.make())
        icon.identifier = NSUserInterfaceItemIdentifier("bettertot-app-icon")
        icon.setAccessibilityLabel("BetterTot app icon")
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 62),
            icon.heightAnchor.constraint(equalToConstant: 62),
        ])

        let versionStack = NSStackView(views: [
            Self.textLabel("BetterTot", size: 20, weight: .semibold),
            currentVersionLabel,
        ])
        versionStack.orientation = .vertical
        versionStack.alignment = .leading
        versionStack.spacing = 3

        let productRow = NSStackView(views: [icon, versionStack])
        productRow.orientation = .horizontal
        productRow.alignment = .centerY
        productRow.spacing = 16

        return page(
            .updates,
            sections: [
                section(title: "Version", rows: [leadingBlock(productRow)]),
                section(title: "Software Update", rows: [
                    settingRow(
                        title: "Update Status",
                        detailView: updateStatus,
                        control: actionRow
                    ),
                ]),
            ]
        )
    }

    private func page(_ page: Page, sections: [NSView]) -> NSView {
        let header = Self.textLabel(page.title, size: 20, weight: .bold)
        header.setAccessibilityRole(.staticText)

        let stack = NSStackView(views: [header] + sections)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 20
        stack.setCustomSpacing(16, after: header)
        stack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for section in sections {
            section.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            section.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 22),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -24),
        ])
        return container
    }

    private func section(title: String, rows: [NSView]) -> NSView {
        let heading = Self.textLabel(title, size: 12, weight: .semibold)
        heading.textColor = .secondaryLabelColor
        let headingRow = NSStackView(views: [heading])
        headingRow.edgeInsets = NSEdgeInsets(top: 0, left: Self.rowInset, bottom: 0, right: 0)

        var arranged: [NSView] = []
        for (index, row) in rows.enumerated() {
            if index > 0 {
                arranged.append(horizontalSeparator())
            }
            arranged.append(row)
        }
        let rowsStack = NSStackView(views: arranged)
        let group = FillView(content: rowsStack, cornerRadius: 12)
        rowsStack.orientation = .vertical
        rowsStack.alignment = .width
        rowsStack.spacing = 0

        let stack = NSStackView(views: [headingRow, group])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        group.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    private func settingRow(title: String, detail: String?, control: NSView?) -> NSView {
        settingRow(title: title, detailView: detail.map(Self.detailLabel), control: control)
    }

    private func settingRow(title: String, detailView: NSView?, control: NSView?) -> NSView {
        let labels = NSStackView(views: [
            Self.textLabel(title, size: 13, weight: .regular),
            detailView,
        ].compactMap { $0 })
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        for view in [detailView, labels].compactMap({ $0 }) {
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let row = NSStackView(views: [labels, Self.flexibleSpacer(), control].compactMap { $0 })
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.edgeInsets = NSEdgeInsets(top: 8, left: Self.rowInset, bottom: 8, right: Self.rowInset)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        // A stack view lets tall wrapped text overlap its edge insets.
        row.heightAnchor.constraint(
            greaterThanOrEqualTo: labels.heightAnchor,
            constant: 16
        ).isActive = true
        return row
    }

    private func leadingBlock(_ content: NSView, fillWidth: Bool = false) -> NSView {
        let wrapper = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(content)
        let trailing = fillWidth
            ? content.trailingAnchor.constraint(
                equalTo: wrapper.trailingAnchor,
                constant: -Self.rowInset
            )
            : content.trailingAnchor.constraint(
                lessThanOrEqualTo: wrapper.trailingAnchor,
                constant: -Self.rowInset
            )
        // Hugs the content unless the caller gives the block a fixed height.
        let top = content.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 10)
        top.priority = .defaultHigh
        NSLayoutConstraint.activate([
            top,
            content.centerYAnchor.constraint(equalTo: wrapper.centerYAnchor),
            content.leadingAnchor.constraint(
                equalTo: wrapper.leadingAnchor,
                constant: Self.rowInset
            ),
            trailing,
        ])
        return wrapper
    }

    private func horizontalSeparator() -> NSView {
        let wrapper = NSView()
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(separator)
        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: wrapper.topAnchor),
            separator.leadingAnchor.constraint(
                equalTo: wrapper.leadingAnchor,
                constant: Self.rowInset
            ),
            separator.trailingAnchor.constraint(
                equalTo: wrapper.trailingAnchor,
                constant: -Self.rowInset
            ),
            separator.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
        ])
        return wrapper
    }

    private func configureSwitch(_ control: NSSwitch, identifier: String, label: String) {
        control.identifier = NSUserInterfaceItemIdentifier(identifier)
        control.setAccessibilityLabel(label)
    }

    private static func actionButton(
        title: String,
        symbol: String,
        identifier: String
    ) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        applyCommandButtonStyle(to: button)
        button.image = symbolImage(symbol, label: title, pointSize: 13)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.setAccessibilityLabel(title)
        return button
    }

    private static func applyCommandButtonStyle(to button: NSButton) {
        button.bezelStyle = .rounded
    }

    private static func detailLabel(_ text: String) -> NSTextField {
        let label = textLabel(text, size: 11, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    private static func textLabel(
        _ text: String,
        size: CGFloat,
        weight: NSFont.Weight
    ) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        return label
    }

    private static func symbol(_ name: String, label: String) -> NSImage {
        NSImage(
            systemSymbolName: name,
            accessibilityDescription: label
        ) ?? NSImage()
    }

    private static func symbolImage(
        _ name: String,
        label: String,
        pointSize: CGFloat
    ) -> NSImage {
        symbol(name, label: label).withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        ) ?? NSImage()
    }

    private static func flexibleSpacer() -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return spacer
    }

    @objc private func navigationPressed(_ sender: SettingsSidebarButton) {
        show(sender.page)
        window?.makeFirstResponder(sender)
        onNavigate?(sender.page)
    }

    @objc private func backUpNowPressed() { onBackUpNow?() }
    @objc private func restoreBackupPressed() { onRestoreBackup?() }
    @objc private func openICloudBackupsPressed() { onOpenICloudBackups?() }

}
