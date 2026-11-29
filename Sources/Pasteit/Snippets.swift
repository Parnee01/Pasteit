import Foundation

/// What an abbreviation may be. Typing one anywhere puts the snippet's text there at once, so the rules keep two
/// abbreviations from getting in each other's way.
enum SnippetRules {
    static let minLength = 2, maxLength = 32

    /// Why `trigger` can't be a snippet's abbreviation next to the `others` already in use; nil if it can.
    static func problem(with trigger: String, others: [String]) -> String? {
        if trigger.count < minLength { return "Use at least \(minLength) characters, such as ;sig." }
        if trigger.count > maxLength { return "Use at most \(maxLength) characters." }
        if trigger.contains(where: { $0.isWhitespace }) { return "An abbreviation can't contain a space." }
        if others.contains(trigger) { return "Another snippet already uses “\(trigger)”." }
        // The snippet fires the moment its last character is typed, so one that starts another can't be typed at all.
        if let longer = others.first(where: { $0.hasPrefix(trigger) }) {
            return "“\(trigger)” is the start of “\(longer)”, so “\(longer)” could never be typed in full."
        }
        if let shorter = others.first(where: { trigger.hasPrefix($0) }) {
            return "“\(shorter)” would fire first while you type “\(trigger)”."
        }
        // One inside another can stop it too: typing ";email" passes "em" after a ";", and "em" fires there.
        if let inside = others.first(where: { firesFirst($0, whileTyping: trigger) }) {
            return "“\(inside)” would fire first while you type “\(trigger)”."
        }
        if let outside = others.first(where: { firesFirst(trigger, whileTyping: $0) }) {
            return "“\(trigger)” would fire while you type “\(outside)”, so “\(outside)” could never be typed in full."
        }
        return nil
    }

    /// Whether typing `longer` with both abbreviations in use would set `shorter` off before `longer` is done. Asked of the matcher
    /// itself, so the rule is the one typing follows (an abbreviation that starts with a letter counts only at a word's start).
    private static func firesFirst(_ shorter: String, whileTyping longer: String) -> Bool {
        var matcher = SnippetMatcher()
        matcher.setTriggers([shorter, longer])
        return matcher.type(longer) != longer
    }
}
