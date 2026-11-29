import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Pasteit

private func copy(_ text: String) -> ClipItem { .text(text) }
private func words(_ stack: PasteStack) -> [String] { stack.items.map { $0.text ?? "" } }

// MARK: The queue

@Test func aStackPastesFirstInFirstOutAndStopsCollectingOnceTold() {
    let stack = PasteStack()
    stack.start(with: [copy("a")])
    stack.append(copy("b"))
    stack.append(copy("c"))
    #expect(words(stack) == ["a", "b", "c"])
    #expect(stack.pop()?.item.text == "a")
    stack.stopCollecting()
    stack.append(copy("late")) // no longer collecting
    #expect(words(stack) == ["b", "c"])
    #expect(!stack.collecting)
}

@Test func theSameCopyCanBeInAStackTwiceAndUndoPutsWhatWasTakenBackWhereItWas() throws {
    let stack = PasteStack()
    let same = copy("twice")
    stack.start(with: [same, copy("middle"), same])
    #expect(Set(stack.entries.map(\.id)).count == 3) // three places, even for one copy
    let last = try #require(stack.entries.last)
    #expect(stack.remove(last.id) != nil)
    #expect(words(stack) == ["twice", "middle"])
    let first = try #require(stack.pop())
    #expect(words(stack) == ["middle"])
    #expect(stack.canUndo)
    stack.undo() // the first, put back at the front
    #expect(stack.entries.first?.id == first.id)
    stack.undo() // and the one taken from the end
    #expect(words(stack) == ["twice", "middle", "twice"])
    #expect(!stack.canUndo)
    let nothing = stack.undo()
    #expect(!nothing)
}

@Test func anEntryCanBeMadeNextAndTheQueueCanBeCleared() throws {
    let stack = PasteStack()
    stack.start(with: [copy("a"), copy("b"), copy("c")])
    let c = try #require(stack.entries.last)
    stack.moveToFront(c.id)
    #expect(words(stack) == ["c", "a", "b"])
    var changes = 0
    stack.onChange = { changes += 1 }
    stack.moveToFront(c.id) // already first: nothing changes
    #expect(changes == 0)
    stack.clear()
    #expect(stack.isEmpty && !stack.collecting && !stack.canUndo)
    #expect(changes == 1)
}

// MARK: The service, with a hand-pressed ⌘V

/// ⌘V pressed a moment after the last one, so it is not paced.
private func v(_ tap: FakeTap, _ log: Log) -> Bool {
    log.advance(0.3)
    return tap.cmdV()
}

private final class FakeTap: PasteInterceptor {
    var onPaste: (Bool) -> Bool = { _ in false }
    var onPasteAll: (Bool) -> Bool = { _ in false }
    var isRunning = false
    var healthy = true
    var isHealthy: Bool { healthy }
    var canStart = true
    var starts = 0, stops = 0
    func start() -> Bool {
        guard canStart else { return false }
        isRunning = true
        starts += 1
        return true
    }
    func stop() {
        isRunning = false
        stops += 1
    }
    /// ⌘V: only seen while the tap runs, as with the real one. True if it was swallowed.
    func cmdV(isRepeat: Bool = false) -> Bool { isRunning ? onPaste(isRepeat) : false }
    func cmdOptCtrlV() -> Bool { isRunning ? onPasteAll(false) : false }
}

private final class FakePanel: StackPresenter {
    var shown: [[String]] = []
    var hidden = 0
    func show(_ stack: PasteStack) { shown.append(words(stack)) }
    func hide() { hidden += 1 }
}

private final class Log {
    var written: [String] = []
    var writtenText: [String] = []
    var presses = 0
    var said: [String] = []
    var catchUps = 0
    var unwritable: Set<String> = []
    var whileCatchingUp: () -> Void = {}
    var details: [String?] = []
    var clock = Date(timeIntervalSince1970: 1_000)
    var changeCount = 0
    private var scheduled: [(due: Date, work: () -> Void)] = []

    func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) { scheduled.append((clock.addingTimeInterval(delay), work)) }

    /// Lets time pass: what was scheduled runs when it falls due, in order.
    func advance(_ seconds: TimeInterval) {
        let target = clock.addingTimeInterval(seconds)
        while let i = scheduled.indices.min(by: { scheduled[$0].due < scheduled[$1].due }), scheduled[i].due <= target {
            let next = scheduled.remove(at: i)
            clock = max(clock, next.due)
            next.work()
        }
        clock = target
    }
}

