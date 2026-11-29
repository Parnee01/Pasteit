import AppKit
import Carbon.HIToolbox
import Testing
@testable import Pasteit

/// Stands in for the app in front: records what an expansion asks it to do.
private final class Recorder: ExpansionTarget {
    var calls: [(deleting: Int, text: String, caret: Int?)] = []
    var isBusy = false
    func replace(deleting: Int, with text: String, caretFromEnd: Int?) { calls.append((deleting, text, caretFromEnd)) }
}

private func snippet(_ text: String, _ trigger: String, template: Bool = false) -> ClipItem {
    var item = ClipItem.text(text)
    item.trigger = trigger
    item.isTemplate = template
    return item
}

/// Types each character of `text` as its own key press.
@discardableResult
private func typing(_ text: String, into expander: SnippetExpander) -> Bool {
    var expanded = false
    for character in text { expanded = expander.handle(.text(String(character))) || expanded }
    return expanded
}

private func matcher(_ triggers: [String]) -> SnippetMatcher {
    var matcher = SnippetMatcher()
    matcher.setTriggers(triggers)
    return matcher
}

private func feed(_ text: String, to matcher: inout SnippetMatcher) -> String? {
    var found: String?
    for character in text { found = matcher.type(String(character)) ?? found }
    return found
}

// MARK: The matcher

@Test func anAbbreviationIsFoundTheMomentItsLastCharacterIsTyped() {
    var m = matcher([";sig"])
    #expect(m.type(";") == nil)
    #expect(m.type("s") == nil)
    #expect(m.type("i") == nil)
    #expect(m.type("g") == ";sig")
    #expect(m.buffer.isEmpty) // what was typed is forgotten once it matched
}

@Test func theLongestAbbreviationWinsAndSeveralWorkTogether() {
    var m = matcher(["ab", ";ab", ";mail"])
    #expect(feed(";ab", to: &m) == ";ab")
    #expect(feed("x;mail", to: &m) == ";mail")
    #expect(feed("ab", to: &m) == "ab")
}

@Test func anAbbreviationStartingWithALetterCountsOnlyAtTheStartOfAWord() {
    var m = matcher(["sig"])
    #expect(feed("design", to: &m) == nil)
    #expect(feed(" sig", to: &m) == "sig")
    #expect(feed("sig", to: &m) == "sig") // at the very start of what was typed
    #expect(feed("9sig", to: &m) == nil) // after a digit: still inside a word
    var marked = matcher([";sig"])
    #expect(feed("x;sig", to: &marked) == ";sig") // starting with a mark, it works anywhere
}

@Test func takingBackACharacterAndEndingARunAreRemembered() {
    var m = matcher([";sig"])
    #expect(feed(";sx", to: &m) == nil)
    m.backspace()
    #expect(feed("ig", to: &m) == ";sig")

    var cut = matcher([";sig"])
    _ = feed(";si", to: &cut)
    cut.reset() // an arrow key, a click…
    #expect(feed("g", to: &cut) == nil)
}

@Test func whatIsKeptStaysAsSmallAsTheLongestAbbreviationNeeds() {
    var m = matcher([";sig", ";longer"])
    _ = feed(String(repeating: "x", count: 500), to: &m)
    #expect(m.buffer.count <= ";longer".count + 1)
    m.setTriggers([])
    #expect(feed(";sig", to: &m) == nil)
    #expect(m.buffer.isEmpty)
}

@Test func oneKeyThatTypesSeveralCharactersIsFollowedThrough() {
    var m = matcher([";sig"])
    #expect(m.type(";si") == nil)
    #expect(m.type("g") == ";sig")
    #expect(m.type(";sig") == ";sig") // pasted or composed in one go
}

// MARK: The expander

