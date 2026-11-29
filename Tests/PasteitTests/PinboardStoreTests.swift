import Foundation
import Testing
@testable import Pasteit

private func fileNames(_ folder: URL, _ sub: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(sub).path)) ?? []).sorted()
}

@Test func pinboardsGetUniqueNamesAndDifferentColours() {
    let store = PinboardStore(folder: scratchFolder())
    let a = store.addBoard(named: "Work")
    let b = store.addBoard(named: "work") // the same name, however it is capitalised
    let c = store.addBoard(named: "  ") // nothing: a name is made up
    #expect(a.name == "Work")
    #expect(b.name == "work 2")
    #expect(c.name == "Pinboard")
    #expect(a.color != b.color)
    #expect(b.color != c.color)
    store.rename(b.id, to: "Work") // taken by the first
    #expect(store.board(b.id)?.name == "Work 2")
    store.rename(a.id, to: "Work") // its own name: unchanged
    #expect(store.board(a.id)?.name == "Work")
}

@Test func pinboardsMoveAlongAndAreDeletedWithTheirFiles() throws {
    let history = ClipStore(folder: scratchFolder())
    let store = PinboardStore(folder: scratchFolder())
    let a = store.addBoard(named: "A"), b = store.addBoard(named: "B"), c = store.addBoard(named: "C")
    store.moveBoard(c.id, by: -2)
    #expect(store.boards.map(\.name) == ["C", "A", "B"])
    store.moveBoard(c.id, by: -5) // stops at the end
    #expect(store.boards.map(\.name) == ["C", "A", "B"])
    let png = makePNG()
    history.add(.image(png), imageData: png)
    let picture = try #require(history.items.first)
    let pinned = try #require(store.pin(picture, from: history, to: a.id))
    let file = try #require(store.imageURL(for: pinned))
    #expect(FileManager.default.fileExists(atPath: file.path))
    store.deleteBoard(a.id)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    #expect(store.boards.map(\.name) == ["C", "B"])
    _ = b
}

@Test func pinningCopiesTheItemAndItsFilesSoTheHistoryCanForgetIt() throws {
    let history = ClipStore(folder: scratchFolder(), limit: 2)
    let store = PinboardStore(folder: scratchFolder())
    let board = store.addBoard(named: "Keep")
    let png = makePNG(width: 40, height: 30)
    history.add(.image(png), imageData: png)
    history.add(.text("formatted"), rich: ["public.rtf": Data("{\\rtf1 x}".utf8)])
    let formatted = try #require(history.items.first)
    let picture = try #require(history.items.last)
    let pinnedText = try #require(store.pin(formatted, from: history, to: board.id))
    let pinnedPicture = try #require(store.pin(picture, from: history, to: board.id))
    #expect(pinnedText.id != formatted.id)
    #expect(pinnedPicture.id != picture.id)
    #expect(store.richData(for: pinnedText)["public.rtf"] != nil)
    // The history moves on: both originals are trimmed away, and then the whole history is cleared.
    history.add(.text("newer one"))
    history.add(.text("newer two"))
    history.clear()
    #expect(store.richData(for: pinnedText)["public.rtf"] != nil)
    let thumb = try #require(store.thumbnailURL(for: pinnedPicture))
    let full = try #require(store.imageURL(for: pinnedPicture))
    #expect(FileManager.default.fileExists(atPath: thumb.path))
    #expect(FileManager.default.fileExists(atPath: full.path))
}

@Test func aPictureWhoseFileIsGoneCannotBePinned() throws {
    let history = ClipStore(folder: scratchFolder())
    let store = PinboardStore(folder: scratchFolder())
    let board = store.addBoard(named: "Pics")
    let png = makePNG()
    history.add(.image(png), imageData: png)
    let picture = try #require(history.items.first)
    let pictureFile = try #require(history.imageURL(for: picture))
    try FileManager.default.removeItem(at: pictureFile)
    let pinned = store.pin(picture, from: history, to: board.id)
    #expect(pinned == nil)
    #expect(store.board(board.id)?.items.isEmpty == true)
}

@Test func pinningTheSameThingAgainMovesItToTheFrontInsteadOfDuplicatingIt() throws {
    let history = ClipStore(folder: scratchFolder())
    let store = PinboardStore(folder: scratchFolder())
    let board = store.addBoard(named: "Links")
    history.add(.text("https://example.com"))
    history.add(.text("second"))
    let second = try #require(history.items.first)
    let first = try #require(history.items.last)
    store.pin(first, from: history, to: board.id)
    store.pin(second, from: history, to: board.id)
    store.pin(first, from: history, to: board.id)
    let texts = store.board(board.id)?.items.map { $0.text ?? "" }
    #expect(texts == ["https://example.com", "second"])
}

