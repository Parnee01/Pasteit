import AppKit
import Foundation
import Testing
@testable import Pasteit

private func watcher(_ pasteboard: NSPasteboard, store: ClipStore, app: String = "com.example.writer") -> ClipboardWatcher {
    let watcher = ClipboardWatcher(pasteboard: pasteboard, store: store)
    watcher.source = { (app, "Writer") }
    watcher.settle = 0 // read at once; the tests of settling set their own
    return watcher
}

@Test func copiedTextIsStoredWithItsFormattingAndItsApp() throws {
    let pasteboard = privatePasteboard()
    let store = ClipStore(folder: scratchFolder())
    let watcher = watcher(pasteboard, store: store)
    pasteboard.clearContents()
    pasteboard.setString("hello", forType: .string)
    pasteboard.setData(Data("{\\rtf1 hello}".utf8), forType: .rtf)
    let stored = watcher.poll()
    #expect(stored)
    let item = try #require(store.items.first)
    #expect(item.text == "hello")
    #expect(item.richTypes == ["public.rtf"])
    #expect(item.appName == "Writer")
}

@Test func theSameCopyIsNotLookedAtTwice() {
    let pasteboard = privatePasteboard()
    let store = ClipStore(folder: scratchFolder())
    let watcher = watcher(pasteboard, store: store)
    pasteboard.clearContents()
    pasteboard.setString("once", forType: .string)
    let first = watcher.poll()
    let second = watcher.poll()
    #expect(first)
    #expect(!second)
    #expect(store.items.count == 1)
}

@Test func filesWinOverTheirNamesAndTextWinsOverItsPicture() throws {
    let files = privatePasteboard()
    files.clearContents()
    files.writeObjects([URL(fileURLWithPath: "/tmp/report.pdf") as NSURL])
    files.setString("report.pdf", forType: .string) // Finder puts the name there too
    let capturedFiles = try #require(PasteboardReader.read(files, appID: nil, appName: nil))
    #expect(capturedFiles.item.kind == .files)
    #expect(capturedFiles.item.files == ["/tmp/report.pdf"])

    let cells = privatePasteboard()
    cells.clearContents()
    cells.setString("1\t2\t3", forType: .string)
    cells.setData(makePNG(), forType: .png) // a spreadsheet adds a picture of the cells
    let capturedCells = try #require(PasteboardReader.read(cells, appID: nil, appName: nil))
    #expect(capturedCells.item.kind == .text)
}

