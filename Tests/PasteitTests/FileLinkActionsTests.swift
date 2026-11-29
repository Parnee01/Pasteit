import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Pasteit

// MARK: Links

@Test func trackingIsTakenOutOfALinkAndNothingElseIs() {
    #expect(LinkTools.cleaned("https://example.com/a?utm_source=news&utm_medium=mail&id=42") == "https://example.com/a?id=42")
    #expect(LinkTools.cleaned("https://example.com/a?fbclid=AbC123") == "https://example.com/a") // nothing left: no dangling "?"
    #expect(LinkTools.cleaned("https://example.com/a?gclid=1&q=hello%20world&msclkid=2#section") == "https://example.com/a?q=hello%20world#section") // the rest in its own spelling, the fragment kept
    #expect(LinkTools.cleaned("https://example.com/a?UTM_Campaign=x&keep=1") == "https://example.com/a?keep=1") // any case
    #expect(LinkTools.cleaned("  https://example.com/a?utm_source=x  ") == "https://example.com/a") // as copied, with spaces around it
}

@Test func aLinkWithoutTrackingIsLeftAloneAndOnlyWebLinksCount() {
    #expect(LinkTools.cleaned("https://example.com/a?id=42") == nil) // nothing to take out
    #expect(LinkTools.cleaned("https://example.com/a") == nil)
    #expect(LinkTools.cleaned("mailto:someone@example.com?utm_source=x") == nil) // not a web link
    #expect(LinkTools.cleaned("not a link utm_source=x") == nil)
    #expect(LinkTools.cleaned("ftp://example.com/file?utm_source=x") == nil)
}

@Test func theShareIdIsTrackingOnlyOnTheSitesThatUseItThatWay() {
    #expect(LinkTools.cleaned("https://youtu.be/abc123?si=XyZ") == "https://youtu.be/abc123")
    #expect(LinkTools.cleaned("https://www.youtube.com/watch?v=abc&si=XyZ") == "https://www.youtube.com/watch?v=abc")
    #expect(LinkTools.cleaned("https://open.spotify.com/track/1?si=abc") == "https://open.spotify.com/track/1")
    #expect(LinkTools.cleaned("https://shop.example.com/item?si=large") == nil) // a real "si" (a size) elsewhere stays
}

@Test func aLinkNamesItsSiteAndIsWrittenInMarkdown() {
    #expect(LinkTools.domain(of: "https://www.apple.com/macos/") == "apple.com")
    #expect(LinkTools.domain(of: "https://Docs.Example.com/x") == "docs.example.com")
    #expect(LinkTools.domain(of: "mailto:a@b.com") == nil)
    #expect(LinkTools.markdown(for: "https://www.apple.com/macos/") == "[apple.com](https://www.apple.com/macos/)")
    #expect(LinkTools.markdown(for: "nonsense") == nil)
}

// MARK: The menus and ⌘O

private final class Seen {
    var revealed: [[URL]] = []
    var opened: [[URL]] = []
    var copied: [String] = []
    var said: [String] = []
}

@MainActor private func tray(with item: ClipItem) -> (controller: PasteController, store: ClipStore, seen: Seen) {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    store.add(item)
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    let seen = Seen()
    controller.reveal = { seen.revealed.append($0) }
    controller.openURLs = { seen.opened.append($0) }
    controller.copy = { seen.copied.append($0.text ?? "") }
    controller.announce = { message, _ in seen.said.append(message) }
    controller.prepare()
    return (controller, store, seen)
}

private func realFile(_ name: String) throws -> String {
    let url = scratchFolder().appendingPathComponent(name)
    try Data("x".utf8).write(to: url)
    return url.path
}

private func fire(_ title: String, in menu: NSMenu) { (menu.items.first { $0.title == title }?.target as? MenuAction)?.fire() }

@Test @MainActor func aFileCardOffersFinderOpenAndItsPathAndName() throws {
    let a = try realFile("report.pdf"), b = try realFile("photo.png")
    let (controller, store, seen) = tray(with: .files([a, b], appName: "Finder"))
    let menu = try #require(controller.currentView.cards.menuFor(0))
    let titles = menu.items.map(\.title)
    #expect(["Reveal in Finder", "Open Files", "Copy Paths", "Copy Names"].allSatisfy(titles.contains))
    fire("Reveal in Finder", in: menu)
    #expect(seen.revealed == [[URL(fileURLWithPath: a), URL(fileURLWithPath: b)]])
    fire("Open Files", in: menu)
    #expect(seen.opened.first?.count == 2)
    fire("Copy Paths", in: menu)
    #expect(seen.copied.last == "\(a)\n\(b)")
    #expect(store.items.first?.text == "\(a)\n\(b)") // kept in the history too
    fire("Copy Names", in: menu)
    #expect(seen.copied.last == "report.pdf\nphoto.png")
}