@Test func snippetsAreMadeEditedAndTheirTextChangesDropTheFormatting() throws {
    let history = ClipStore(folder: scratchFolder())
    let store = PinboardStore(folder: scratchFolder())
    let board = store.addBoard(named: "Snippets")
    let snippet = try #require(store.addSnippet(text: "Best regards,\nAnna", name: " Signature ", trigger: " ;sig ", isTemplate: false, to: board.id))
    #expect(snippet.name == "Signature")
    #expect(snippet.trigger == ";sig")
    #expect(store.snippets.map { $0.trigger ?? "" } == [";sig"])

    history.add(.text("formatted"), rich: ["public.rtf": Data("{\\rtf1 x}".utf8)])
    let formatted = try #require(history.items.first)
    let pinned = try #require(store.pin(formatted, from: history, to: board.id))
    #expect(!pinned.richTypes.isEmpty)
    store.update(pinned.id, name: nil, text: "https://example.com", trigger: ";ex", isTemplate: true)
    let edited = try #require(store.item(pinned.id))
    #expect(edited.kind == .link) // its kind follows its text
    #expect(edited.richTypes.isEmpty)
    #expect(store.richData(for: edited).isEmpty)
    #expect(edited.isTemplate)
    #expect(edited.key == "t:https://example.com")
    #expect(store.snippets.count == 2)
    store.update(pinned.id, name: nil, trigger: "") // an empty abbreviation takes it away
    #expect(store.snippets.count == 1)
}

@Test func nameAndTriggerOfAPictureStayWhatTheyAre() throws {
    let history = ClipStore(folder: scratchFolder())
    let store = PinboardStore(folder: scratchFolder())
    let board = store.addBoard(named: "Pics")
    let png = makePNG()
    history.add(.image(png), imageData: png)
    let picture = try #require(history.items.first)
    let pinned = try #require(store.pin(picture, from: history, to: board.id))
    store.update(pinned.id, name: "Logo", text: "ignored", trigger: ";logo", isTemplate: true)
    let edited = try #require(store.item(pinned.id))
    #expect(edited.name == "Logo")
    #expect(edited.trigger == nil) // an abbreviation types text, which a picture is not
    #expect(edited.text == nil)
    #expect(edited.label == "Logo")
}

@Test func itemsMoveBetweenPinboardsAndAlongOne() throws {
    let store = PinboardStore(folder: scratchFolder())
    let a = store.addBoard(named: "A"), b = store.addBoard(named: "B")
    let one = try #require(store.addSnippet(text: "one", name: nil, trigger: nil, isTemplate: false, to: a.id))
    let two = try #require(store.addSnippet(text: "two", name: nil, trigger: nil, isTemplate: false, to: a.id))
    let three = try #require(store.addSnippet(text: "three", name: nil, trigger: nil, isTemplate: false, to: a.id))
    #expect(store.board(a.id)?.items.map { $0.text ?? "" } == ["three", "two", "one"])
    store.reorder(three.id, by: 2)
    store.reorder(three.id, by: 5) // stops at the end
    #expect(store.board(a.id)?.items.map { $0.text ?? "" } == ["two", "one", "three"])
    let moved = store.move(two.id, to: b.id)
    #expect(moved)
    #expect(store.boardID(containing: two.id) == b.id)
    #expect(store.board(a.id)?.items.map { $0.text ?? "" } == ["one", "three"])
    let sameBoard = store.move(one.id, to: a.id)
    #expect(!sameBoard)
    store.remove(one.id)
    #expect(!store.owns(one.id))
}

@Test func pinboardsSurviveARestartAndFilesNothingRefersToAreSwept() throws {
    let folder = scratchFolder()
    let first = PinboardStore(folder: folder)
    let board = first.addBoard(named: "Kept", color: .green)
    first.addSnippet(text: "hello", name: "Greeting", trigger: ";hi", isTemplate: true, to: board.id)
    first.flush()
    let stray = folder.appendingPathComponent("images/orphan.png")
    try Data([1]).write(to: stray)
    let second = PinboardStore(folder: folder)
    #expect(second.boards.map(\.name) == ["Kept"])
    #expect(second.boards.first?.color == .green)
    #expect(second.boards.first?.items.first?.trigger == ";hi")
    #expect(second.boards.first?.items.first?.isTemplate == true)
    #expect(!FileManager.default.fileExists(atPath: stray.path))
}

