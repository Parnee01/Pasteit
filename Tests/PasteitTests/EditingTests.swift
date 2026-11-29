import AppKit
import Foundation
import Testing
@testable import Pasteit

@Test func aCopyCanBeRenamedAndItsTextChangedAndItKeepsItsPlace() throws {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("hello", appName: "Notes"), rich: ["public.html": Data("<b>hello</b>".utf8)])
    store.add(.text("newer copy"))
    let item = try #require(store.items.last)
    #expect(store.richData(for: item).count == 1)
    store.update(item.id, name: "  Greeting ", text: "hello world")
    let edited = try #require(store.items.last) // still second: editing does not move it
    #expect(edited.id == item.id)
    #expect(edited.name == "Greeting")
    #expect(edited.label == "Greeting")
    #expect(edited.text == "hello world")
    #expect(edited.key == "t:hello world")
    #expect(edited.richTypes.isEmpty) // the formatting was of the old words
    #expect(store.richData(for: item).isEmpty)
    #expect(store.search("greeting").map(\.id) == [item.id]) // found by its name and by its new words
    #expect(store.search("hello world").map(\.id) == [item.id])
    #expect(store.search("notes").map(\.id) == [item.id]) // and by the app it came from
}

@Test func editedTextIsTakenForWhatItNowIs() throws {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("something"))
    let id = store.items[0].id
    store.update(id, name: nil, text: "#33AAFF")
    #expect(store.items[0].kind == .color)
    store.update(id, name: nil, text: "https://example.com")
    #expect(store.items[0].kind == .link)
    store.update(id, name: nil, text: "plain again")
    #expect(store.items[0].kind == .text)
}

@Test func aPictureOrFilesCanOnlyBeNamed() throws {
    let store = ClipStore(folder: scratchFolder())
    let png = makePNG()
    store.add(.image(png), imageData: png)
    store.add(.files(["/tmp/a.txt"]))
    for item in store.items {
        store.update(item.id, name: "Named", text: "words that must not stick")
    }
    #expect(store.items.allSatisfy { $0.name == "Named" })
    #expect(store.items.allSatisfy { $0.text == nil })
    store.update(store.items[0].id, name: "   ", text: nil) // a blank name clears it
    #expect(store.items[0].name == nil)
}

@Test func editingACopyIntoWordsAnotherCopyHasMergesThemIntoOne() throws {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("same words"))
    store.add(.text("different"))
    let different = try #require(store.items.first)
    store.update(different.id, name: nil, text: "same words")
    #expect(store.items.map { $0.text ?? "" } == ["same words"])
    #expect(store.items[0].id == different.id) // the edited one stays
}

@Test func editingIsRememberedAndTellsTheTrayOnlyWhenSomethingIsThere() throws {
    let folder = scratchFolder()
    let store = ClipStore(folder: folder)
    store.add(.text("before"))
    var told = 0
    store.onChange = { told += 1 }
    store.update(UUID(), name: "ghost", text: "nothing") // not there
    #expect(told == 0)
    store.update(store.items[0].id, name: "Kept", text: "after")
    #expect(told == 1)
    store.flush()
    let reopened = ClipStore(folder: folder)
    #expect(reopened.items.first?.text == "after")
    #expect(reopened.items.first?.name == "Kept")
}

@Test func theEditorKnowsWhetherItIsEditingTheHistoryOrAPinboard() throws {
    let pinboards = PinboardStore(folder: scratchFolder())
    let board = pinboards.addBoard(named: "Work")
    let snippet = try #require(pinboards.addSnippet(text: "x", name: nil, trigger: nil, isTemplate: false, to: board.id))
    let copy = ClipItem.text("a copy")
    #expect(ItemEditor.editsHistory(item: copy, board: nil, pinboards: pinboards)) // a copy in the history
    #expect(ItemEditor.editsHistory(item: nil, board: nil, pinboards: pinboards)) // a new text item
    #expect(!ItemEditor.editsHistory(item: snippet, board: nil, pinboards: pinboards)) // pinned
    #expect(!ItemEditor.editsHistory(item: nil, board: board.id, pinboards: pinboards)) // a new snippet
}

@Test @MainActor func aCopysMenuOffersEditAndTheHintBarSaysSo() throws {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("a copy"))
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    controller.prepare()
    var edited: [String] = []
    controller.openEditor = { item, board, done in
        edited.append(item?.text ?? "")
        #expect(board == nil)
        done(.cancelled)
    }
    let menu = try #require(controller.currentView.cards.menuFor(0))
    (menu.items.first { $0.title == "Edit…" }?.target as? MenuAction)?.fire()
    #expect(edited == ["a copy"])
    #expect(HintsView.historyHints.contains { $0.keys == "⌘E" })
}

@Test @MainActor func savingFromTheEditorInTheHistoryShowsTheHistoryAndABoardSaveShowsTheBoard() throws {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("a copy"))
    let pinboards = PinboardStore(folder: scratchFolder())
    let board = pinboards.addBoard(named: "Work")
    let controller = PasteController(store: store, pinboards: pinboards)
    controller.selectTab(.board(board.id))
    controller.openEditor = { _, _, done in done(.savedInHistory) }
    controller.newTextItem()
    #expect(controller.tab == .history) // what was written is in the history: that is where it is shown
    controller.openEditor = { _, _, done in done(.savedOnPinboard(board.id)) }
    controller.newTextItem()
    #expect(controller.tab == .board(board.id))
    #expect(EditorResult.cancelled.wasSaved == false)
    #expect(EditorResult.savedInHistory.wasSaved)
}
