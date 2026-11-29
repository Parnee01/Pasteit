import Foundation

/// How words are compared in a search: without capitals, accents or width, and with letters written as a base and an accent put
/// together. "cafe", "Café" and "cafe\u{301}" are all the same word, so a search finds a copy however it was typed.
enum SearchText {
    static func fold(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The words of a query, folded the same way.
    static func words(_ query: String) -> [String] { fold(query).split(whereSeparator: \.isWhitespace).map(String.init) }
}
