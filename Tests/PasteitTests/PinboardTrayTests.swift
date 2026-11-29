import AppKit
import Carbon.HIToolbox
import Testing
@testable import Pasteit

/// A tray over a history of the given texts (newest first) and pinboards of the given names, never shown.
@MainActor private func tray(history texts: [String] = [], boards names: [String] = []) -> (controller: PasteController, store: ClipStore, pinboards: PinboardStore, said: Said) {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    for text in texts.reversed() { store.add(.text(text)) }
    let pinboards = PinboardStore(folder: scratchFolder())
    for name in names { pinboards.addBoard(named: name) }
    let controller = PasteController(store: store, pinboards: pinboards)
    let said = Said()
    controller.announce = { message, _ in said.messages.append(message) }
    controller.prepare()
    return (controller, store, pinboards, said)
}

private final class Said { var messages: [String] = [] }

@Test @MainActor func theTabsAreTheHistoryAndEachPinboard() {
    let (controller, _, pinboards, _) = tray(history: ["a"], boards: ["Work", "Home"])
    let titles = controller.currentView.tabs.entries.map(\.title)
    #expect(titles == ["History", "Work", "Home"])
    #expect(controller.currentView.tabs.entries.first?.color == nil)
    #expect(controller.currentView.tabs.entries[1].color == pinboards.boards[0].color.color)
}

@Test @MainActor func tabAndShiftTabAndBracketsMoveBetweenTabsAndWrapAround() {
    let (controller, _, pinboards, _) = tray(history: ["a"], boards: ["Work", "Home"])
    let work = pinboards.boards[0].id, home = pinboards.boards[1].id
    _ = controller.handle(keyEvent(kVK_Tab))
    #expect(controller.tab == .board(work))
    _ = controller.handle(keyEvent(kVK_ANSI_RightBracket, "]", flags: .command))
    #expect(controller.tab == .board(home))
    _ = controller.handle(keyEvent(kVK_Tab)) // past the last: round to the history
    #expect(controller.tab == .history)
    _ = controller.handle(keyEvent(kVK_Tab, flags: .shift)) // back past the first: round to the last
    #expect(controller.tab == .board(home))
    _ = controller.handle(keyEvent(kVK_ANSI_LeftBracket, "[", flags: .command))
    #expect(controller.tab == .board(work))
}

@Test @MainActor func withoutPinboardsTabDoesNothingButIsStillUsed() {
    let (controller, _, _, _) = tray(history: ["a"])
    let used = controller.handle(keyEvent(kVK_Tab))
    #expect(used)
    #expect(controller.tab == .history)
}

@Test @MainActor func aPinboardShowsItsOwnItemsAndSearchStaysInsideIt() {
    let (controller, store, pinboards, _) = tray(history: ["history one"], boards: ["Work"])
    let work = pinboards.boards[0]
    pinboards.addSnippet(text: "Kind regards", name: "Signature", trigger: ";sig", isTemplate: false, to: work.id)
    pinboards.addSnippet(text: "https://example.com", name: nil, trigger: nil, isTemplate: false, to: work.id)
    controller.selectTab(.board(work.id))
    #expect(controller.currentView.cards.items.count == 2)
    #expect(controller.currentView.cards.boardColor == work.color.color)
    controller.currentView.search.stringValue = "sig"
    controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    #expect(controller.currentView.cards.items.count == 1)
    #expect(controller.currentView.cards.items.first?.name == "Signature")
    controller.selectTab(.history) // switching clears the search
    #expect(controller.currentView.search.stringValue.isEmpty)
    #expect(controller.currentView.cards.items.count == store.items.count)
    #expect(controller.currentView.cards.boardColor == nil)
}

@Test @MainActor func aTabWhosePinboardIsGoneIsTheHistory() {
    let (controller, _, pinboards, _) = tray(history: ["a"], boards: ["Work"])
    controller.selectTab(.board(pinboards.boards[0].id))
    pinboards.deleteBoard(pinboards.boards[0].id)
    controller.selectTab(.history)
    #expect(controller.tab == .history)
    controller.selectTab(.board(UUID())) // a pinboard that was never there: nothing happens
    #expect(controller.tab == .history)
}