@Test func aPictureIsReadFromPNGOrTIFF() throws {
    let png = privatePasteboard()
    png.clearContents()
    png.setData(makePNG(width: 20, height: 10), forType: .png)
    let fromPNG = try #require(PasteboardReader.read(png, appID: nil, appName: nil))
    #expect(fromPNG.item.kind == .image)

    let tiff = privatePasteboard()
    tiff.clearContents()
    let image = try #require(NSImage(data: makePNG(width: 20, height: 10)))
    tiff.setData(try #require(image.tiffRepresentation), forType: .tiff)
    let fromTIFF = try #require(PasteboardReader.read(tiff, appID: nil, appName: nil))
    let data = try #require(fromTIFF.imageData)
    let size = try #require(ItemVault.pixelSize(of: data))
    #expect(size.width == 20)
}

@Test func emptyCopiesAndHugeTextAreLeftOut() {
    let blank = privatePasteboard()
    blank.clearContents()
    blank.setString("  \n ", forType: .string)
    #expect(PasteboardReader.read(blank, appID: nil, appName: nil) == nil)
    let huge = privatePasteboard()
    huge.clearContents()
    huge.setString(String(repeating: "x", count: PasteboardReader.maxText + 1), forType: .string)
    #expect(PasteboardReader.read(huge, appID: nil, appName: nil) == nil)
    // Too big is told apart from nothing yet: the watcher looks again only for the second.
    guard case .tooBig = PasteboardReader.outcome(huge, appID: nil, appName: nil) else { Issue.record("not too big"); return }
    guard case .nothing = PasteboardReader.outcome(blank, appID: nil, appName: nil) else { Issue.record("not nothing"); return }
}

@Test func secretCopiesIgnoredAppsAndPauseAreNotStored() {
    let pasteboard = privatePasteboard()
    let store = ClipStore(folder: scratchFolder())
    let watcher = watcher(pasteboard, store: store)

    pasteboard.clearContents()
    pasteboard.setString("hunter2", forType: .string)
    pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    let secret = watcher.poll()
    #expect(!secret)

    watcher.rules.apps = ["com.example.writer"]
    pasteboard.clearContents()
    pasteboard.setString("from a listed app", forType: .string)
    let listed = watcher.poll()
    #expect(!listed)

    watcher.rules.apps = []
    watcher.isPaused = true
    pasteboard.clearContents()
    pasteboard.setString("while paused", forType: .string)
    let paused = watcher.poll()
    #expect(!paused)

    watcher.isPaused = false
    pasteboard.clearContents()
    pasteboard.setString("fine", forType: .string)
    let fine = watcher.poll()
    #expect(fine)
    #expect(store.items.map { $0.text ?? "" } == ["fine"]) // and what came while paused never shows up later
}

@Test func anItemPutBackForPastingIsNotCopiedAgain() throws {
    let pasteboard = privatePasteboard()
    let store = ClipStore(folder: scratchFolder())
    let watcher = watcher(pasteboard, store: store)
    store.add(.text("old"))
    let item = try #require(store.items.first)
    Paster.write(item, from: store, plain: true, to: pasteboard)
    watcher.skipCurrent()
    let stored = watcher.poll()
    #expect(!stored)
    #expect(store.items.count == 1)
}

@Test func pastingKeepsFormattingUnlessPlainTextIsAsked() throws {
    let store = ClipStore(folder: scratchFolder())
    let rtf = Data("{\\rtf1 hello}".utf8)
    store.add(.text("hello"), rich: ["public.rtf": rtf])
    let item = try #require(store.items.first)

    let formatted = privatePasteboard()
    Paster.write(item, from: store, plain: false, to: formatted)
    #expect(formatted.string(forType: .string) == "hello")
    #expect(formatted.data(forType: .rtf) == rtf)

    let plain = privatePasteboard()
    Paster.write(item, from: store, plain: true, to: plain)
    #expect(plain.string(forType: .string) == "hello")
    #expect(plain.data(forType: .rtf) == nil)
}

@Test func filesAndPicturesGoBackAsWhatTheyWere() throws {
    let store = ClipStore(folder: scratchFolder())
    store.add(.files(["/tmp/a.txt", "/tmp/b.txt"]))
    let files = try #require(store.items.first)
    let png = makePNG(width: 30, height: 20)
    store.add(.image(png), imageData: png)
    let picture = try #require(store.items.first)

    let urls = privatePasteboard()
    Paster.write(files, from: store, to: urls)
    let back = urls.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    #expect(back.map(\.path) == ["/tmp/a.txt", "/tmp/b.txt"])

    let paths = privatePasteboard()
    Paster.write(files, from: store, plain: true, to: paths)
    #expect(paths.string(forType: .string) == "/tmp/a.txt\n/tmp/b.txt")

    let image = privatePasteboard()
    Paster.write(picture, from: store, to: image)
    #expect(image.data(forType: .png) == png)
}

@Test func aCopyIsLeftToSettleBeforeItIsRead() {
    let pasteboard = privatePasteboard()
    let store = ClipStore(folder: scratchFolder())
    let watcher = watcher(pasteboard, store: store)
    watcher.settle = 0.12
    let start = Date()
    pasteboard.clearContents()
    pasteboard.setString("hi", forType: .string)
    let early = watcher.poll(now: start) // noticed, not read yet
    #expect(!early)
    #expect(store.items.isEmpty)
    let later = watcher.poll(now: start.addingTimeInterval(0.2))
    #expect(later)
    #expect(store.items.count == 1)
}

@Test func aCopyWrittenInStepsIsNotLost() {
    let pasteboard = privatePasteboard()
    let store = ClipStore(folder: scratchFolder())
    let watcher = watcher(pasteboard, store: store)
    pasteboard.clearContents() // the writer clears first, and adds its text a moment later
    let empty = watcher.poll()
    #expect(!empty)
    pasteboard.setString("late", forType: .string) // adding a type does not change the change count
    let again = watcher.poll(now: Date().addingTimeInterval(0.2))
    #expect(again)
    #expect(store.items.map { $0.text ?? "" } == ["late"])
}

@Test func theAppThatCopiedIsTheOneInFrontWhenItWasNoticedNotWhenItIsRead() {
    let pasteboard = privatePasteboard()
    let store = ClipStore(folder: scratchFolder())
    let watcher = watcher(pasteboard, store: store)
    var front: (id: String?, name: String?) = ("com.example.writer", "Writer")
    watcher.source = { front }
    watcher.rules.apps = ["com.example.writer"]
    watcher.settle = 0.12
    let start = Date()
    pasteboard.clearContents()
    pasteboard.setString("from a listed app", forType: .string)
    _ = watcher.poll(now: start)
    front = ("com.example.browser", "Browser") // switched away a moment after copying
    let stored = watcher.poll(now: start.addingTimeInterval(0.2))
    #expect(!stored)
    #expect(store.items.isEmpty)
}

@Test func catchUpReadsACopyThatHasNotSettled() {
    let pasteboard = privatePasteboard()
    let store = ClipStore(folder: scratchFolder())
    let watcher = watcher(pasteboard, store: store)
    watcher.settle = 10
    pasteboard.clearContents()
    pasteboard.setString("fresh", forType: .string)
    let waiting = watcher.poll()
    let caught = watcher.catchUp()
    #expect(!waiting)
    #expect(caught)
}

@Test func aCopyMadeJustBeforeAnItemIsPastedIsNotWrittenOver() throws {
    let pasteboard = privatePasteboard()
    let store = ClipStore(folder: scratchFolder())
    let watcher = watcher(pasteboard, store: store)
    watcher.settle = 10
    store.add(.text("old"))
    let old = try #require(store.items.first)
    pasteboard.clearContents()
    pasteboard.setString("fresh copy", forType: .string) // copied, and not yet looked at
    watcher.catchUp() // what choosing an item does first
    Paster.write(old, from: store, to: pasteboard)
    watcher.skipCurrent()
    #expect(store.items.map { $0.text ?? "" } == ["fresh copy", "old"])
}

@Test func anItemWhosePictureIsGoneLeavesTheClipboardAlone() throws {
    let store = ClipStore(folder: scratchFolder())
    let png = makePNG()
    store.add(.image(png), imageData: png)
    let item = try #require(store.items.first)
    try FileManager.default.removeItem(at: try #require(store.imageURL(for: item)))
    let pasteboard = privatePasteboard()
    pasteboard.clearContents()
    pasteboard.setString("keep me", forType: .string)
    let written = Paster.write(item, from: store, to: pasteboard)
    #expect(!written)
    #expect(pasteboard.string(forType: .string) == "keep me")
}
