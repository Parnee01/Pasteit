import AppKit

/// Small dialogs for the tray, which never takes the keyboard from the app you were in on its own: a dialog does, so Pasteit
/// comes forward for it and gives the keyboard back afterwards.
enum Prompt {
    /// Asks for a name; nil if cancelled.
    static func name(_ title: String, _ message: String, initial: String) -> String? {
        NSApp.activate()
        defer { NSApp.deactivate() }
        let alert = NSAlert()
        alert.window.applySharingPreference() // the dialog can show a copy's words
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = initial
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    /// Asks a yes or no question; `button` is what the yes button says.
    static func confirm(_ title: String, _ message: String, button: String) -> Bool {
        NSApp.activate()
        defer { NSApp.deactivate() }
        let alert = NSAlert()
        alert.window.applySharingPreference() // the question names a copy
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        return alert.runModal() == .alertFirstButtonReturn
    }
}