@Test @MainActor func commandPPinsToTheLastUsedPinboardAndMakesOneWhenThereIsNone() {
    let (controller, _, pinboards, said) = tray(history: ["one", "two"])
    var remembered: UUID?
    controller.rememberPinboard = { remembered = $0 }
    let used = controller.handle(keyEvent(kVK_ANSI_P, "p", flags: .command)) // no pinboard yet: one is made
    #expect(used)
    #expect(pinboards.boards.map(\.name) == ["Pinboard"])
    #expect(pinboards.boards[0].items.map { $0.text ?? "" } == ["one"])
    #expect(said.messages == ["Pinned to Pinboard"])
    #expect(remembered == pinboards.boards[0].id)

    let other = pinboards.addBoard(named: "Other")
    controller.lastPinboard = other.id
    _ = controller.handle(keyEvent(kVK_RightArrow))
    _ = controller.handle(keyEvent(kVK_ANSI_P, "p", flags: .command))
    #expect(pinboards.board(other.id)?.items.map { $0.text ?? "" } == ["two"])
}

@Test @MainActor func commandPDoesNothingInsideAPinboard() {
    let (controller, _, pinboards, said) = tray(history: ["a"], boards: ["Work"])
    controller.selectTab(.board(pinboards.boards[0].id))
    _ = controller.handle(keyEvent(kVK_ANSI_P, "p", flags: .command))
    #expect(said.messages.isEmpty)
    #expect(pinboards.boards[0].items.isEmpty)
}

@Test @MainActor func droppingACardOnATabPinsAHistoryCopyAndMovesAPinnedItem() throws {
    let (controller, store, pinboards, said) = tray(history: ["from history"], boards: ["A", "B"])
    let a = pinboards.boards[0].id, b = pinboards.boards[1].id
    let item = try #require(store.items.first)
    let pinned = controller.drop(itemID: item.id, on: .board(a))
    #expect(pinned)
    #expect(pinboards.board(a)?.items.count == 1)
    #expect(said.messages.last == "Pinned to A")
    let pinnedID = try #require(pinboards.board(a)?.items.first?.id)
    let moved = controller.drop(itemID: pinnedID, on: .board(b))
    #expect(moved)
    #expect(pinboards.boardID(containing: pinnedID) == b)
    let same = controller.drop(itemID: pinnedID, on: .board(b))
    let toHistory = controller.drop(itemID: pinnedID, on: .history)
    let unknown = controller.drop(itemID: UUID(), on: .board(a))
    #expect(!same)
    #expect(!toHistory)
    #expect(!unknown)
}

@Test @MainActor func newBoardAsksForANameAndSwitchesToItAndCancelChangesNothing() {
    let (controller, _, pinboards, _) = tray(history: ["a"])
    controller.askName = { _, _, _ in nil }
    controller.newBoard()
    #expect(pinboards.boards.isEmpty)
    controller.askName = { _, _, initial in initial.isEmpty ? "Work" : nil }
    controller.newBoard()
    #expect(pinboards.boards.map(\.name) == ["Work"])
    #expect(controller.tab == .board(pinboards.boards[0].id))
    #expect(controller.lastPinboard == pinboards.boards[0].id)
}

