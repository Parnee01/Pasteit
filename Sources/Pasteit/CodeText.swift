import Foundation

/// Telling code from prose, naming its language, and finding the parts a code card colours: keywords, strings, comments and
/// numbers. A guess from the text alone, on this Mac; it errs towards "not code", so a sentence never turns into a code card.
enum CodeText {
    enum Language: String, CaseIterable {
        case swift, javascript, python, shell, json, html, css, sql

        var title: String {
            switch self {
            case .swift: "Swift"
            case .javascript: "JavaScript"
            case .python: "Python"
            case .shell: "Shell"
            case .json: "JSON"
            case .html: "HTML"
            case .css: "CSS"
            case .sql: "SQL"
            }
        }

        /// What gives the language away, as regular expressions over the whole text (lines anchored with (?m)).
        fileprivate var signs: [String] {
            switch self {
            case .swift: [#"\bfunc \w+"#, #"\bguard (let|var|!)?"#, #"(?m)^import (Foundation|SwiftUI|AppKit|UIKit|Combine)\b"#, #"\b(let|var) \w+: [A-Z]\w*"#,
                          #"\)\s*->\s*\w+"#, #"\b(struct|enum|extension|protocol) \w+\s*[:{]"#, #"@(State|Published|MainActor|objc)\b"#, #"\bif let \w+"#]
            case .javascript: [#"\bconst \w+\s*="#, #"\bfunction\s*\w*\s*\("#, #"=>"#, #"\bconsole\.\w+\("#, #"==="#, #"\brequire\("#,
                               #"(?m)^export (default |const |function )"#, #"\bdocument\.\w+"#, #"(?m)^import .+ from ['"]"#]
            case .python: [#"(?m)^\s*def \w+\(.*\):"#, #"(?m)^from [\w.]+ import "#, #"(?m)^import [\w.]+$"#, #"\bprint\("#, #"\bself\.\w+"#,
                           #"(?m)^\s*elif .+:"#, #"(?m)^\s*(if|for|while) .+:\s*$"#, #"\b(None|True|False)\b"#]
            case .shell: [#"(?m)^#!/(usr/)?bin/(env )?(ba|z)?sh"#, #"(?m)^\$ \w"#,
                          #"(?m)^(sudo )?(git|brew|npm|npx|yarn|pnpm|swift|cd|ls|curl|wget|docker|kubectl|pip3?|python3?|make|chmod|mkdir|rm|cp|mv|ssh|export|echo|cat|grep) [-\w./~$"']"#,
                          #" (\|\||&&|\|) \w"#, #" --?[a-z][\w-]*"#]
            case .json: [] // parsed, not guessed
            case .html: [#"</\w+>"#, #"<(div|span|p|a|html|head|body|script|style|ul|li|img|br|section|button)\b"#, #"(?i)<!doctype html"#]
            case .css: [#"(?m)^[^{}();=\n]{1,80}\{\s*$"#, #"(?m)^\s*[a-z-]+:\s*[^;{]+;\s*$"#, #"@media\b"#]
            case .sql: [#"(?s)\bSELECT\b.{1,400}?\bFROM\b"#, #"\bINSERT INTO\b"#, #"\bCREATE TABLE\b"#, #"\bUPDATE \w+ SET\b"#, #"\bWHERE\b"#, #"\b(LEFT |INNER )?JOIN\b"#]
            }
        }

        fileprivate var keywords: Set<String> {
            switch self {
            case .swift: ["func", "let", "var", "if", "else", "guard", "return", "struct", "class", "enum", "case", "switch", "for", "in", "while",
                          "import", "extension", "protocol", "self", "nil", "true", "false", "private", "static", "some", "try", "await", "async",
                          "throws", "init", "default", "where", "final", "override", "public", "fileprivate", "inout", "lazy", "weak"]
            case .javascript: ["const", "let", "var", "function", "return", "if", "else", "for", "while", "of", "in", "new", "class", "import",
                               "export", "from", "default", "async", "await", "try", "catch", "this", "null", "undefined", "true", "false", "typeof"]
            case .python: ["def", "return", "if", "elif", "else", "for", "while", "in", "import", "from", "as", "class", "self", "None", "True",
                           "False", "and", "or", "not", "with", "try", "except", "finally", "lambda", "yield", "pass", "is", "async", "await"]
            case .shell: ["if", "then", "else", "fi", "for", "do", "done", "while", "case", "esac", "function", "export", "local", "sudo", "echo", "cd"]
            case .json: ["true", "false", "null"]
            case .html, .css: []
            case .sql: ["SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE", "CREATE", "TABLE", "JOIN", "LEFT",
                        "INNER", "ON", "AND", "OR", "NOT", "NULL", "ORDER", "BY", "GROUP", "LIMIT", "AS", "DISTINCT", "COUNT", "HAVING"]
            }
        }

        fileprivate var lineComment: String? {
            switch self {
            case .swift, .javascript, .css: "//"
            case .python, .shell: "#"
            case .sql: "--"
            case .json, .html: nil
            }
        }
    }

    enum Token { case keyword, string, comment, number, tag }

    /// The language of a copy that is code, or nil for prose. A text of one line counts only as a shell command or JSON.
    static func language(of text: String) -> Language? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4, trimmed.count <= 200_000 else { return nil }
        if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")), trimmed.count >= 7, JSONText.format(trimmed, pretty: false) != nil { return .json }
        let sample = String(trimmed.prefix(4000))
        let oneLine = !sample.contains("\n")
        // Prose: sentences with full stops and few code marks. Checked before the signs, which a sentence can happen to have.
        let marks = sample.filter { "{}();=<>[]$|&".contains($0) }.count
        let stops = sample.components(separatedBy: ". ").count - 1
        if stops >= 2, marks < stops * 2 { return nil }
        let braced = sample.range(of: #"(?m)\{\s*$"#, options: .regularExpression) != nil && sample.range(of: #"(?m)^\s*\}"#, options: .regularExpression) != nil
        var best: (Language, Int)?
        for language in Language.allCases where language != .json {
            var hits = language.signs.filter { sample.range(of: $0, options: .regularExpression) != nil }.count
            if hits > 0, braced, [.swift, .javascript, .css].contains(language) { hits += 1 } // a block opened and closed: the shape of code
            if hits > (best?.1 ?? 0) { best = (language, hits) }
        }
        guard let (language, hits) = best else { return nil }
        if oneLine { // a command: its name and a flag, a pipe or a path, so "make sure it's done" stays text
            let marked = sample.hasPrefix("$ ") || sample.hasPrefix("sudo ") || sample.contains("/") || sample.contains("~")
            return language == .shell && (hits >= 2 || (hits >= 1 && marked)) && !sample.hasSuffix(".") ? .shell : nil
        }
        return hits >= 2 ? language : nil
    }

    /// The parts to colour, as ranges of `text` (UTF-16, for NSAttributedString), in the order found; a range is never inside another.
    static func tokens(in text: String, language: Language) -> [(NSRange, Token)] {
        let ns = text as NSString
        var taken = IndexSet()
        var found: [(NSRange, Token)] = []
        func add(_ pattern: String, _ token: Token, options: NSRegularExpression.Options = []) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let range = match.range
                guard range.length > 0, !taken.intersects(integersIn: range.location..<(range.location + range.length)) else { continue }
                taken.insert(integersIn: range.location..<(range.location + range.length))
                found.append((range, token))
            }
        }
        // Comments and strings first: a keyword inside either is not one.
        if let comment = language.lineComment {
            let lead = language == .shell || language == .python ? #"(?m)(?:^|\s)"# : ""
            add(lead + NSRegularExpression.escapedPattern(for: comment) + ".*$", .comment, options: .anchorsMatchLines)
        }
        if language == .swift || language == .javascript || language == .css { add(#"/\*[\s\S]*?\*/"#, .comment) }
        if language == .html { add(#"<!--[\s\S]*?-->"#, .comment) }
        if language == .json { add(#""(?:[^"\\\n]|\\.)*"(?=\s*:)"#, .tag) } // keys, before the strings they also are
        add(#""(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'"#, .string)
        if language == .javascript { add(#"`[^`]*`"#, .string) }
        if language == .html { add(#"</?[A-Za-z][\w-]*|/?>"#, .tag) }
        if language == .css { add(#"(?m)^\s*[^{};\n]+(?=\s*\{)"#, .tag) }
        let words = language.keywords
        if !words.isEmpty {
            let alternatives = words.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
            add(#"\b(?:"# + alternatives + #")\b"#, .keyword, options: language == .sql ? .caseInsensitive : [])
        }
        add(#"\b\d+(?:\.\d+)?\b"#, .number)
        return found.sorted { $0.0.location < $1.0.location }
    }
}
