import AppKit
import Foundation
import Testing
@testable import Pasteit

/// A history with one picture, and the folder files for pasting go to (the user's temporary folder is left alone).
private func shelf(color: NSColor = .systemOrange, width: Int = 8, height: Int = 6) throws -> (store: ClipStore, picture: ClipItem, exports: URL) {
    let store = ClipStore(folder: scratchFolder())
    let png = makePNG(width: width, height: height, color: color)
    store.add(.image(png), imageData: png)
    let picture = try #require(store.items.first)
    return (store, picture, scratchFolder())
}

@Test func aPictureBecomesANamedFileWithItsOwnBytesMadeOnce() throws {
    let (store, picture, exports) = try shelf()
    let file = try #require(PictureFiles.export(picture, from: store, to: exports))
    #expect(file.pathExtension == "png")
    #expect(file.lastPathComponent.hasPrefix("Picture 8×6 ")) // what it is, how big, when
    #expect(try Data(contentsOf: file) == Data(contentsOf: #require(store.imageURL(for: picture))))
    let again = PictureFiles.export(picture, from: store, to: exports)
    #expect(again == file) // asked again: the same file
    #expect(try FileManager.default.contentsOfDirectory(atPath: exports.path).count == 1)
}

@Test func twoDifferentPicturesCopiedInTheSameSecondGetDifferentFiles() throws {
    let (store, first, exports) = try shelf(color: .systemRed)
    let secondPNG = makePNG(width: 8, height: 6, color: .systemBlue)
    var second = ClipItem.image(secondPNG)
    second.date = first.date // the same second, the same size
    store.add(second, imageData: secondPNG)
    let stored = try #require(store.items.first { $0.id == second.id })
    let a = try #require(PictureFiles.export(first, from: store, to: exports))
    let b = try #require(PictureFiles.export(stored, from: store, to: exports))
    #expect(a != b)
    #expect(try Data(contentsOf: a) != Data(contentsOf: b))
}

@Test func onlyAPictureWhoseFileIsStillThereCanBeExported() throws {
    let (store, picture, exports) = try shelf()
    let text = ClipItem.text("words")
    #expect(PictureFiles.export(text, from: store, to: exports) == nil)
    try FileManager.default.removeItem(at: #require(store.imageURL(for: picture)))
    #expect(PictureFiles.export(picture, from: store, to: exports) == nil)
}

@Test func oldFilesAreSweptAndNewOnesStay() throws {
    let exports = scratchFolder()
    let old = exports.appendingPathComponent("old.png"), fresh = exports.appendingPathComponent("fresh.png")
    try Data([1]).write(to: old)
    try Data([2]).write(to: fresh)
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3 * 86_400)], ofItemAtPath: old.path)
    PictureFiles.sweep(in: exports)
    #expect(!FileManager.default.fileExists(atPath: old.path))
    #expect(FileManager.default.fileExists(atPath: fresh.path))
}

@Test @MainActor func plainPasteOfAPictureWritesAFileAndOrdinaryPasteWritesThePicture() throws {
    let (store, picture, exports) = try shelf()
    let board = privatePasteboard()
    let asFile = Paster.write(picture, from: store, plain: true, to: board, exportFolder: exports)
    #expect(asFile)
    let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    #expect(urls.count == 1)
    #expect(urls.first?.pathExtension == "png")
    #expect(board.data(forType: .png) == nil) // a file and not the picture itself

    let asPicture = Paster.write(picture, from: store, plain: false, to: board, exportFolder: exports)
    #expect(asPicture)
    #expect(board.data(forType: .png) != nil)
    #expect((board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).isEmpty)
}

@Test @MainActor func aMissingPictureLeavesTheClipboardAloneWhenPastedAsAFile() throws {
    let (store, picture, exports) = try shelf()
    try FileManager.default.removeItem(at: #require(store.imageURL(for: picture)))
    let board = privatePasteboard()
    board.clearContents()
    board.setString("keep me", forType: .string)
    let written = Paster.write(picture, from: store, plain: true, to: board, exportFolder: exports)
    #expect(!written)
    #expect(board.string(forType: .string) == "keep me")
}

@Test @MainActor func aDraggedPictureCarriesTheItemThePictureAndAFile() throws {
    let (store, picture, _) = try shelf()
    let items = ItemDragPayload.pasteboardItems(for: picture, files: store)
    let main = try #require(items.first)
    #expect(main.string(forType: .pasteitItem) == picture.id.uuidString) // dropping on a tab still pins it
    #expect(main.data(forType: .png) != nil)
    let url = try #require(main.string(forType: .fileURL).flatMap(URL.init(string:)))
    #expect(FileManager.default.fileExists(atPath: url.path))
    try? FileManager.default.removeItem(at: url)
}

@Test @MainActor func aPictureCardsMenuPastesItAsAFile() throws {
    _ = NSApplication.shared
    let (store, picture, _) = try shelf()
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    controller.prepare()
    var chosen: [(UUID, Bool)] = []
    controller.choose = { chosen.append(($0.id, $1)) }
    let menu = try #require(controller.currentView.cards.menuFor(0))
    #expect(!menu.items.contains { $0.title == "Paste as Plain Text" }) // not for a picture
    (menu.items.first { $0.title == "Paste as File" }?.target as? MenuAction)?.fire()
    #expect(chosen.count == 1)
    #expect(chosen.first?.0 == picture.id)
    #expect(chosen.first?.1 == true)
}