@Test @MainActor func newBoardFromACardPinsThatCardThere() throws {
    let (controller, store, pinboards, _) = tray(history: ["keep this"])
    controller.askName = { _, _, _ in "Keepers" }
    controller.newBoard(pinning: try #require(store.items.first))
    #expect(pinboards.boards.first?.items.map { $0.text ?? "" } == ["keep this"])
}

@Test @MainActor func theTabMenuRenamesRecoloursMovesAndDeletes() throws {
    let (controller, _, pinboards, _) = tray(history: ["a"], boards: ["A", "B"])
    let a = pinboards.boards[0].id
    let menu = try #require(controller.currentView.tabs.menuFor(.board(a)))
    func run(_ title: String) { (menu.items.first { $0.title == title }?.target as? MenuAction)?.fire() }
    #expect(controller.currentView.tabs.menuFor(.history) == nil)
    let left = menu.items.first { $0.title == "Move Left" }, right = menu.items.first { $0.title == "Move Right" }
    #expect(left?.isEnabled == false) // already the first
    #expect(right?.isEnabled == true)

    controller.askName = { _, _, initial in initial == "A" ? "Alpha" : nil }
    run("Rename…")
    #expect(pinboards.boards.map(\.name) == ["Alpha", "B"])

    let colours = try #require(menu.items.first { $0.title == "Colour" }?.submenu)
    (colours.items.first { $0.title == "Teal" }?.target as? MenuAction)?.fire()
    #expect(pinboards.boards[0].color == .teal)

    run("Move Right")
    #expect(pinboards.boards.map(\.name) == ["B", "Alpha"])

    controller.confirm = { _, _, _ in false } // asked first: no
    run("Delete Pinboard…")
    #expect(pinboards.boards.count == 2)
    controller.confirm = { _, _, _ in true }
    run("Delete Pinboard…")
    #expect(pinboards.boards.map(\.name) == ["B"])
    #expect(controller.tab == .history)
}

@Test @MainActor func commandNAndCommandEOpenTheEditorForWhatIsUnderThem() throws {
    let (controller, _, pinboards, _) = tray(history: ["a"])
    var opened: [(ClipItem?, UUID?)] = []
    controller.openEditor = { item, board, done in
        opened.append((item, board))
        done(.cancelled)
    }
    _ = controller.handle(keyEvent(kVK_ANSI_N, "n", flags: .command)) // in the history: a new text item, no pinboard involved
    #expect(pinboards.boards.isEmpty)
    #expect(opened.count == 1)
    #expect(opened[0].0 == nil)
    #expect(opened[0].1 == nil)

    controller.newSnippet() // the menu's New Snippet…: no pinboard yet, so one is made for it
    #expect(pinboards.boards.map(\.name) == ["Snippets"])
    #expect(opened[1].0 == nil)
    #expect(opened[1].1 == pinboards.boards[0].id)

    let snippet = try #require(pinboards.addSnippet(text: "x", name: nil, trigger: nil, isTemplate: false, to: pinboards.boards[0].id))
    controller.selectTab(.board(pinboards.boards[0].id))
    _ = controller.handle(keyEvent(kVK_ANSI_N, "n", flags: .command)) // on a pinboard: a new snippet there
    #expect(opened.count == 3)
    #expect(opened[2].0 == nil)
    #expect(opened[2].1 == pinboards.boards[0].id)
    _ = controller.handle(keyEvent(kVK_ANSI_E, "e", flags: .command))
    #expect(opened.count == 4)
    #expect(opened[3].0?.id == snippet.id)

    controller.selectTab(.history)
    _ = controller.handle(keyEvent(kVK_ANSI_E, "e", flags: .command)) // a copy in the history can be edited too
    #expect(opened.count == 5)
    #expect(opened[4].0?.text == "a")
    #expect(opened[4].1 == nil)
}

@Test @MainActor func removingFromAPinboardAsksOnlyForWhatWasWrittenByHand() throws {
    let (controller, _, pinboards, _) = tray(boards: ["Work"])
    let work = pinboards.boards[0].id
    pinboards.addSnippet(text: "plain pin", name: nil, trigger: nil, isTemplate: false, to: work)
    pinboards.addSnippet(text: "Kind regards", name: "Signature", trigger: ";sig", isTemplate: false, to: work)
    controller.selectTab(.board(work))
    var asked: [String] = []
    var answer = false
    controller.confirm = { title, _, _ in
        asked.append(title)
        return answer
    }
    // The newest first: the signature, then the plain one.
    _ = controller.handle(keyEvent(kVK_Delete, flags: .command))
    #expect(asked == ["Remove “Signature” from the pinboard?"])
    #expect(pinboards.board(work)?.items.count == 2) // said no
    answer = true
    _ = controller.handle(keyEvent(kVK_Delete, flags: .command))
    #expect(pinboards.board(work)?.items.map { $0.text ?? "" } == ["plain pin"])
    controller.selectTab(.board(work)) // a shown tray refreshes itself when the pinboards change; this one is not shown
    _ = controller.handle(keyEvent(kVK_Delete, flags: .command)) // the plain one goes without asking
    #expect(asked.count == 2)
    #expect(pinboards.board(work)?.items.isEmpty == true)
}

@Test @MainActor func optionCommandArrowsReorderAPinnedItem() throws {
    let (controller, _, pinboards, _) = tray(boards: ["Work"])
    let work = pinboards.boards[0].id
    for text in ["one", "two", "three"] { pinboards.addSnippet(text: text, name: nil, trigger: nil, isTemplate: false, to: work) }
    controller.selectTab(.board(work)) // three, two, one
    _ = controller.handle(keyEvent(kVK_RightArrow, flags: [.command, .option]))
    #expect(pinboards.board(work)?.items.map { $0.text ?? "" } == ["two", "three", "one"])
    _ = controller.handle(keyEvent(kVK_LeftArrow, flags: [.command, .option]))
    #expect(pinboards.board(work)?.items.map { $0.text ?? "" } == ["three", "two", "one"])
}

@Test @MainActor func theCardMenuPinsFromTheHistoryAndMovesPinnedItems() throws {
    let (controller, _, pinboards, said) = tray(history: ["a"], boards: ["A", "B"])
    let history = try #require(controller.currentView.cards.menuFor(0))
    let pinTo = try #require(history.items.first { $0.title == "Pin to" }?.submenu)
    (pinTo.items.first { $0.title == "B" }?.target as? MenuAction)?.fire()
    #expect(pinboards.boards[1].items.count == 1)
    #expect(said.messages == ["Pinned to B"])
    #expect(pinTo.items.contains { $0.title == "New Pinboard…" })

    controller.selectTab(.board(pinboards.boards[1].id))
    let pinned = try #require(controller.currentView.cards.menuFor(0))
    #expect(pinned.items.contains { $0.title == "Edit…" })
    #expect(!pinned.items.contains { $0.title == "Pin to" })
    let moveTo = try #require(pinned.items.first { $0.title == "Move to" }?.submenu)
    #expect(moveTo.items.map(\.title) == ["A"]) // every pinboard but this one
    (moveTo.items.first?.target as? MenuAction)?.fire()
    #expect(pinboards.boards[0].items.count == 1)
    #expect(pinboards.boards[1].items.isEmpty)
}

@Test @MainActor func theHintsAndEmptyMessagesFollowTheTab() {
    let (controller, _, pinboards, _) = tray(boards: ["Work"])
    #expect(controller.currentView.cards.emptyTitle == "Nothing copied yet")
    #expect(controller.currentView.hints.hints.contains { $0.keys == "⌘P" })
    controller.selectTab(.board(pinboards.boards[0].id))
    #expect(controller.currentView.cards.emptyTitle == "Nothing pinned yet")
    #expect(controller.currentView.hints.hints.contains { $0.keys == "⌘E" })
    #expect(!controller.currentView.hints.hints.contains { $0.keys == "⌘P" })
}

@Test @MainActor func tabsAreHitWhereTheyAreDrawn() {
    let view = TabsView(frame: CGRect(x: 0, y: 0, width: 600, height: TabsView.height))
    view.entries = [TabsView.Entry(tab: .history, title: "History", color: nil), TabsView.Entry(tab: .board(UUID()), title: "Work", color: .systemBlue)]
    #expect(view.rects.count == 2)
    #expect(view.rects[0].maxX < view.rects[1].minX) // a gap between tabs
    #expect(view.tab(at: CGPoint(x: view.rects[0].midX, y: 10)) == .history)
    #expect(view.tab(at: CGPoint(x: view.rects[1].midX, y: 10)) == view.entries[1].tab)
    #expect(view.tab(at: CGPoint(x: view.addRect.midX, y: 10)) == nil) // the plus is not a tab
    #expect(view.addRect.minX > view.rects[1].maxX)
}

@Test @MainActor func aDraggedCardCarriesItsIDAndItsContentForOtherApps() throws {
    let store = ClipStore(folder: scratchFolder())
    let rtf = Data("{\\rtf1 x}".utf8)
    store.add(.text("hello"), rich: ["public.rtf": rtf])
    let text = try #require(store.items.first)
    let items = ItemDragPayload.pasteboardItems(for: text, files: store)
    #expect(items.count == 1)
    #expect(items[0].string(forType: .pasteitItem) == text.id.uuidString)
    #expect(items[0].string(forType: .string) == "hello")
    #expect(items[0].data(forType: .rtf) == rtf)

    let png = makePNG()
    store.add(.image(png), imageData: png)
    let picture = try #require(store.items.first)
    #expect(ItemDragPayload.pasteboardItems(for: picture, files: store)[0].data(forType: .png) == png)

    store.add(.files(["/tmp/a.txt", "/tmp/b.txt"]))
    let files = try #require(store.items.first)
    let dragged = ItemDragPayload.pasteboardItems(for: files, files: store)
    #expect(dragged.count == 2) // one dragging item per file
    #expect(dragged[0].string(forType: .pasteitItem) == files.id.uuidString)
    #expect(dragged[0].string(forType: .fileURL) == "file:///tmp/a.txt")
    #expect(dragged[1].string(forType: .fileURL) == "file:///tmp/b.txt")
    #expect(dragged[1].string(forType: .pasteitItem) == nil)
}

@Test @MainActor func cancellingRenameOrDeleteLeavesYouOnTheTabYouWereOn() throws {
    let (controller, _, pinboards, _) = tray(history: ["a"], boards: ["A", "B"])
    let a = pinboards.boards[0].id, b = pinboards.boards[1].id
    controller.selectTab(.board(b))
    let menu = try #require(controller.currentView.tabs.menuFor(.board(a))) // the menu of a tab that is not the open one
    func run(_ title: String) { (menu.items.first { $0.title == title }?.target as? MenuAction)?.fire() }
    controller.askName = { _, _, _ in nil }
    controller.confirm = { _, _, _ in false }
    run("Rename…")
    run("Delete Pinboard…")
    #expect(controller.tab == .board(b))
    #expect(pinboards.boards.count == 2)
    controller.askName = { _, _, _ in "Renamed" }
    run("Rename…")
    #expect(controller.tab == .board(b)) // renaming another tab does not switch to it
    controller.confirm = { _, _, _ in true }
    run("Delete Pinboard…")
    #expect(controller.tab == .board(b))
    #expect(pinboards.boards.map(\.name) == ["B"])
}

@Test @MainActor func reorderingWhileSearchingMovesPastTheItemsYouCannotSee() throws {
    let (controller, _, pinboards, _) = tray(boards: ["Work"])
    let work = pinboards.boards[0].id
    for text in ["two", "three", "one"] { pinboards.addSnippet(text: text, name: nil, trigger: nil, isTemplate: false, to: work) }
    #expect(pinboards.board(work)?.items.map { $0.text ?? "" } == ["one", "three", "two"])
    controller.selectTab(.board(work))
    controller.currentView.search.stringValue = "o" // "three" has no o: it is hidden between the other two
    controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    #expect(controller.selectedItem?.text == "one")
    controller.reorderSelected(by: 1)
    #expect(pinboards.board(work)?.items.map { $0.text ?? "" } == ["three", "two", "one"])
    controller.reorderSelected(by: 1) // already last of what is shown
    #expect(pinboards.board(work)?.items.map { $0.text ?? "" } == ["three", "two", "one"])
}