@Test func typingAnAbbreviationReplacesItWithTheSnippet() {
    let target = Recorder()
    let expander = SnippetExpander(target: target)
    expander.snippets = [snippet("Best regards,\nAnna", ";sig"), snippet("anna@example.com", ";mail")]
    let expanded = typing("Hello ;sig", into: expander)
    #expect(expanded)
    #expect(target.calls.count == 1)
    #expect(target.calls[0].deleting == 4)
    #expect(target.calls[0].text == "Best regards,\nAnna")
    #expect(target.calls[0].caret == nil)
    typing(" and ;mail", into: expander) // and again, with the buffer fresh
    #expect(target.calls.count == 2)
    #expect(target.calls[1].text == "anna@example.com")
}

@Test func aTemplateHasItsPlaceholdersFilledInAndAPlainSnippetKeepsItsBraces() {
    let target = Recorder()
    let expander = SnippetExpander(target: target)
    expander.fill = { Placeholders.Filled(text: $0.replacingOccurrences(of: "{date}", with: "20 Nov 2026"), caretFromEnd: 3) }
    expander.snippets = [snippet("Sent {date}", ";d", template: true), snippet("{date} stays", ";raw")]
    typing(";d", into: expander)
    typing(";raw", into: expander)
    #expect(target.calls.map(\.text) == ["Sent 20 Nov 2026", "{date} stays"])
    #expect(target.calls.map(\.caret) == [3, nil])
}

@Test func nothingIsExpandedWhileTheTrayOrPasteitsOwnWindowsHaveTheKeyboard() {
    let target = Recorder()
    let expander = SnippetExpander(target: target)
    expander.snippets = [snippet("x", ";sig")]
    var allowed = false
    expander.canExpand = { allowed }
    typing(";sig", into: expander)
    #expect(target.calls.isEmpty)
    allowed = true
    typing("g", into: expander) // what was typed while it was off is gone, not half a match
    #expect(target.calls.isEmpty)
    typing(";sig", into: expander)
    #expect(target.calls.count == 1)
}

@Test func otherKeysBreakARunAndUnknownTextDoesNothing() {
    let target = Recorder()
    let expander = SnippetExpander(target: target)
    expander.snippets = [snippet("x", ";sig")]
    typing(";si", into: expander)
    expander.handle(.other)
    typing("g", into: expander)
    typing("nothing to see", into: expander)
    #expect(target.calls.isEmpty)
    expander.snippets = [] // a removed snippet no longer expands
    typing(";sig", into: expander)
    #expect(target.calls.isEmpty)
}

// MARK: Key presses

@Test func keyPressesBecomeTextBackspacesOrTheEndOfARun() {
    func translate(_ code: Int, _ text: String, _ flags: CGEventFlags = []) -> TypedKey { KeyTranslator.translate(keyCode: code, text: text, flags: flags) }
    #expect(translate(kVK_ANSI_A, "a") == .text("a"))
    #expect(translate(kVK_Space, " ") == .text(" "))
    #expect(translate(kVK_ANSI_A, "å", .maskAlternate) == .text("å")) // ⌥ types special characters
    #expect(translate(kVK_ANSI_A, "A", .maskShift) == .text("A"))
    #expect(translate(kVK_Delete, "\u{7F}") == .backspace)
    #expect(translate(kVK_Delete, "\u{7F}", .maskAlternate) == .other) // ⌥⌫ deletes a word
    #expect(translate(kVK_ANSI_C, "c", .maskCommand) == .other)
    #expect(translate(kVK_ANSI_C, "c", .maskControl) == .other)
    #expect(translate(kVK_Return, "\r") == .other)
    #expect(translate(kVK_Tab, "\t") == .other)
    #expect(translate(kVK_LeftArrow, "\u{F702}") == .other)
    #expect(translate(kVK_F5, "\u{F708}") == .other)
    #expect(translate(kVK_ANSI_A, "") == .other)
}

// MARK: The clipboard is put back

