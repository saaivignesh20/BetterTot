import AppKit

/// The font choices in Settings.
enum EditorFonts {
    /// Stands for the system font, which has no public family name.
    static let systemFamily = ""
    static let sizes = [11, 12, 13, 14, 15, 16, 18, 20, 24, 28, 32]

    static func menuItems() -> [NSMenuItem] {
        let system = item(family: systemFamily, title: "System")
        let families = NSFontManager.shared.availableFontFamilies
            .filter { !$0.hasPrefix(".") }
            .map { item(family: $0, title: $0) }
        return [system, .separator()] + families
    }

    /// The regular face of `family`, or nil when the font is not installed.
    static func font(family: String, size: CGFloat) -> NSFont? {
        if family == systemFamily { return .systemFont(ofSize: size) }
        return NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size)
            ?? NSFont(name: family, size: size)
    }

    private static func item(family: String, title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.representedObject = family
        // Show each name in its own font, except symbol fonts, which cannot spell it.
        if let font = font(family: family, size: 13),
           font.coveredCharacterSet.isSuperset(of: CharacterSet(charactersIn: title)) {
            item.attributedTitle = NSAttributedString(string: title, attributes: [.font: font])
        }
        return item
    }
}
