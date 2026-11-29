import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Pasteit

@Test func severalCopiesBecomeOneTextInOrderWhateverTheSeparator() {
    let items = [ClipItem.text("alpha"), .text("https://example.com"), .text("#FF8800"), .files(["/tmp/a.txt", "/tmp/b.txt"]), .text("omega")]
    #expect(MultiPaste.joined(items, separator: .lineBreak) == "alpha\nhttps://example.com\n#FF8800\n/tmp/a.txt\n/tmp/b.txt\nomega")
    #expect(MultiPaste.joined([.text("a"), .text("b"), .text("c")], separator: .comma) == "a, b, c")
    #expect(MultiPaste.joined([.text("a"), .text("b")], separator: .space) == "a b")
    #expect(MultiPaste.joined([.text("a"), .text("b")], separator: .tab) == "a\tb")
    #expect(MultiPaste.joined([.text("a"), .text("b")], separator: .none) == "ab")
    #expect(MultiPaste.Separator.allCases.count == 5)
}

@Test func picturesHaveNoWordsAndNothingLeftIsNil() {
    let picture = ClipItem.image(Data([1, 2, 3]))
    #expect(MultiPaste.joined([.text("a"), picture, .text("b")], separator: .lineBreak) == "a\nb")
    #expect(MultiPaste.joined([picture], separator: .lineBreak) == nil)
    #expect(MultiPaste.joined([], separator: .lineBreak) == nil)
}

/// A tray over a history "a" to "e" (a is the newest), never shown, with what it was asked to do written down.
private final class Log {
    var chosen: [(text: String, plain: Bool)] = []
    var copied: [String] = []
    var said: [String] = []
    var stacks: [[String]] = []
}

@MainActor private func bench(_ texts: [String] = ["a", "b", "c", "d", "e"]) -> (controller: PasteController, store: ClipStore, pinboards: PinboardStore, log: Log) {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    for text in texts.reversed() { store.add(.text(text)) }
    let pinboards = PinboardStore(folder: scratchFolder())
    let controller = PasteController(store: store, pinboards: pinboards)
    let log = Log()
    controller.choose = { log.chosen.append(($0.text ?? "", $1)) }
    controller.copy = { log.copied.append($0.text ?? "") }
    controller.announce = { message, _ in log.said.append(message) }
    controller.startStack = { log.stacks.append($0.map { $0.text ?? "" }) }
    controller.prepare()
    return (controller, store, pinboards, log)
}

@MainActor private func shown(_ controller: PasteController) -> [String] { controller.currentView.cards.items.map { $0.text ?? "" } }
@MainActor private func markedTexts(_ controller: PasteController) -> [String] { controller.markedItems.map { $0.text ?? "" } }

@Test @MainActor func commandClickMarksAndUnmarksAndShiftClickMarksARange() {
    let (controller, _, _, _) = bench()
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(2, .command)
    #expect(markedTexts(controller) == ["a", "c"])
    #expect(controller.bulk.count == 2)
    controller.currentView.cards.onModifiedClick(2, .command) // marked again: off
    #expect(markedTexts(controller) == ["a"])
    #expect(controller.bulk.isEmpty) // one marked is not yet "several"
    controller.currentView.cards.onModifiedClick(4, .shift) // from the last one clicked (c, just unmarked) to here
    #expect(markedTexts(controller) == ["a", "c", "d", "e"])
    #expect(controller.currentView.cards.marked.count == 4)
    #expect(controller.currentView.count.stringValue == "4 selected")
}

@Test @MainActor func shiftArrowsMarkTheCopiesThePositionPasses() {
    let (controller, _, _, _) = bench()
    _ = controller.handle(keyEvent(kVK_RightArrow, flags: .shift))
    #expect(markedTexts(controller) == ["a", "b"]) // where it was and where it went
    _ = controller.handle(keyEvent(kVK_RightArrow, flags: .shift))
    #expect(markedTexts(controller) == ["a", "b", "c"])
    #expect(controller.selectedItem?.text == "c")
    _ = controller.handle(keyEvent(kVK_RightArrow)) // a plain arrow moves without changing the marks
    #expect(markedTexts(controller) == ["a", "b", "c"])
    #expect(controller.selectedItem?.text == "d")
}

@Test @MainActor func escapeClearsTheMarksBeforeTheWordsAndMarksFollowWhatIsShown() {
    let (controller, _, _, _) = bench()
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(1, .command)
    controller.currentView.search.stringValue = "b"
    controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    #expect(shown(controller) == ["b"])
    #expect(markedTexts(controller) == ["b"]) // "a" is out of view, so it is no longer marked: nothing is done to what is not seen
    controller.currentView.search.stringValue = ""
    controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    controller.currentView.cards.onModifiedClick(3, .command)
    #expect(markedTexts(controller) == ["b", "d"])
    _ = controller.handle(keyEvent(kVK_Escape))
    #expect(controller.marked.isEmpty)
    #expect(controller.currentView.count.stringValue == "5 items")
}

