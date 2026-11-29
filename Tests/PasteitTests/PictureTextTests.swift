import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Pasteit

private func storeWithAPicture(folder: URL = scratchFolder()) -> (store: ClipStore, picture: UUID) {
    let store = ClipStore(folder: folder)
    let png = makePNG()
    store.add(.image(png), imageData: png)
    return (store, store.items[0].id)
}

@Test func aPictureIsFoundByTheWordsInItAndKeepsThemAcrossARestart() throws {
    let folder = scratchFolder()
    let (store, picture) = storeWithAPicture(folder: folder)
    store.add(.text("an unrelated note"))
    #expect(store.search("invoice").isEmpty)
    store.setPictureText("Invoice 2041, total due", for: picture)
    let found = store.search("invoice 2041")
    #expect(found.map(\.id) == [picture])
    store.flush()
    let reopened = ClipStore(folder: folder)
    #expect(reopened.search("total due").map(\.id) == [picture])
    #expect(reopened.items.first { $0.id == picture }?.pictureText == "Invoice 2041, total due")
}

@Test func historySavedBeforePictureTextExistedStillLoads() throws {
    let folder = scratchFolder()
    let old = #"[{"kind":"text","key":"t:x","text":"x"}]"#
    try Data(old.utf8).write(to: folder.appendingPathComponent("history.json"))
    let store = ClipStore(folder: folder)
    #expect(store.items.count == 1)
    #expect(store.items[0].pictureText == nil)
}

@Test func pictureTextOnlyGoesOnPicturesAndOnlyChangesWhenItChanges() {
    let (store, picture) = storeWithAPicture()
    store.add(.text("plain"))
    let note = store.items[0].id
    var told = 0
    store.onChange = { told += 1 }
    store.setPictureText("words", for: note) // not a picture
    store.setPictureText("words", for: UUID()) // not there
    #expect(told == 0)
    store.setPictureText("words", for: picture)
    store.setPictureText("words", for: picture) // the same again changes nothing
    #expect(told == 1)
    #expect(store.items.first { $0.id == note }?.pictureText == nil)
}

/// Counts reads from the background queue.
private final class Reads: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() {
        lock.lock()
        count += 1
        lock.unlock()
    }
    var total: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

@Test @MainActor func theIndexerReadsEachPictureOnceInTheBackground() async {
    let (store, first) = storeWithAPicture()
    let png = makePNG(width: 9, height: 7, color: .systemBlue)
    store.add(.image(png), imageData: png)
    store.add(.text("not a picture"))
    let indexer = PictureTextIndexer(store: store)
    let reads = Reads()
    indexer.read = { _ in
        reads.add()
        return "words in the picture"
    }
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        var remaining = 2
        indexer.didRead = { _ in
            remaining -= 1
            if remaining == 0 { done.resume() }
        }
        indexer.scan()
        indexer.scan() // again while the first is under way: nothing is read twice
    }
    #expect(reads.total == 2)
    #expect(store.items.filter { $0.kind == .image }.allSatisfy { $0.pictureText == "words in the picture" })
    #expect(store.items.first { $0.kind == .text }?.pictureText == nil)
    indexer.scan() // all read: nothing left to do
    #expect(reads.total == 2)
    #expect(store.search("picture").count == 3) // the two pictures, and the note by its own words
    _ = first
}

@Test @MainActor func theIndexerDoesNothingWhileTheSettingIsOff() {
    let (store, _) = storeWithAPicture()
    let indexer = PictureTextIndexer(store: store)
    let reads = Reads()
    indexer.read = { _ in
        reads.add()
        return "x"
    }
    indexer.isEnabled = { false }
    indexer.scan()
    #expect(reads.total == 0)
    #expect(store.items[0].pictureText == nil)
}

@MainActor private func tray(with store: ClipStore) -> PasteController {
    _ = NSApplication.shared
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    controller.prepare()
    return controller
}

@Test @MainActor func commandTAndTheMenuReadThePictureUnderTheSelection() throws {
    let (store, picture) = storeWithAPicture()
    let controller = tray(with: store)
    var asked: [UUID] = []
    controller.readPicture = { asked.append($0.id) }
    let used = controller.handle(keyEvent(kVK_ANSI_T, "t", flags: .command))
    #expect(used)
    #expect(asked == [picture])
    let menu = try #require(controller.currentView.cards.menuFor(0))
    (menu.items.first { $0.title == "Copy Text from Picture" }?.target as? MenuAction)?.fire()
    #expect(asked == [picture, picture])
}

@Test @MainActor func aTextCardHasNoPictureAction() throws {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("just words"))
    let controller = tray(with: store)
    var asked = 0
    controller.readPicture = { _ in asked += 1 }
    let used = controller.handle(keyEvent(kVK_ANSI_T, "t", flags: .command))
    #expect(!used) // ⌘T is not taken, so it is not swallowed
    #expect(asked == 0)
    let menu = try #require(controller.currentView.cards.menuFor(0))
    #expect(!menu.items.contains { $0.title == "Copy Text from Picture" })
}
