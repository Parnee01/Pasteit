import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Pasteit

/// A 2 × 1 picture: red on the left, blue on the right.
private func redAndBlue() -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 1, height: 1).fill()
    NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).setFill()
    NSRect(x: 1, y: 0, width: 1, height: 1).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

/// "red" or "blue" for the pixel at (x, y), top left being (0, 0).
private func colour(of data: Data, x: Int, y: Int) throws -> String {
    let rep = try #require(NSBitmapImageRep(data: data))
    let c = try #require(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
    // Colour management moves pure red and blue a little: what counts is which one is far stronger.
    return c.redComponent > c.blueComponent + 0.4 ? "red" : c.blueComponent > c.redComponent + 0.4 ? "blue" : "other"
}

@Test func aQuarterTurnMovesTheLeftPixelToTheTopOrTheBottom() throws {
    let source = redAndBlue()
    let right = try #require(ItemVault.rotated(source, clockwise: true))
    #expect(ItemVault.pixelSize(of: right) == CGSize(width: 1, height: 2))
    #expect(try colour(of: right, x: 0, y: 0) == "red") // clockwise: the left edge goes to the top
    #expect(try colour(of: right, x: 0, y: 1) == "blue")
    let left = try #require(ItemVault.rotated(source, clockwise: false))
    #expect(ItemVault.pixelSize(of: left) == CGSize(width: 1, height: 2))
    #expect(try colour(of: left, x: 0, y: 0) == "blue") // counter-clockwise: the right edge goes to the top
    #expect(try colour(of: left, x: 0, y: 1) == "red")
}

@Test func fourQuarterTurnsGiveTheSamePictureBackAndNonPicturesAreRefused() throws {
    var data = redAndBlue()
    for _ in 0..<4 { data = try #require(ItemVault.rotated(data, clockwise: true)) }
    #expect(ItemVault.pixelSize(of: data) == CGSize(width: 2, height: 1))
    #expect(try colour(of: data, x: 0, y: 0) == "red")
    #expect(try colour(of: data, x: 1, y: 0) == "blue")
    #expect(ItemVault.rotated(Data([1, 2, 3]), clockwise: true) == nil)
}

@Test func aStoredPictureIsTurnedIntoANewFileAndTheOldOnesGo() throws {
    let folder = scratchFolder()
    let store = ClipStore(folder: folder)
    let png = makePNG(width: 8, height: 6)
    store.add(.image(png), imageData: png)
    let before = try #require(store.items.first)
    let oldFile = try #require(store.imageURL(for: before))
    let oldThumb = try #require(store.thumbnailURL(for: before))
    store.setPictureText("words", for: before.id)
    var told = 0
    store.onChange = { told += 1 }
    let turned = store.rotateImage(before.id, clockwise: true)
    #expect(turned)
    let after = try #require(store.items.first)
    #expect(after.id == before.id)
    #expect(after.imageSize == CGSize(width: 6, height: 8))
    #expect(after.imageFile != before.imageFile) // a new file, so nothing showing the old one is stale
    #expect(after.key != before.key)
    #expect(after.pictureText == nil) // to be read again
    #expect(!FileManager.default.fileExists(atPath: oldFile.path))
    #expect(!FileManager.default.fileExists(atPath: oldThumb.path))
    #expect(try FileManager.default.fileExists(atPath: #require(store.imageURL(for: after)).path))
    #expect(try FileManager.default.fileExists(atPath: #require(store.thumbnailURL(for: after)).path))
    #expect(told == 1)
    store.flush()
    let reopened = ClipStore(folder: folder) // the sweep at launch keeps the new files
    let again = try #require(reopened.items.first)
    #expect(again.imageSize == CGSize(width: 6, height: 8))
    #expect(try FileManager.default.fileExists(atPath: #require(reopened.imageURL(for: again)).path))
}

@Test func onlyAPictureWhoseFileIsThereCanBeTurned() throws {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("words"))
    let png = makePNG()
    store.add(.image(png), imageData: png)
    let picture = try #require(store.items.first)
    let text = try #require(store.items.last)
    let turnedText = store.rotateImage(text.id, clockwise: true)
    #expect(!turnedText)
    try FileManager.default.removeItem(at: #require(store.imageURL(for: picture)))
    let turnedMissing = store.rotateImage(picture.id, clockwise: true)
    #expect(!turnedMissing)
    let stillThere = try #require(store.items.first)
    #expect(stillThere.imageSize == picture.imageSize) // unchanged
    #expect(stillThere.imageFile == picture.imageFile)
}

@Test func aPinnedPictureTurnsToo() throws {
    let store = ClipStore(folder: scratchFolder())
    let pinboards = PinboardStore(folder: scratchFolder())
    let png = makePNG(width: 10, height: 4)
    store.add(.image(png), imageData: png)
    let board = pinboards.addBoard(named: "Pics")
    let pinned = try #require(pinboards.pin(store.items[0], from: store, to: board.id))
    let turned = pinboards.rotateImage(pinned.id, clockwise: false)
    #expect(turned)
    let after = try #require(pinboards.item(pinned.id))
    #expect(after.imageSize == CGSize(width: 4, height: 10))
    #expect(store.items[0].imageSize == CGSize(width: 10, height: 4)) // the history's copy is its own
}

@Test @MainActor func theCardShowsTheTurnedPictureNotACachedOldOne() throws {
    let store = ClipStore(folder: scratchFolder())
    let png = makePNG(width: 40, height: 10)
    store.add(.image(png), imageData: png)
    let cache = ThumbnailCache()
    let before = try #require(store.items.first)
    let old = try #require(cache.image(for: before, in: store))
    store.rotateImage(before.id, clockwise: true)
    let after = try #require(store.items.first)
    let now = try #require(cache.image(for: after, in: store))
    #expect(old.size.width > old.size.height)
    #expect(now.size.height > now.size.width) // taller than wide, as the turned picture is
}

@Test @MainActor func theMenuAndCommandRTurnThePictureUnderTheSelection() throws {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    let png = makePNG(width: 8, height: 6)
    store.add(.image(png), imageData: png)
    store.add(.text("a note"))
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    controller.prepare()
    let picture = try #require(store.items.last)
    controller.currentView.cards.selected = 1 // the picture (the note was copied last)
    let used = controller.handle(keyEvent(kVK_ANSI_R, "r", flags: .command))
    #expect(used)
    #expect(store.items.first { $0.id == picture.id }?.imageSize == CGSize(width: 6, height: 8))
    controller.prepare()
    let menu = try #require(controller.currentView.cards.menuFor(1))
    (menu.items.first { $0.title == "Rotate Left" }?.target as? MenuAction)?.fire()
    #expect(store.items.first { $0.id == picture.id }?.imageSize == CGSize(width: 8, height: 6))
    controller.currentView.cards.selected = 0
    let onText = controller.handle(keyEvent(kVK_ANSI_R, "r", flags: .command))
    #expect(!onText) // not a picture: the key is not taken
    let noteMenu = try #require(controller.currentView.cards.menuFor(0))
    #expect(!noteMenu.items.contains { $0.title.hasPrefix("Rotate") })
}
