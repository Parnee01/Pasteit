import Foundation
import Testing
@testable import Pasteit

// Telling code from prose for the code cards, and the parts they colour. All the texts are made up.

@Test func codeInEachLanguageIsNamed() {
    let swift = "func greet(_ name: String) -> String {\n    return \"Hello, \\(name)!\"\n}"
    #expect(CodeText.language(of: swift) == .swift)
    let block = "func paste(_ item: ClipItem) {\n    let board = NSPasteboard.general\n    board.clearContents()\n}"
    #expect(CodeText.language(of: block) == .swift) // one sign, but the shape of a block
    let js = "const total = items.reduce((sum, x) => sum + x, 0);\nconsole.log(total);"
    #expect(CodeText.language(of: js) == .javascript)
    let python = "def area(r):\n    return 3.14 * r * r\n\nprint(area(2))"
    #expect(CodeText.language(of: python) == .python)
    let sql = "SELECT name, email\nFROM users\nWHERE active = 1"
    #expect(CodeText.language(of: sql) == .sql)
    let html = "<div class=\"card\">\n  <p>Hello</p>\n</div>"
    #expect(CodeText.language(of: html) == .html)
    let css = ".card {\n  color: red;\n  padding: 4px;\n}"
    #expect(CodeText.language(of: css) == .css)
    let json = "{\"name\": \"Anna\", \"age\": 31}"
    #expect(CodeText.language(of: json) == .json)
}

@Test func aOneLineCommandIsShellButAShortSentenceIsNot() {
    #expect(CodeText.language(of: "swift test --no-parallel") == .shell)
    #expect(CodeText.language(of: "cd ~/Projects/site") == .shell)
    #expect(CodeText.language(of: "make sure it's done before Friday") == nil)
    #expect(CodeText.language(of: "git status") == nil) // too little to be sure
}

@Test func proseIsNeverCode() {
    let email = "Hi Anna,\n\nThanks for getting in touch on Monday. I will reply within a day. If you want, call me first.\n\nBest regards"
    #expect(CodeText.language(of: email) == nil)
    let note = "Ship the new onboarding on Friday, and send the pricing draft to Priya before lunch."
    #expect(CodeText.language(of: note) == nil)
    #expect(CodeText.language(of: "https://www.apple.com/macos/") == nil)
    #expect(CodeText.language(of: "42") == nil)
    // A long run of words with no code in it is answered at once (a pattern that backtracks would hang here).
    let words = Array(repeating: "lorem ipsum dolor sit amet consectetur", count: 120).joined(separator: " ")
    let long = words + "\n" + words
    #expect(CodeText.language(of: long) == nil)
}

@Test func keywordsInsideStringsAndCommentsAreNotColouredAsKeywords() {
    let text = "let a = \"if else\" // return\nreturn 7"
    let tokens = CodeText.tokens(in: text, language: .swift)
    let ns = text as NSString
    let named = tokens.map { (ns.substring(with: $0.0), $0.1) }
    #expect(named.contains { $0.0 == "\"if else\"" && $0.1 == .string })
    #expect(named.contains { $0.0 == "// return" && $0.1 == .comment })
    let keywords = named.filter { $0.1 == .keyword }.map(\.0)
    #expect(keywords == ["let", "return"])
    #expect(named.contains { $0.0 == "7" && $0.1 == .number })
}

@Test func jsonKeysAreTellApartFromValues() {
    let text = "{\"name\": \"Anna\"}"
    let ns = text as NSString
    let named = CodeText.tokens(in: text, language: .json).map { (ns.substring(with: $0.0), $0.1) }
    #expect(named.contains { $0.0 == "\"name\"" && $0.1 == .tag })
    #expect(named.contains { $0.0 == "\"Anna\"" && $0.1 == .string })
}
