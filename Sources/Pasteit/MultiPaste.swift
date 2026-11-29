import AppKit

/// Putting several copies together as one piece of text, for pasting or copying what is marked.
enum MultiPaste {
    enum Separator: CaseIterable {
        case lineBreak, space, comma, tab, none

        var text: String {
            switch self {
            case .lineBreak: "\n"
            case .space: " "
            case .comma: ", "
            case .tab: "\t"
            case .none: ""
            }
        }

        var title: String {
            switch self {
            case .lineBreak: "New Line"
            case .space: "Space"
            case .comma: "Comma"
            case .tab: "Tab"
            case .none: "Nothing"
            }
        }
    }

    /// The words of the copies in order, one after the other: text, links and colours as they are (a template with its
    /// placeholders filled in, as when it is pasted alone; its {cursor} has no place in a joined text), each file as its path.
    /// Pictures have no words and are left out. Nil if nothing is left.
    static func joined(_ items: [ClipItem], separator: Separator, fill: (String) -> String = fillFromClipboard) -> String? {
        let parts = items.flatMap { item -> [String] in
            switch item.kind {
            case .text, .link, .color: item.text.map { [item.isTemplate ? fill($0) : $0] } ?? []
            case .files: item.files
            case .image: []
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: separator.text)
    }

    /// A template filled in now, {clipboard} being what the clipboard holds.
    static func fillFromClipboard(_ template: String) -> String {
        Placeholders.fill(template, clipboard: { NSPasteboard.general.string(forType: .string) }).text
    }
}
