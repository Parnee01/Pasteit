import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Pasteit

// The five ways to show the tray: where each goes, how big, which arrow keys it answers to, how its copies are laid out and clicked.

private let screen = CGRect(x: 0, y: 70, width: 1440, height: 805) // the usable part of a 1440 x 900 screen: under the menu bar, above the Dock
private let smallScreen = CGRect(x: 0, y: 40, width: 1280, height: 640)

@Test func eachLayoutHasANameANoteAndOnlyTheListShowsABigViewBeside() {
    #expect(TrayLayout.allCases.count == 5)
    for layout in TrayLayout.allCases {
        #expect(!layout.title.isEmpty)
        #expect(!layout.note.isEmpty)
        #expect(layout.hasPreviewPane == (layout == .list))
    }
    #expect(TrayLayout.shelf.edgeNames?.other == "Top")
    #expect(TrayLayout.side.edgeNames?.other == "Left")
    #expect(TrayLayout.grid.edgeNames == nil)
}

@Test func arrowKeysMeanDifferentThingsInEachLayout() {
    #expect(TrayLayout.shelf.step(for: .left) == -1)
    #expect(TrayLayout.shelf.step(for: .right) == 1)
    #expect(TrayLayout.shelf.step(for: .down) == nil)
    for layout in [TrayLayout.side, .list, .compact] { // down a list: ← and → are the search field's, to move its caret
        #expect(layout.step(for: .up) == -1)
        #expect(layout.step(for: .down) == 1)
        #expect(layout.step(for: .left) == nil)
        #expect(layout.step(for: .right) == nil)
    }
    #expect(TrayLayout.grid.step(for: .left) == -1)
    #expect(TrayLayout.grid.step(for: .down, columns: 4) == 4)
    #expect(TrayLayout.grid.step(for: .up, columns: 4) == -4)
}

@Test func everyLayoutOpensOnTheScreenWhereItSaysWhateverTheScreen() {
    let pointers = [CGPoint(x: 700, y: 400), CGPoint(x: 1435, y: 880), CGPoint(x: 3, y: 75), CGPoint(x: 1240, y: 890)]
    for area in [screen, smallScreen] {
        for layout in TrayLayout.allCases {
            for atStart in [false, true] {
                for pointer in pointers {
                    let frame = layout.frame(in: area, atStart: atStart, pointer: pointer)
                    #expect(frame.width > 0 && frame.height > 0)
                    #expect(frame.minX >= area.minX && frame.maxX <= area.maxX, "\(layout) x on \(area.width)")
                    #expect(frame.minY >= area.minY && frame.maxY <= area.maxY, "\(layout) y on \(area.height)")
                }
            }
        }
    }
}

