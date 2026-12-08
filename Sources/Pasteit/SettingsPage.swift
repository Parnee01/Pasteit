import SwiftUI

/// The pages of Settings, in the order the sidebar lists them, and the words the search field finds each one by.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, shortcuts, snippets, privacy, permissions, help

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .shortcuts: "Shortcuts"
        case .snippets: "Snippets"
        case .privacy: "History & Privacy"
        case .permissions: "Permissions"
        case .help: "Help & Support"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .shortcuts: "command"
        case .snippets: "text.badge.plus"
        case .privacy: "lock.fill"
        case .permissions: "checkmark.shield.fill"
        case .help: "questionmark"
        }
    }

    /// The colour of the small square behind the page's symbol, as System Settings has.
    var tint: Color {
        switch self {
        case .general: .gray
        case .shortcuts: .blue
        case .snippets: .orange
        case .privacy: .green
        case .permissions: .indigo
        case .help: Color(red: 0.95, green: 0.72, blue: 0.05)
        }
    }

    /// One line under the page's title.
    var summary: String {
        switch self {
        case .general: "How the clipboard looks and opens."
        case .shortcuts: "The keys that work in every app."
        case .snippets: "Text you keep, typed for you by an abbreviation."
        case .privacy: "What Pasteit keeps, for how long, and what it never keeps."
        case .permissions: "What macOS lets Pasteit do. Each one is asked for only when you allow it here."
        case .help: "How to use Pasteit, and how to support it."
        }
    }

    /// Everything on the page, in the words someone would search for.
    private var keywords: String {
        switch self {
        case .general: "look theme colour color purple dusk classic dark light design layout shelf side panel grid list preview compact look appearance opens at top bottom left right edge screen pointer hold wait login start startup"
        case .shortcuts: "shortcut key keys hotkey keyboard " + ShortcutSlot.allCases.map(\.title).joined(separator: " ")
        case .snippets: "snippet abbreviation type typing expand expansion template signature reply new edit"
        case .privacy: "history keep copies items limit days week month year ever delete clear quit pictures words text search screen sharing recording hide never ignore apps app password secret"
        case .permissions: "permission permissions allow access accessibility screen recording paste pasting read reading clipboard privacy security system settings"
        case .help: "help guide welcome online how to use support coffee donate tip"
        }
    }

    /// Whether the page has every word typed in the search field (any order, any case); an empty search matches every page.
    func matches(_ search: String) -> Bool {
        let haystack = (title + " " + keywords).lowercased()
        return search.lowercased().split(whereSeparator: \.isWhitespace).allSatisfy { haystack.contains($0) }
    }
}
