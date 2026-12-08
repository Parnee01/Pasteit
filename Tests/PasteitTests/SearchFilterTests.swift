import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Pasteit

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private func item(_ text: String, app: String? = nil, ago: TimeInterval = 0, now: Date) -> ClipItem {
    var item = ClipItem.text(text, appID: app, appName: app)
    item.date = now.addingTimeInterval(-ago)
    return item
}

@Test func aFilterNarrowsByKindAppAndAge() {
    let now = Date(timeIntervalSince1970: 1_800_000_000) // some day, around 13:20 UTC
    let note = item("a note", app: "com.apple.Notes", now: now)
    let link = item("https://example.com", app: "com.apple.Safari", ago: 3 * 86_400, now: now)
    let colour = item("#FF8800", app: "com.apple.Safari", ago: 20 * 86_400, now: now)
    let old = item("old", app: "com.apple.Notes", ago: 90 * 86_400, now: now)
    let all = [note, link, colour, old]
    func ids(_ filter: SearchFilter) -> [String] { all.filter { filter.allows($0, now: now, calendar: utc) }.compactMap(\.text) }

    #expect(ids(SearchFilter()).count == 4)
    #expect(SearchFilter().isActive == false)
    #expect(ids(SearchFilter(kinds: [.link])) == ["https://example.com"])
    #expect(ids(SearchFilter(kinds: [.link, .color])) == ["https://example.com", "#FF8800"])
    #expect(ids(SearchFilter(appID: "com.apple.Notes")) == ["a note", "old"])
    #expect(ids(SearchFilter(age: .today)) == ["a note"])
    #expect(ids(SearchFilter(age: .week)) == ["a note", "https://example.com"])
    #expect(ids(SearchFilter(age: .month)) == ["a note", "https://example.com", "#FF8800"])
    #expect(ids(SearchFilter(kinds: [.text], appID: "com.apple.Notes", age: .month)) == ["a note"]) // all of them together
    #expect(SearchFilter(age: .week).isActive)
    #expect(SearchFilter(places: [.history]).isActive)
    #expect(!SearchFilter(places: [.history]).narrowsItems) // where to look doesn't narrow what is found
}

@Test func todayStartsAtMidnightNotTwentyFourHoursAgo() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let midnight = utc.startOfDay(for: now)
    let after = item("just after midnight", now: midnight.addingTimeInterval(60))
    let before = item("just before midnight", now: midnight.addingTimeInterval(-60))
    let filter = SearchFilter(age: .today)
    #expect(filter.allows(after, now: now, calendar: utc))
    #expect(!filter.allows(before, now: now, calendar: utc))
}

/// A tray over a history of mixed copies and one pinboard with a snippet, never shown.
@MainActor private func bench() -> (controller: PasteController, store: ClipStore, pinboards: PinboardStore, work: UUID) {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    let now = Date()
    store.add(item("an old note", app: "com.apple.Notes", ago: 40 * 86_400, now: now))
    store.add(item("https://example.com/meeting", app: "com.apple.Safari", ago: 3 * 86_400, now: now))
    store.add(item("#FF8800", app: "com.apple.Safari", ago: 86_400, now: now))
    store.add(item("meeting at nine", app: "com.apple.Notes", now: now))
    let pinboards = PinboardStore(folder: scratchFolder())
    let work = pinboards.addBoard(named: "Work")
    pinboards.addSnippet(text: "meeting agenda template", name: "Agenda", trigger: nil, isTemplate: false, to: work.id)
    let controller = PasteController(store: store, pinboards: pinboards)
    controller.prepare()
    return (controller, store, pinboards, work.id)
}

@MainActor private func texts(_ controller: PasteController) -> [String] { controller.currentView.cards.items.map { $0.text ?? "" } }

@MainActor private func type(_ words: String, into controller: PasteController) {
    controller.currentView.search.stringValue = words
    controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
}

@Test @MainActor func aFilterNarrowsTheCardsAndTheCountSaysHowMany() {
    let (controller, _, _, _) = bench()
    #expect(texts(controller).count == 4)
    #expect(controller.currentView.count.stringValue == "4 items")
    controller.setFilter(SearchFilter(appID: "com.apple.Safari"))
    #expect(texts(controller) == ["#FF8800", "https://example.com/meeting"])
    #expect(controller.currentView.count.stringValue == "2 of 4")
    #expect(controller.narrowed)
    controller.setFilter(SearchFilter(kinds: [.link], age: .week))
    #expect(texts(controller) == ["https://example.com/meeting"])
    type("zzz", into: controller) // the words and the filter together
    #expect(texts(controller).isEmpty)
    #expect(controller.currentView.cards.narrowed)
}

