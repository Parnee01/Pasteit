import AppKit

/// A colour as the web and apps write it. It is read from #RGB, #RRGGBB, rgb(34, 139, 230) or hsl(210, 80%, 51%), and
/// written in any of those forms; it can also be made lighter, darker, or turned to its opposite.
struct ColorValue: Equatable {
    var red: Int, green: Int, blue: Int // each 0...255

    enum Format: CaseIterable {
        case hex, rgb, hsl, swiftUI

        var title: String {
            switch self {
            case .hex: "Hex"
            case .rgb: "RGB"
            case .hsl: "HSL"
            case .swiftUI: "SwiftUI"
            }
        }
    }

    init(red: Int, green: Int, blue: Int) {
        self.red = min(max(red, 0), 255)
        self.green = min(max(green, 0), 255)
        self.blue = min(max(blue, 0), 255)
    }

    /// Hue 0...360, saturation and lightness 0...1.
    init(hue: Double, saturation: Double, lightness: Double) {
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
        let s = min(max(saturation, 0), 1), l = min(max(lightness, 0), 1)
        func channel(_ t: Double, _ p: Double, _ q: Double) -> Double {
            var t = t
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        if s == 0 {
            let grey = Int((l * 255).rounded())
            self.init(red: grey, green: grey, blue: grey)
            return
        }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q
        self.init(red: Int((channel(h + 1.0 / 3, p, q) * 255).rounded()), green: Int((channel(h, p, q) * 255).rounded()),
                  blue: Int((channel(h - 1.0 / 3, p, q) * 255).rounded()))
    }

    /// Nil unless `text` is exactly one colour in one of the written forms (no transparency is kept). One line, with its numbers
    /// separated all by commas or all by spaces.
    init?(_ text: String) {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.contains(where: \.isNewline) else { return nil }
        if word.hasPrefix("#") {
            var hex = String(word.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            // Only hex digits: UInt32(radix:) alone would let "+" through.
            guard hex.count == 6, hex.unicodeScalars.allSatisfy({ "0123456789abcdefABCDEF".unicodeScalars.contains($0) }), let value = UInt32(hex, radix: 16) else { return nil }
            self.init(red: Int(value >> 16 & 255), green: Int(value >> 8 & 255), blue: Int(value & 255))
            return
        }
        if let m = Self.numbers("rgba?", percents: false, degrees: false, in: word) {
            guard m.allSatisfy({ $0 <= 255 }) else { return nil }
            self.init(red: Int(m[0].rounded()), green: Int(m[1].rounded()), blue: Int(m[2].rounded()))
            return
        }
        if let m = Self.numbers("hsla?", percents: true, degrees: true, in: word) {
            guard m[0] <= 360, m[1] <= 100, m[2] <= 100 else { return nil }
            self.init(hue: m[0], saturation: m[1] / 100, lightness: m[2] / 100)
            return
        }
        return nil
    }

    /// The three numbers of `function(a, b, c)` or `function(a b c)`, the way the web writes a colour; nil if `word` is not
    /// exactly that (an optional transparency after the three is allowed and dropped).
    private static func numbers(_ function: String, percents: Bool, degrees: Bool, in word: String) -> [Double]? {
        let number = #"(\d{1,3}(?:\.\d+)?)"#
        let first = degrees ? number + "(?:deg)?" : number
        let sign = percents ? "%" : ""
        let forms = [(gap: #"\s*,\s*"#, alpha: #"(?:\s*,\s*[\d.]+%?)?"#), (gap: #"\s+"#, alpha: #"(?:\s*/\s*[\d.]+%?)?"#)]
        for form in forms {
            let pattern = "^" + function + #"\(\s*"# + first + form.gap + number + sign + form.gap + number + sign + form.alpha + #"\s*\)$"#
            if let found = match(pattern, in: word) { return found }
        }
        return nil
    }

    /// The numbers a pattern with three number groups finds in the whole of `text`.
    private static func match(_ pattern: String, in text: String) -> [Double]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), found.numberOfRanges >= 4 else { return nil }
        let numbers = (1...3).compactMap { Range(found.range(at: $0), in: text).flatMap { Double(text[$0]) } }
        return numbers.count == 3 ? numbers : nil
    }

    // MARK: Writing

    var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }

    /// Hue 0...360, saturation and lightness 0...1.
    var hsl: (hue: Double, saturation: Double, lightness: Double) {
        let r = Double(red) / 255, g = Double(green) / 255, b = Double(blue) / 255
        let high = max(r, g, b), low = min(r, g, b), l = (high + low) / 2
        guard high != low else { return (0, 0, l) }
        let d = high - low, s = l > 0.5 ? d / (2 - high - low) : d / (high + low)
        var h: Double
        switch high {
        case r: h = (g - b) / d + (g < b ? 6 : 0)
        case g: h = (b - r) / d + 2
        default: h = (r - g) / d + 4
        }
        h *= 60
        return (h, s, l)
    }

    func string(_ format: Format) -> String {
        switch format {
        case .hex: return hex
        case .rgb: return "rgb(\(red), \(green), \(blue))"
        case .hsl:
            let c = hsl
            return "hsl(\(Int(c.hue.rounded()) % 360), \(Int((c.saturation * 100).rounded()))%, \(Int((c.lightness * 100).rounded()))%)"
        case .swiftUI:
            return String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", Double(red) / 255, Double(green) / 255, Double(blue) / 255)
        }
    }

    var nsColor: NSColor { NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1) }

    // MARK: Adjusting

    func lighter(by amount: Double = 0.12) -> ColorValue {
        let c = hsl
        return ColorValue(hue: c.hue, saturation: c.saturation, lightness: c.lightness + amount)
    }

    func darker(by amount: Double = 0.12) -> ColorValue { lighter(by: -amount) }

    /// The colour opposite on the colour wheel.
    var complementary: ColorValue {
        let c = hsl
        return ColorValue(hue: c.hue + 180, saturation: c.saturation, lightness: c.lightness)
    }
}
