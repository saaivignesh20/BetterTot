import AppKit
import SwiftUI

enum PanelSaveState: Equatable {
    case saving
    case saved
    case recoveryPending
    case failed

    var label: String {
        switch self {
        case .saving: "Saving…"
        case .saved: "Saved"
        case .recoveryPending: "Recovery saved"
        case .failed: "Save failed"
        }
    }

    static func resolve(committed: Bool, journaled: Bool) -> PanelSaveState {
        if committed { return .saved }
        return journaled ? .recoveryPending : .failed
    }
}

final class PadDotButton: NSButton {
    let padIndex: Int
    private(set) var dotColor: NSColor
    private var dotDescription: String

    var isSelectedPad = false {
        didSet { updatePresentation() }
    }

    init(pad: PadMetadata) {
        padIndex = pad.position
        dotColor = PanelContentView.padColor(for: pad)
        dotDescription = pad.accessibilityName
        super.init(frame: .zero)

        tag = pad.position
        identifier = NSUserInterfaceItemIdentifier("pad-dot-\(pad.position + 1)")
        title = ""
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        isBordered = false
        refusesFirstResponder = true
        contentTintColor = dotColor
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 28),
            heightAnchor.constraint(equalToConstant: 28),
        ])
        updatePresentation()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        contentTintColor = dotColor
    }

    func update(with pad: PadMetadata) {
        guard pad.position == padIndex else { return }
        dotColor = PanelContentView.padColor(for: pad)
        dotDescription = pad.accessibilityName
        contentTintColor = dotColor
        updatePresentation()
    }

    private func updatePresentation() {
        let color = dotColor
        let selected = isSelectedPad
        // Drawn on demand so the color follows light and dark mode.
        let dot = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { bounds in
            color.setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 4.5, dy: 4.5)).fill()
            if selected {
                color.setStroke()
                let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1.5, dy: 1.5))
                ring.lineWidth = 1.75
                ring.stroke()
            }
            return true
        }
        dot.accessibilityDescription = dotDescription
        image = dot
        toolTip = dotDescription
        setAccessibilityLabel(dotDescription)
        setAccessibilityValue(selected ? "Selected" : "Not selected")
    }
}

final class PanelContentView: NSView {
    static let cornerRadius: CGFloat = 20

    let closeButton: NSButton
    let padButtons: [PadDotButton]
    let pinButton: NSButton
    let settingsButton: NSButton
    let bulletedListButton: NSButton
    let numberedListButton: NSButton
    let checkboxListButton: NSButton
    let askButton: NSButton
    let saveIndicatorHost = NSView()
    let saveProgressIndicator = NSProgressIndicator()
    let saveIssueImageView = NSImageView()
    private(set) var commandBar: NSView?
    private let readableFill: ReadableFillView

    var onClose: (() -> Void)?
    var onSelectPad: ((Int) -> Void)?
    var onTogglePin: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onToggleBulletedList: (() -> Void)?
    var onToggleNumberedList: (() -> Void)?
    var onToggleCheckboxList: (() -> Void)?
    var onToggleCommandBar: (() -> Void)?

