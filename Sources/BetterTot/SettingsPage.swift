import AppKit

enum SettingsPage: Int, CaseIterable {
    case general
    case pads
    case editor
    case storage
    case security
    case updates

    var title: String {
        switch self {
        case .general: "General"
        case .pads: "Pads"
        case .editor: "Editor"
        case .storage: "Storage"
        case .security: "Security"
        case .updates: "Updates"
        }
    }

    var identifier: String { title.lowercased() }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .pads: "circle.grid.2x2.fill"
        case .editor: "textformat"
        case .storage: "icloud.fill"
        case .security: "lock.fill"
        case .updates: "arrow.clockwise"
        }
    }

    var color: NSColor {
        switch self {
        case .general: .systemGray
        case .pads: .systemOrange
        case .editor: .systemIndigo
        case .storage: .systemBlue
        case .security: .systemPink
        case .updates: .systemGreen
        }
    }
}

enum BackupDisplayFormatting {
    static func date(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    static func size(_ bytes: Int64) -> String {
        sizeFormatter.string(fromByteCount: bytes)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private static let sizeFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        return formatter
    }()
}
