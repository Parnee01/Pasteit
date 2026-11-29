import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Pasteit

// Fixes that came out of the review of the whole app (2026-11-23), each with the case that was wrong.

@Test func searchFindsAWordWhateverItsCapitalsAccentsOrWayOfWritingTheAccent() {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("Café au lait"))
    store.add(.text("re\u{301}sume\u{301} final")) // accents written as a letter and a separate mark, as a file name from Finder has them
    #expect(store.search("cafe").count == 1)
    #expect(store.search("CAFÉ").count == 1)
    #expect(store.search("résumé").count == 1) // typed in one piece
    #expect(store.search("resume").count == 1)
    #expect(store.search("lait cafe").count == 1) // every word, in any order
    #expect(store.search("zzz").isEmpty)
}

@Test func aPinnedCopyIsFoundTheSameWay() throws {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("Café au lait"))
    let pinboards = PinboardStore(folder: scratchFolder())
    let board = pinboards.addBoard(named: "Menu")
    _ = pinboards.pin(try #require(store.items.first), from: store, to: board.id)
    #expect(pinboards.search("cafe", in: board.id).count == 1)
    #expect(pinboards.search("tea", in: board.id).isEmpty)
}

@Test func copyingTheSameThingFromAnotherAppUpdatesWhatSearchKnowsAboutIt() {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("hello", appID: "com.apple.Safari", appName: "Safari"))
    #expect(store.search("safari").count == 1) // search has now looked at it
    store.add(.text("hello", appID: "com.apple.Notes", appName: "Notes"))
    #expect(store.items.count == 1)
    #expect(store.search("notes").count == 1)
    #expect(store.search("safari").isEmpty) // it said Safari until the next edit or restart
}

@Test func aSmallerLimitDeletesTheOldestAndTellsTheOpenTray() {
    let store = ClipStore(folder: scratchFolder())
    for n in 1...5 { store.add(.text("copy \(n)")) }
    var changes = 0
    store.onChange = { changes += 1 }
    #expect(store.count(beyond: 2) == 3) // what Settings says before it asks
    #expect(store.count(beyond: 10) == 0)
    store.limit = 2
    #expect(store.items.map(\.text) == ["copy 5", "copy 4"])
    #expect(changes == 1) // the tray reloads: it showed the three that went
}

// MARK: The tray

/// A tray over a history "a", "b", … (a is the newest), never shown, with what it was asked to do written down.
@MainActor private func trayBench(_ texts: [String] = ["a", "b", "c", "d", "e", "f", "g", "h"]) -> (controller: PasteController, pinboards: PinboardStore, chosen: Chosen) {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    for text in texts.reversed() { store.add(.text(text)) }
    let pinboards = PinboardStore(folder: scratchFolder())
    let controller = PasteController(store: store, pinboards: pinboards)
    let chosen = Chosen()
    controller.choose = { chosen.items.append(($0.text ?? "", $1)) }
    controller.announce = { _, _ in }
    controller.prepare()
    return (controller, pinboards, chosen)
}

private final class Chosen { var items: [(text: String, plain: Bool)] = [] }

@MainActor private func markedTexts(_ controller: PasteController) -> [String] { controller.markedItems.map { $0.text ?? "" } }

@Test @MainActor func theFunnelNextToTheSearchBoxOpensTheFilterMenuWhenClicked() {
    let (controller, _, _) = trayBench()
    var menus = 0
    controller.presentMenu = { menu, _, _ in menus += 1 }
    let button = controller.currentView.filterButton
    #expect(button.target === controller)
    _ = button.sendAction(button.action, to: button.target) // a click
    #expect(menus == 1) // it only had a tooltip: ⌘F was the one way in
}

@Test @MainActor func aShiftDoubleClickPastesThatCopyAloneAsPlainText() {
    let (controller, _, chosen) = trayBench()
    controller.currentView.cards.onModifiedClick(3, .shift) // the first click of the pair marks a range from the selected copy
    #expect(controller.bulk.count == 4)
    controller.currentView.cards.onChoose(3, true) // the second click
    #expect(chosen.items.count == 1) // it pasted all four, joined, with a "Combined" item added to the history
    #expect(chosen.items.first?.text == "d")
    #expect(chosen.items.first?.plain == true)
}