    init(
        scrollView: NSScrollView,
        pads: [PadMetadata],
        selectedIndex: Int,
        canAskAI: Bool
    ) {
        closeButton = Self.toolbarButton(
            symbol: "xmark",
            label: "Close",
            identifier: "panel-close"
        )
        padButtons = pads.map { PadDotButton(pad: $0) }
        pinButton = Self.toolbarButton(
            symbol: "pin",
            label: "Pin",
            identifier: "panel-pin"
        )
        settingsButton = Self.toolbarButton(
            symbol: "gearshape",
            label: "Settings",
            identifier: "panel-settings"
        )
        bulletedListButton = Self.toolbarButton(
            symbol: "list.bullet",
            label: "Bulleted list",
            identifier: "panel-bulleted-list"
        )
        numberedListButton = Self.toolbarButton(
            symbol: "list.number",
            label: "Numbered list",
            identifier: "panel-numbered-list"
        )
        checkboxListButton = Self.toolbarButton(
            symbol: "checklist",
            label: "Checkbox list",
            identifier: "panel-checkbox-list"
        )

        askButton = PanelButton()
        askButton.identifier = NSUserInterfaceItemIdentifier("panel-command-bar")
        let askHint = NSHostingView(rootView: HStack(spacing: 6) {
            Image(systemName: canAskAI ? "sparkles" : "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
            Text(canAskAI ? "Ask AI" : "Search").font(.system(size: 11, weight: .semibold))
            Keycaps(keys: ["⌘K"])
        }.fixedSize())
        (askButton as? PanelButton)?.embed(askHint)
        askButton.toolTip = canAskAI ? "Ask AI or search" : "Search notes and commands"
        askButton.setAccessibilityLabel(canAskAI ? "Ask AI" : "Search")
        let editorArea = EdgeFadeView(content: scrollView)

        let root = NSStackView()
        readableFill = ReadableFillView(content: root)
        super.init(frame: .zero)

        closeButton.target = self
        closeButton.action = #selector(closePressed)
        pinButton.target = self
        pinButton.action = #selector(pinPressed)
        settingsButton.target = self
        settingsButton.action = #selector(settingsPressed)
        bulletedListButton.target = self
        bulletedListButton.action = #selector(bulletedListPressed)
        numberedListButton.target = self
        numberedListButton.action = #selector(numberedListPressed)
        checkboxListButton.target = self
        checkboxListButton.action = #selector(checkboxListPressed)
        askButton.target = self
        askButton.action = #selector(commandBarPressed)
        for button in padButtons {
            button.target = self
            button.action = #selector(padPressed(_:))
        }

        saveIndicatorHost.identifier = NSUserInterfaceItemIdentifier("panel-save-status")
        saveIndicatorHost.translatesAutoresizingMaskIntoConstraints = false
        saveIndicatorHost.setAccessibilityLabel("Local save status")

        saveProgressIndicator.identifier = NSUserInterfaceItemIdentifier("panel-save-spinner")
        saveProgressIndicator.style = .spinning
        saveProgressIndicator.controlSize = .small
        saveProgressIndicator.isIndeterminate = true
        saveProgressIndicator.isDisplayedWhenStopped = false
        saveProgressIndicator.translatesAutoresizingMaskIntoConstraints = false
        saveIndicatorHost.addSubview(saveProgressIndicator)

        saveIssueImageView.identifier = NSUserInterfaceItemIdentifier("panel-save-issue")
        saveIssueImageView.imageScaling = .scaleProportionallyDown
        saveIssueImageView.translatesAutoresizingMaskIntoConstraints = false
        saveIndicatorHost.addSubview(saveIssueImageView)

        NSLayoutConstraint.activate([
            saveIndicatorHost.widthAnchor.constraint(equalToConstant: 16),
            saveIndicatorHost.heightAnchor.constraint(equalToConstant: 16),
            saveProgressIndicator.centerXAnchor.constraint(
                equalTo: saveIndicatorHost.centerXAnchor
            ),
            saveProgressIndicator.centerYAnchor.constraint(
                equalTo: saveIndicatorHost.centerYAnchor
            ),
            saveProgressIndicator.widthAnchor.constraint(equalToConstant: 14),
            saveProgressIndicator.heightAnchor.constraint(equalToConstant: 14),
            saveIssueImageView.centerXAnchor.constraint(equalTo: saveIndicatorHost.centerXAnchor),
            saveIssueImageView.centerYAnchor.constraint(equalTo: saveIndicatorHost.centerYAnchor),
            saveIssueImageView.widthAnchor.constraint(equalToConstant: 14),
            saveIssueImageView.heightAnchor.constraint(equalToConstant: 14),
        ])

        let padStack = NSStackView(views: padButtons)
        padStack.orientation = .horizontal
        padStack.alignment = .centerY
        padStack.spacing = 0
        padStack.setAccessibilityLabel("Scratchpads")

        let leftSpacer = Self.flexibleSpacer()
        let rightSpacer = Self.flexibleSpacer()
        let header = NSStackView(views: [
            closeButton,
            leftSpacer,
            padStack,
            rightSpacer,
            pinButton,
        ])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6
        header.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 0, right: 8)
        header.identifier = NSUserInterfaceItemIdentifier("panel-header")
        header.setAccessibilityLabel("Panel controls")

        let footerSpacer = Self.flexibleSpacer()
        let footer = NSStackView(views: [
            askButton,
            saveIndicatorHost,
            footerSpacer,
            bulletedListButton,
            numberedListButton,
            checkboxListButton,
            settingsButton,
        ])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 0
        footer.setCustomSpacing(6, after: askButton)
        footer.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        footer.identifier = NSUserInterfaceItemIdentifier("panel-footer")
        let footerLine = NSHostingView(rootView: Hairline())
        let footerFill = NSHostingView(rootView: FooterFill())
        footerFill.frame = footer.bounds
        footerFill.autoresizingMask = [.width, .height]
        footer.addSubview(footerFill, positioned: .below, relativeTo: nil)
        root.setViews(
            [header, editorArea, footerLine, footer],
            in: .top
        )
        root.orientation = .vertical
        root.alignment = .width
        root.spacing = 0
        root.identifier = NSUserInterfaceItemIdentifier("panel-root")

        // Without this clip, the glass draws a shadow into the window's square corners
        // and the window shadow follows that square.
        wantsLayer = true
        layer?.cornerRadius = Self.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        // The note sits on top of the glass, not in its `contentView`, where the glass
        // adds a soft glow around every letter.
        for layer in [Self.makeSurface(), readableFill] {
            layer.frame = bounds
            layer.autoresizingMask = [.width, .height]
            addSubview(layer)
        }
        NSLayoutConstraint.activate([
            header.heightAnchor.constraint(equalToConstant: 44),
            footer.heightAnchor.constraint(equalToConstant: 40),
            footerLine.widthAnchor.constraint(equalTo: root.widthAnchor),
            leftSpacer.widthAnchor.constraint(equalTo: rightSpacer.widthAnchor),
        ])

        updateSelection(index: selectedIndex)
        updatePinned(false)
        updateSaveState(.saved)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func showCommandBar(_ model: CommandBarModel) {
        // The answer's height depends on its width, so the box needs a definite one.
        let inset: CGFloat = 6
        let bar = NSHostingView(
            rootView: CommandBar(model: model).frame(width: bounds.width - 2 * inset)
        )
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        NSLayoutConstraint.activate([
            bar.centerXAnchor.constraint(equalTo: centerXAnchor),
            // Covers the footer row, so an empty box hides none of the note.
            bar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
        ])
        commandBar = bar
        // Builds the search field now, so the next key goes to it and not to the note.
        bar.layoutSubtreeIfNeeded()
    }

    func hideCommandBar() {
        commandBar?.removeFromSuperview()
        commandBar = nil
    }

    func updateSelection(index: Int) {
        for button in padButtons {
            button.isSelectedPad = button.padIndex == index
        }
        updateTint()
    }

    func updatePads(_ pads: [PadMetadata]) {
        let padsByPosition = Dictionary(uniqueKeysWithValues: pads.map { ($0.position, $0) })
        for button in padButtons {
            if let pad = padsByPosition[button.padIndex] {
                button.update(with: pad)
            }
        }
        updateTint()
    }

    func updatePinned(_ pinned: Bool) {
        let label = pinned ? "Unpin" : "Pin"
        let symbol = pinned ? "pin.fill" : "pin"
        pinButton.image = Self.symbolImage(symbol, label: "\(label) panel")
        pinButton.toolTip = label
        pinButton.setAccessibilityLabel("\(label) panel")
        pinButton.setAccessibilityValue(pinned ? "Pinned" : "Not pinned")
    }

    func updateSaveState(_ state: PanelSaveState) {
        saveProgressIndicator.stopAnimation(nil)
        saveProgressIndicator.isHidden = true
        saveIssueImageView.isHidden = true
        saveIndicatorHost.toolTip = state.label
        saveIndicatorHost.setAccessibilityValue(state.label)

        switch state {
        case .saving:
            saveProgressIndicator.isHidden = false
            saveProgressIndicator.startAnimation(nil)
        case .saved:
            break
        case .recoveryPending, .failed:
            let description = state == .failed ? "Save failed" : "Recovery saved"
            saveIssueImageView.image = Self.symbolImage(
                "exclamationmark.triangle.fill",
                label: description,
                pointSize: 13
            )
            saveIssueImageView.contentTintColor = state == .failed
                ? .systemRed
                : .systemOrange
            saveIssueImageView.isHidden = false
        }
    }

    @objc private func closePressed() {
        onClose?()
    }

    @objc private func padPressed(_ sender: PadDotButton) {
        onSelectPad?(sender.padIndex)
    }

    @objc private func pinPressed() {
        onTogglePin?()
    }

    @objc private func settingsPressed() {
        onOpenSettings?()
    }

    @objc private func bulletedListPressed() {
        onToggleBulletedList?()
    }

    @objc private func numberedListPressed() {
        onToggleNumberedList?()
    }

    @objc private func checkboxListPressed() {
        onToggleCheckboxList?()
    }

    @objc private func commandBarPressed() {
        onToggleCommandBar?()
    }

    private static func toolbarButton(
        symbol: String,
        label: String,
        identifier: String
    ) -> NSButton {
        let image = symbolImage(symbol, label: label)
        let button = PanelButton()
        button.image = image
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 28),
            button.heightAnchor.constraint(equalToConstant: 28),
        ])
        return button
    }

    private static func symbolImage(
        _ symbol: String,
        label: String,
        pointSize: CGFloat = 14
    ) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(
            pointSize: pointSize,
            weight: .medium
        )
        return NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: label
        )?.withSymbolConfiguration(configuration) ?? NSImage()
    }

    private static func flexibleSpacer() -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return spacer
    }

    /// Liquid Glass on macOS 26 and later, the popover material before that.
    private static func makeSurface() -> NSView {
        #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                let glass = NSGlassEffectView()
                glass.cornerRadius = cornerRadius
                return glass
            }
        #endif
        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = cornerRadius
        material.layer?.cornerCurve = .continuous
        material.layer?.masksToBounds = true
        return material
    }

    /// The panel's glass and readable fill around other content.
    static func glass(around content: NSView) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = cornerRadius
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        for layer in [makeSurface(), ReadableFillView(content: content)] {
            layer.autoresizingMask = [.width, .height]
            container.addSubview(layer)
        }
        return container
    }

    private func updateTint() {
        readableFill.padColor = padButtons.first(where: \.isSelectedPad)?.dotColor
    }

    static func padColor(for pad: PadMetadata) -> NSColor {
        pad.resolvedColorIdentifier.color
    }
}

