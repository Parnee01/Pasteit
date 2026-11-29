import Foundation
import Testing
@testable import Pasteit

@Test func copyingTheSameThingAgainMovesItToTheFront() {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("one"))
    store.add(.text("two"))
    store.add(.text("one", appName: "Notes"))
    let texts = store.items.map { $0.text ?? "" }
    #expect(texts == ["one", "two"])
    #expect(store.items[0].appName == "Notes")
}

@Test func theOldestGoPastTheLimit() {
    let store = ClipStore(folder: scratchFolder(), limit: 3)
    for n in 1...5 { store.add(.text("item \(n)")) }
    let texts = store.items.map { $0.text ?? "" }
    #expect(texts == ["item 5", "item 4", "item 3"])
    store.limit = 2
    #expect(store.items.count == 2)
}

@Test func historySurvivesARestart() {
    let folder = scratchFolder()
    let first = ClipStore(folder: folder)
    first.add(.text("kept"))
    first.add(.files(["/tmp/a.txt", "/tmp/b.txt"]))
    first.flush() // the history is written a moment after a change; this waits for it
    let second = ClipStore(folder: folder)
    #expect(second.items.count == 2)
    #expect(second.items[0].kind == .files)
    #expect(second.items[1].text == "kept")
}

@Test func picturesAreStoredWithASmallCopyAndRemovedWithTheirItem() throws {
    let store = ClipStore(folder: scratchFolder())
    let png = makePNG(width: 1200, height: 800)
    store.add(.image(png), imageData: png)
    let item = try #require(store.items.first)
    let url = try #require(store.imageURL(for: item))
    let thumb = try #require(store.thumbnailURL(for: item))
    #expect(FileManager.default.fileExists(atPath: url.path))
    #expect(FileManager.default.fileExists(atPath: thumb.path))
    let size = try #require(item.imageSize)
    #expect(size == CGSize(width: 1200, height: 800))
    let small = try #require(ItemVault.pixelSize(of: try Data(contentsOf: thumb)))
    #expect(small.width == 520) // the long side is cut to 520 pixels
    store.add(.image(png), imageData: png) // the same picture: still one item
    #expect(store.items.count == 1)
    store.remove(item.id)
    #expect(!FileManager.default.fileExists(atPath: url.path))
    #expect(!FileManager.default.fileExists(atPath: thumb.path))
}

@Test func somethingThatIsNotAPictureIsNotAdded() {
    let store = ClipStore(folder: scratchFolder())
    let bytes = Data([1, 2, 3, 4])
    let added = store.add(.image(bytes), imageData: bytes)
    #expect(!added)
    #expect(store.items.isEmpty)
}

@Test func formattedTextIsKeptNextToItAndGoesWithIt() throws {
    let folder = scratchFolder()
    let store = ClipStore(folder: folder)
    let rtf = Data("{\\rtf1 hello}".utf8)
    store.add(.text("hello"), rich: ["public.rtf": rtf])
    let item = try #require(store.items.first)
    #expect(item.richTypes == ["public.rtf"])
    store.flush()
    let kept = ClipStore(folder: folder) // after a restart
    let again = try #require(kept.items.first)
    #expect(kept.richData(for: again)["public.rtf"] == rtf)
    kept.remove(again.id)
    #expect(kept.richData(for: again).isEmpty)
}

@Test func searchNeedsEveryWordAndLooksAtFileNamesAndApps() {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("Meeting notes for Monday", appName: "Notes"))
    store.add(.text("https://example.com/pricing", appName: "Safari"))
    store.add(.files(["/Users/me/Documents/Report 2026.pdf"]))
    #expect(store.search("meeting monday").count == 1)
    #expect(store.search("safari").count == 1)
    #expect(store.search("report pdf").count == 1)
    #expect(store.search("meeting pricing").isEmpty)
    #expect(store.search("  ").count == 3)
}

@Test func textIsSortedIntoLinksColoursAndPlainText() {
    #expect(ClipItem.kind(ofText: "https://example.com/a?b=1") == .link)
    #expect(ClipItem.kind(ofText: "mailto:hi@example.com") == .link)
    #expect(ClipItem.kind(ofText: "see https://example.com") == .text)
    #expect(ClipItem.kind(ofText: "#FF8800") == .color)
    #expect(ClipItem.kind(ofText: "#f80") == .color)
    #expect(ClipItem.kind(ofText: "#123") == .text) // an issue number, not a colour
    #expect(ClipItem.kind(ofText: "#1a3") == .color) // a letter makes it a colour
    #expect(ClipItem.kind(ofText: "#123456") == .color)
    #expect(ClipItem.kind(ofText: "FF8800") == .text)
    #expect(ClipItem.kind(ofText: "hello") == .text)
}

