import Foundation

/// JSON laid out again without being read into numbers and strings: every number, string and keyword keeps exactly the spelling it
/// had (read into a Double, 19.99 would come back as 19.989999999999998), and the keys of an object come out in order.
enum JSONText {
    private indirect enum Node {
        case scalar(String) // a number, true, false, null, or a string with its quotes: as it was written
        case array([Node])
        case object([(key: String, value: Node)])
    }

    /// The text on one line (`pretty` false) or indented by two spaces; nil if it is not JSON.
    static func format(_ text: String, pretty: Bool) -> String? {
        var parser = Parser(Array(text.unicodeScalars))
        guard let node = parser.document() else { return nil }
        var out = ""
        write(node, pretty: pretty, depth: 0, to: &out)
        return out
    }

    private static func indent(_ depth: Int) -> String { String(repeating: "  ", count: depth) }

    private static func write(_ node: Node, pretty: Bool, depth: Int, to out: inout String) {
        switch node {
        case .scalar(let text):
            out += text
        case .array(let items):
            if items.isEmpty { return out += "[]" }
            out += "["
            for (n, item) in items.enumerated() {
                if n > 0 { out += "," }
                if pretty { out += "\n" + indent(depth + 1) }
                write(item, pretty: pretty, depth: depth + 1, to: &out)
            }
            if pretty { out += "\n" + indent(depth) }
            out += "]"
        case .object(let fields):
            if fields.isEmpty { return out += "{}" }
            out += "{"
            for (n, field) in fields.enumerated() {
                if n > 0 { out += "," }
                if pretty { out += "\n" + indent(depth + 1) }
                out += field.key + (pretty ? ": " : ":")
                write(field.value, pretty: pretty, depth: depth + 1, to: &out)
            }
            if pretty { out += "\n" + indent(depth) }
            out += "}"
        }
    }

    /// Reads the structure only: where each value starts and ends, not what it means. It works on unicode scalars, so a quote
    /// followed by a combining mark is still a quote.
    private struct Parser {
        let scalars: [Unicode.Scalar]
        var i = 0

        init(_ scalars: [Unicode.Scalar]) { self.scalars = scalars }

        private func text(_ from: Int, _ to: Int) -> String {
            var view = String.UnicodeScalarView()
            view.append(contentsOf: scalars[from..<to])
            return String(view)
        }

        private mutating func skipSpace() { while i < scalars.count, scalars[i].properties.isWhitespace { i += 1 } }

        mutating func document() -> Node? {
            skipSpace()
            guard let node = value() else { return nil }
            skipSpace()
            return i == scalars.count ? node : nil
        }

        private mutating func value() -> Node? {
            guard i < scalars.count else { return nil }
            switch scalars[i] {
            case "{": return object()
            case "[": return array()
            case "\"": return string().map { Node.scalar($0) }
            default: return literal()
            }
        }

        private mutating func string() -> String? {
            let start = i
            i += 1 // the opening quote
            while i < scalars.count {
                if scalars[i] == "\\" {
                    i += 2
                    continue
                }
                if scalars[i] == "\"" {
                    i += 1
                    return text(start, i)
                }
                i += 1
            }
            return nil
        }

        private mutating func literal() -> Node? {
            let start = i
            while i < scalars.count, scalars[i] != ",", scalars[i] != "]", scalars[i] != "}", !scalars[i].properties.isWhitespace { i += 1 }
            return i > start ? .scalar(text(start, i)) : nil
        }

        private mutating func array() -> Node? {
            i += 1
            skipSpace()
            var items: [Node] = []
            if i < scalars.count, scalars[i] == "]" {
                i += 1
                return .array(items)
            }
            while true {
                skipSpace()
                guard let item = value() else { return nil }
                items.append(item)
                skipSpace()
                guard i < scalars.count else { return nil }
                if scalars[i] == "," {
                    i += 1
                } else if scalars[i] == "]" {
                    i += 1
                    return .array(items)
                } else {
                    return nil
                }
            }
        }

        private mutating func object() -> Node? {
            i += 1
            skipSpace()
            var fields: [(key: String, value: Node)] = []
            if i < scalars.count, scalars[i] == "}" {
                i += 1
                return .object(fields)
            }
            while true {
                skipSpace()
                guard i < scalars.count, scalars[i] == "\"", let key = string() else { return nil }
                skipSpace()
                guard i < scalars.count, scalars[i] == ":" else { return nil }
                i += 1
                skipSpace()
                guard let member = value() else { return nil }
                fields.append((key, member))
                skipSpace()
                guard i < scalars.count else { return nil }
                if scalars[i] == "," {
                    i += 1
                } else if scalars[i] == "}" {
                    i += 1
                    return .object(fields.sorted { $0.key.dropFirst().dropLast() < $1.key.dropFirst().dropLast() }) // by the key, not its quotes
                } else {
                    return nil
                }
            }
        }
    }
}
