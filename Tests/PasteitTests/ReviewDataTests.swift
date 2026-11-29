import AppKit
import Foundation
import Testing
@testable import Pasteit

private func oneWithAPicture(folder: URL = scratchFolder()) throws -> (store: ClipStore, picture: ClipItem, folder: URL) {
    let store = ClipStore(folder: folder)
    let png = makePNG(width: 8, height: 6)
    store.add(.image(png), imageData: png)
    return (store, try #require(store.items.first), folder)
}

@Test func aPictureThatCannotBeWrittenIsNotStoredAndTheOldOneIsKept() throws {
    let (store, picture, folder) = try oneWithAPicture()
    let images = folder.appendingPathComponent("images")
    let old = try #require(store.imageURL(for: picture))
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: images.path) // a folder nothing can be written to
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: images.path) }
    let turned = store.rotateImage(picture.id, clockwise: true)
    #expect(!turned)
    #expect(FileManager.default.fileExists(atPath: old.path)) // the picture is still there
    let after = try #require(store.items.first)
    #expect(after.imageFile == picture.imageFile)
    #expect(after.imageSize == picture.imageSize)
    let direct = ItemVault(folder: folder).storeImage(makePNG(), for: UUID())
    #expect(direct == nil) // the vault says so, instead of claiming a picture it did not write
}

@Test func theListIsOnDiskBeforeTheOldPictureIsDeletedSoACrashCannotLoseIt() throws {
    let (store, picture, folder) = try oneWithAPicture()
    store.rotateImage(picture.id, clockwise: true)
    // No flush by the test: a new store reading the folder (as after a crash) must find the list pointing at the new file.
    let reopened = ClipStore(folder: folder)
    let found = try #require(reopened.items.first)
    #expect(found.imageFile != picture.imageFile)
    #expect(found.imageSize == CGSize(width: 6, height: 8))
    #expect(try FileManager.default.fileExists(atPath: #require(reopened.imageURL(for: found)).path))
}

@Test func aPinnedPictureTurnedIsOnDiskBeforeItsOldFileGoesToo() throws {
    let (store, picture, _) = try oneWithAPicture()
    let pinFolder = scratchFolder()
    let pinboards = PinboardStore(folder: pinFolder)
    let board = pinboards.addBoard(named: "Pics")
    let pinned = try #require(pinboards.pin(picture, from: store, to: board.id))
    pinboards.setPictureText("old words", for: pinned.id)
    pinboards.rotateImage(pinned.id, clockwise: true)
    #expect(pinboards.item(pinned.id)?.pictureText == nil) // read again: it sits differently now
    let reopened = PinboardStore(folder: pinFolder)
    let found = try #require(reopened.item(pinned.id))
    #expect(found.imageSize == CGSize(width: 6, height: 8))
    #expect(try FileManager.default.fileExists(atPath: #require(reopened.imageURL(for: found)).path))
}

@Test func wordsAreOnlyKeptForThePictureThatWasRead() throws {
    let (store, picture, _) = try oneWithAPicture()
    let file = picture.imageFile
    let applied = store.setPictureText("words", for: picture.id, ifImageFile: file)
    #expect(applied)
    let other = store.setPictureText("other words", for: picture.id, ifImageFile: "some-other-file.png")
    #expect(!other)
    #expect(store.items.first?.pictureText == "words")
    let gone = store.setPictureText("x", for: UUID())
    #expect(!gone)
    store.clearPictureText()
    #expect(store.items.first?.pictureText == nil)
    #expect(store.search("words").isEmpty) // nothing of it is searchable any more
}

private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var reads = 0
    let release = DispatchSemaphore(value: 0)
    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        reads += 1
        return reads
    }
}

@Test @MainActor func aPictureTurnedWhileItIsBeingReadGetsTheWordsOfItsNewSelf() async throws {
    let (store, picture, _) = try oneWithAPicture()
    let indexer = PictureTextIndexer(store: store)
    let gate = Gate()
    indexer.read = { _ in
        if gate.next() == 1 {
            gate.release.wait() // the first read is still under way when the picture is turned
            return "stale words"
        }
        return "fresh words"
    }
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        var finished = 0
        indexer.didRead = { _ in
            finished += 1
            if finished == 2 { done.resume() } // the stale read, then the read of the turned picture
        }
        indexer.scan()
        store.rotateImage(picture.id, clockwise: true)
        gate.release.signal()
    }
    #expect(store.items.first?.pictureText == "fresh words") // never the stale words of the other orientation
    #expect(store.search("stale").isEmpty)
}

@Test @MainActor func pinnedPicturesAreReadToo() async throws {
    let (store, picture, _) = try oneWithAPicture()
    let pinboards = PinboardStore(folder: scratchFolder())
    let board = pinboards.addBoard(named: "Pics")
    let pinned = try #require(pinboards.pin(picture, from: store, to: board.id))
    store.setPictureText("", for: picture.id) // the history's copy is done; the pinned one has no words yet
    #expect(pinboards.item(pinned.id)?.pictureText == nil || pinboards.item(pinned.id)?.pictureText == "")
    pinboards.clearPictureText()
    let indexer = PictureTextIndexer(store: store, pinboards: pinboards)
    indexer.read = { _ in "invoice 2041" }
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        indexer.didRead = { _ in done.resume() }
        indexer.scan()
    }
    #expect(pinboards.item(pinned.id)?.pictureText == "invoice 2041")
    #expect(pinboards.search("invoice", in: board.id).map(\.id) == [pinned.id]) // search inside the pinboard finds it by its words
}

@Test func anExportedFileIsNewNowWhateverTheAgeOfThePictureAndGoesWithTheHistory() throws {
    let (store, picture, _) = try oneWithAPicture()
    let exports = scratchFolder()
    let stored = try #require(store.imageURL(for: picture))
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3 * 86_400)], ofItemAtPath: stored.path) // an old picture
    let file = try #require(PictureFiles.export(picture, from: store, to: exports))
    let modified = try #require(try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
    #expect(abs(modified.timeIntervalSinceNow) < 30) // not three days old
    PictureFiles.sweep(in: exports)
    #expect(FileManager.default.fileExists(atPath: file.path)) // so the sweep leaves it for the day it is used
    PictureFiles.removeAll(in: exports)
    #expect(!FileManager.default.fileExists(atPath: exports.path))
}