@Test @MainActor func escapeClearsTheWordsThenTheFiltersThenCloses() {
    let (controller, _, _, _) = bench()
    controller.setFilter(SearchFilter(kinds: [.link]))
    type("meeting", into: controller)
    let first = controller.handle(keyEvent(kVK_Escape))
    #expect(first)
    #expect(controller.currentView.search.stringValue.isEmpty)
    #expect(controller.filter.isActive) // the filter is still on
    let second = controller.handle(keyEvent(kVK_Escape))
    #expect(second)
    #expect(!controller.filter.isActive)
    #expect(texts(controller).count == 4)
    #expect(!controller.narrowed)
}

@Test @MainActor func changingTabOrOpeningTheTrayStartsWithoutFilters() {
    let (controller, _, _, work) = bench()
    controller.setFilter(SearchFilter(kinds: [.link]))
    controller.selectTab(.board(work))
    #expect(!controller.filter.isActive)
    controller.setFilter(SearchFilter(age: .today))
    controller.selectTab(.history)
    #expect(!controller.filter.isActive)
    #expect(texts(controller).count == 4)
}

@Test @MainActor func searchingSeveralListsTogetherShowsHistoryFirstThenEachPinboard() {
    let (controller, _, pinboards, work) = bench()
    let home = pinboards.addBoard(named: "Home")
    pinboards.addSnippet(text: "meeting room codes", name: nil, trigger: nil, isTemplate: false, to: home.id)
    type("meeting", into: controller)
    #expect(texts(controller) == ["meeting at nine", "https://example.com/meeting"]) // just the open tab: History
    controller.setFilter(SearchFilter(places: [.board(home.id), .history, .board(work)]))
    #expect(texts(controller) == ["meeting at nine", "https://example.com/meeting", "meeting agenda template", "meeting room codes"])
    #expect(controller.currentView.count.stringValue == "4 of 6") // 4 in History + 1 + 1
    controller.setFilter(SearchFilter(places: [.board(work)])) // a pinboard only, though History is the open tab
    #expect(texts(controller) == ["meeting agenda template"])
    #expect(controller.currentView.cards.boardColor == nil) // each card has its own colour in a mixed list
    #expect(controller.currentView.cards.pinColors.count == 2)
    controller.setFilter(SearchFilter(kinds: [.link], places: [.history]))
    #expect(texts(controller) == ["https://example.com/meeting"])
}

@Test @MainActor func inAMixedListEachCardIsTreatedAsWhatItIs() throws {
    let (controller, store, pinboards, work) = bench()
    type("meeting", into: controller)
    controller.setFilter(SearchFilter(places: [.history, .board(work)]))
    #expect(texts(controller) == ["meeting at nine", "https://example.com/meeting", "meeting agenda template"])
    var pinned: [String] = []

    // The agenda is pinned: ⌘E edits it, ⌘P leaves it be, ⌘⌫ removes it from the pinboard and not from the history.
    controller.currentView.cards.selected = 2
    var edited: [String] = []
    controller.openEditor = { item, _, done in
        edited.append(item?.text ?? "")
        done(.cancelled)
    }
    let editKey = controller.handle(keyEvent(kVK_ANSI_E, "e", flags: .command))
    #expect(editKey)
    #expect(edited == ["meeting agenda template"])
    controller.announce = { message, _ in pinned.append(message) }
    controller.currentView.cards.selected = 2 // closing the editor reloaded the list: the first card is selected again
    _ = controller.handle(keyEvent(kVK_ANSI_P, "p", flags: .command))
    #expect(pinned.isEmpty)
    #expect(pinboards.board(work)?.items.count == 1)
    #expect(store.items.count == 4)

    // A copy from the history in the same list: ⌘E edits it, ⌘P pins it, ⌘⌫ deletes it from the history.
    edited = []
    controller.currentView.cards.selected = 0
    _ = controller.handle(keyEvent(kVK_ANSI_E, "e", flags: .command))
    #expect(edited == ["meeting at nine"]) // a copy from the history is edited too: the editor shows it without pinboard things
    _ = controller.handle(keyEvent(kVK_ANSI_P, "p", flags: .command))
    #expect(pinned.count == 1)
    #expect(pinboards.board(work)?.items.count == 2)
    controller.setFilter(SearchFilter(places: [.history, .board(work)]))
    let index = try #require(texts(controller).firstIndex(of: "https://example.com/meeting"))
    controller.currentView.cards.selected = index
    _ = controller.handle(keyEvent(kVK_Delete, flags: .command))
    #expect(store.items.count == 3)
    #expect(!store.items.contains { $0.text == "https://example.com/meeting" })
    #expect(pinboards.board(work)?.items.count == 2) // pins untouched
}

