import Testing
@testable import Pasteit

// The pills in the tray's header: which there are, and what a click shows.

@Test func thePillsAreAllThenEachKindThereIs() {
    let items = [ClipItem.text("one"), .text("two"), .text("https://example.com"), .text("#E8384F")]
    let pills = KindPillsView.pills(of: items)
    let titles = pills.map(\.title)
    #expect(titles.first == "All")
    #expect(pills.first?.count == 4)
    #expect(!titles.contains("Files")) // none of them: no pill
    #expect(pills.dropFirst().map(\.count).reduce(0, +) == 4)
}

@Test func aClickShowsOneKindAndASecondClickShowsAll() {
    let links = KindPillsView.Pill(kind: .link, count: 2), all = KindPillsView.Pill(kind: nil, count: 9)
    #expect(KindPillsView.choosing(links, now: []) == [.link])
    #expect(KindPillsView.choosing(links, now: [.link]).isEmpty)
    #expect(KindPillsView.choosing(links, now: [.text, .link]) == [.link])
    #expect(KindPillsView.choosing(all, now: [.link]).isEmpty)
}
