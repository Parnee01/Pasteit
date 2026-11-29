import AppKit

/// macOS 15.4 and later ask before an app reads the general pasteboard on its own (not in answer to the user pasting). A
/// clipboard manager does exactly that, so this says where Pasteit stands, for Settings and the menu.
enum ClipboardAccess {
    enum State {
        case allowed // always allowed, or a macOS that doesn't ask
        case asks // macOS asks before Pasteit reads a copy (the default until the user says otherwise)
        case denied // the user turned it off for Pasteit
    }

    static var state: State {
        guard #available(macOS 15.4, *) else { return .allowed }
        switch NSPasteboard.general.accessBehavior {
        case .alwaysAllow: return .allowed
        case .alwaysDeny: return .denied
        default: return .asks
        }
    }

    /// Reads the clipboard once, so macOS shows its question now, while Settings is in front, and not at some later copy.
    /// What was read is dropped at once.
    static func askNow() {
        _ = NSPasteboard.general.string(forType: .string)
    }

    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") { NSWorkspace.shared.open(url) }
    }
}