private func rig() -> (service: PasteStackService, tap: FakeTap, panel: FakePanel, log: Log) {
    let tap = FakeTap(), panel = FakePanel(), log = Log()
    let service = PasteStackService(interceptor: tap, presenter: panel)
    service.write = { item in
        guard !log.unwritable.contains(item.text ?? "") else { return false }
        log.written.append(item.text ?? "")
        log.changeCount += 1 // writing the clipboard counts as a change, as it does for real
        return true
    }
    service.writeText = {
        log.writtenText.append($0)
        log.changeCount += 1
    }
    service.pressPaste = { log.presses += 1 }
    service.now = { log.clock }
    service.later = { log.schedule($0, $1) }
    service.changeCount = { log.changeCount }
    service.catchUp = {
        log.catchUps += 1
        log.whileCatchingUp()
    }
    service.announce = { message, _, detail in
        log.said.append(message)
        log.details.append(detail)
    }
    return (service, tap, panel, log)
}

@Test func copyingThreeThingsThenPressingCommandVThreeTimesPastesThemInOrderAndEnds() {
    let (service, tap, panel, log) = rig()
    #expect(service.start())
    #expect(tap.isRunning)
    for text in ["a", "b", "c"] { service.collect(copy(text)) }
    #expect(panel.shown.last == ["a", "b", "c"])
    #expect(v(tap, log)) // swallowed: the stack pasted it
    #expect(v(tap, log))
    #expect(log.written == ["a", "b"])
    #expect(v(tap, log))
    #expect(log.written == ["a", "b", "c"])
    #expect(log.presses == 3)
    #expect(!service.isActive) // the last one is gone: the stack is done
    #expect(tap.isRunning) // still watching for a moment, to take a ⌘V held down
    log.advance(1)
    #expect(!tap.isRunning)
    #expect(panel.hidden == 1)
    #expect(log.said.contains("Paste Stack done"))
    let after = v(tap, log)
    #expect(!after) // an ordinary ⌘V again
}

@Test func theFirstPasteEndsCollectingSoLaterCopiesAreNotAddedToAStackBeingPasted() {
    let (service, tap, _, log) = rig()
    service.start()
    service.collect(copy("a"))
    service.collect(copy("b"))
    _ = v(tap, log)
    service.collect(copy("c")) // copied while pasting: not part of the stack
    #expect(words(service.stack) == ["b"])
}

@Test func commandVPassesThroughWhenTheStackHasNothingYet() {
    let (service, tap, _, log) = rig()
    service.start()
    let swallowed = tap.cmdV()
    #expect(!swallowed)
    #expect(log.written.isEmpty)
    #expect(log.presses == 0)
    #expect(service.isActive) // still waiting for copies
}

@Test func aStackNeedsAccessibilityAndATapThatStartsAndSaysWhyNot() {
    let (service, tap, _, log) = rig()
    service.hasAccessibility = { false }
    let first = service.start()
    #expect(!first)
    #expect(tap.starts == 0)
    #expect(log.said == ["Allow Pasteit to press keys first"])
    service.hasAccessibility = { true }
    tap.canStart = false
    let second = service.start()
    #expect(!second)
    #expect(!service.isActive)
    #expect(log.said.last == "A Paste Stack can't start")
}

@Test func aStackStartedFromCopiesIsReadyAtOnce() {
    let (service, tap, panel, log) = rig()
    service.start(with: [copy("x"), copy("y")])
    #expect(panel.shown.last == ["x", "y"])
    #expect(log.said == ["Paste Stack of 2"])
    _ = v(tap, log)
    #expect(log.written == ["x"])
}

@Test func aHeldCommandVDoesNotEmptyTheStackButOnlyWhenThereIsSomethingToHold() {
    let (service, tap, _, log) = rig()
    service.start(with: [copy("a"), copy("b")])
    let first = v(tap, log)
    let held = tap.cmdV(isRepeat: true) // the key repeating: swallowed, nothing pasted
    #expect(first && held)
    #expect(log.written == ["a"])
    let last = v(tap, log)
    #expect(last)
    #expect(log.written == ["a", "b"])
    service.start()
    let heldEmpty = tap.cmdV(isRepeat: true) // nothing in the stack: the key is not ours
    #expect(!heldEmpty)
}

@Test func controlOptionCommandVPastesEverythingLeftAsOneText() {
    let (service, tap, _, log) = rig()
    service.start(with: [copy("a"), copy("b"), copy("c")])
    _ = v(tap, log)
    let all = tap.cmdOptCtrlV()
    #expect(all)
    #expect(log.writtenText == ["b\nc"])
    #expect(log.presses == 2) // the first, then this
    #expect(!service.isActive)
    #expect(log.said.last == "Pasted all 2")
    service.start()
    let none = tap.cmdOptCtrlV()
    #expect(!none) // an empty stack: not ours
}

