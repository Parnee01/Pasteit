import AppKit
import Carbon.HIToolbox

/// What one key press means to the snippet matcher.
enum TypedKey: Equatable {
    case text(String) // characters were typed
    case backspace // the last one was taken back
    case other // anything that ends a run of typing: arrows, Return, Tab, Esc, ⌘ and ⌃ keys, a click
}

/// Turns a key press (its key code, the text it typed and its modifiers) into a TypedKey.
enum KeyTranslator {
    private static let ends: Set<Int> = [kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab, kVK_Escape, kVK_ForwardDelete, kVK_Home, kVK_End, kVK_PageUp,
                                         kVK_PageDown, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow]

    static func translate(keyCode: Int, text: String, flags: CGEventFlags) -> TypedKey {
        if flags.contains(.maskCommand) || flags.contains(.maskControl) { return .other } // a shortcut, not typing
        if keyCode == kVK_Delete { return flags.contains(.maskAlternate) ? .other : .backspace } // ⌥⌫ takes a whole word
        if ends.contains(keyCode) { return .other }
        // Function keys type private-use characters, Return a control character: neither is text.
        let typed = !text.isEmpty && text.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }
        return typed ? .text(text) : .other
    }
}

/// Watches what is typed for an abbreviation. It keeps the last few characters, no more than the longest abbreviation needs
/// (and one before it, to tell a word's start), only in memory. An abbreviation that starts with a letter or digit counts only
/// at the start of a word, so "sig" is not taken from "design".
struct SnippetMatcher {
    private(set) var buffer: [Character] = []
    private var contextLost = false // the characters before the buffer's first are not known: trimmed away, or taken back
    private var triggers: [[Character]] = [] // the longest first
    private var longest = 0

    mutating func setTriggers(_ new: [String]) {
        triggers = new.filter { !$0.isEmpty }.map { Array($0) }.sorted { $0.count > $1.count }
        longest = triggers.first?.count ?? 0
        trim()
    }

    /// The abbreviation completed by typing `text`, if any; what was typed is then forgotten.
    mutating func type(_ text: String) -> String? {
        for character in text {
            buffer.append(character)
            trim()
            if let hit = match() {
                reset() // what was typed is forgotten; whatever comes next starts afresh
                return String(hit)
            }
        }
        return nil
    }

    mutating func backspace() {
        if buffer.popLast() == nil { contextLost = true } // took back something this never saw
    }

    mutating func reset() {
        buffer = []
        contextLost = false
    }

    private func match() -> [Character]? {
        for trigger in triggers where buffer.count >= trigger.count && Array(buffer.suffix(trigger.count)) == trigger {
            if let first = trigger.first, first.isLetter || first.isNumber {
                let before = buffer.count - trigger.count - 1
                let insideWord = before >= 0 ? buffer[before].isLetter || buffer[before].isNumber : contextLost // not known: taken as inside
                if insideWord { continue }
            }
            return trigger
        }
        return nil
    }

    private mutating func trim() {
        guard longest > 0 else { return buffer = [] } // nothing to watch for: nothing is kept
        if buffer.count > longest + 1 {
            buffer.removeFirst(buffer.count - (longest + 1))
            contextLost = true
        }
    }
}

/// What typing an abbreviation does to the app in front. The real one presses keys; tests use one that records.
protocol ExpansionTarget: AnyObject {
    /// True while a replacement is still under way (the clipboard is borrowed): typing is not watched until it is done.
    var isBusy: Bool { get }
    /// Erases the abbreviation just typed (`deleting` characters) and puts `text` in its place, with the caret
    /// `caretFromEnd` characters back from the end of it (nil: at the end).
    func replace(deleting: Int, with text: String, caretFromEnd: Int?)
}

extension ExpansionTarget {
    var isBusy: Bool { false }
}

/// Types the snippet in for an abbreviation: feed it the keys, and when one completes an abbreviation it asks the target to
/// swap the abbreviation for the snippet's text (a template with its placeholders filled in).
final class SnippetExpander {
    private var matcher = SnippetMatcher()
    private var byTrigger: [String: ClipItem] = [:]
    private let target: ExpansionTarget

    /// Whether typing is to be watched now: not while Pasteit's own windows have the keyboard, and not while the tray is open.
    var canExpand: () -> Bool = { true }
    /// Fills in a template's placeholders ({clipboard} is what the pasteboard holds when the abbreviation is typed).
    var fill: (String) -> Placeholders.Filled

    /// The snippets with an abbreviation.
    var snippets: [ClipItem] = [] {
        didSet {
            byTrigger = Dictionary(snippets.compactMap { item in item.trigger.map { ($0, item) } }, uniquingKeysWith: { _, last in last })
            matcher.setTriggers(Array(byTrigger.keys))
        }
    }

    init(target: ExpansionTarget, pasteboard: NSPasteboard = .general) {
        self.target = target
        fill = { Placeholders.fill($0, clipboard: { pasteboard.string(forType: .string) }) }
    }

    /// Forgets what was typed (the keyboard is no longer being listened to, or the typing moved on to somewhere else).
    func reset() { matcher.reset() }

    /// The clock (tests move it).
    var now: () -> Date = Date.init
    /// After a pause this long what was typed no longer counts: the first letter of an abbreviation typed in one place (a ";" at the
    /// end of a line of code) must not be finished minutes later somewhere else, where the ⌫ would delete real text.
    static let forgetAfter: TimeInterval = 8
    private var lastKeyAt: Date?

    /// Takes a key press. True if an abbreviation was just typed and its snippet is being put in.
    @discardableResult
    func handle(_ key: TypedKey) -> Bool {
        let moment = now()
        if let last = lastKeyAt, moment.timeIntervalSince(last) > Self.forgetAfter { matcher.reset() }
        lastKeyAt = moment
        guard canExpand(), !target.isBusy else { // a snippet is still being put in, or Pasteit's own window is in use
            matcher.reset()
            return false
        }
        switch key {
        case .other:
            matcher.reset()
        case .backspace:
            matcher.backspace()
        case .text(let text):
            guard let trigger = matcher.type(text), let item = byTrigger[trigger], let template = item.text else { return false }
            let filled = item.isTemplate ? fill(template) : Placeholders.Filled(text: template, caretFromEnd: nil)
            target.replace(deleting: trigger.count, with: filled.text, caretFromEnd: filled.caretFromEnd)
            return true
        }
        return false
    }
}
