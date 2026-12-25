import AppKit

/// On macOS 27, an icon in the menu bar stays highlighted while its "expanded interface
/// session" runs. `NSButton.highlight` no longer has that effect.
@MainActor
enum StatusItemSession {
    static var isSupported: Bool {
        #if compiler(>=6.4)
            if #available(macOS 27.0, *) { return true }
        #endif
        return false
    }

    /// Clicks start a session themselves. For the keyboard shortcut there is no public call
    /// (FB23688090), so this uses AppKit's own one when it exists. Without it, the panel
    /// still opens and only the highlight is missing.
    static func begin(on item: NSStatusItem) {
        #if compiler(>=6.4)
            guard #available(macOS 27.0, *), item.expandedInterfaceSession == nil,
                  item.expandedInterfaceDelegate != nil else { return }
            let names = ["requestExpandedInterfaceSession", "_requestExpandedInterfaceSession"]
            guard let request = names.map(NSSelectorFromString).first(where: {
                item.responds(to: $0)
            }) else { return }
            NSApp.sendAction(request, to: item, from: nil)
        #endif
    }

    static func end(on item: NSStatusItem?) {
        #if compiler(>=6.4)
            if #available(macOS 27.0, *) { item?.expandedInterfaceSession?.cancel() }
        #endif
    }
}

#if compiler(>=6.4)
    @available(macOS 27.0, *)
    extension AppDelegate: @MainActor NSStatusItemExpandedInterfaceDelegate {
        func statusItem(
            _ statusItem: NSStatusItem,
            didBegin expandedInterfaceSession: NSStatusItemExpandedInterfaceSession
        ) {
            beginStatusItemSession()
        }

        func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
            endStatusItemSession()
        }
    }
#endif