@Test func undoBringsBackWhatWasPastedAndItPastesAgain() {
    let (service, tap, _, log) = rig()
    service.start(with: [copy("a"), copy("b")])
    _ = v(tap, log)
    service.undo()
    #expect(words(service.stack) == ["a", "b"])
    _ = v(tap, log)
    #expect(log.written == ["a", "a"])
}

@Test func anItemThatCannotBeWrittenIsSkippedAndSaidSo() {
    let (service, tap, _, log) = rig()
    log.unwritable = ["gone"]
    service.start(with: [copy("gone"), copy("b")])
    let used = v(tap, log)
    #expect(used)
    #expect(log.written == ["b"]) // the next one went instead
    #expect(log.presses == 1)
    #expect(log.said.contains("An item is no longer there"))

    let (again, tap2, _, log2) = rig()
    log2.unwritable = ["x", "y"]
    again.start(with: [copy("x"), copy("y")])
    let none = v(tap2, log2)
    #expect(!none) // nothing could be pasted: the key goes through
    #expect(!again.isActive)
}

@Test func aCopyMadeJustBeforePastingJoinsTheStackFirst() {
    let (service, tap, _, log) = rig()
    service.start()
    service.collect(copy("early"))
    log.whileCatchingUp = { service.collect(copy("just copied")) }
    _ = v(tap, log)
    #expect(log.catchUps == 1)
    #expect(log.written == ["early"])
    #expect(words(service.stack) == ["just copied"]) // read before the paste, in the line
}

@Test func aRowCanBePastedOutOfTurnMadeNextOrRemoved() throws {
    let (service, _, _, log) = rig()
    service.start(with: [copy("a"), copy("b"), copy("c")])
    let b = service.stack.entries[1].id, c = service.stack.entries[2].id
    service.pasteNow(b)
    #expect(log.written == ["b"])
    #expect(words(service.stack) == ["a", "c"])
    #expect(!service.stack.collecting)
    service.moveToFront(c)
    #expect(words(service.stack) == ["c", "a"])
    service.discard(c)
    service.discard(service.stack.entries[0].id)
    #expect(!service.isActive) // nothing left: done
}

@Test func endingAndTogglingStopTheTapAndHideThePanel() {
    let (service, tap, panel, log) = rig()
    service.toggle()
    #expect(service.isActive && tap.isRunning)
    service.collect(copy("a"))
    service.toggle()
    #expect(!service.isActive)
    log.advance(1)
    #expect(!tap.isRunning)
    #expect(service.stack.isEmpty)
    #expect(panel.hidden == 1)
    service.start(with: [copy("x")])
    service.start(with: [copy("y")]) // started again: the old one is replaced
    #expect(words(service.stack) == ["y"])
    log.advance(1)
    #expect(tap.isRunning) // the stop that was due for the first end does not stop the new stack's tap
    #expect(tap.stops == 1)
    service.collect(copy("z"))
    #expect(words(service.stack) == ["y", "z"])
}

// MARK: The real tap's reading of keys

@Test func onlyCommandVAndControlOptionCommandVAreTheStacksKeys() {
    let v = kVK_ANSI_V
    #expect(PasteKeyTap.action(keyCode: v, flags: .maskCommand, pasteKey: v) == .next)
    #expect(PasteKeyTap.action(keyCode: v, flags: [.maskCommand, .maskAlternate, .maskControl], pasteKey: v) == .all)
    #expect(PasteKeyTap.action(keyCode: v, flags: [.maskCommand, .maskShift], pasteKey: v) == nil) // Paste and Match Style: left alone
    #expect(PasteKeyTap.action(keyCode: v, flags: [.maskCommand, .maskAlternate], pasteKey: v) == nil)
    #expect(PasteKeyTap.action(keyCode: v, flags: [], pasteKey: v) == nil)
    #expect(PasteKeyTap.action(keyCode: kVK_ANSI_C, flags: .maskCommand, pasteKey: v) == nil)
    #expect(PasteKeyTap.action(keyCode: 6, flags: .maskCommand, pasteKey: 6) == .next) // another layout's key for V
    #expect(PasteKeyTap.action(keyCode: v, flags: [.maskCommand, .maskNonCoalesced], pasteKey: v) == .next) // unrelated flags don't matter
}