@Test @MainActor func aSnapshotPutsEverythingBackThePasteboardHeld() throws {
    let pasteboard = privatePasteboard()
    pasteboard.clearContents()
    let first = NSPasteboardItem()
    first.setString("hello", forType: .string)
    first.setData(Data("{\\rtf1 x}".utf8), forType: .rtf)
    let second = NSPasteboardItem()
    second.setString("file:///tmp/a.txt", forType: .fileURL)
    pasteboard.writeObjects([first, second])
    let snapshot = PasteboardSnapshot(pasteboard)

    Paster.writeTransient("a snippet", to: pasteboard)
    #expect(pasteboard.string(forType: .string) == "a snippet")
    #expect(pasteboard.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType")) == true)

    snapshot.restore(to: pasteboard)
    let items = try #require(pasteboard.pasteboardItems)
    #expect(items.count == 2)
    #expect(items[0].string(forType: .string) == "hello")
    #expect(items[0].data(forType: .rtf) == Data("{\\rtf1 x}".utf8))
    #expect(items[1].string(forType: .fileURL) == "file:///tmp/a.txt")
}

@Test func anEmptyPasteboardStaysEmptyWhenRestored() {
    let pasteboard = privatePasteboard()
    pasteboard.clearContents()
    let snapshot = PasteboardSnapshot(pasteboard)
    Paster.writeTransient("temporary", to: pasteboard)
    snapshot.restore(to: pasteboard)
    #expect(pasteboard.string(forType: .string) == nil)
}

// MARK: When to listen

private final class FakeStream: KeyStream {
    var onKey: (TypedKey) -> Void = { _ in }
    var isRunning = false
    var allowed = true
    var starts = 0
    func start() -> Bool {
        guard allowed else { return false }
        starts += 1
        isRunning = true
        return true
    }
    func stop() { isRunning = false }
}

private func service(_ stream: FakeStream, snippets: [ClipItem]) -> SnippetService {
    let service = SnippetService(stream: stream, expander: SnippetExpander(target: Recorder()))
    service.snippets = { snippets }
    service.hasAccessibility = { true }
    service.hasInputMonitoring = { true }
    return service
}

@Test func nothingListensUnlessTheSettingIsOnAndASnippetHasAnAbbreviation() {
    let stream = FakeStream()
    var enabled = true
    var snippets: [ClipItem] = []
    let service = service(stream, snippets: [])
    service.snippets = { snippets }
    service.isEnabled = { enabled }
    service.refresh()
    #expect(service.state == .off) // no abbreviations yet
    #expect(!stream.isRunning)
    snippets = [snippet("x", ";sig")]
    service.refresh()
    #expect(service.state == .listening)
    #expect(stream.isRunning)
    enabled = false
    service.refresh()
    #expect(service.state == .off)
    #expect(!stream.isRunning) // switched off: the keyboard is let go of
    enabled = true
    snippets = []
    service.refresh() // the last abbreviation removed
    #expect(!stream.isRunning)
}

@Test func missingPermissionsAreSaidAndAskedForOnlyWhenTheUserJustDidSomething() {
    let stream = FakeStream()
    let service = service(stream, snippets: [snippet("x", ";sig")])
    var askedAccessibility = 0, askedInput = 0
    service.askAccessibility = { askedAccessibility += 1 }
    service.askInputMonitoring = { askedInput += 1 }

    service.hasAccessibility = { false }
    service.refresh()
    #expect(service.state == .needsAccessibility)
    #expect(askedAccessibility == 0) // not asked on its own
    service.refresh(prompt: true)
    #expect(askedAccessibility == 1)
    #expect(askedInput == 0)

    service.hasAccessibility = { true }
    service.hasInputMonitoring = { false }
    service.refresh(prompt: true)
    #expect(service.state == .needsInputMonitoring)
    #expect(askedInput == 1)
    #expect(!stream.isRunning)

    service.hasInputMonitoring = { true } // granted in System Settings meanwhile
    service.refresh()
    #expect(service.state == .listening)
    #expect(stream.starts == 1)
    service.refresh() // already listening: not started again
    #expect(stream.starts == 1)
}