@Test @MainActor func movingPinnedItemsAlongIsOffWhileSeveralListsAreShown() {
    let (controller, _, pinboards, work) = bench()
    pinboards.addSnippet(text: "second meeting", name: nil, trigger: nil, isTemplate: false, to: work)
    controller.selectTab(.board(work))
    controller.setFilter(SearchFilter(places: [.board(work), .history]))
    controller.currentView.cards.selected = 0
    let before = pinboards.board(work)?.items.map { $0.text ?? "" }
    controller.reorderSelected(by: 1)
    #expect(pinboards.board(work)?.items.map { $0.text ?? "" } == before)
}

@Test @MainActor func theFilterMenuListsWhereTypeDateAndAppAndChangesTheFilter() throws {
    let (controller, _, _, work) = bench()
    let menu = controller.makeFilterMenu()
    let titles = menu.items.map(\.title)
    #expect(titles.contains("History"))
    #expect(titles.contains("Work"))
    #expect(["Text", "Links", "Pictures", "Files", "Colours"].allSatisfy(titles.contains))
    #expect(["Any time", "Today", "Last 7 days", "Last 30 days"].allSatisfy(titles.contains))
    #expect(titles.contains("App"))
    let clear = try #require(menu.items.first { $0.title == "Clear Filters" })
    #expect(!clear.isEnabled) // nothing to clear yet

    func choose(_ title: String, in menu: NSMenu) { (menu.items.first { $0.title == title }?.target as? MenuAction)?.fire() }
    choose("Links", in: menu)
    #expect(controller.filter.kinds == [.link])
    choose("Colours", in: controller.makeFilterMenu()) // chosen again from a fresh menu: both are on
    #expect(controller.filter.kinds == [.link, .color])
    let again = controller.makeFilterMenu()
    #expect(again.items.first { $0.title == "Links" }?.state == .on)
    choose("Links", in: again) // chosen a second time: off
    #expect(controller.filter.kinds == [.color])
    choose("Last 7 days", in: controller.makeFilterMenu())
    #expect(controller.filter.age == .week)
    choose("Any time", in: controller.makeFilterMenu())
    #expect(controller.filter.age == nil)
    choose("Work", in: controller.makeFilterMenu())
    #expect(controller.filter.places == [.board(work)])
    #expect(controller.makeFilterMenu().items.contains { $0.title == "Only the Open Tab" })
    choose("Only the Open Tab", in: controller.makeFilterMenu())
    #expect(controller.filter.places.isEmpty)
    let withFilter = controller.makeFilterMenu()
    #expect(withFilter.items.first { $0.title == "Clear Filters" }?.isEnabled == true)
    choose("Clear Filters", in: withFilter)
    #expect(!controller.filter.isActive)
}

@Test @MainActor func theAppMenuListsTheAppsInTheListsBeingSearchedMostCopiedFirstAndFilters() throws {
    let (controller, _, _, _) = bench()
    let apps = try #require(controller.makeFilterMenu().items.first { $0.title == "App" }?.submenu)
    let lines = apps.items.filter { !$0.isSeparatorItem }.map(\.title)
    #expect(lines.first == "Any App")
    #expect(lines.dropFirst().count == 2)
    #expect(lines.dropFirst().allSatisfy { $0.hasSuffix("   2") }) // two copies from each of two apps
    let safari = try #require(apps.items.first { $0.title.contains("Safari") })
    (safari.target as? MenuAction)?.fire()
    #expect(controller.filter.appID == "com.apple.Safari")
    #expect(texts(controller) == ["#FF8800", "https://example.com/meeting"])
    #expect(controller.makeFilterMenu().items.contains { $0.title.hasPrefix("App: ") })
}

