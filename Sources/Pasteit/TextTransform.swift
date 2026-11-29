import Foundation

/// A change made to text on its way into the app you paste into: another case, tidier lines, quoted, encoded, cleaned up. Each one is a
/// plain function of the text, so it is tested without a window; it says no (nil) when it can't be done to this text.
struct TextTransform: Identifiable {
    enum Group: String, CaseIterable {
        case letters = "Case", lines = "Lines", wrap = "Wrap", encode = "Encode and Decode", clean = "Clean Up", json = "JSON"

        var symbol: String {
            switch self {
            case .letters: "textformat"
            case .lines: "list.bullet"
            case .wrap: "quote.opening"
            case .encode: "number"
            case .clean: "sparkles"
            case .json: "curlybraces"
            }
        }
    }

    let id: String
    let title: String
    let group: Group
    let apply: (String) -> String?

    init(_ id: String, _ title: String, _ group: Group, _ apply: @escaping (String) -> String?) {
        self.id = id
        self.title = title
        self.group = group
        self.apply = apply
    }

    static func named(_ id: String) -> TextTransform? { all.first { $0.id == id } }
    static func transforms(in group: Group) -> [TextTransform] { all.filter { $0.group == group } }

    // MARK: Helpers

    /// The lines of a text, and whether it ended with a line break. A break is "\n", "\r\n" or any other kind (Swift reads "\r\n" as
    /// one character), and one at the very end finishes the last line: it does not start an empty one to sort, reverse or quote.
    private static func lineList(_ text: String) -> (lines: [String], endsWithBreak: Bool) {
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let ends = lines.count > 1 && lines.last == ""
        if ends { lines.removeLast() }
        return (lines, ends)
    }

    private static func lines(_ text: String) -> [String] { lineList(text).lines }

    /// A change to the list of lines; the line breaks come out as "\n", and a break at the end of the text stays at its end.
    private static func onLines(_ change: @escaping ([String]) -> [String]) -> (String) -> String? {
        { text in
            let (lines, endsWithBreak) = lineList(text)
            return change(lines).joined(separator: "\n") + (endsWithBreak ? "\n" : "")
        }
    }

    private static func eachLine(_ change: @escaping (String) -> String) -> (String) -> String? { onLines { $0.map(change) } }