@Test @MainActor func oneFileSaysPathAndNameInTheSingular() throws {
    let (controller, _, _) = tray(with: .files([try realFile("only.txt")]))
    let titles = try #require(controller.currentView.cards.menuFor(0)).items.map(\.title)
    #expect(["Open", "Copy Path", "Copy Name"].allSatisfy(titles.contains))
    #expect(!titles.contains("Open Files"))
}

@Test @MainActor func filesThatAreGoneCannotBeRevealedOrOpenedButTheirPathsCanStillBeCopied() throws {
    let (controller, _, seen) = tray(with: .files(["/nonexistent/folder/gone.txt"]))
    let menu = try #require(controller.currentView.cards.menuFor(0))
    #expect(menu.items.first { $0.title == "Reveal in Finder" }?.isEnabled == false)
    #expect(menu.items.first { $0.title == "Open" }?.isEnabled == false)
    #expect(menu.items.first { $0.title == "Copy Path" }?.isEnabled == true)
    fire("Copy Path", in: menu)
    #expect(seen.copied == ["/nonexistent/folder/gone.txt"])
    let used = controller.handle(keyEvent(kVK_ANSI_O, "o", flags: .command))
    #expect(used) // taken, and said why nothing opened
    #expect(seen.opened.isEmpty)
    #expect(seen.said == ["That file is no longer there"])
}

@Test @MainActor func aLinkCardOpensInTheBrowserAndCopiesItselfCleanAsMarkdownOrJustItsSite() throws {
    let link = "https://www.apple.com/macos/?utm_source=newsletter&id=7"
    let (controller, store, seen) = tray(with: .text(link, appName: "Safari"))
    let menu = try #require(controller.currentView.cards.menuFor(0))
    #expect(["Open in Browser", "Copy Link Without Tracking", "Copy as Markdown Link", "Copy Site Name"].allSatisfy(menu.items.map(\.title).contains))
    fire("Open in Browser", in: menu)
    #expect(seen.opened == [[URL(string: link)!]])
    fire("Copy Link Without Tracking", in: menu)
    #expect(seen.copied.last == "https://www.apple.com/macos/?id=7")
    fire("Copy as Markdown Link", in: menu)
    #expect(seen.copied.last == "[apple.com](\(link))")
    fire("Copy Site Name", in: menu)
    #expect(seen.copied.last == "apple.com")
    #expect(store.items.first?.text == "apple.com") // each kept in the history
}

@Test @MainActor func theCleanLinkEntryIsOnlyOfferedWhenThereIsTrackingToTakeOut() throws {
    let (controller, _, _) = tray(with: .text("https://example.com/page?id=1", appName: "Safari"))
    let titles = try #require(controller.currentView.cards.menuFor(0)).items.map(\.title)
    #expect(!titles.contains("Copy Link Without Tracking"))
    #expect(titles.contains("Open in Browser"))
}

@Test @MainActor func commandOOpensTheSelectedLinkOrFilesAndLeavesOtherCardsAlone() throws {
    let (links, _, linkSeen) = tray(with: .text("https://example.com/", appName: "Safari"))
    let opened = links.handle(keyEvent(kVK_ANSI_O, "o", flags: .command))
    #expect(opened)
    #expect(linkSeen.opened == [[URL(string: "https://example.com/")!]])

    let file = try realFile("note.txt")
    let (files, _, fileSeen) = tray(with: .files([file]))
    _ = files.handle(keyEvent(kVK_ANSI_O, "o", flags: .command))
    #expect(fileSeen.opened == [[URL(fileURLWithPath: file)]])

    let (text, _, textSeen) = tray(with: .text("just words"))
    let notTaken = text.handle(keyEvent(kVK_ANSI_O, "o", flags: .command))
    #expect(!notTaken) // nothing to open: the key is not swallowed
    #expect(textSeen.opened.isEmpty)
}

@Test @MainActor func aTextCardHasNoFileOrLinkEntries() throws {
    let (controller, _, _) = tray(with: .text("plain words, no link"))
    let titles = try #require(controller.currentView.cards.menuFor(0)).items.map(\.title)
    #expect(!titles.contains { $0.hasPrefix("Reveal") || $0.hasPrefix("Open") || $0.hasPrefix("Copy Path") || $0.hasPrefix("Copy Name") || $0.hasPrefix("Copy Site") })
}