@Test func theTapSwallowsWhatTheStackTakesAndIgnoresItsOwnPaste() throws {
    let tap = PasteKeyTap()
    var pasted: [Bool] = []
    tap.onPaste = { isRepeat in
        pasted.append(isRepeat)
        return true
    }
    let press = try #require(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true))
    press.flags = .maskCommand
    let swallowed = tap.receive(.keyDown, press)
    #expect(swallowed)
    #expect(pasted == [false])
    press.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
    _ = tap.receive(.keyDown, press)
    #expect(pasted == [false, true]) // told it is a repeat

    let own = try #require(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true))
    own.flags = .maskCommand
    own.setIntegerValueField(.eventSourceUserData, value: Paster.ownEvents) // the paste Pasteit sends itself
    let ownSwallowed = tap.receive(.keyDown, own)
    #expect(!ownSwallowed)
    #expect(pasted.count == 2)

    tap.onPaste = { _ in false } // the stack declines: the key goes on to the app
    let declined = tap.receive(.keyDown, press)
    #expect(!declined)
    let other = try #require(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true))
    other.flags = .maskCommand
    let otherSwallowed = tap.receive(.keyDown, other)
    #expect(!otherSwallowed)
    let timeout = tap.receive(.tapDisabledByTimeout, press)
    #expect(!timeout)
}

// MARK: Copies, the panel and the key

@Test func aStoredCopyIsHandedToWhoeverCollects() {
    let pasteboard = privatePasteboard()
    let store = ClipStore(folder: scratchFolder())
    let watcher = ClipboardWatcher(pasteboard: pasteboard, store: store)
    watcher.settle = 0
    var collected: [String] = []
    watcher.onCopy = { collected.append($0.text ?? "") }
    pasteboard.clearContents()
    pasteboard.setString("first copy", forType: .string)
    watcher.poll()
    #expect(collected == ["first copy"])
    watcher.poll() // the same copy is not handed over twice
    #expect(collected == ["first copy"])
    pasteboard.clearContents()
    pasteboard.setString("first copy", forType: .string) // copied again: moves to the front, and is handed over again
    watcher.poll()
    #expect(collected == ["first copy", "first copy"])
}

@MainActor private func entries(_ texts: [String]) -> [StackEntry] { texts.map { StackEntry(item: .text($0)) } }

@Test @MainActor func thePanelShowsAtMostSevenRowsAndGrowsWithTheStack() {
    _ = NSApplication.shared
    let view = StackPanelView(frame: NSRect(x: 0, y: 0, width: StackPanelView.width, height: 300))
    view.update(entries: entries(["a", "b", "c"]), collecting: true, canUndo: false)
    #expect(view.shownRows == 3)
    view.update(entries: entries((1...12).map(String.init)), collecting: false, canUndo: true)
    #expect(view.shownRows == StackPanelView.maxRows)
    #expect(StackPanelView.height(rows: 0) == StackPanelView.height(rows: 1)) // an empty stack still has a line to say what to do
    #expect(StackPanelView.height(rows: 3) > StackPanelView.height(rows: 2))
    let firstRow = CGPoint(x: 100, y: StackPanelView.headerHeight + 5)
    #expect(view.row(at: firstRow) == 0)
    #expect(view.row(at: CGPoint(x: 100, y: StackPanelView.headerHeight + StackPanelView.rowHeight * 2 + 5)) == 2)
    #expect(view.row(at: CGPoint(x: 100, y: 10)) == nil) // the header
    #expect(view.row(at: CGPoint(x: 100, y: StackPanelView.headerHeight + StackPanelView.rowHeight * 7 + 5)) == nil) // past the last
}

@Test @MainActor func theStackIsAShortcutOfItsOwnAndAMenuItem() {
    #expect(ShortcutSlot.stack.title == "Start or end a Paste Stack")
    #expect(ShortcutSlot.allCases.count == 4)
    #expect(Set(ShortcutSlot.allCases.map(\.defaultCombo)).count == 4)
}

// MARK: Found in review

@Test func pastesPressedTooCloseTogetherWaitTheirTurnInOrder() {
    let (service, tap, _, log) = rig()
    service.start(with: [copy("a"), copy("b"), copy("c")])
    let first = tap.cmdV()
    log.advance(0.05)
    let second = tap.cmdV() // 50 ms later: the app has not read "a" yet
    log.advance(0.03)
    let third = tap.cmdV()
    #expect(first && second && third) // all taken: none leaks through as an ordinary ⌘V
    #expect(log.written == ["a"]) // "b" and "c" wait
    log.advance(0.1)
    #expect(log.written == ["a", "b"])
    log.advance(0.2)
    #expect(log.written == ["a", "b", "c"]) // in order, each at least a gap after the one before
    #expect(log.presses == 3)
}