@Test @MainActor func changingTabForgetsTheMarks() {
    let (controller, _, pinboards, _) = bench()
    let board = pinboards.addBoard(named: "Work")
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(1, .command)
    controller.selectTab(.board(board.id))
    #expect(controller.marked.isEmpty)
}

@Test @MainActor func returnPastesSeveralMarkedAsOneTextAndKeepsItInTheHistory() throws {
    let (controller, store, _, log) = bench()
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(2, .command)
    let used = controller.handle(keyEvent(kVK_Return))
    #expect(used)
    #expect(log.chosen.count == 1)
    #expect(log.chosen.first?.text == "a\nc")
    #expect(log.chosen.first?.plain == true)
    let front = try #require(store.items.first)
    #expect(front.text == "a\nc")
    #expect(front.appName == "Combined")
}

@Test @MainActor func oneMarkedCopyIsPastedLikeAnyOtherAndTheMenuChoosesTheSeparator() throws {
    let (controller, _, _, log) = bench()
    controller.currentView.cards.onModifiedClick(1, .command)
    _ = controller.handle(keyEvent(kVK_Return))
    #expect(log.chosen.map(\.text) == ["b"]) // the selected copy, as before
    #expect(controller.marked.isEmpty) // and that is the end of that mark: it belonged to that opening of the tray
    controller.currentView.cards.onModifiedClick(1, .command)
    controller.currentView.cards.onModifiedClick(3, .command) // marked: b, d
    let menu = try #require(controller.currentView.cards.menuFor(3))
    #expect(menu.items.first?.title == "Paste 2 Items")
    let joined = try #require(menu.items.first { $0.title == "Paste Joined By" }?.submenu)
    #expect(joined.items.map(\.title) == ["New Line", "Space", "Comma", "Tab", "Nothing"])
    (joined.items[2].target as? MenuAction)?.fire()
    #expect(log.chosen.last?.text == "b, d")
    #expect(controller.marked.isEmpty) // pasted: no longer marked
}

@Test @MainActor func commandCCopiesTheMarkedOnesTogether() {
    let (controller, _, _, log) = bench()
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(4, .command)
    _ = controller.handle(keyEvent(kVK_ANSI_C, "c", flags: .command))
    #expect(log.copied == ["a\ne"])
}

@Test @MainActor func markedPicturesAloneHaveNoWordsAndSaySo() throws {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    for color in [NSColor.systemRed, .systemBlue] {
        let png = makePNG(color: color)
        store.add(.image(png), imageData: png)
    }
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    var said: [String] = []
    var chosen = 0
    controller.announce = { message, _ in said.append(message) }
    controller.choose = { _, _ in chosen += 1 }
    controller.prepare()
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(1, .command)
    _ = controller.handle(keyEvent(kVK_Return))
    #expect(chosen == 0)
    #expect(said == ["There are no words in what is marked"])
}

@Test @MainActor func commandPPinsAllTheMarkedCopiesAndSaysHowMany() {
    let (controller, store, pinboards, log) = bench()
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(1, .command)
    controller.currentView.cards.onModifiedClick(2, .command)
    _ = controller.handle(keyEvent(kVK_ANSI_P, "p", flags: .command))
    #expect(pinboards.boards.map(\.name) == ["Pinboard"]) // one is made when there is none
    #expect(Set(pinboards.boards[0].items.compactMap(\.text)) == ["a", "b", "c"])
    #expect(store.items.count == 5) // pinning copies: the history is as it was
    #expect(log.said == ["Pinned 3 to Pinboard"])
    #expect(controller.marked.isEmpty)
}

@Test @MainActor func commandDeleteRemovesAllTheMarkedFromWhereTheyLive() {
    let (controller, store, _, _) = bench()
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(3, .command)
    _ = controller.handle(keyEvent(kVK_Delete, flags: .command))
    #expect(store.items.map { $0.text ?? "" } == ["b", "c", "e"])
    #expect(controller.marked.isEmpty)
}

@Test @MainActor func deletingSeveralPinnedOnesAsksOnceWhenSomethingWasWrittenByHand() throws {
    let (controller, _, pinboards, _) = bench([])
    let board = pinboards.addBoard(named: "Work")
    pinboards.addSnippet(text: "plain", name: nil, trigger: nil, isTemplate: false, to: board.id)
    pinboards.addSnippet(text: "signature", name: "Signature", trigger: ";sig", isTemplate: false, to: board.id)
    pinboards.addSnippet(text: "address", name: "Address", trigger: ";addr", isTemplate: false, to: board.id)
    controller.selectTab(.board(board.id))
    var asked: [String] = []
    var answer = false
    controller.confirm = { title, _, _ in
        asked.append(title)
        return answer
    }
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(1, .command)
    controller.currentView.cards.onModifiedClick(2, .command)
    _ = controller.handle(keyEvent(kVK_Delete, flags: .command))
    #expect(asked == ["Delete 3 items?"]) // once, for all
    #expect(pinboards.board(board.id)?.items.count == 3) // said no
    answer = true
    _ = controller.handle(keyEvent(kVK_Delete, flags: .command))
    #expect(pinboards.board(board.id)?.items.isEmpty == true)
}