@Test func pastingAnItemBringsItToTheFront() {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("a"))
    store.add(.text("b"))
    store.add(.text("c"))
    let a = store.items[2].id
    store.promote(a)
    let texts = store.items.map { $0.text ?? "" }
    #expect(texts == ["a", "c", "b"])
}

@Test func anUnreadableHistoryIsKeptAsideNotWrittenOver() throws {
    let folder = scratchFolder()
    try Data("this is not json".utf8).write(to: folder.appendingPathComponent("history.json"))
    let store = ClipStore(folder: folder)
    #expect(store.items.isEmpty)
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(names.contains { $0.hasPrefix("history-unreadable-") })
}

@Test func historySavedWithoutNewerFieldsStillLoads() throws {
    let folder = scratchFolder()
    let old = #"[{"kind":"text","key":"t:hi","text":"hi"}]"#
    try Data(old.utf8).write(to: folder.appendingPathComponent("history.json"))
    let store = ClipStore(folder: folder)
    #expect(store.items.count == 1)
    #expect(store.items[0].files.isEmpty)
    #expect(store.items[0].richTypes.isEmpty)
}

@Test func secretsAndListedAppsAreNeverStored() {
    var rules = IgnoreRules()
    #expect(rules.allows(types: ["public.utf8-plain-text"], appID: "com.apple.Notes"))
    #expect(!rules.allows(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"], appID: "com.apple.Notes"))
    rules.apps = ["com.example.bank"]
    #expect(!rules.allows(types: ["public.utf8-plain-text"], appID: "com.example.bank"))
    #expect(rules.allows(types: ["public.utf8-plain-text"], appID: nil))
}

@Test @MainActor func aChangeIsWrittenAMomentLaterWithoutAnyoneWaiting() async throws {
    let folder = scratchFolder()
    let store = ClipStore(folder: folder)
    store.add(.text("saved by itself"))
    // The write is scheduled 0.4 s after the change, on its own queue: look until it is there, giving a busy machine time.
    var saved: [String] = []
    for _ in 0..<60 where saved.isEmpty {
        try await Task.sleep(nanoseconds: 100_000_000)
        saved = ClipStore(folder: folder).items.map { $0.text ?? "" }
    }
    #expect(saved == ["saved by itself"])
}

@Test func clearingDeletesEveryFileIncludingAnUnreadableHistory() throws {
    let folder = scratchFolder()
    try Data("not json".utf8).write(to: folder.appendingPathComponent("history.json"))
    let store = ClipStore(folder: folder) // sets the unreadable one aside
    let png = makePNG()
    store.add(.image(png), imageData: png)
    store.add(.text("formatted"), rich: ["public.rtf": Data("{\\rtf1 x}".utf8)])
    let before = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(before.contains { $0.hasPrefix(ClipStore.unreadablePrefix) })
    store.clear()
    let images = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("images").path)
    let rich = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("rich").path)
    let top = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(images.isEmpty)
    #expect(rich.isEmpty)
    #expect(!top.contains { $0.hasPrefix(ClipStore.unreadablePrefix) })
    #expect(store.items.isEmpty)
}

@Test func filesNothingRefersToAreSweptAtLaunch() throws {
    let folder = scratchFolder()
    let first = ClipStore(folder: folder)
    first.add(.text("kept"))
    first.flush()
    let picture = folder.appendingPathComponent("images/orphan.png"), formatted = folder.appendingPathComponent("rich/orphan.public.rtf")
    try Data([1]).write(to: picture) // what a crash leaves behind
    try Data([1]).write(to: formatted)
    _ = ClipStore(folder: folder)
    #expect(!FileManager.default.fileExists(atPath: picture.path))
    #expect(!FileManager.default.fileExists(atPath: formatted.path))
}