@Test func aCommandVInOneOfPasteitsOwnWindowsIsLeftAlone() {
    let (service, tap, _, log) = rig()
    service.start(with: [copy("a"), copy("b")])
    var inOwnWindow = true
    service.pasteitHasKeyboard = { inOwnWindow }
    let own = v(tap, log)
    #expect(!own) // the tray's search box, the editor and Settings get their own paste
    #expect(words(service.stack) == ["a", "b"]) // nothing was taken from the stack
    inOwnWindow = false
    let elsewhere = v(tap, log)
    #expect(elsewhere)
    #expect(log.written == ["a"])
}

@Test func aStackEndsWhenItsKeyAccessIsLostAndSaysSo() {
    let (service, tap, _, log) = rig()
    service.start(with: [copy("a"), copy("b")])
    service.checkHealth() // all well
    #expect(service.isActive)
    tap.healthy = false // macOS switched the tap off and it won't come back
    service.checkHealth()
    #expect(!service.isActive)
    #expect(log.said.last == "Paste Stack ended: Pasteit lost its keyboard access")

    let (second, tap2, _, log2) = rig()
    second.start(with: [copy("a")])
    second.hasAccessibility = { false } // withdrawn in System Settings while the stack is on
    let pressed = v(tap2, log2)
    #expect(!pressed) // the key goes through: nothing was taken, nothing swallowed
    #expect(!second.isActive)
    #expect(log2.written.isEmpty)
}

@Test func aCopyYouMakeAfterThePastingBeganGetsItsOwnCommandV() {
    let (service, tap, _, log) = rig()
    service.start(with: [copy("a"), copy("b"), copy("c")])
    let first = v(tap, log)
    #expect(first)
    log.changeCount += 1 // you copy a password: not the stack's doing
    let yours = v(tap, log)
    #expect(!yours) // that ⌘V pastes it, as it would without a stack
    #expect(log.written == ["a"])
    let next = v(tap, log)
    #expect(next) // and the stack carries on with its next
    #expect(log.written == ["a", "b"])
}

@Test func startingWithTheHistoryPausedSaysCopiesWillNotBeAdded() {
    let (service, _, _, log) = rig()
    service.collectionWarning = { "The history is paused, so what you copy is not added." }
    service.start()
    #expect(log.details.last == "The history is paused, so what you copy is not added.")
}

@Test func pastingAllKeepsPicturesInTheStackAndCountsOnlyWhatWasPasted() {
    let (service, tap, _, log) = rig()
    let picture = ClipItem.image(Data([1, 2, 3]))
    service.start(with: [copy("a"), picture, copy("b")])
    let all = tap.cmdOptCtrlV()
    #expect(all)
    #expect(log.writtenText == ["a\nb"])
    #expect(service.isActive) // a picture is left
    #expect(service.stack.entries.map(\.item.kind) == [.image])
    #expect(log.said.last == "Pasted 2")
    let onlyPictures = tap.cmdOptCtrlV()
    #expect(onlyPictures) // taken, with a note: there is nothing to paste as text
    #expect(log.said.last == "There are no words in the stack")
    #expect(log.writtenText.count == 1)
}

@Test func aHeldCommandVIsStillTakenForAMomentAfterTheLastItemWasPasted() {
    let (service, tap, _, log) = rig()
    service.start(with: [copy("only")])
    let pasted = v(tap, log)
    #expect(pasted)
    #expect(!service.isActive)
    let repeatNow = tap.cmdV(isRepeat: true) // the key still down: its repeats are not pasted again by the app
    #expect(repeatNow)
    #expect(log.written == ["only"])
    let ordinary = tap.cmdV() // a new press is an ordinary ⌘V, even in the grace time
    #expect(!ordinary)
    log.advance(1)
    #expect(!tap.isRunning) // then the tap goes off, and not from inside its own callback
    let late = tap.cmdV(isRepeat: true)
    #expect(!late)
}

@Test func theStackEndingFromInsideACommandVLeavesTheTapToBeStoppedLater() {
    let (service, tap, _, log) = rig()
    service.start(with: [copy("only")])
    _ = v(tap, log) // the last paste ends the stack within the tap's own callback
    #expect(tap.stops == 0) // the tap was not torn down in there
    log.advance(1)
    #expect(tap.stops == 1)
}