@Test func aShelfSitsAtTheBottomOrTheTopASidePanelAtTheRightOrTheLeftAndTheRestInTheMiddle() {
    let bottom = TrayLayout.shelf.frame(in: screen, atStart: false, pointer: .zero)
    let top = TrayLayout.shelf.frame(in: screen, atStart: true, pointer: .zero)
    #expect(bottom.minY == screen.minY + 14)
    #expect(top.maxY == screen.maxY - 14)
    #expect(bottom.midX == screen.midX)
    let right = TrayLayout.side.frame(in: screen, atStart: false, pointer: .zero)
    let left = TrayLayout.side.frame(in: screen, atStart: true, pointer: .zero)
    #expect(right.maxX == screen.maxX - 14)
    #expect(left.minX == screen.minX + 14)
    #expect(right.height == screen.height - 28)
    for layout in [TrayLayout.grid, .list] { #expect(layout.frame(in: screen, atStart: false, pointer: .zero).midX == screen.midX) }
    #expect(TrayLayout.grid.frame(in: screen, atStart: true, pointer: .zero) == TrayLayout.grid.frame(in: screen, atStart: false, pointer: .zero)) // no choice of edge
}

@Test func theCompactTrayDropsFromThePointerAndIsKeptOnTheScreen() {
    let size = TrayLayout.compact.size(in: screen)
    let under = TrayLayout.compact.frame(in: screen, atStart: false, pointer: CGPoint(x: 600, y: 700))
    #expect(under.maxY <= 700) // below the pointer
    #expect(under.minX < 600 && under.maxX > 600)
    let corner = TrayLayout.compact.frame(in: screen, atStart: false, pointer: CGPoint(x: 1438, y: 100))
    #expect(corner.maxX <= screen.maxX - 8) // not off the right edge
    #expect(corner.minY >= screen.minY + 8) // not under the Dock
    #expect(corner.size == size)
}

@Test func aShelfAndASidePanelComeInFromTheEdgeTheyStayAtAndTheOthersGrow() {
    let target = CGRect(x: 100, y: 100, width: 800, height: 300)
    #expect(TrayLayout.shelf.startFrame(for: target, atStart: false).minY < target.minY) // from below
    #expect(TrayLayout.shelf.startFrame(for: target, atStart: true).minY > target.minY) // from above
    #expect(TrayLayout.side.startFrame(for: target, atStart: false).minX > target.minX) // from the right
    #expect(TrayLayout.side.startFrame(for: target, atStart: true).minX < target.minX) // from the left
    for layout in [TrayLayout.grid, .list, .compact] { #expect(target.contains(layout.startFrame(for: target, atStart: false))) }
}

@Test func theBigPreviewGoesWhereItDoesNotHideTheTrayOrLeaveTheScreen() throws {
    for layout in TrayLayout.allCases {
        for atStart in [false, true] {
            let tray = layout.frame(in: screen, atStart: atStart, pointer: CGPoint(x: 1240, y: 850))
            guard let preview = layout.previewFrame(tray: tray, in: screen, atStart: atStart) else {
                #expect(layout == .list) // the list shows it beside the lines already
                continue
            }
            #expect(preview.minX >= screen.minX && preview.maxX <= screen.maxX, "\(layout)")
            #expect(preview.minY >= screen.minY && preview.maxY <= screen.maxY, "\(layout)")
            if layout == .grid { #expect(tray.contains(preview)) } else { #expect(!preview.intersects(tray), "\(layout) covers its tray") }
        }
    }
    let above = try #require(TrayLayout.shelf.previewFrame(tray: TrayLayout.shelf.frame(in: screen, atStart: false, pointer: .zero), in: screen, atStart: false))
    #expect(above.minY >= screen.minY + 14 + PasteView.height)
    let tray = TrayLayout.shelf.frame(in: screen, atStart: true, pointer: .zero)
    let below = try #require(TrayLayout.shelf.previewFrame(tray: tray, in: screen, atStart: true))
    #expect(below.maxY <= tray.minY)
}

@Test func aGridHoldsMoreColumnsAsItWidensAndNeverFewerThanTwo() {
    #expect(TrayLayout.gridColumns(forWidth: 1060) == 4)
    #expect(TrayLayout.gridColumns(forWidth: 400) == 2)
    var last = 0
    for width in stride(from: 300 as CGFloat, through: 1700, by: 50) {
        let columns = TrayLayout.gridColumns(forWidth: width)
        #expect(columns >= last)
        last = columns
    }
}

@Test func theKeyHintsReadRightInEachLayout() {
    let pins = HintsView.pinboardHints
    #expect(HintsView.adapted(pins, for: .shelf).contains { $0.keys == "⌥⌘←→" })
    #expect(HintsView.adapted(pins, for: .side).contains { $0.keys == "⌥⌘↑↓" }) // reorder runs the way the copies do
    #expect(!HintsView.adapted(pins, for: .side).contains { $0.keys == "⌥⌘←→" })
    #expect(HintsView.adapted(HintsView.historyHints, for: .shelf).contains { $0.keys == "space" })
    #expect(!HintsView.adapted(HintsView.historyHints, for: .list).contains { $0.keys == "space" }) // the big view is always there
}

@Test func theChosenLayoutIsKeptInTheSettingsAndTheShelfIsTheDefault() {
    let saved = Prefs.trayLayout
    defer { Prefs.trayLayout = saved }
    Prefs.trayLayout = .grid
    #expect(Prefs.trayLayout == .grid)
    UserDefaults.standard.set("not a layout", forKey: Prefs.trayLayoutKey)
    #expect(Prefs.trayLayout == .shelf) // something unknown (from a newer version) is the shelf
}

// MARK: The copies in each layout

@MainActor private func tray(_ layout: TrayLayout, size: CGSize, items count: Int = 14) -> (view: PasteView, window: NSWindow, store: ClipStore) {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    for n in (1...count).reversed() { store.add(.text("copy number \(n)")) }
    let view = PasteView(frame: CGRect(origin: .zero, size: size))
    let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
    window.contentView = view
    view.trayLayout = layout
    view.show(store.items, selected: 0, total: store.items.count, query: "", narrowed: false, files: store)
    view.layoutSubtreeIfNeeded()
    return (view, window, store)
}

@Test @MainActor func inEveryLayoutTheCopiesDoNotOverlapAndFitTheirView() {
    for layout in TrayLayout.allCases {
        let size = layout.size(in: screen)
        let (view, _, _) = tray(layout, size: size)
        let cards = view.cards
        let frames = cards.items.indices.map { cards.frame(ofCard: $0) }
        for (i, a) in frames.enumerated() {
            #expect(a.minX >= 0 && a.maxX <= max(cards.frame.width, 1) + 0.5, "\(layout) \(i) x")
            #expect(a.width > 20 && a.height > 20, "\(layout) \(i) size")
            for b in frames.dropFirst(i + 1) { #expect(!a.intersects(b), "\(layout) overlap") }
        }
        if layout != .shelf { #expect(cards.frame.height >= (frames.last?.maxY ?? 0), "\(layout) is as tall as its copies") }
        switch layout {
        case .shelf: #expect(Set(frames.map(\.minY)).count == 1) // one row
        case .grid: #expect(cards.columns >= 3 && Set(frames.map(\.minY)).count > 1) // rows and columns
        case .side, .list, .compact: #expect(Set(frames.map(\.minX)).count == 1) // one column
        }
    }
}

@Test @MainActor func aClickOnACopyChoosesThatCopyInEveryLayoutAndOneBetweenCopiesChoosesNone() {
    for layout in TrayLayout.allCases {
        let (view, window, _) = tray(layout, size: layout.size(in: screen))
        var chosen: [Int] = []
        view.cards.onSelect = { chosen.append($0) }
        func click(at point: CGPoint) {
            let location = view.cards.convert(point, to: nil)
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            if let event { view.cards.mouseDown(with: event) }
        }
        let frame = view.cards.frame(ofCard: 2)
        click(at: CGPoint(x: frame.midX, y: frame.midY))
        #expect(chosen == [2], "\(layout)")
        let other = view.cards.frame(ofCard: 3)
        click(at: CGPoint(x: other.midX, y: other.midY))
        #expect(chosen == [2, 3], "\(layout)")
        click(at: CGPoint(x: frame.midX, y: -50)) // above everything
        #expect(chosen.count == 2, "\(layout)")
    }
}

@Test @MainActor func theListShowsTheSelectedCopyLargeBesideItAndNoOtherLayoutDoes() {
    let (list, _, _) = tray(.list, size: TrayLayout.list.size(in: screen))
    #expect(!list.pane.isHidden)
    #expect(list.pane.frame.minX >= PasteView.listWidth) // beside the lines
    #expect(list.scroll.frame.maxX <= PasteView.listWidth)
    for layout in [TrayLayout.shelf, .side, .grid, .compact] {
        let (view, _, _) = tray(layout, size: layout.size(in: screen))
        #expect(view.pane.isHidden, "\(layout)")
    }
}

// MARK: The keys, through the tray

@MainActor private func bench(_ layout: TrayLayout, width: CGFloat = 1000) -> PasteController {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    for text in ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"].reversed() { store.add(.text(text)) }
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    controller.apply(layout: layout)
    controller.currentView.frame = CGRect(x: 0, y: 0, width: width, height: layout.size(in: screen).height)
    controller.prepare()
    controller.currentView.layoutSubtreeIfNeeded()
    return controller
}

@Test @MainActor func inAListTheUpAndDownArrowsMoveTheSelectionAndTheOthersAreLeftToTheSearchField() {
    for layout in [TrayLayout.side, .list, .compact] {
        let controller = bench(layout)
        #expect(controller.handle(keyEvent(kVK_DownArrow)), "\(layout)")
        #expect(controller.handle(keyEvent(kVK_DownArrow)))
        #expect(controller.selectedItem?.text == "c")
        #expect(controller.handle(keyEvent(kVK_UpArrow)))
        #expect(controller.selectedItem?.text == "b")
        #expect(!controller.handle(keyEvent(kVK_RightArrow))) // not used: the caret in the search field moves
        #expect(!controller.handle(keyEvent(kVK_LeftArrow)))
        #expect(controller.selectedItem?.text == "b")
        #expect(controller.handle(keyEvent(kVK_DownArrow, flags: .command))) // the last
        #expect(controller.selectedItem?.text == "j")
        #expect(controller.handle(keyEvent(kVK_UpArrow, flags: .option))) // five at a time
        #expect(controller.selectedItem?.text == "e")
    }
}

@Test @MainActor func onAShelfOnlyTheSideArrowsMoveTheSelection() {
    let controller = bench(.shelf)
    #expect(!controller.handle(keyEvent(kVK_DownArrow)))
    #expect(controller.handle(keyEvent(kVK_RightArrow)))
    #expect(controller.selectedItem?.text == "b")
}

@Test @MainActor func inAGridTheArrowsMoveAlongAndAcrossARow() {
    let controller = bench(.grid)
    let columns = controller.currentView.cards.columns
    #expect(columns >= 3)
    #expect(controller.handle(keyEvent(kVK_RightArrow)))
    #expect(controller.selectedItem?.text == "b")
    #expect(controller.handle(keyEvent(kVK_DownArrow)))
    #expect(controller.currentView.cards.selected == 1 + columns) // the copy below
    #expect(controller.handle(keyEvent(kVK_UpArrow)))
    #expect(controller.currentView.cards.selected == 1)
    #expect(controller.handle(keyEvent(kVK_UpArrow))) // already in the first row: stays at the first copy
    #expect(controller.currentView.cards.selected == 0)
}

@Test @MainActor func shiftAndAnArrowMarksARangeInAListToo() {
    let controller = bench(.list)
    _ = controller.handle(keyEvent(kVK_DownArrow, flags: .shift))
    _ = controller.handle(keyEvent(kVK_DownArrow, flags: .shift))
    #expect(controller.markedItems.map { $0.text ?? "" } == ["a", "b", "c"])
    _ = controller.handle(keyEvent(kVK_UpArrow, flags: .shift)) // back: c is no longer marked
    #expect(controller.markedItems.map { $0.text ?? "" } == ["a", "b"])
}

@Test @MainActor func inTheListTheBigViewFollowsTheSelectionAndSpaceHasNothingMoreToShow() {
    let controller = bench(.list)
    let pane = controller.currentView.pane
    #expect(pane.content?.title == "a")
    _ = controller.handle(keyEvent(kVK_DownArrow))
    #expect(pane.content?.title == "b")
    _ = controller.handle(keyEvent(kVK_Space, " "))
    #expect(!controller.previewing) // no floating preview over a tray that shows it already
    #expect(pane.content?.title == "b")
}

// MARK: Moving the tray

@Test @MainActor func aPressOnTheTraysBackgroundMovesItButAPressOnACopyOrATabDoesNot() {
    for layout in TrayLayout.allCases {
        let (view, window, _) = tray(layout, size: layout.size(in: screen))
        var drags = 0
        view.windowDragger = { _ in drags += 1 }
        func press(_ target: NSView, at point: CGPoint) {
            let location = target.convert(point, to: nil)
            if let event = NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                              context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                target.mouseDown(with: event) // an event a view does not use goes up to the tray, as it would in the window
            }
        }
        // a copy: it is selected, the window is not taken hold of
        let frame = view.cards.frame(ofCard: 1)
        press(view.cards, at: CGPoint(x: frame.midX, y: frame.midY))
        #expect(drags == 0, "\(layout) copy")
        // where nothing is: the tray's own background (just inside its top edge, left of everything)
        press(view, at: CGPoint(x: 3, y: 3))
        #expect(drags == 1, "\(layout) background")
        // the empty part of the tabs row
        let row = view.tabs.frame
        press(view.tabs, at: CGPoint(x: row.width - 2, y: row.height / 2))
        #expect(drags == 2, "\(layout) tabs row")
        // a tab itself
        if let first = view.tabs.rects.first {
            press(view.tabs, at: CGPoint(x: first.midX, y: first.midY))
            #expect(drags == 2, "\(layout) tab")
        }
    }
}

@Test func theTrayAlwaysOpensAtItsLayoutsOwnPlaceWhereverItWasMovedTo() {
    // Moving it changes the window, not the layout's frame: the next open asks the layout again.
    let first = TrayLayout.side.frame(in: screen, atStart: false, pointer: CGPoint(x: 10, y: 10))
    let second = TrayLayout.side.frame(in: screen, atStart: false, pointer: CGPoint(x: 900, y: 500))
    #expect(first == second)
}