@Test func anUnreadablePinboardFileIsKeptAsideAndOlderFilesStillLoad() throws {
    let bad = scratchFolder()
    try Data("nope".utf8).write(to: bad.appendingPathComponent("pinboards.json"))
    let store = PinboardStore(folder: bad)
    #expect(store.boards.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: bad.path).contains { $0.hasPrefix(PinboardStore.unreadablePrefix) })

    let old = scratchFolder() // written before a field existed: only what was there
    try Data(#"[{"name":"Old","items":[{"kind":"text","key":"t:x","text":"x"}]}]"#.utf8).write(to: old.appendingPathComponent("pinboards.json"))
    let loaded = PinboardStore(folder: old)
    #expect(loaded.boards.first?.name == "Old")
    #expect(loaded.boards.first?.color == .blue)
    #expect(loaded.boards.first?.items.first?.trigger == nil)
}

@Test func searchInAPinboardLooksAtNamesAndAbbreviationsToo() throws {
    let store = PinboardStore(folder: scratchFolder())
    let board = store.addBoard(named: "Search")
    store.addSnippet(text: "Kind regards", name: "Signature", trigger: ";sig", isTemplate: false, to: board.id)
    store.addSnippet(text: "https://example.com/pricing", name: nil, trigger: nil, isTemplate: false, to: board.id)
    #expect(store.search("signature", in: board.id).count == 1)
    #expect(store.search(";sig", in: board.id).count == 1)
    #expect(store.search("pricing", in: board.id).count == 1)
    #expect(store.search("", in: board.id).count == 2)
    #expect(store.search("nothing here", in: board.id).isEmpty)
    #expect(store.search("x", in: UUID()).isEmpty)
}

@Test func abbreviationsMustNotGetInEachOthersWay() {
    #expect(SnippetRules.problem(with: ";sig", others: []) == nil)
    #expect(SnippetRules.problem(with: ";", others: []) != nil) // too short
    #expect(SnippetRules.problem(with: ";a b", others: []) != nil) // a space
    #expect(SnippetRules.problem(with: String(repeating: "x", count: 33), others: []) != nil)
    #expect(SnippetRules.problem(with: ";sig", others: [";sig"]) != nil) // taken
    // One inside another: typing ";email" sets "em" off after the ";", whichever was made first.
    #expect(SnippetRules.problem(with: ";email", others: ["em"]) != nil)
    #expect(SnippetRules.problem(with: "em", others: [";email"]) != nil)
    // Not a clash: "sig" inside "design" is inside a word, and ".y" at the very end of "x.y" loses to the longer one.
    #expect(SnippetRules.problem(with: "design", others: ["sig"]) == nil)
    #expect(SnippetRules.problem(with: "x.y", others: [".y"]) == nil)
    #expect(SnippetRules.problem(with: ";si", others: [";sig"]) != nil) // would fire before ";sig" could be typed
    #expect(SnippetRules.problem(with: ";sig2", others: [";sig"]) != nil) // ";sig" would fire first
    #expect(SnippetRules.problem(with: ";sig", others: [";mail", "xsig"]) == nil) // sharing an ending is fine
}

@Test func theProblemWithAnAbbreviationIgnoresTheSnippetItIsFor() throws {
    let store = PinboardStore(folder: scratchFolder())
    let board = store.addBoard(named: "S")
    let sig = try #require(store.addSnippet(text: "a", name: nil, trigger: ";sig", isTemplate: false, to: board.id))
    #expect(store.triggerProblem(";sig", for: nil) != nil) // a new snippet can't take it
    #expect(store.triggerProblem(";sig", for: sig.id) == nil) // its own is fine
    #expect(store.triggerProblem(";signature", for: sig.id) == nil) // so is a longer one, while it is being changed
}

@Test func anUnreadableFileSetAsideKeepsTheFilesItRefersToOnTheNextLaunch() throws {
    let folder = scratchFolder()
    try Data("nope".utf8).write(to: folder.appendingPathComponent("pinboards.json"))
    _ = PinboardStore(folder: folder) // sets it aside
    let stray = folder.appendingPathComponent("images/from-the-aside.png")
    try Data([1]).write(to: stray)
    _ = PinboardStore(folder: folder) // the next launch: nothing is swept while the aside is there
    #expect(FileManager.default.fileExists(atPath: stray.path))
}