    private static let wordExpression = try? NSRegularExpression(
        pattern: #"\p{Lu}?[\p{Ll}\p{N}\p{M}]+|\p{Lu}+(?![\p{Ll}\p{M}])|[\p{Lo}\p{Lm}][\p{Lo}\p{Lm}\p{M}]*"#) // the last part: scripts without case

    /// The words of an identifier or a phrase: "helloWorld", "hello_world", "Hello World" and "HELLO-WORLD" all give hello, world.
    /// Letters written as a base and an accent are put together first, and scripts without capitals (Chinese, Hebrew…) are words too.
    static func words(_ text: String) -> [String] {
        guard let expression = wordExpression else { return [] }
        let text = text.precomposedStringWithCanonicalMapping
        let range = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    private static func capitalised(_ word: String) -> String { word.prefix(1).uppercased() + word.dropFirst().lowercased() }

    private static func identifier(_ join: @escaping ([String]) -> String) -> (String) -> String? {
        eachLine { line in join(words(line)) }
    }

    private static func titleCase(_ text: String) -> String {
        // An acronym (a word of two or more capitals, "NASA") is kept as it is, unless the whole text is in capitals: shouted
        // text is what Title Case is most often for.
        let characters = Array(text)
        var kept = [Bool](repeating: false, count: characters.count)
        if text.contains(where: \.isLowercase) {
            var start = 0
            while start < characters.count {
                guard characters[start].isLetter || characters[start].isNumber else { start += 1; continue }
                var end = start
                while end < characters.count, characters[end].isLetter || characters[end].isNumber { end += 1 }
                let letters = characters[start..<end].filter(\.isLetter)
                if letters.count >= 2, letters.allSatisfy(\.isUppercase) { kept.replaceSubrange(start..<end, with: repeatElement(true, count: end - start)) }
                start = end
            }
        }
        var out = "", startOfWord = true, afterWordCharacter = false
        for (index, character) in characters.enumerated() {
            if character.isLetter || character.isNumber {
                out += kept[index] ? String(character) : startOfWord ? String(character).uppercased() : String(character).lowercased()
                startOfWord = false
                afterWordCharacter = true
            } else {
                out.append(character)
                // "don't" stays one word, but an apostrophe that opens a word ('hello') does not hold the next letter down
                startOfWord = !((character == "'" || character == "’") && afterWordCharacter)
                afterWordCharacter = false
            }
        }
        return out
    }

    private static func sentenceCase(_ text: String) -> String {
        let characters = Array(text.lowercased())
        let closers: Set<Character> = ["\"", "'", ")", "]", "”", "’", "»"]
        /// A full stop, "!" or "?" ends a sentence only when a space or the end of the text follows (closing quotes and brackets
        /// aside): the dot in "readme.md", "example.com" and "3.5" does not.
        func endsSentence(at n: Int) -> Bool {
            var k = n + 1
            while k < characters.count, closers.contains(characters[k]) { k += 1 }
            return k >= characters.count || characters[k].isWhitespace
        }
        var out = "", capitalise = true
        for (n, character) in characters.enumerated() {
            if capitalise, character.isLetter {
                out += String(character).uppercased()
                capitalise = false
            } else {
                out.append(character)
                if ".!?".contains(character) {
                    if endsSentence(at: n) { capitalise = true }
                } else if character.isNewline {
                    capitalise = true
                } else if character.isLetter || character.isNumber {
                    capitalise = false
                }
            }
        }
        return out
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func json(_ text: String, pretty: Bool) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Foundation says whether it is JSON; JSONText lays it out, so numbers and strings keep the spelling they had.
        guard let data = trimmed.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil else { return nil }
        return JSONText.format(trimmed, pretty: pretty)
    }

    private static func base64Decoded(_ text: String) -> String? {
        var word = text.filter { !$0.isWhitespace } // mail and PEM files wrap it in lines
        word = word.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") // the URL-safe spelling too
        word += String(repeating: "=", count: (4 - word.count % 4) % 4)
        guard !word.isEmpty, let data = Data(base64Encoded: word), let decoded = String(data: data, encoding: .utf8) else { return nil }
        return decoded
    }

    /// The named entities that turn up in copied web text (a space for &nbsp;: this is for pasting words).
    private static let namedEntities: [String: String] = [
        "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "amp": "&", "nbsp": " ", "copy": "©", "reg": "®", "trade": "™",
        "mdash": "—", "ndash": "–", "hellip": "…", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "laquo": "«", "raquo": "»",
        "bull": "•", "middot": "·", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "deg": "°", "plusmn": "±", "times": "×",
        "divide": "÷", "frac12": "½", "frac14": "¼", "frac34": "¾", "sect": "§", "para": "¶", "larr": "←", "rarr": "→", "uarr": "↑",
        "darr": "↓", "hearts": "♥",
    ]

    private static let entityExpression = try? NSRegularExpression(pattern: #"&(#[xX][0-9A-Fa-f]+|#[0-9]+|[A-Za-z][A-Za-z0-9]*);"#)

    private static func decodedEntity(_ name: String) -> String? {
        guard name.hasPrefix("#") else { return namedEntities[name] }
        let digits = name.dropFirst()
        let code = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
        return code.flatMap { $0 == 0 ? nil : Unicode.Scalar($0) }.map { String(Character($0)) }
    }

    /// &lt; &#39; &#x27; &mdash; and the rest of the common ones. One pass, so "&amp;lt;" is "&lt;", not "<"; one it does not know stays.
    private static func htmlUnescaped(_ text: String) -> String {
        guard text.contains("&"), let expression = entityExpression else { return text }
        let source = text as NSString
        var out = "", last = 0
        for match in expression.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            out += source.substring(with: NSRange(location: last, length: match.range.location - last))
            out += decodedEntity(source.substring(with: match.range(at: 1))) ?? source.substring(with: match.range)
            last = match.range.location + match.range.length
        }
        return out + source.substring(from: last)
    }

    /// The words of some HTML: its tags gone, a break where a paragraph, list item, row or <br> ended, and only a "<" that opens a
    /// real tag counts ("a < b and c > d" is left alone); the text of <script> and <style> and comments go too.
    private static func strippedHTML(_ text: String) -> String {
        var s = text
        func replace(_ pattern: String, with template: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) {
            guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            s = expression.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
        }
        replace(#"<(script|style)\b[^>]*>.*?</\1\s*>"#, with: "", [.caseInsensitive, .dotMatchesLineSeparators])
        replace(#"<!--.*?-->"#, with: "", [.dotMatchesLineSeparators])
        replace(#"<br\s*/?>"#, with: "\n")
        replace(#"</(p|div|li|tr|h[1-6]|ul|ol|table|blockquote|pre|section|article|header|footer)\s*>"#, with: "\n")
        replace(#"</t[dh]\s*>"#, with: "\t")
        replace(#"</?[A-Za-z][^>]*>|<![^>]*>|<\?[^>]*\?>"#, with: "")
        s = htmlUnescaped(s) // after the tags: "&lt;b&gt;" is text, not a tag
        replace(#"\n{3,}"#, with: "\n\n")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: All of them

    static let all: [TextTransform] = [
        // Case
        TextTransform("upper", "UPPERCASE", .letters) { $0.uppercased() },
        TextTransform("lower", "lowercase", .letters) { $0.lowercased() },
        TextTransform("title", "Title Case", .letters) { titleCase($0) },
        TextTransform("sentence", "Sentence case", .letters) { sentenceCase($0) },
        TextTransform("camel", "camelCase", .letters, identifier { w in w.enumerated().map { $0.offset == 0 ? $0.element.lowercased() : capitalised($0.element) }.joined() }),
        TextTransform("pascal", "PascalCase", .letters, identifier { $0.map(capitalised).joined() }),
        TextTransform("snake", "snake_case", .letters, identifier { $0.map { $0.lowercased() }.joined(separator: "_") }),
        TextTransform("kebab", "kebab-case", .letters, identifier { $0.map { $0.lowercased() }.joined(separator: "-") }),
        TextTransform("constant", "CONSTANT_CASE", .letters, identifier { $0.map { $0.uppercased() }.joined(separator: "_") }),
        // Lines
        TextTransform("oneline", "Join Into One Line", .lines) { text in
            lines(text).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        },
        TextTransform("trim", "Trim Spaces on Each Line", .lines, eachLine { $0.trimmingCharacters(in: .whitespaces) }),
        TextTransform("blanks", "Remove Blank Lines", .lines) { text in lines(text).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: "\n") },
        TextTransform("dedupe", "Remove Duplicate Lines", .lines, onLines { lines in
            var seen = Set<String>()
            // a blank line is the gap between paragraphs, not a repeat of the last one
            return lines.filter { $0.trimmingCharacters(in: .whitespaces).isEmpty || seen.insert($0).inserted }
        }),
        TextTransform("sort", "Sort Lines A to Z", .lines, onLines { $0.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }),
        TextTransform("sortdesc", "Sort Lines Z to A", .lines, onLines { $0.sorted { $0.localizedStandardCompare($1) == .orderedDescending } }),
        TextTransform("reverse", "Reverse Line Order", .lines, onLines { $0.reversed() }),
        TextTransform("numbered", "Number the Lines", .lines) { text in
            lines(text).filter { !$0.isEmpty }.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        },
        TextTransform("bullets", "Bullet List", .lines) { text in lines(text).filter { !$0.isEmpty }.map { "- \($0)" }.joined(separator: "\n") },
        TextTransform("commas", "Lines to Comma-Separated", .lines) { text in lines(text).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ") },
        TextTransform("uncomma", "Comma-Separated to Lines", .lines) { text in
            text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
        },
        // Wrap
        TextTransform("dquote", "In “Straight” Double Quotes", .wrap) { "\"\($0)\"" },
        TextTransform("squote", "In 'Single' Quotes", .wrap) { "'\($0)'" },
        TextTransform("backtick", "In `Backticks`", .wrap) { "`\($0)`" },
        TextTransform("paren", "In (Parentheses)", .wrap) { "(\($0))" },
        TextTransform("codeblock", "As a Markdown Code Block", .wrap) { "```\n\($0)\n```" },
        TextTransform("blockquote", "As a Markdown Quote", .wrap, onLines { $0.map { "> \($0)" } }),
        // Encode and decode
        TextTransform("urlencode", "URL-Encode", .encode) { $0.addingPercentEncoding(withAllowedCharacters: unreserved) },
        TextTransform("urldecode", "URL-Decode", .encode) { $0.removingPercentEncoding },
        TextTransform("base64", "Base64-Encode", .encode) { Data($0.utf8).base64EncodedString() },
        TextTransform("unbase64", "Base64-Decode", .encode) { base64Decoded($0) },
        TextTransform("htmlescape", "Escape HTML", .encode) { text in
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&#39;")
        },
        TextTransform("htmlunescape", "Unescape HTML", .encode) { htmlUnescaped($0) },
        // Clean up
        TextTransform("straight", "Straighten Quotes and Dashes", .clean) { text in
            text.replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"").replacingOccurrences(of: "‘", with: "'")
                .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
                .replacingOccurrences(of: "…", with: "...").replacingOccurrences(of: "\u{00A0}", with: " ")
        },
        TextTransform("spaces", "Collapse Repeated Spaces", .clean) { text in
            text.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
        },
        TextTransform("accents", "Remove Accents", .clean) { $0.folding(options: .diacriticInsensitive, locale: nil) },
        TextTransform("striphtml", "Strip HTML Tags", .clean) { strippedHTML($0) },
        TextTransform("cleanlink", "Remove Tracking from a Link", .clean) { LinkTools.cleaned($0) },
        // JSON
        TextTransform("jsonpretty", "Pretty-Print JSON", .json) { json($0, pretty: true) },
        TextTransform("jsonmin", "Minify JSON", .json) { json($0, pretty: false) },
    ]

    /// The result of `transform` on `text`, only if it can be done and changes something.
    static func result(_ transform: TextTransform, on text: String) -> String? {
        guard let changed = transform.apply(text), changed != text, !changed.isEmpty else { return nil }
        return changed
    }
}
