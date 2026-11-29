import Foundation

/// Fills in the placeholders of a template: `{date}`, `{time}`, `{datetime}`, `{clipboard}` and `{cursor}`. A date or time
/// can be given a format, `{date:yyyy-MM-dd}`. Anything else in braces is left as it is, so code with braces is safe.
enum Placeholders {
    struct Filled: Equatable {
        var text: String
        /// How many characters come after `{cursor}`: the caret moves back that far once the text is in.
        var caretFromEnd: Int?
    }

    /// The names that count, for the editor's help.
    static let help = "{date}  {time}  {datetime}  {clipboard}  {cursor}  and a format such as {date:yyyy-MM-dd}"

    private static let pattern = try! NSRegularExpression(pattern: #"\{(date|time|datetime|clipboard|cursor)(?::([^{}]*))?\}"#)

    static func fill(_ template: String, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current,
                     clipboard: () -> String? = { nil }) -> Filled {
        func format(_ style: (date: DateFormatter.Style, time: DateFormatter.Style), _ pattern: String?) -> String {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.locale = locale
            formatter.timeZone = calendar.timeZone
            if let pattern, !pattern.isEmpty {
                formatter.dateFormat = pattern
            } else {
                (formatter.dateStyle, formatter.timeStyle) = style
            }
            return formatter.string(from: now)
        }

        var out = ""
        var last = template.startIndex
        var caret: Int?
        let whole = NSRange(template.startIndex..., in: template)
        for match in pattern.matches(in: template, range: whole) {
            guard let range = Range(match.range, in: template), let nameRange = Range(match.range(at: 1), in: template) else { continue }
            out += template[last..<range.lowerBound]
            let argument = Range(match.range(at: 2), in: template).map { String(template[$0]) }
            switch template[nameRange] {
            case "date": out += format((.medium, .none), argument)
            case "time": out += format((.none, .short), argument)
            case "datetime": out += format((.medium, .short), argument)
            case "clipboard": out += clipboard() ?? ""
            case "cursor": if caret == nil { caret = out.count } // the first one marks the caret; any others just go
            default: break
            }
            last = range.upperBound
        }
        out += template[last...]
        return Filled(text: out, caretFromEnd: caret.map { out.count - $0 })
    }
}
