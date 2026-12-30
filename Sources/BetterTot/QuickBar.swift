import AppKit
import SwiftUI

/// The ask box as its own window in the middle of the screen, opened with a hotkey from
/// any app. Return asks, Command-Return saves to a note, and a link is read first.
@MainActor
final class QuickBarController: NSObject, NSWindowDelegate {
    /// Clear space around the bar. The shadow reaches about twice its radius plus its
    /// offset, and the window cuts off whatever does not fit.
    private static let margin: CGFloat = 48
    private static let size = NSSize(width: 592 + 2 * margin, height: 432 + 2 * margin)

    let panel: ScratchpadPanel
    private(set) var model: CommandBarModel?
    /// Typed text that was not saved when another window took over.
    private var draft = ""
    private let makeModel: @MainActor (_ close: @escaping () -> Void) -> CommandBarModel

    init(makeModel: @escaping @MainActor (_ close: @escaping () -> Void) -> CommandBarModel) {
        self.makeModel = makeModel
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
        // The window is taller than the bar, so an answer can grow without moving it.
        // Clicks on its clear part go to the app behind.
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.onClose = { [weak self] in self?.close() }
        panel.onCommandBarKey = { [weak self] in self?.model?.handle($0) ?? false }
    }

    func toggle() {
        if panel.isVisible { close() } else { show() }
    }

    func show() {
        let model = makeModel { [weak self] in self?.close() }
        model.query = draft
        draft = ""
        self.model = model
        panel.contentView = NSHostingView(rootView:
            CommandBar(model: model, isLarge: true)
                .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                .padding(Self.margin)
                .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        )
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(
                x: area.midX - Self.size.width / 2,
                y: area.maxY - area.height * 0.2 + Self.margin - 24
            ))
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        model?.clearAnswer()
        model = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        guard panel.isVisible else { return }
        draft = model?.query ?? ""
        close()
    }
}