/// A round button without a border that fills on hover, in the text color at 10%.
final class PanelButton: NSButton {
    private var isHovering = false {
        didSet { needsDisplay = true }
    }

    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        refusesFirstResponder = true
        contentTintColor = .secondaryLabelColor
        wantsLayer = true
        layer?.cornerRadius = 14
        translatesAutoresizingMaskIntoConstraints = false
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
            owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// AppKit's padding would make the 28-point circle taller than it is wide.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    /// Uses `content` as the button's face.
    func embed(_ content: NSView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }

    override var isHighlighted: Bool {
        didSet { needsDisplay = true }
    }

    override func viewDidHide() {
        super.viewDidHide()
        isHovering = false
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        let alpha = isHighlighted ? 0.18 : isHovering ? 0.1 : 0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(alpha).cgColor
        }
    }
}

/// A translucent fill over the glass that keeps text readable on any wallpaper, with a
/// hint of the pad's color. `NSGlassEffectView.tintColor` cannot do this: a stronger
/// white tint makes light glass darker.
private final class ReadableFillView: NSView {
    var padColor: NSColor? {
        didSet { needsDisplay = true }
    }

    init(content: NSView) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PanelContentView.cornerRadius
        layer?.cornerCurve = .continuous
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let base = NSColor.textBackgroundColor
        let color = padColor.flatMap { base.blended(withFraction: 0.05, of: $0) } ?? base
        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.2).cgColor
        layer?.borderWidth = 1
        layer?.backgroundColor = color.withAlphaComponent(opaque ? 1 : 0.4).cgColor
    }
}

/// Fades the note out at its top and bottom edges, where it scrolls under the controls.
private final class EdgeFadeView: NSView {
    private let fade = CAGradientLayer()

    init(content: NSView) {
        super.init(frame: .zero)
        wantsLayer = true
        fade.colors = [NSColor.clear, .black, .black, .clear].map(\.cgColor)
        layer?.mask = fade
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
        setContentHuggingPriority(.defaultLow, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let edge = NSNumber(value: Double(min(0.5, 10 / max(bounds.height, 1))))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        fade.locations = [0, edge, NSNumber(value: 1 - edge.doubleValue), 1]
        CATransaction.commit()
    }
}
