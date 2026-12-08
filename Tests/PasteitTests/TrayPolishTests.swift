import AppKit
import Foundation
import Testing
@testable import Pasteit

// What the review of the panels found: type that did not fit, tabs running under the search box, a stack panel over the tray,
// and a selection lost after a dialog.

// MARK: Cards

@Test func aTextCardStepsItsTypeDownUntilItsLongestWordFitsAcrossTheCard() {
    let width: CGFloat = 168
    #expect(CardsView.textFont(for: "Hello", width: width).pointSize == 21) // short: the big size
    #expect(CardsView.textFont(for: "a sentence of about forty characters here", width: width).pointSize == 15) // medium
    #expect(CardsView.textFont(for: String(repeating: "word ", count: 40), width: width).pointSize == 12.5) // long

    // One long word with no space to break at: down a size or two, until it fits (or the smallest).
    for word in ["internationalization", "/Users/someone/Documents", "thisisaverylongsingletoken123456"] {
        let font = CardsView.textFont(for: word, width: width)
        let widest = (word as NSString).size(withAttributes: [.font: font]).width
        #expect(widest <= width || font.pointSize == 12.5, "\(word) at \(font.pointSize) pt")
    }
    #expect(CardsView.textFont(for: "internationalization", width: width).pointSize < 21)
}

@Test @MainActor func theCardsStayWhereTheyWereWhileTheirViewGainsRoomForTheShadows() {
    let view = PasteView(frame: CGRect(x: 0, y: 0, width: 900, height: PasteView.height))
    view.layoutSubtreeIfNeeded()
    let card = view.convert(view.cards.frame(ofCard: 0), from: view.cards)
    #expect(card.minY == PasteView.headerHeight + CardsView.verticalInset) // where the card always was in the tray
    #expect(card.maxY + CardsView.verticalInset == PasteView.height - PasteView.footerHeight)
    #expect(view.scroll.frame.minY >= view.tabs.frame.maxY) // the row's view lends room above the cards but stays off the tabs
    #expect(view.scroll.frame.minY >= view.filterButton.frame.maxY)
    #expect(view.cards.frame.height == view.scroll.frame.height)
}

// MARK: Tabs

@Test func tabsShrinkTogetherToFitTheRowAndNeverBelowAFloor() {
    #expect(TabsView.fit([60, 80], room: 200) == [60, 80]) // they fit: as asked
    #expect(TabsView.fit([60, 80], room: 0) == [60, 80]) // the row is not laid out yet
    let squeezed = TabsView.fit([100, 150, 150], room: 200)
    #expect(squeezed.reduce(0, +) <= 200)
    #expect(squeezed.allSatisfy { $0 >= TabsView.minTabWidth })
    #expect(squeezed[0] < squeezed[1]) // the same share each: the longer name stays longer
    let crowded = TabsView.fit([100, 100, 100, 100], room: 100) // too many for any share: the floor holds, the row clips
    #expect(crowded == Array(repeating: TabsView.minTabWidth, count: 4))
}

@Test @MainActor func manyPinboardsShrinkTheTabsInsteadOfRunningUnderTheSearchBox() {
    let tabs = TabsView(frame: CGRect(x: 0, y: 0, width: 300, height: TabsView.height))
    tabs.entries = (0..<5).map { TabsView.Entry(tab: .board(UUID()), title: "A long pinboard name \($0)", color: nil) }
    #expect(tabs.clipsToBounds)
    #expect(tabs.addRect.maxX <= 300) // the plus is still inside the row
}

@Test @MainActor func aTabHoverIsForgottenWhenTheTabsChangeButNotWhenTheyAreTheSame() throws {
    let tabs = TabsView(frame: CGRect(x: 0, y: 0, width: 600, height: TabsView.height))
    let work = TabsView.Entry(tab: .board(UUID()), title: "Work", color: nil)
    tabs.entries = [TabsView.Entry(tab: .history, title: "History", color: nil), work]
    let move = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0, windowNumber: 0,
                                               context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
    tabs.mouseMoved(with: move)
    #expect(tabs.hovered == 0)
    let same = tabs.entries
    tabs.entries = same // the same tabs again: the pointer is still on the first
    #expect(tabs.hovered == 0)
    tabs.entries = [work] // another list: number 0 is a different tab now
    #expect(tabs.hovered == nil)
    tabs.mouseMoved(with: move)
    tabs.clearHover() // the tray opening or closing
    #expect(tabs.hovered == nil)
}

// MARK: The Paste Stack panel and the tray

@Test @MainActor func theStackPanelStaysAwayWhileTheTrayIsOpenAndKeepsItsRowsCurrent() {
    _ = NSApplication.shared
    let presenter = StackPanelPresenter()
    let stack = PasteStack()
    stack.start(with: [.text("one"), .text("two")])
    presenter.suspend()
    #expect(presenter.suspended)
    presenter.show(stack) // the stack changed while the tray is open: the rows are updated, nothing is put on screen
    #expect(!presenter.panel.isVisible)
    #expect(presenter.panel.content.entries.count == 2)
    stack.append(.text("three"))
    presenter.show(stack)
    #expect(!presenter.panel.isVisible)
    #expect(presenter.panel.content.entries.count == 3)
    presenter.resume(stackIsRunning: false) // the stack was ended meanwhile: nothing comes back
    #expect(!presenter.suspended)
    #expect(!presenter.panel.isVisible)
}

// MARK: The tray after a dialog

@Test @MainActor func aTrayThatWasNotOpenDoesNotSayItClosed() {
    _ = NSApplication.shared
    let controller = PasteController(store: ClipStore(folder: scratchFolder()), pinboards: PinboardStore(folder: scratchFolder()))
    var closed = 0
    controller.didHide = { closed += 1 }
    controller.hide()
    #expect(closed == 0)
}

@Test @MainActor func afterADialogTheSelectionGoesBackToTheCardItWasOn() throws {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    for text in ["c", "b", "a"] { store.add(.text(text)) } // newest first: a, b, c
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    controller.prepare()
    #expect(controller.selectedItem?.text == "a") // a tray that has just opened is on the first card
    let third = try #require(controller.currentView.cards.items.last?.id)
    controller.selectAgain(third)
    #expect(controller.selectedItem?.text == "c")
    controller.selectAgain(UUID()) // an item that is gone: the selection stays where it is
    #expect(controller.selectedItem?.text == "c")
    controller.selectAgain(nil)
    #expect(controller.selectedItem?.text == "c")
}

@MainActor @Test func tabCountsGoWhereTheTrayIsNarrowSoTheNamesStayWhole() {
    let tabs = TabsView(frame: NSRect(x: 0, y: 0, width: 330, height: TabsView.height))
    let entries = [TabsView.Entry(tab: .history, title: "History", color: nil, count: 128),
                   TabsView.Entry(tab: .board(UUID()), title: "Snippets", color: .systemBlue, count: 6)]
    tabs.entries = entries
    let wide = tabs.rects.map(\.width)
    tabs.dense = true
    let narrow = tabs.rects.map(\.width)
    #expect(narrow[0] < wide[0]) // the count's room is given back
}
