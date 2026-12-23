import AppKit

/// A sidebar row: a colored icon tile and a title, like System Settings.
final class SettingsSidebarButton: NSButton {
    let page: SettingsContentView.Page

    private let titleLabel = NSTextField(labelWithString: "")
    private var isHovering = false
    private var trackingAreaReference: NSTrackingArea?

    init(page: SettingsContentView.Page) {
        self.page = page
        super.init(frame: .zero)
        title = ""
        identifier = NSUserInterfaceItemIdentifier("settings-navigation-\(page.identifier)")
        setButtonType(.toggle)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous

        let icon = SettingsIconTile(page: page, size: 22)
        addSubview(icon)

        titleLabel.stringValue = page.title
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(titleLabel)

        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(page.title)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
        ])
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool {
        state == .on
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        // The icon, label, and layer color draw the row.
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override var state: NSControl.StateValue {
        didSet { updateAppearance() }
    }

    override func keyDown(with event: NSEvent) {
        let blockedModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        guard event.modifierFlags.intersection(blockedModifiers).isEmpty else {
            super.keyDown(with: event)
            return
        }

        switch event.keyCode {
        case 123, 126:
            moveSelection(by: -1)
        case 124, 125:
            moveSelection(by: 1)
        default:
            super.keyDown(with: event)
        }
    }

    override func updateTrackingAreas() {
        if let trackingAreaReference {
            removeTrackingArea(trackingAreaReference)
        }
        let tracking = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(tracking)
        trackingAreaReference = tracking
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        updateAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func moveSelection(by offset: Int) {
        guard let stack = superview as? NSStackView else { return }
        let buttons = stack.arrangedSubviews.compactMap { $0 as? SettingsSidebarButton }
        guard let index = buttons.firstIndex(of: self) else { return }

        let button = buttons[(index + offset + buttons.count) % buttons.count]
        button.performClick(nil)
        window?.makeFirstResponder(button)
    }

    private func updateAppearance() {
        let selected = state == .on
        titleLabel.font = .systemFont(ofSize: 13, weight: selected ? .semibold : .regular)
        titleLabel.textColor = selected ? .alternateSelectedControlTextColor : .labelColor
        setAccessibilityValue(selected ? 1 : 0)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = if selected {
                NSColor.selectedContentBackgroundColor.cgColor
            } else if isHovering {
                NSColor.labelColor.withAlphaComponent(0.06).cgColor
            } else {
                nil
            }
        }
    }
}

/// A white symbol on a colored rounded square.
final class SettingsIconTile: NSView {
    private let color: NSColor

    init(page: SettingsPage, size: CGFloat) {
        color = page.color
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = size * 0.26
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(false)

        let symbol = NSImageView(image: NSImage(
            systemSymbolName: page.symbol,
            accessibilityDescription: nil
        )?.withSymbolConfiguration(.init(pointSize: size * 0.55, weight: .medium)) ?? NSImage())
        symbol.contentTintColor = .white
        symbol.translatesAutoresizingMaskIntoConstraints = false
        symbol.setAccessibilityElement(false)
        addSubview(symbol)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            symbol.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbol.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = color.cgColor
    }
}