@Test func aListenerMacOSRefusesLeavesTheStateAsNeedingPermission() {
    let stream = FakeStream()
    stream.allowed = false
    let service = service(stream, snippets: [snippet("x", ";sig")])
    service.refresh()
    #expect(service.state == .needsInputMonitoring)
    #expect(!stream.isRunning)
}

@Test func beforeAnyAbbreviationTheMissingPermissionIsStillNamedAndAskedFor() {
    let stream = FakeStream()
    let service = service(stream, snippets: []) // a first launch: no snippet yet
    var asked: [String] = []
    service.askAccessibility = { asked.append("accessibility") }
    service.askInputMonitoring = { asked.append("input monitoring") }
    service.hasAccessibility = { false }
    service.refresh()
    #expect(service.state == .off) // nothing to listen for yet
    #expect(service.readiness == .needsAccessibility)
    service.askForMissing()
    service.hasAccessibility = { true }
    service.hasInputMonitoring = { false }
    #expect(service.readiness == .needsInputMonitoring)
    service.askForMissing()
    #expect(asked == ["accessibility", "input monitoring"])
    service.hasInputMonitoring = { true }
    #expect(service.readiness == .off) // all given: it waits for an abbreviation
    service.askForMissing()
    #expect(asked.count == 2)
    #expect(!stream.isRunning) // and nothing listens until one exists
    service.isEnabled = { false }
    service.hasAccessibility = { false }
    #expect(service.readiness == .off) // typed snippets turned off: nothing is needed
}

@Test func keysFromTheListenerReachTheExpander() {
    let stream = FakeStream()
    let target = Recorder()
    let expander = SnippetExpander(target: target)
    let service = SnippetService(stream: stream, expander: expander)
    service.snippets = { [snippet("signed", ";sig")] }
    service.hasAccessibility = { true }
    service.hasInputMonitoring = { true }
    service.refresh()
    for character in ";sig" { stream.onKey(.text(String(character))) }
    #expect(target.calls.map(\.text) == ["signed"])
}

// MARK: Found in review

@Test func takingBackCharactersNeverMakesTheMiddleOfAWordLookLikeItsStart() {
    var m = matcher(["sig"])
    #expect(feed("design", to: &m) == nil)
    for _ in 0..<3 { m.backspace() } // back to "d": what came before the buffer is no longer known
    #expect(feed("ig", to: &m) == nil) // "desig": the s is inside a word
    m.reset()
    #expect(feed("sig", to: &m) == "sig") // after a click or Return the start of a word is a fair guess
}

@Test func aMistakeTakenBackRightAwayDoesNotSpoilTheAbbreviationAfterIt() {
    var m = matcher(["sig"])
    _ = m.type("x")
    m.backspace()
    #expect(feed("sig", to: &m) == "sig")
    var n = matcher(["sig"])
    n.backspace() // took back something typed before this started: what is before the caret is not known
    #expect(feed("sig", to: &n) == nil)
}

@Test @MainActor func nothingIsExpandedWhileAnExpansionIsStillUnderWay() {
    let target = Recorder()
    let expander = SnippetExpander(target: target, pasteboard: privatePasteboard())
    expander.snippets = [snippet("one", ";a"), snippet("two", ";b")]
    typing(";a", into: expander)
    #expect(target.calls.count == 1)
    target.isBusy = true
    typing(";b", into: expander)
    #expect(target.calls.count == 1)
    expander.handle(.text(";")) // half an abbreviation typed meanwhile is forgotten, not finished later
    target.isBusy = false
    expander.handle(.text("b"))
    #expect(target.calls.count == 1)
    typing(";b", into: expander)
    #expect(target.calls.count == 2)
}

