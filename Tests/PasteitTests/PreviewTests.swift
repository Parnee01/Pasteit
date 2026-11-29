import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Pasteit

private func stored(_ text: String, app: String = "Notes") -> (ClipItem, ClipStore) {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text(text, appName: app))
    return (store.items[0], store)
}

@Test func thePreviewSaysWhatTheCopyIsAndWhereItCameFrom() throws {
    let (text, store) = stored("Ship the onboarding on Friday")
    let content = PreviewContent.make(for: text, files: store)
    #expect(content.title == "Ship the onboarding on Friday")
    #expect(content.detail.contains("Notes"))
    #expect(content.detail.contains("29 characters"))
    #expect(content.body == .text("Ship the onboarding on Friday"))

    let link = PreviewContent.make(for: .text("https://example.com/a", appName: "Safari"), files: store)
    #expect(link.body == .link("https://example.com/a"))
    let colour = PreviewContent.make(for: .text("#228BE6"), files: store)
    #expect(colour.body == .color("#228BE6"))
    let files = PreviewContent.make(for: .files(["/tmp/a.txt", "/tmp/b.txt"], appName: "Finder"), files: store)
    #expect(files.body == .files(["/tmp/a.txt", "/tmp/b.txt"]))
    #expect(files.detail.contains("2 files"))
    #expect(PreviewContent.make(for: .files(["/tmp/a.txt"]), files: store).detail.contains("1 file"))

    let png = makePNG(width: 30, height: 20)
    store.add(.image(png), imageData: png)
    let picture = try #require(store.items.first { $0.kind == .image })
    let shown = PreviewContent.make(for: picture, files: store)
    #expect(shown.detail.contains("30 × 20"))
    #expect(shown.body == .image(store.imageURL(for: picture)))
}

@Test func aNamedCopyIsPreviewedUnderItsName() {
    var item = ClipItem.text("long words")
    item.name = "Boilerplate"
    let store = ClipStore(folder: scratchFolder())
    #expect(PreviewContent.make(for: item, files: store).title == "Boilerplate")
}

@Test func veryLongTextIsCutButItsLengthIsStillTold() {
    let long = String(repeating: "a", count: PreviewContent.textLimit + 500)
    let (item, store) = stored(long)
    let content = PreviewContent.make(for: item, files: store)
    #expect(content.detail.contains("\(long.count) characters"))
    guard case .text(let shown) = content.body else {
        Issue.record("not text")
        return
    }
    #expect(shown.count == PreviewContent.textLimit + 2) // the text, a line break and "…"
    #expect(shown.hasSuffix("\n…"))
}

@Test func thePreviewSitsCentredOnTheTrayAndStaysOnTheScreen() {
    let area = CGRect(x: 0, y: 0, width: 1440, height: 860)
    let tray = CGRect(x: 14, y: 14, width: 1412, height: 270)
    let frame = PreviewPanel.frame(above: tray, in: area)
    #expect(frame.midX == tray.midX)
    #expect(frame.minY == tray.maxY + 12) // resting just above the tray
    #expect(frame.width == 760)
    #expect(frame.maxY <= area.maxY - 14)
    #expect(frame.height <= 540)
    let leftTray = CGRect(x: 0, y: 14, width: 300, height: 270) // a tray in a corner: the preview is kept on the screen
    #expect(PreviewPanel.frame(above: leftTray, in: area).minX >= area.minX + 14)
    let tall = CGRect(x: 14, y: 14, width: 1412, height: 800) // hardly any room above: still a usable size
    #expect(PreviewPanel.frame(above: tall, in: area).height == 220)
    let narrow = CGRect(x: 0, y: 0, width: 500, height: 800)
    #expect(PreviewPanel.frame(above: CGRect(x: 0, y: 0, width: 500, height: 200), in: narrow).width == 440)
}

@Test @MainActor func thePreviewViewShowsEachKindAndTellsCodeFromProse() throws {
    _ = NSApplication.shared
    let view = PreviewView(frame: NSRect(x: 0, y: 0, width: 760, height: 520))
    let store = ClipStore(folder: scratchFolder())
    for body in [PreviewContent.Body.text("words"), .link("https://example.com"), .color("#228BE6"), .files(["/tmp/a"]), .image(nil)] {
        view.show(PreviewContent(title: "T", detail: "D", body: body))
        #expect(view.content?.body == body)
    }
    _ = store
    #expect(PreviewView.looksLikeCode("func paste() {\n    run()\n}"))
    #expect(PreviewView.looksLikeCode("$ brew install x"))
    #expect(!PreviewView.looksLikeCode("Ship the new onboarding on Friday, and send the pricing draft to Priya."))
}

@MainActor private func tray(_ texts: [String]) -> PasteController {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    for text in texts.reversed() { store.add(.text(text)) }
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    controller.prepare()
    return controller
}

@Test @MainActor func spaceOpensAndClosesThePreviewWhileTheSearchIsEmptyAndTypesASpaceOtherwise() {
    let controller = tray(["one", "two"])
    #expect(!controller.previewing)
    let opened = controller.handle(keyEvent(kVK_Space, " "))
    #expect(opened)
    #expect(controller.previewing)
    let closed = controller.handle(keyEvent(kVK_Space, " "))
    #expect(closed)
    #expect(!controller.previewing)
    controller.currentView.search.stringValue = "on"
    let typed = controller.handle(keyEvent(kVK_Space, " "))
    #expect(!typed) // words are there: the space belongs to the search field
    #expect(!controller.previewing)
}

@Test @MainActor func commandYAlsoTogglesAndEscapeClosesThePreviewBeforeAnythingElse() {
    let controller = tray(["one", "two"])
    _ = controller.handle(keyEvent(kVK_ANSI_Y, "y", flags: .command))
    #expect(controller.previewing)
    controller.currentView.search.stringValue = "tw"
    controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    #expect(controller.previewing) // still on: the preview follows what is selected
    _ = controller.handle(keyEvent(kVK_Escape))
    #expect(!controller.previewing)
    #expect(controller.currentView.search.stringValue == "tw") // the first Esc only closed the preview
    _ = controller.handle(keyEvent(kVK_Escape))
    #expect(controller.currentView.search.stringValue.isEmpty)
}

@Test @MainActor func thePreviewNeedsSomethingSelectedAndEndsWhenTheListEmpties() {
    let empty = tray([])
    let used = empty.handle(keyEvent(kVK_Space, " "))
    #expect(!used) // nothing to preview: the key is left alone
    #expect(!empty.previewing)
    let controller = tray(["only one"])
    controller.togglePreview()
    #expect(controller.previewing)
    controller.currentView.search.stringValue = "zzz" // nothing matches any more
    controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    #expect(!controller.previewing)
}

@Test @MainActor func aCardsMenuHasPreviewAndTheHintBarListsIt() throws {
    let controller = tray(["one"])
    let menu = try #require(controller.currentView.cards.menuFor(0))
    #expect(menu.items.first?.title == "Preview")
    (menu.items.first?.target as? MenuAction)?.fire()
    #expect(controller.previewing)
    #expect(HintsView.historyHints.contains { $0.label == "Preview" })
    #expect(HintsView.pinboardHints.contains { $0.label == "Preview" })
}