@Test func searchFindsItemsAddedAfterAnEarlierSearchAndForgetsRemovedOnes() {
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("alpha one"))
    #expect(store.search("alpha").count == 1)
    store.add(.text("alpha two"))
    #expect(store.search("alpha").count == 2)
    store.remove(store.items[0].id)
    #expect(store.search("alpha").map { $0.text ?? "" } == ["alpha one"])
}

@Test func anUnreadableHistorySetAsideKeepsItsPicturesOnTheNextLaunchUntilHistoryIsCleared() throws {
    let folder = scratchFolder()
    try Data("nope".utf8).write(to: folder.appendingPathComponent("history.json"))
    _ = ClipStore(folder: folder) // sets it aside
    let stray = folder.appendingPathComponent("images/from-the-aside.png")
    try Data([1]).write(to: stray)
    let next = ClipStore(folder: folder) // the next launch
    #expect(FileManager.default.fileExists(atPath: stray.path))
    next.clear() // asked to delete everything: the aside and its pictures go
    #expect(!FileManager.default.fileExists(atPath: stray.path))
}

private func item(_ text: String, daysAgo: Double, now: Date) -> ClipItem {
    var item = ClipItem.text(text)
    item.date = now.addingTimeInterval(-daysAgo * 86_400)
    return item
}

@Test func copiesOlderThanTheRetentionAreDeletedAndNewerOnesStay() {
    let store = ClipStore(folder: scratchFolder())
    let now = Date()
    store.add(item("a year old", daysAgo: 400, now: now))
    store.add(item("a month old", daysAgo: 30, now: now))
    store.add(item("today", daysAgo: 0, now: now))
    #expect(store.items.count == 3)
    let early = store.expire(now: now) // no retention set: everything stays, for ever
    #expect(!early)
    store.retention = 7 * 86_400
    #expect(store.items.map { $0.text ?? "" } == ["today"]) // setting it deletes at once
    store.add(item("two weeks old", daysAgo: 14, now: now))
    let removed = store.expire(now: now)
    #expect(removed)
    #expect(store.items.map { $0.text ?? "" } == ["today"])
    let again = store.expire(now: now)
    #expect(!again)
}

@Test func expiringACopyDeletesItsPictureAndTellsTheTrayAndSurvivesARestart() throws {
    let folder = scratchFolder()
    let store = ClipStore(folder: folder)
    let now = Date()
    var picture = ClipItem.image(makePNG())
    picture.date = now.addingTimeInterval(-10 * 86_400)
    store.add(picture, imageData: makePNG())
    let stored = try #require(store.items.first)
    let file = try #require(store.imageURL(for: stored))
    #expect(FileManager.default.fileExists(atPath: file.path))
    var told = 0
    store.onChange = { told += 1 }
    store.retention = 86_400
    #expect(store.items.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    #expect(told == 1)
    store.flush()
    #expect(ClipStore(folder: folder).items.isEmpty)
}

@Test func aCopyCopiedAgainCountsFromThen() {
    let store = ClipStore(folder: scratchFolder())
    let now = Date()
    store.add(item("old news", daysAgo: 20, now: now))
    store.add(.text("old news")) // copied again today: moves to the front with today's date
    store.retention = 7 * 86_400
    #expect(store.items.map { $0.text ?? "" } == ["old news"])
}

@Test func anUnreadableHistorySetAsideLongAgoIsLetGoAndItsLeftoverFilesAreSwept() throws {
    func folder(setAsideDaysAgo days: Double) throws -> URL {
        let folder = scratchFolder()
        let images = folder.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: images.appendingPathComponent("leftover.png"))
        let when = Int(Date().addingTimeInterval(-days * 86_400).timeIntervalSince1970)
        try Data("not json".utf8).write(to: folder.appendingPathComponent("\(ClipStore.unreadablePrefix)\(when).json"))
        return folder
    }
    func names(_ url: URL) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [] }
    let old = try folder(setAsideDaysAgo: 40)
    _ = ClipStore(folder: old)
    #expect(!names(old).contains { $0.hasPrefix(ClipStore.unreadablePrefix) })
    #expect(names(old.appendingPathComponent("images")).isEmpty) // nothing refers to it any more
    let recent = try folder(setAsideDaysAgo: 2)
    _ = ClipStore(folder: recent)
    #expect(names(recent).contains { $0.hasPrefix(ClipStore.unreadablePrefix) }) // still there to be rescued
    #expect(names(recent.appendingPathComponent("images")) == ["leftover.png"])
}