@Test @MainActor func routedFilesFindAnItemsFilesWhereverItLives() throws {
    let store = ClipStore(folder: scratchFolder())
    let pinboards = PinboardStore(folder: scratchFolder())
    let png = makePNG()
    store.add(.image(png), imageData: png)
    let picture = try #require(store.items.first)
    let board = pinboards.addBoard(named: "Pics")
    let pinned = try #require(pinboards.pin(picture, from: store, to: board.id))
    let routed = RoutedFiles(store: store, pinboards: pinboards)
    #expect(routed.imageURL(for: picture) == store.imageURL(for: picture))
    #expect(routed.imageURL(for: pinned) == pinboards.imageURL(for: pinned))
    #expect(routed.imageURL(for: picture) != routed.imageURL(for: pinned))
}

@Test @MainActor func jumpingFromAResultShowsItInsideItsOwnListWithTheCopiesAroundIt() throws {
    let (controller, _, _, _) = bench()
    type("meeting", into: controller)
    #expect(texts(controller) == ["meeting at nine", "https://example.com/meeting"])
    controller.currentView.cards.selected = 1
    let used = controller.handle(keyEvent(kVK_ANSI_J, "j", flags: .command))
    #expect(used)
    #expect(controller.currentView.search.stringValue.isEmpty)
    #expect(!controller.narrowed)
    #expect(controller.tab == .history)
    #expect(texts(controller) == ["meeting at nine", "#FF8800", "https://example.com/meeting", "an old note"]) // all of History again
    #expect(controller.selectedItem?.text == "https://example.com/meeting") // and the result is the one selected
    #expect(controller.currentView.cards.selected == 2)
}

@Test @MainActor func jumpingFromAPinnedResultOpensItsPinboard() {
    let (controller, _, _, work) = bench()
    type("meeting", into: controller)
    controller.setFilter(SearchFilter(places: [.history, .board(work)]))
    controller.currentView.cards.selected = 2 // the agenda, pinned
    let used = controller.handle(keyEvent(kVK_ANSI_J, "j", flags: .command))
    #expect(used)
    #expect(controller.tab == .board(work))
    #expect(controller.selectedItem?.text == "meeting agenda template")
    #expect(!controller.filter.isActive)
}

@Test @MainActor func jumpingNeedsASearchOrAFilterAndIsOfferedInTheMenuOnlyThen() throws {
    let (controller, _, _, work) = bench()
    let plain = controller.handle(keyEvent(kVK_ANSI_J, "j", flags: .command))
    #expect(!plain) // nothing to jump from: the key is not taken
    let before = try #require(controller.currentView.cards.menuFor(0))
    #expect(!before.items.contains { $0.title.hasPrefix("Show in") })
    controller.setFilter(SearchFilter(places: [.history, .board(work)]))
    type("meeting", into: controller)
    let menu = try #require(controller.currentView.cards.menuFor(0))
    #expect(menu.items.contains { $0.title == "Show in History" })
    let pinned = try #require(controller.currentView.cards.menuFor(2))
    #expect(pinned.items.contains { $0.title == "Show in Work" })
    (menu.items.first { $0.title == "Show in History" }?.target as? MenuAction)?.fire()
    #expect(!controller.narrowed)
    #expect(controller.selectedItem?.text == "meeting at nine")
}

@Test func theFilterMenuCountsEachKind() {
    let items = [ClipItem.text("one", appID: nil, appName: nil), .text("two", appID: nil, appName: nil), .text("https://example.com", appID: nil, appName: nil),
                 .text("#E8384F", appID: nil, appName: nil)]
    let counts = SearchFilter.kindCounts(items)
    let kinds = items.map(\.kind)
    #expect(counts[.text] == kinds.filter { $0 == .text }.count)
    #expect(counts.values.reduce(0, +) == items.count)
    #expect(counts[.files] == nil)
}

@Test func aCardSaysWhatItIs() {
    #expect(CardsView.kindName(.text, code: .swift) == "Swift")
    #expect(CardsView.kindName(.text, code: nil) == "Text")
    #expect(CardsView.kindName(.color, code: nil) == "Colour")
}
