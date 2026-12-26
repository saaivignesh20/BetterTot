import AppKit

/// Standard macOS password dialogs.
@MainActor
enum PasswordPrompt {
    /// Shows the dialog and returns whether the person confirmed it. Tests replace it.
    static var run: @MainActor (NSAlert) -> Bool = { alert in
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func ask(title: String, message: String, button: String) -> String? {
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Password"
        let alert = makeAlert(title: title, message: message, button: button)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        return run(alert) ? field.stringValue : nil
    }

    static func confirm(
        title: String,
        message: String,
        button: String,
        cancel: String = "Cancel"
    ) -> Bool {
        run(makeAlert(title: title, message: message, button: button, cancel: cancel))
    }

    struct NewPassword {
        let current: String
        let password: String
        /// The state of the optional checkbox.
        let isChecked: Bool
    }

    /// Asks for a new password twice, and for the current one when `asksCurrent` is set.
    static func choose(
        title: String,
        message: String,
        button: String,
        asksCurrent: Bool = false,
        checkbox: String? = nil
    ) -> NewPassword? {
        let current = NSSecureTextField(), new = NSSecureTextField(), again = NSSecureTextField()
        current.placeholderString = "Current password"
        new.placeholderString = "New password, \(VaultFile.minimumPasswordLength) characters or more"
        again.placeholderString = "Repeat new password"
        let check = NSButton(checkboxWithTitle: checkbox ?? "", target: nil, action: nil)
        let rows: [NSView] = (asksCurrent ? [current] : []) + [new, again]
            + (checkbox == nil ? [] : [check])
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        for row in rows where row is NSTextField {
            row.widthAnchor.constraint(equalToConstant: 300).isActive = true
        }
        stack.frame.size = stack.fittingSize

        var problem: String?
        while true {
            let alert = makeAlert(
                title: title,
                message: problem.map { "\($0)\n\n\(message)" } ?? message,
                button: button
            )
            alert.accessoryView = stack
            alert.window.initialFirstResponder = rows.first
            guard run(alert) else { return nil }
            if let found = self.problem(password: new.stringValue, repeated: again.stringValue) {
                problem = found
                continue
            }
            return NewPassword(
                current: current.stringValue,
                password: new.stringValue,
                isChecked: check.state == .on
            )
        }
    }

    static func problem(password: String, repeated: String) -> String? {
        if password.count < VaultFile.minimumPasswordLength {
            return "Use at least \(VaultFile.minimumPasswordLength) characters."
        }
        return password == repeated ? nil : "The two passwords are different."
    }

    private static func makeAlert(
        title: String,
        message: String,
        button: String,
        cancel: String = "Cancel"
    ) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: cancel)
        return alert
    }
}