@Test @MainActor func shiftCommandCStartsAPasteStackFromTheMarkedOrTheSelectedCopy() {
    let (controller, _, _, log) = bench()
    controller.currentView.cards.onModifiedClick(1, .command)
    controller.currentView.cards.onModifiedClick(3, .command)
    let used = controller.handle(keyEvent(kVK_ANSI_C, "c", flags: [.command, .shift]))
    #expect(used)
    #expect(log.stacks == [["b", "d"]]) // in the order shown
    #expect(controller.marked.isEmpty)
    controller.prepare()
    controller.currentView.cards.selected = 2
    _ = controller.handle(keyEvent(kVK_ANSI_C, "c", flags: [.command, .shift])) // nothing marked: the selected copy alone
    #expect(log.stacks.last == ["c"])
}

@Test @MainActor func theHintBarAndMenuChangeWhileSeveralAreMarked() throws {
    let (controller, _, _, _) = bench()
    let normal = try #require(controller.currentView.cards.menuFor(1))
    #expect(normal.items.contains { $0.title == "Select" })
    (normal.items.first { $0.title == "Select" }?.target as? MenuAction)?.fire()
    #expect(controller.marked.count == 1)
    let again = try #require(controller.currentView.cards.menuFor(1))
    #expect(again.items.contains { $0.title == "Deselect" })
    controller.currentView.cards.onModifiedClick(3, .command)
    #expect(controller.currentView.hints.hints.map(\.label) == HintsView.markedHints.map(\.label))
    let unmarked = try #require(controller.currentView.cards.menuFor(0)) // right-click on a copy that is not marked: its own menu
    #expect(unmarked.items.contains { $0.title == "Paste" })
    controller.clearMarks()
    #expect(controller.currentView.hints.hints.map(\.label) == HintsView.historyHints.map(\.label))
}

@Test @MainActor func marksAreForgottenWhenTheTrayClosesAndAfterEachBulkAction() {
    let (controller, _, _, log) = bench()
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(1, .command)
    controller.hide() // closed without doing anything
    #expect(controller.marked.isEmpty)
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(1, .command)
    _ = controller.handle(keyEvent(kVK_ANSI_C, "c", flags: .command))
    #expect(log.copied == ["a\nb"])
    #expect(controller.marked.isEmpty)
    controller.currentView.cards.onModifiedClick(3, .command) // a later opening starts with nothing marked
    #expect(controller.bulk.isEmpty)
}

@Test @MainActor func aNumberKeyOrDoubleClickChoosesThatCardAndReturnChoosesTheMarkedOnes() {
    let (controller, _, _, log) = bench()
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(1, .command)
    _ = controller.handle(keyEvent(kVK_ANSI_3, "3", flags: .command)) // card 3 is not one of the marked
    #expect(log.chosen.map(\.text) == ["c"])
    #expect(controller.marked.isEmpty) // choosing closed the tray
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(1, .command)
    controller.currentView.cards.onChoose(1, false) // a double-click on a marked card: the marked go together
    #expect(log.chosen.last?.text == "a\nb")
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(1, .command)
    controller.currentView.cards.selected = 4 // the selection is on a card that is not marked
    _ = controller.handle(keyEvent(kVK_Return))
    #expect(log.chosen.last?.text == "a\nb") // Return pastes what is marked
}

@Test @MainActor func commandNInTheHistoryWritesATextItemEvenWhileSearchingSeveralLists() {
    let (controller, _, pinboards, _) = bench()
    var opened: [(item: ClipItem?, board: UUID?)] = []
    controller.openEditor = { item, board, done in
        opened.append((item, board))
        done(.cancelled)
    }
    controller.setFilter(SearchFilter(places: [.history]))
    _ = controller.handle(keyEvent(kVK_ANSI_N, "n", flags: .command))
    #expect(opened.count == 1)
    #expect(opened[0].item == nil && opened[0].board == nil) // a text item, not a snippet
    #expect(pinboards.boards.isEmpty) // and no pinboard was made behind the user's back
}

@Test func aTemplateAmongSeveralIsFilledInLikeOnePastedAlone() {
    var template = ClipItem.text("Hi {clipboard}, see you {date}")
    template.isTemplate = true
    let plain = ClipItem.text("raw {date} stays") // not a template: its braces are words
    let joined = MultiPaste.joined([template, plain], separator: .lineBreak, fill: { "filled(" + $0 + ")" })
    #expect(joined == "filled(Hi {clipboard}, see you {date})\nraw {date} stays")
    // The real placeholders, with a made-up clipboard (a test never reads the real one).
    let real = MultiPaste.joined([template], separator: .none, fill: { Placeholders.fill($0, clipboard: { "Anna" }).text }) ?? ""
    #expect(real.hasPrefix("Hi Anna, see you ") && !real.contains("{date}"))
}