@Test @MainActor func shiftArrowsTakeTheRangeBackAndAPlainMoveStartsANewOne() {
    let (controller, _, _) = trayBench()
    _ = controller.handle(keyEvent(kVK_RightArrow, flags: .shift))
    _ = controller.handle(keyEvent(kVK_RightArrow, flags: .shift))
    #expect(markedTexts(controller) == ["a", "b", "c"])
    _ = controller.handle(keyEvent(kVK_LeftArrow, flags: .shift)) // back: the copy left behind is no longer marked
    #expect(markedTexts(controller) == ["a", "b"])
    for _ in 0..<3 { _ = controller.handle(keyEvent(kVK_RightArrow)) } // plain moves, to e
    #expect(controller.selectedItem?.text == "e")
    _ = controller.handle(keyEvent(kVK_RightArrow, flags: .shift)) // a new range from here: not from the old a
    #expect(markedTexts(controller) == ["a", "b", "e", "f"])
}

@Test @MainActor func aMarkTakenOffLeavesNothingForALaterShiftArrowToStartFrom() {
    let (controller, _, _) = trayBench()
    controller.currentView.cards.onModifiedClick(1, .command)
    controller.currentView.cards.onModifiedClick(1, .command) // marked, then not
    #expect(markedTexts(controller).isEmpty)
    for _ in 0..<5 { _ = controller.handle(keyEvent(kVK_RightArrow)) }
    _ = controller.handle(keyEvent(kVK_RightArrow, flags: .shift))
    #expect(markedTexts(controller) == ["g", "h"]) // it was b to h: ⌘⌫ would have deleted seven copies
}

@Test @MainActor func clearingTheSearchWithItsCrossShowsEverythingAgain() {
    let (controller, _, _) = trayBench()
    let search = controller.currentView.search
    search.stringValue = "b"
    controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    #expect(controller.currentView.cards.items.count == 1)
    search.stringValue = "" // what the ✕ does: it types nothing, so no "text changed" comes
    controller.searchFieldDidEndSearching(search)
    #expect(controller.currentView.cards.items.count == 8)
}

@Test @MainActor func pinningSeveralCopiesKeepsTheirOrder() {
    let (controller, pinboards, _) = trayBench()
    _ = pinboards.addBoard(named: "Work")
    controller.currentView.cards.onModifiedClick(0, .command)
    controller.currentView.cards.onModifiedClick(2, .command)
    controller.currentView.cards.onModifiedClick(4, .command)
    _ = controller.handle(keyEvent(kVK_ANSI_P, "p", flags: .command))
    #expect(pinboards.boards[0].items.map(\.text) == ["a", "c", "e"]) // c, a was the order they went in
}

@Test @MainActor func theChangesMenuOfAHugeTextIsNotWorkedOutBeforeItOpens() throws {
    let (controller, _, _) = trayBench()
    let huge = String(repeating: "line of a log file\n", count: 12_000) // over 200,000 characters
    let menu = controller.makeTransformMenu(for: huge)
    let group = menu.items.first(where: { $0.title == "Lines" })
    let lines = try #require(group?.submenu)
    let allEnabled = lines.items.allSatisfy { $0.isEnabled }
    #expect(allEnabled) // not tried on all 39 changes first: that froze the tray for seconds
}

// MARK: Typed snippets

@Test @MainActor func whatWasTypedBeforeALongPauseDoesNotFinishAnAbbreviationSomewhereElse() {
    final class Target: ExpansionTarget {
        var deleted: [Int] = []
        func replace(deleting: Int, with text: String, caretFromEnd: Int?) { deleted.append(deleting) }
    }
    let target = Target()
    let expander = SnippetExpander(target: target)
    var clock = Date(timeIntervalSince1970: 1_000)
    expander.now = { clock }
    var item = ClipItem.text("Best regards")
    item.trigger = ";sig"
    expander.snippets = [item]
    expander.handle(.text(";"))
    clock = clock.addingTimeInterval(SnippetExpander.forgetAfter + 1) // the user went away and typed on elsewhere
    expander.handle(.text("sig"))
    #expect(target.deleted.isEmpty) // it would have deleted four characters of the other app's text
    expander.handle(.text(";"))
    clock = clock.addingTimeInterval(1)
    expander.handle(.text("sig"))
    #expect(target.deleted == [4]) // a normal pace still expands
}

@Test @MainActor func commandCCopiesTheChosenCopyOrAllTheMarkedOnesAndSaysNoWhenThereIsNothing() {
    let (controller, _, _) = trayBench()
    var copied: [String] = []
    controller.copy = { copied.append($0.text ?? "") }
    #expect(controller.copyChosen())
    #expect(copied == ["a"]) // the chosen card
    controller.currentView.cards.onModifiedClick(1, .command)
    controller.currentView.cards.onModifiedClick(2, .command)
    #expect(controller.copyChosen())
    #expect(copied.last == "b\nc") // the marked two, as one text
    let empty = PasteController(store: ClipStore(folder: scratchFolder()), pinboards: PinboardStore(folder: scratchFolder()))
    empty.prepare()
    #expect(!empty.copyChosen())
}
