import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Pasteit

private func apply(_ id: String, _ text: String) -> String? { TextTransform.named(id)?.apply(text) }

@Test func everyTransformHasItsOwnIdAndEveryGroupHasSome() {
    let ids = TextTransform.all.map(\.id)
    #expect(Set(ids).count == ids.count)
    for group in TextTransform.Group.allCases { #expect(!TextTransform.transforms(in: group).isEmpty, "\(group.rawValue)") }
    #expect(TextTransform.all.count >= 38)
}

@Test func caseChangesKeepWordsApartAndLeaveApostrophesInsideWords() {
    #expect(apply("upper", "Hello World") == "HELLO WORLD")
    #expect(apply("lower", "Hello World") == "hello world")
    #expect(apply("title", "hELLO wORLD don't stop-now") == "Hello World Don't Stop-Now")
    #expect(apply("title", "the NASA report on the ISS") == "The NASA Report On The ISS") // acronyms kept
    #expect(apply("title", "HELLO WORLD") == "Hello World") // shouted text is still title-cased
    #expect(apply("sentence", "hello. how ARE you? fine") == "Hello. How are you? Fine")
    #expect(apply("sentence", "3.5 apples and pears") == "3.5 apples and pears") // a decimal point is not the end of a sentence
}

@Test func identifierCasesSplitWordsWhereverTheyAreWritten() {
    #expect(apply("camel", "hello world_foo-bar") == "helloWorldFooBar")
    #expect(apply("pascal", "hello world_foo-bar") == "HelloWorldFooBar")
    #expect(apply("snake", "helloWorld FooBar") == "hello_world_foo_bar")
    #expect(apply("kebab", "HELLO_WORLD") == "hello-world")
    #expect(apply("constant", "helloWorld") == "HELLO_WORLD")
    #expect(apply("snake", "HTTPServer error404") == "http_server_error404") // an acronym is one word
    #expect(apply("camel", "foo bar\nbaz qux") == "fooBar\nbazQux") // each line on its own
    #expect(TextTransform.result(TextTransform.named("camel")!, on: "!!!") == nil) // no words: nothing to give
}

@Test func lineChangesWorkOnEachLine() {
    #expect(apply("oneline", "a\n  b \n\nc") == "a b c")
    #expect(apply("trim", "  a  \n b") == "a\nb")
    #expect(apply("blanks", "a\n\n  \nb") == "a\nb")
    #expect(apply("dedupe", "b\na\nb\na\nc") == "b\na\nc") // the first of each stays
    #expect(apply("sort", "item 10\nitem 2\nItem 1") == "Item 1\nitem 2\nitem 10") // numbers by value, not letter by letter
    #expect(apply("sortdesc", "a\nc\nb") == "c\nb\na")
    #expect(apply("reverse", "a\nb\nc") == "c\nb\na")
    #expect(apply("numbered", "a\n\nb") == "1. a\n2. b")
    #expect(apply("bullets", "a\nb") == "- a\n- b")
    #expect(apply("commas", "a\n b \n\nc") == "a, b, c")
    #expect(apply("uncomma", "a, b,,c ,\n d") == "a\nb\nc\nd")
}

@Test func wrappingPutsTheTextInsideWhatIsAsked() {
    #expect(apply("dquote", "x") == "\"x\"")
    #expect(apply("squote", "x") == "'x'")
    #expect(apply("backtick", "x") == "`x`")
    #expect(apply("paren", "x") == "(x)")
    #expect(apply("codeblock", "let a = 1") == "```\nlet a = 1\n```")
    #expect(apply("blockquote", "a\nb") == "> a\n> b")
}

@Test func encodingAndDecodingGoBothWaysAndSayNoToWhatIsNotEncoded() {
    #expect(apply("urlencode", "a b&c=d/é") == "a%20b%26c%3Dd%2F%C3%A9")
    #expect(apply("urldecode", "a%20b%26c") == "a b&c")
    #expect(apply("urldecode", "100%") == nil) // not a valid encoding
    #expect(apply("base64", "Hello") == "SGVsbG8=")
    #expect(apply("unbase64", "SGVsbG8=") == "Hello")
    #expect(apply("unbase64", "SGVsbG8") == "Hello") // without its padding
    #expect(apply("unbase64", "Pj4-") == ">>>") // the URL-safe spelling
    #expect(apply("unbase64", "not base64!") == nil)
    #expect(apply("unbase64", "/w==") == nil) // valid, but not text
    let html = "<a href=\"x\">T&C</a>"
    #expect(apply("htmlescape", html) == "&lt;a href=&quot;x&quot;&gt;T&amp;C&lt;/a&gt;")
    #expect(apply("htmlunescape", "&lt;a href=&quot;x&quot;&gt;T&amp;C&lt;/a&gt;") == html)
    #expect(apply("htmlunescape", "&amp;lt;") == "&lt;") // unescaped once, not twice
}

@Test func cleaningUpRemovesTheFussWithoutTouchingTheWords() {
    #expect(apply("straight", "“Hi” — it’s… ok") == "\"Hi\" - it's... ok")
    #expect(apply("spaces", "a   b\t\tc") == "a b c")
    #expect(apply("accents", "Café Zoë") == "Cafe Zoe")
    #expect(apply("striphtml", "<p>Hi &amp; <b>bye</b></p>") == "Hi & bye")
    #expect(apply("cleanlink", "https://x.com/a?utm_source=y&id=1") == "https://x.com/a?id=1")
    #expect(apply("cleanlink", "https://x.com/a?id=1") == nil) // nothing to remove
}

@Test func jsonIsPrettyPrintedOrMinifiedWithKeysInOrderAndInvalidJsonIsRefused() throws {
    let source = #"{"b":1,"a":[1,2],"u":"https://x.com/a"}"#
    let pretty = try #require(apply("jsonpretty", source))
    #expect(pretty.contains("\n"))
    #expect(pretty.contains("https://x.com/a")) // slashes are not escaped
    #expect(pretty.range(of: "\"a\"")!.lowerBound < pretty.range(of: "\"b\"")!.lowerBound) // keys in order
    #expect(apply("jsonmin", pretty) == #"{"a":[1,2],"b":1,"u":"https://x.com/a"}"#)
    #expect(apply("jsonpretty", "not json") == nil)
    #expect(apply("jsonmin", "{broken") == nil)
}

@Test func aChangeThatDoesNothingOrFailsIsNotOffered() {
    let upper = TextTransform.named("upper")!
    #expect(TextTransform.result(upper, on: "ALREADY") == nil)
    #expect(TextTransform.result(upper, on: "") == nil)
    #expect(TextTransform.result(upper, on: "quiet") == "QUIET")
    #expect(TextTransform.result(TextTransform.named("jsonpretty")!, on: "plain words") == nil)
}

// MARK: The menu and ⌥↩

private final class Seen {
    var chosen: [(text: String, plain: Bool)] = []
    var said: [String] = []
    var remembered: [String] = []
    var shown: [NSMenu] = []
}

@MainActor private func tray(_ items: [ClipItem]) -> (controller: PasteController, store: ClipStore, seen: Seen) {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    for item in items.reversed() { store.add(item) }
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    let seen = Seen()
    controller.choose = { seen.chosen.append(($0.text ?? "", $1)) }
    controller.announce = { message, _ in seen.said.append(message) }
    controller.rememberTransform = { seen.remembered.append($0) }
    controller.presentMenu = { menu, _, _ in seen.shown.append(menu) }
    controller.prepare()
    return (controller, store, seen)
}

private func entry(_ title: String, in menu: NSMenu) -> NSMenuItem? {
    for group in menu.items { if let found = group.submenu?.items.first(where: { $0.title == title }) { return found } }
    return menu.items.first { $0.title == title }
}

@Test @MainActor @available(macOS 14.4, *) func theMenuGroupsTheChangesShowsWhatEachGivesAndGreysWhatCannotBeDone() throws {
    let (controller, _, _) = tray([.text("hello world")])
    let menu = controller.makeTransformMenu(for: "hello world")
    #expect(menu.items.map(\.title) == TextTransform.Group.allCases.map(\.rawValue))
    let upper = try #require(entry("UPPERCASE", in: menu))
    #expect(upper.isEnabled)
    #expect(upper.subtitle == "HELLO WORLD") // what it would give
    #expect(entry("lowercase", in: menu)?.isEnabled == false) // already so: nothing would change
    #expect(entry("Pretty-Print JSON", in: menu)?.isEnabled == false) // not JSON
    let jsonGroup = try #require(menu.items.first { $0.title == "JSON" })
    #expect(!jsonGroup.isEnabled) // nothing in the group can be done
    let casing = try #require(menu.items.first { $0.title == "Case" })
    #expect(casing.isEnabled)
    let forJSON = controller.makeTransformMenu(for: #"{"a":1}"#)
    #expect(entry("Pretty-Print JSON", in: forJSON)?.isEnabled == true)
}

@Test @MainActor @available(macOS 14.4, *) func choosingAChangePastesTheResultAsPlainTextKeepsItAndRemembersTheChange() throws {
    let (controller, store, seen) = tray([.text("hello world")])
    let menu = controller.makeTransformMenu(for: "hello world")
    (entry("Title Case", in: menu)?.target as? MenuAction)?.fire()
    #expect(seen.chosen.count == 1)
    #expect(seen.chosen.first?.text == "Hello World")
    #expect(seen.chosen.first?.plain == true)
    #expect(store.items.first?.text == "Hello World") // in the history, as what was changed
    #expect(store.items.first?.appName == "Changed")
    #expect(seen.remembered == ["title"])
    let again = controller.makeTransformMenu(for: "another phrase")
    #expect(again.items.first?.title == "Again: Title Case") // the last one first
    #expect(again.items.dropFirst().first?.isSeparatorItem == true)
    #expect(entry("Again: Title Case", in: again)?.subtitle == "Another Phrase")
    let unrelated = controller.makeTransformMenu(for: "Already Title Case")
    #expect(unrelated.items.first?.title != "Again: Title Case") // it would change nothing here: not offered
}

@Test @MainActor func aChangeThatCannotBeDoneSaysSoAndPastesNothing() {
    let (controller, _, seen) = tray([.text("plain")])
    controller.paste(TextTransform.named("jsonpretty")!, on: "plain")
    #expect(seen.chosen.isEmpty)
    #expect(seen.said == ["Pretty-Print JSON can't be done to this text"])
}

@Test @MainActor @available(macOS 14.4, *) func optionReturnOpensTheMenuForTheSelectedCopyOrForAllTheMarkedOnes() throws {
    let (controller, _, seen) = tray([.text("b second"), .text("a first")])
    let used = controller.handle(keyEvent(kVK_Return, flags: .option))
    #expect(used)
    #expect(seen.shown.count == 1)
    #expect(entry("UPPERCASE", in: seen.shown[0])?.subtitle == "B SECOND") // the selected one
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(1, .command)
    _ = controller.handle(keyEvent(kVK_Return, flags: .option))
    #expect(entry("Sort Lines A to Z", in: seen.shown[1])?.subtitle == "a first") // all marked, joined: the sort has an effect
    (entry("Sort Lines A to Z", in: seen.shown[1])?.target as? MenuAction)?.fire()
    #expect(seen.chosen.last?.text == "a first\nb second")
}

@Test @MainActor func aPictureHasNoWordsToChange() throws {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    let png = makePNG()
    store.add(.image(png), imageData: png)
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    var said: [String] = []
    var shown = 0
    controller.announce = { message, _ in said.append(message) }
    controller.presentMenu = { _, _, _ in shown += 1 }
    controller.prepare()
    _ = controller.handle(keyEvent(kVK_Return, flags: .option))
    #expect(shown == 0)
    #expect(said == ["A picture has no words to change"])
    let menu = try #require(controller.currentView.cards.menuFor(0))
    #expect(!menu.items.contains { $0.title == "Paste as" })
}

@Test @MainActor func aTextCardsMenuAndAMarkedSetsMenuOfferPasteAs() throws {
    let (controller, _, _) = tray([.text("one"), .text("two")])
    let menu = try #require(controller.currentView.cards.menuFor(0))
    let pasteAs = try #require(menu.items.first { $0.title == "Paste as" })
    #expect(pasteAs.submenu?.items.map(\.title) == TextTransform.Group.allCases.map(\.rawValue))
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(1, .command)
    let bulk = try #require(controller.currentView.cards.menuFor(0))
    #expect(bulk.items.contains { $0.title == "Paste as" })
}

@Test func theHintBarListsPasteAsWithTheOptionAndReturnKeys() {
    #expect(HintsView.historyHints.contains { $0.keys == "⌥↩" && $0.label == "Paste as…" })
    #expect(HintsView.pinboardHints.contains { $0.keys == "⌥↩" })
    #expect(Keycap.caps(for: "⌥↩") == [.symbol(name: "option", fallback: "⌥"), .symbol(name: "return", fallback: "↩")])
}

// MARK: Found in review

@Test func jsonKeepsEveryNumberAndStringAsWrittenAndLaysEmptyContainersOutTightly() throws {
    // A number read into a Double and written back turns 19.99 into 19.989999999999998.
    let source = #"{"price":19.99,"lat":40.7128,"x":0.1,"y":10.00,"z":1.0,"big":12345678901234567890,"e":1E5,"s":"tab\t \"q\" é","empty":[],"none":{},"nested":{"b":[true,null],"a":-0.0}}"#
    let compact = try #require(apply("jsonmin", source))
    #expect(compact == #"{"big":12345678901234567890,"e":1E5,"empty":[],"lat":40.7128,"nested":{"a":-0.0,"b":[true,null]},"none":{},"price":19.99,"s":"tab\t \"q\" é","x":0.1,"y":10.00,"z":1.0}"#)
    let pretty = try #require(apply("jsonpretty", source))
    #expect(pretty.contains("\"price\": 19.99,\n"))
    #expect(pretty.contains("\"empty\": [],\n"))
    #expect(pretty.contains("\"none\": {},\n"))
    #expect(pretty.hasPrefix("{\n  \"big\": 12345678901234567890,\n"))
    #expect(apply("jsonmin", pretty) == compact) // the same whichever way round
    #expect(apply("jsonpretty", "[1,[2,3],{}]") == "[\n  1,\n  [\n    2,\n    3\n  ],\n  {}\n]")
}

@Test func lineChangesTreatAWindowsBreakAsOneAndLeaveABreakAtTheEndAtTheEnd() {
    #expect(apply("reverse", "a\r\nb\r\nc") == "c\nb\na")
    #expect(apply("dedupe", "x\r\ny\r\nx") == "x\ny")
    #expect(apply("sort", "b\r\na") == "a\nb")
    #expect(apply("trim", " a \r\n b ") == "a\nb")
    #expect(apply("sort", "b\na\n") == "a\nb\n") // the break at the end stays at the end
    #expect(apply("reverse", "a\nb\n") == "b\na\n")
    #expect(apply("blockquote", "a\nb\n") == "> a\n> b\n")
    #expect(apply("dedupe", "a\n\nb\n\nc") == "a\n\nb\n\nc") // blank lines are the gaps between paragraphs, not repeats
    #expect(apply("snake", "Foo Bar\r\nBaz Qux") == "foo_bar\nbaz_qux")
}

@Test func htmlUnescapeKnowsNumericAndCommonNamedEntitiesAndStripKeepsLineBreaksAndOnlyRealTags() {
    #expect(apply("htmlunescape", "Don&#x27;t &#8212; &copy; &mdash; &#39;ok&#39;") == "Don't — © — 'ok'")
    #expect(apply("htmlunescape", "&unknown; &amp;copy; &#xZZ;") == "&unknown; &copy; &#xZZ;") // unknown ones stay; once, not twice
    #expect(apply("striphtml", "<p>Hello</p><p>World</p>line1<br>line2") == "Hello\nWorld\nline1\nline2")
    #expect(apply("striphtml", "a < b and c > d") == "a < b and c > d") // not a tag
    #expect(apply("striphtml", "x<script>alert(1)</script>y<style>p{}</style>z<!-- note -->!") == "xyz!")
    #expect(apply("unbase64", "SGVs\r\nbG8=") == "Hello") // wrapped the way mail and PEM files wrap it
    #expect(apply("unbase64", "SGVs bG8=") == "Hello")
}

@Test func identifierCasesKeepScriptsWithoutCaseAndAccentsWrittenAsTwoPieces() {
    #expect(apply("snake", "日本語 メモ notes") == "日本語_メモ_notes")
    #expect(apply("snake", "שלום עולם") == "שלום_עולם")
    #expect(apply("snake", "re\u{0301}sume\u{0301} final") == "résumé_final") // a file name from Finder keeps its accents apart
}

@Test func sentenceCaseStartsASentenceOnlyAfterAnEndMarkAndASpaceAndTitleCaseOpensQuotedWords() {
    #expect(apply("sentence", "see readme.md or example.com for details. ok") == "See readme.md or example.com for details. Ok")
    #expect(apply("title", "he said 'hello there' now") == "He Said 'Hello There' Now")
    #expect(apply("title", "don't stop") == "Don't Stop")
}