@Test @MainActor func aTypedTemplateFillsInTheClipboard() {
    let board = privatePasteboard()
    board.clearContents()
    board.setString("copied words", forType: .string)
    let target = Recorder()
    let expander = SnippetExpander(target: target, pasteboard: board)
    expander.snippets = [snippet("Re: {clipboard}", ";re", template: true)]
    typing(";re", into: expander)
    #expect(target.calls.first?.text == "Re: copied words")
}

/// A system target over a private pasteboard, with the keys and the clock replaced by recorders: no key is pressed.
@MainActor private final class Bench {
    let board = privatePasteboard()
    let target: SystemExpansionTarget
    var steps: [String] = []
    private var queue: [(time: Double, work: () -> Void)] = []
    private var now = 0.0

    init(clipboard: String) {
        board.clearContents()
        board.setString(clipboard, forType: .string)
        target = SystemExpansionTarget(pasteboard: board)
        target.beforeWriting = { [unowned self] in steps.append("catch up") }
        target.deleteKeys = { [unowned self] in steps.append("delete \($0)") }
        target.pasteKey = { [unowned self] in steps.append("paste " + (board.string(forType: .string) ?? "")) }
        target.leftKeys = { [unowned self] in steps.append("left \($0)") }
        target.pasteboardChanged = { [unowned self] in steps.append("skip") }
        target.later = { [unowned self] delay, work in queue.append((now + delay, work)) }
    }

    /// Lets time pass: the scheduled work runs in order of when it was due.
    func run(until time: Double) {
        while let i = queue.indices.min(by: { queue[$0].time < queue[$1].time }), queue[i].time <= time {
            let next = queue.remove(at: i)
            now = next.time
            next.work()
        }
        now = time
    }
}

@Test @MainActor func aSecondAbbreviationTypedTooSoonCannotLoseTheClipboard() {
    let bench = Bench(clipboard: "my clipboard")
    let expander = SnippetExpander(target: bench.target, pasteboard: bench.board)
    expander.snippets = [snippet("one", ";a"), snippet("two", ";b")]
    typing(";a", into: expander)
    bench.run(until: 0.1) // "one" is on the clipboard for the paste
    #expect(bench.steps == ["catch up", "delete 2", "skip", "paste one"])
    let tooSoon = typing(";b", into: expander)
    #expect(!tooSoon)
    bench.run(until: 1)
    #expect(bench.board.string(forType: .string) == "my clipboard") // put back, not the snippet's text
    #expect(!bench.target.isBusy)
    #expect(bench.steps.last == "skip")
    let later = typing(";b", into: expander) // once it is done, the next one works
    #expect(later)
    bench.run(until: 2)
    #expect(bench.steps.contains("paste two"))
    #expect(bench.board.string(forType: .string) == "my clipboard")
}

@Test @MainActor func theCaretMovesBackAfterThePasteAndACopyMadeMeanwhileIsLeftAlone() {
    let bench = Bench(clipboard: "before")
    let expander = SnippetExpander(target: bench.target, pasteboard: bench.board)
    expander.snippets = [snippet("Dear {cursor},", ";dear", template: true)]
    typing(";dear", into: expander)
    bench.run(until: 0.1)
    bench.run(until: 0.3)
    #expect(bench.steps.contains("left 1"))
    bench.board.clearContents() // the user copies something before the clipboard is put back
    bench.board.setString("new copy", forType: .string)
    bench.run(until: 1)
    #expect(bench.board.string(forType: .string) == "new copy")
    #expect(!bench.target.isBusy)
}

@Test func theKeyListenerForgetsWhatWasTypedWhenMacOSSwitchesItOffAndOn() throws {
    let listener = KeyListener()
    var keys: [TypedKey] = []
    listener.onKey = { keys.append($0) }
    let event = try #require(CGEvent(source: nil))
    listener.receive(.tapDisabledByTimeout, event)
    #expect(keys == [.other])
    let own = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
    own.setIntegerValueField(.eventSourceUserData, value: Paster.ownEvents)
    listener.receive(.keyDown, own)
    #expect(keys == [.other]) // Pasteit's own key press is not typing
}
