import AppKit
import Carbon.HIToolbox

/// A menu item that runs a closure: the item keeps it, since a menu holds its target weakly.
func menuItem(_ title: String, symbol: String? = nil, key: String = "", _ action: @escaping () -> Void) -> NSMenuItem {
    let handler = MenuAction(action)
    let item = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: key)
    item.target = handler
    item.representedObject = handler
    if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    return item
}

final class MenuAction: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func fire() { action() }
}

/// A small round picture of a colour, for a menu item.
func colorDot(_ color: NSColor, size: CGFloat = 11) -> NSImage {
    NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        color.setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
        return true
    }
}

/// Opens, fills and closes the tray, and turns keys, clicks and drags into choices, pins and edits.
final class PasteController: NSObject, NSSearchFieldDelegate {
    let store: ClipStore
    let pinboards: PinboardStore
    private(set) var tab: TrayTab = .history
    /// What narrows the search besides its words (see SearchFilter). Cleared when the tray opens and when the tab changes.
    private(set) var filter = SearchFilter()

    // What the app supplies. Defaults do nothing, so a test never puts a window or a toast on screen.
    /// An item was chosen: paste it (as plain text when the flag is set).
    var choose: (ClipItem, Bool) -> Void = { _, _ in }
    /// ⌘C: put the item on the clipboard without pasting it.
    var copy: (ClipItem) -> Void = { _ in }
    /// ⇧⌘C: start a Paste Stack from the marked copies (the app owns the stack).
    var startStack: ([ClipItem]) -> Void = { _ in }
    /// The id of the "Paste as…" change used last, offered again at the top of the menu; the app keeps it between launches.
    var lastTransform: String?
    var rememberTransform: (String) -> Void = { _ in }
    /// Shows a menu at a point of a view (tests record it instead of opening one).
    var presentMenu: (NSMenu, NSView, NSPoint) -> Void = { menu, view, point in menu.popUp(positioning: nil, at: point, in: view) }
    /// Shows these files in Finder.
    var reveal: ([URL]) -> Void = { _ in }
    /// Opens these files, or a link in the browser.
    var openURLs: ([URL]) -> Void = { _ in }
    /// ⌘T on a picture: copy the words in it.
    var readPicture: (ClipItem) -> Void = { _ in }
    /// Called as the tray opens, before it is filled: the newest copy is read first, so it is always there.
    var willShow: () -> Void = {}
    /// Called when the tray has closed (not when it was not open): what was put away for it can come back.
    var didHide: () -> Void = {}
    /// Whether the search field is in the middle of composing text (kana, pinyin, hangul…): Return, Esc and the arrows are
    /// then the input method's, not the tray's.
    var isComposing: () -> Bool = { false }
    /// A short message with an SF Symbol name: "Pinned to Work".
    var announce: (_ message: String, _ symbol: String) -> Void = { _, _ in }
    /// Asks for a name in a dialog; nil if cancelled. Title, message, the name to start from.
    var askName: (_ title: String, _ message: String, _ initial: String) -> String? = { _, _, _ in nil }
    /// Asks a yes or no question in a dialog. Title, message, the label of the button that says yes.
    var confirm: (_ title: String, _ message: String, _ button: String) -> Bool = { _, _, _ in false }
    /// Opens the editor for an item, or for a new snippet on a pinboard; `done` is called when it closes, with the pinboard
    /// the item is on if it was saved.
    var openEditor: (_ item: ClipItem?, _ board: UUID?, _ done: @escaping (EditorResult) -> Void) -> Void = { _, _, done in done(.cancelled) }
    /// The pinboard things were last pinned to: where ⌘P puts the next one. The app saves it between launches.
    var lastPinboard: UUID?
    var rememberPinboard: (UUID) -> Void = { _ in }

    private let panel = PastePanel()
    private let previewPanel = PreviewPanel()
    /// Space or ⌘Y: a large view of the selected copy is open above the tray, and follows the selection.
    private(set) var previewing = false
    /// Copies marked for a bulk action: ⌘-click or ⇧-click, or ⇧←/→. Only copies that are shown stay marked.
    private(set) var marked: Set<UUID> = []
    private var markAnchor: UUID?
    private var markBase: Set<UUID> = [] // what was marked before the range from the anchor began: ⇧← takes the range back, not these
    /// How the tray looks and which edge it opens at (read from the settings each time it opens).
    private(set) var layout: TrayLayout = .shelf
    private(set) var atStart = false
    private let view = PasteView()
    private var results: [ClipItem] = []
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var shownAt = Date.distantPast

    var isShowing: Bool { panel.isVisible }
    var selectedItem: ClipItem? { results.indices.contains(view.cards.selected) ? results[view.cards.selected] : nil }
    var currentView: PasteView { view }

    /// Where the pictures and formatted copies of what the tray shows are: each item's own, as results may mix both lists.
    private lazy var source: any ItemFiles = RoutedFiles(store: store, pinboards: pinboards)

    /// A search or a filter is on.
    var narrowed: Bool { !view.search.stringValue.isEmpty || filter.isActive }

    /// The lists being searched: the open tab, or those chosen in the filter (History first, then the pinboards as in the tabs).
    private var places: [TrayTab] {
        guard !filter.places.isEmpty else { return [tab] }
        return ([.history] + pinboards.boards.map { TrayTab.board($0.id) }).filter { filter.places.contains($0) }
    }

    private var currentBoard: Pinboard? {
        if case .board(let id) = tab { return pinboards.board(id) }
        return nil
    }

    init(store: ClipStore, pinboards: PinboardStore) {
        self.store = store
        self.pinboards = pinboards
        super.init()
        panel.contentView = view
        panel.keyHandler = { [weak self] in self?.handle($0) ?? false }
        view.search.delegate = self
        // The tray can be dragged anywhere; a floating preview follows it. It opens at its layout's own place each time.
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            if self?.previewing == true { self?.syncPreview() }
        }
        isComposing = { [weak self] in (self?.view.search.currentEditor() as? NSTextView)?.hasMarkedText() == true }
        view.cards.onSelect = { [weak self] i in
            self?.forgetMarkAnchor() // a plain click starts the next ⇧-range from here
            self?.select(i)
        }
        view.cards.onChoose = { [weak self] i, plain in self?.chooseCard(i, plain: plain, alone: plain) } // ⇧-double-click: this copy alone, as plain text
        view.pills.onChoose = { [weak self] pill in
            guard let self else { return }
            var next = filter
            next.kinds = KindPillsView.choosing(pill, now: filter.kinds)
            setFilter(next)
        }
        view.filterButton.target = self
        view.filterButton.action = #selector(filterButtonClicked)
        view.cards.onModifiedClick = { [weak self] i, held in
            guard let self else { return }
            if held.contains(.command) { toggleMark(at: i) } else { markRange(to: i) }
        }
        view.cards.menuFor = { [weak self] in self?.menu(for: $0) }
        view.cards.dragItems = { [weak self] i in
            guard let self, results.indices.contains(i) else { return [] }
            return ItemDragPayload.pasteboardItems(for: results[i], files: source)
        }
        view.cards.onDragEnded = { [weak self] operation, point in
            guard let self, operation != [], !panel.frame.contains(point) else { return }
            hide() // dropped into another app
        }
        view.tabs.onSelect = { [weak self] in self?.selectTab($0) }
        view.tabs.onAdd = { [weak self] in self?.newBoard() }
        view.tabs.onDrop = { [weak self] id, tab in self?.drop(itemID: id, on: tab) ?? false }
        view.tabs.menuFor = { [weak self] in self?.menu(forTab: $0) }
    }

    func toggle() { isShowing ? hide() : show() }

    @objc private func filterButtonClicked() { showFilterMenu() }

    /// Whether the tray's own window has the keyboard (the Copy of the Edit menu asks: in the tray ⌘C copies a card).
    var hasKeyboard: Bool { panel.isKeyWindow }

    /// ⌘C in the tray: the marked copies as one text, else the chosen copy. False if there is nothing to copy.
    @discardableResult
    func copyChosen() -> Bool {
        if !bulk.isEmpty {
            copyMarked()
            return true
        }
        guard let item = selectedItem else { return false }
        hide()
        copy(item)
        return true
    }

    /// Clearing the search with the field's own ✕ does not type anything, so no "text changed" comes: the list is reloaded here.
    func searchFieldDidEndSearching(_ sender: NSSearchField) { reload(selecting: 0) }

    /// Fills the tray from the list of the current tab, without showing it (what show() starts with).
    func prepare(query: String = "") {
        view.search.stringValue = query
        reload(selecting: 0)
    }

    /// Sets how the tray looks: the layout, and for a shelf or a side panel which edge.
    func apply(layout new: TrayLayout, atStart start: Bool = false) {
        layout = new
        atStart = start
        view.trayLayout = new
    }

    func show(tab: TrayTab = .history, query: String = "") {
        willShow()
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let chosen = Prefs.trayLayout
        view.look = Prefs.trayLook
        apply(layout: chosen, atStart: Prefs.trayAtStart(for: chosen))
        let target = layout.frame(in: area, atStart: atStart, pointer: mouse)
        self.tab = tab
        filter = SearchFilter()
        marked = []
        forgetMarkAnchor()
        prepare(query: query)
        view.tabs.clearHover()
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(reduce ? target : layout.startFrame(for: target, atStart: atStart), display: true)
        view.layoutSubtreeIfNeeded()
        view.scroll.contentView.scroll(to: .zero) // from the first card, as it was never scrolled
        view.scroll.reflectScrolledClipView(view.scroll.contentView)
        panel.alphaValue = reduce ? 1 : 0
        panel.applySharingPreference()
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(view.search)
        panel.invalidateShadow()
        if !reduce {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: true)
                panel.animator().alphaValue = 1
            }
        }
        shownAt = Date()
        watchForOutsideClicks()
    }

    func hide() {
        if !marked.isEmpty { clearMarks() } // marks belong to one opening of the tray, and to one action on them
        guard panel.isVisible else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        panel.orderOut(nil)
        panel.alphaValue = 1
        previewing = false
        previewPanel.orderOut(nil)
        view.tabs.clearHover() // the pointer may be anywhere when it opens again
        didHide()
    }

    /// The history or the pinboards changed while the tray is open: it follows, the selection staying on its item.
    func storeChanged() { reloadKeepingSelection() }
    func pinboardsChanged() { reloadKeepingSelection() }

    // MARK: Contents

    private func reloadKeepingSelection() {
        guard isShowing else { return }
        let keep = selectedItem?.id
        let origin = view.scroll.contentView.bounds.origin, before = view.cards.selected
        normalizeTab()
        results = search()
        let index = keep.flatMap { id in results.firstIndex { $0.id == id } } ?? min(view.cards.selected, max(results.count - 1, 0))
        refresh(selecting: index)
        if view.cards.selected == before { // the selected card did not move: the row stays where the user scrolled it
            view.scroll.contentView.scroll(to: origin)
            view.scroll.reflectScrolledClipView(view.scroll.contentView)
        }
    }

    private func reload(selecting index: Int) {
        normalizeTab()
        results = search()
        refresh(selecting: index)
    }

    /// A tab whose pinboard is gone is the history.
    private func normalizeTab() {
        if case .board(let id) = tab, pinboards.board(id) == nil { tab = .history }
    }

    private func search() -> [ClipItem] {
        let query = view.search.stringValue
        let found = places.flatMap { place -> [ClipItem] in
            switch place {
            case .history: store.search(query)
            case .board(let id): pinboards.search(query, in: id)
            }
        }
        return filter.narrowsItems ? found.filter { filter.allows($0) } : found
    }

    private func count(in place: TrayTab) -> Int { items(in: place).count }

    private func items(in place: TrayTab) -> [ClipItem] {
        switch place {
        case .history: store.items
        case .board(let id): pinboards.board(id)?.items ?? []
        }
    }

    private func refresh(selecting index: Int) {
        let board = currentBoard
        view.tabs.entries = [TabsView.Entry(tab: .history, title: "History", color: nil, count: store.items.count)]
            + pinboards.boards.map { TabsView.Entry(tab: .board($0.id), title: $0.name, color: $0.color.color, count: $0.items.count) }
        view.tabs.selected = tab
        view.pills.pills = KindPillsView.pills(of: places.flatMap(items(in:))) // counted before any filter, as the menu counts
        view.pills.chosen = filter.kinds
        view.needsLayout = true // the pills' width may have changed
        view.cards.boardColor = filter.places.isEmpty ? board?.color.color : nil // several lists: each card has its own colour
        view.cards.pinColors = Dictionary(pinboards.boards.flatMap { board in board.items.map { ($0.id, board.color.color) } }, uniquingKeysWith: { first, _ in first })
        view.cards.narrowed = narrowed
        view.cards.emptyTitle = board == nil ? "Nothing copied yet" : "Nothing pinned yet"
        view.cards.emptyNote = board == nil ? "Copy something and it shows up here." : "Press ⌘P on a copy in History, drag one onto this tab, or press ⌘N to write a snippet."
        marked.formIntersection(results.map(\.id)) // never an action on what is not in view
        markBase.formIntersection(results.map(\.id))
        view.cards.marked = marked
        view.hints.hints = HintsView.adapted(bulk.isEmpty ? (narrowed ? HintsView.searchHints : board == nil ? HintsView.historyHints : HintsView.pinboardHints) : HintsView.markedHints, for: layout)
        view.setFilterActive(filter.isActive)
        let total = places.reduce(0) { $0 + count(in: $1) }
        view.show(results, selected: min(index, max(results.count - 1, 0)), total: total, query: view.search.stringValue, narrowed: narrowed, files: source)
        if !marked.isEmpty { view.count.stringValue = "\(marked.count) selected" }
        syncPreview()
    }

    func controlTextDidChange(_ notification: Notification) { reload(selecting: 0) }

    private func select(_ i: Int) {
        guard results.indices.contains(i) else { return }
        view.cards.selected = i
        syncPreview()
    }

    private func move(by step: Int) {
        guard !results.isEmpty else { return }
        view.cards.selected = max(0, min(results.count - 1, view.cards.selected + step))
        view.cards.scrollSelectionToVisible()
        syncPreview()
    }

    /// A card was chosen: by Return (`fromReturn`: the selection, which is all that is marked if several are), by ⌘1-9 or by a
    /// double-click (that card; the marked ones go together only if it is one of them).
    private func chooseCard(_ i: Int, plain: Bool, fromReturn: Bool = false, alone: Bool = false) {
        guard results.indices.contains(i) else { return }
        if !alone, !bulk.isEmpty, fromReturn || marked.contains(results[i].id) { return pasteMarked() } // alone: ⇧-double-click, whose first click marked a range
        chooseItem(results[i], plain: plain)
    }

    private func chooseItem(_ item: ClipItem, plain: Bool) {
        hide()
        choose(item, plain)
    }

    // MARK: Tabs

    func selectTab(_ new: TrayTab) {
        if case .board(let id) = new, pinboards.board(id) == nil { return }
        tab = new
        filter = SearchFilter()
        marked = []
        forgetMarkAnchor()
        view.search.stringValue = ""
        reload(selecting: 0)
        view.scroll.contentView.scroll(to: .zero)
        view.scroll.reflectScrolledClipView(view.scroll.contentView)
    }

    private func switchTab(by step: Int) {
        let all: [TrayTab] = [.history] + pinboards.boards.map { .board($0.id) }
        guard all.count > 1, let i = all.firstIndex(of: tab) else { return }
        selectTab(all[(i + step + all.count) % all.count])
    }

    /// Runs something that needs the keyboard in a dialog of its own: the tray steps aside and comes back afterwards, on the
    /// tab `body` returns (the one it was on if that is nil), with the search kept if the tab is the same.
    private func stepAside(_ body: () -> TrayTab?) {
        let wasShowing = isShowing
        let before = snapshot()
        hide()
        if let next = body() { tab = next }
        normalizeTab()
        if wasShowing {
            show(tab: tab, query: tab == before.tab ? before.query : "")
            reclaimKeyboard()
        } else {
            reload(selecting: 0)
        }
        if tab == before.tab { restore(before, wasShowing: wasShowing) } // the same list again: a "No" to a delete changes nothing
    }

    /// What a dialog or the editor must not cost: the search words, the filter, the marks and the selected copy. (Opening the tray
    /// starts clean, so after a dialog these are put back.)
    private struct Snapshot {
        var tab: TrayTab
        var query: String
        var filter: SearchFilter
        var marks: Set<UUID>
        var anchor: UUID?
        var base: Set<UUID>
        var selection: UUID?
    }

    private func snapshot() -> Snapshot {
        Snapshot(tab: tab, query: view.search.stringValue, filter: filter, marks: marked, anchor: markAnchor, base: markBase, selection: selectedItem?.id)
    }

    /// Puts a snapshot back on the same list: the filter and the selected card only if the tray was open, the marks either way.
    private func restore(_ snap: Snapshot, wasShowing: Bool) {
        if wasShowing, snap.filter.isActive { setFilter(snap.filter) }
        let inView = Set(results.map(\.id))
        marked = snap.marks.intersection(inView)
        markAnchor = snap.anchor
        markBase = snap.base.intersection(inView)
        marksChanged()
        if wasShowing { selectAgain(snap.selection) }
    }

    /// The tray was closed and opened again around a dialog, which starts it at the first card: puts the selection back on the
    /// card it was on (and the row scrolled to it), if that card is still in the list.
    func selectAgain(_ id: UUID?) {
        guard let id, let index = results.firstIndex(where: { $0.id == id }) else { return }
        refresh(selecting: index) // this also scrolls the row to it
    }

    /// After a dialog or the editor, Pasteit gives up being the app in front so the one you were in gets its keyboard back. If
    /// macOS finishes that after the tray is back, the tray would lose the keys with it: the tray takes them again.
    private func reclaimKeyboard() {
        guard NSApp.isActive else { return }
        var token: NSObjectProtocol?
        let stop = {
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
        }
        token = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            stop()
            if let self, panel.isVisible { panel.makeKey() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { stop() }
    }

    // MARK: Pinning

    /// ⌘P: pins the selected copy to the pinboard last used (the first, or a new one when there are none yet).
    func pinSelected() {
        guard let item = selectedItem, !pinboards.owns(item.id) else { return } // only a copy from the history is pinned
        let board = lastPinboard.flatMap { pinboards.board($0) } ?? pinboards.boards.first ?? pinboards.addBoard(named: "Pinboard")
        pin(item, to: board.id)
    }

    func pin(_ item: ClipItem, to boardID: UUID) {
        guard let board = pinboards.board(boardID) else { return }
        if pinboards.pin(item, from: store, to: boardID) != nil {
            remember(boardID)
            announce("Pinned to \(board.name)", "pin")
        } else {
            announce("That couldn't be pinned", "exclamationmark")
        }
    }

    private func remember(_ boardID: UUID) {
        lastPinboard = boardID
        rememberPinboard(boardID)
    }

    /// A card was dropped on a pinboard's tab: a copy from the history is pinned there, a pinned item moves there.
    func drop(itemID: UUID, on tab: TrayTab) -> Bool {
        guard case .board(let boardID) = tab, let board = pinboards.board(boardID) else { return false }
        if let item = store.items.first(where: { $0.id == itemID }) {
            guard pinboards.pin(item, from: store, to: boardID) != nil else { return false }
            remember(boardID)
            announce("Pinned to \(board.name)", "pin")
            return true
        }
        guard pinboards.owns(itemID), pinboards.boardID(containing: itemID) != boardID, pinboards.move(itemID, to: boardID) else { return false }
        remember(boardID)
        announce("Moved to \(board.name)", "arrow.right")
        return true
    }

    // MARK: Pinboards

    /// A new pinboard, named in a dialog; with `item`, that copy is pinned on it.
    func newBoard(pinning item: ClipItem? = nil) {
        stepAside {
            guard let name = askName("New Pinboard", "Give the pinboard a name.", "") else { return nil }
            let board = pinboards.addBoard(named: name)
            remember(board.id)
            if let item { pin(item, to: board.id) }
            return .board(board.id)
        }
    }

    private func renameBoard(_ id: UUID) {
        guard let board = pinboards.board(id) else { return }
        stepAside {
            if let name = askName("Rename Pinboard", "Give “\(board.name)” a new name.", board.name) { pinboards.rename(id, to: name) }
            return nil // the tab it was on, which may not be this one
        }
    }

    private func deleteBoard(_ id: UUID) {
        guard let board = pinboards.board(id) else { return }
        stepAside {
            let n = board.items.count
            let detail = n == 0 ? "The pinboard is empty." : "The \(n) item\(n == 1 ? "" : "s") pinned on it will be deleted too. This can't be undone."
            guard confirm("Delete the pinboard “\(board.name)”?", detail, "Delete") else { return nil }
            pinboards.deleteBoard(id)
            if lastPinboard == id { lastPinboard = nil }
            return nil // a tab whose pinboard is gone becomes the history by itself
        }
    }

    // MARK: Editing

    /// ⌘E: edits the selected pinned item (its name, text and abbreviation).
    func editSelected() {
        guard let item = selectedItem else { return }
        edit(item, board: nil) // a pinned item or a copy in the history: the editor knows which
    }

    /// ⌘N in the history: a new text item, written here, goes to the front of the history.
    func newTextItem() { edit(nil, board: nil) }

    /// ⌘N on a pinboard: a new snippet on it. (In the history it writes a new text item instead.) The menu's New Snippet… uses the
    /// pinboard last used, and one is made if there is none.
    func newSnippet() {
        let id = currentBoard?.id ?? lastPinboard.flatMap { pinboards.board($0)?.id } ?? pinboards.boards.first?.id ?? pinboards.addBoard(named: "Snippets").id
        edit(nil, board: id)
    }

    private func edit(_ item: ClipItem?, board: UUID?) {
        let wasShowing = isShowing
        let before = snapshot()
        hide()
        openEditor(item, board) { [weak self] result in
            guard let self else { return }
            switch result {
            case .savedOnPinboard(let id): tab = .board(id)
            case .savedInHistory: tab = .history
            case .cancelled: break
            }
            normalizeTab()
            if wasShowing {
                show(tab: tab, query: result == .cancelled ? before.query : "") // cancelled: the search is as it was
                if result == .cancelled { restore(before, wasShowing: true) } // and the filter, the marks and the card
                reclaimKeyboard()
            } else {
                reload(selecting: 0)
            }
        }
    }

    // MARK: Removing and reordering

    /// ⌘⌫: deletes the selected item from the history, or removes it from its pinboard (asking first when it is something
    /// written by hand: a name or an abbreviation).
    func deleteSelected() {
        guard let item = selectedItem else { return }
        delete(item)
    }

    private func delete(_ item: ClipItem) {
        if !pinboards.owns(item.id) {
            store.remove(item.id)
        } else {
            if item.name != nil || item.trigger != nil {
                var yes = false
                stepAside {
                    yes = confirm("Remove “\(item.label)” from the pinboard?", "It is deleted for good.", "Remove")
                    return nil
                }
                guard yes else { return }
            }
            pinboards.remove(item.id)
        }
    }

    /// ⌥⌘← and ⌥⌘→: moves the selected pinned item along its pinboard.
    /// With a search narrowing the list, one step is one card you can see: the hidden items between are jumped over.
    func reorderSelected(by step: Int) {
        let visible = search()
        guard filter.places.isEmpty, let item = selectedItem, let board = currentBoard,
              let from = board.items.firstIndex(where: { $0.id == item.id }),
              let slot = visible.firstIndex(where: { $0.id == item.id }), visible.indices.contains(slot + step),
              let to = board.items.firstIndex(where: { $0.id == visible[slot + step].id }) else { return }
        pinboards.reorder(item.id, by: to - from)
    }

    // MARK: Jumping to where a result lives

    /// The name of the list `item` is in: History, or the pinboard it is pinned on.
    private func originName(of item: ClipItem) -> String {
        pinboards.boardID(containing: item.id).flatMap { pinboards.board($0)?.name } ?? "History"
    }

    /// Takes a search result to its own place: the words and filters are cleared, its list opens, and it is selected with the
    /// copies that came before and after it around it.
    func jump(to item: ClipItem) {
        tab = pinboards.boardID(containing: item.id).map { TrayTab.board($0) } ?? .history
        filter = SearchFilter()
        view.search.stringValue = ""
        normalizeTab()
        results = search()
        refresh(selecting: results.firstIndex { $0.id == item.id } ?? 0)
        view.cards.scrollSelectionToVisible()
    }

    // MARK: Filters

    /// Changes what narrows the search and looks again.
    func setFilter(_ new: SearchFilter) {
        filter = new
        reload(selecting: 0)
        view.scroll.contentView.scroll(to: .zero)
        view.scroll.reflectScrolledClipView(view.scroll.contentView)
    }

    /// ⌘F or the funnel: the filter menu, under the funnel.
    func showFilterMenu() {
        let button = view.filterButton
        presentMenu(makeFilterMenu(), button, NSPoint(x: 0, y: button.isFlipped ? button.bounds.height + 4 : -4))
    }

    /// What the filter menu offers: where to search (History and pinboards, together), the kind of item, how recent, the app.
    func makeFilterMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        @discardableResult
        func add(_ entry: NSMenuItem, on: Bool = false, to target: NSMenu? = nil) -> NSMenuItem {
            entry.state = on ? .on : .off
            (target ?? menu).addItem(entry)
            return entry
        }
        func toggled<T: Hashable>(_ value: T, in set: Set<T>) -> Set<T> {
            var next = set
            if next.contains(value) { next.remove(value) } else { next.insert(value) }
            return next
        }

        menu.addItem(NSMenuItem.sectionHeader(title: "Search in"))
        add(menuItem("History", symbol: "clock") { [weak self] in
            guard let self else { return }
            var next = filter
            next.places = toggled(.history, in: filter.places)
            setFilter(next)
        }, on: filter.places.contains(.history))
        for board in pinboards.boards {
            let entry = menuItem(board.name) { [weak self] in
                guard let self else { return }
                var next = filter
                next.places = toggled(.board(board.id), in: filter.places)
                setFilter(next)
            }
            entry.image = colorDot(board.color.color)
            add(entry, on: filter.places.contains(.board(board.id)))
        }
        if !filter.places.isEmpty {
            add(menuItem("Only the Open Tab") { [weak self] in
                guard let self else { return }
                var next = filter
                next.places = []
                setFilter(next)
            })
        }

        menu.addItem(.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: "Type"))
        let counts = SearchFilter.kindCounts(places.flatMap(items(in:))) // in the lists being searched, before any filter
        for kind in SearchFilter.kindOrder {
            let entry = add(menuItem(kind.title, symbol: kind.symbol) { [weak self] in
                guard let self else { return }
                var next = filter
                next.kinds = toggled(kind, in: filter.kinds)
                setFilter(next)
            }, on: filter.kinds.contains(kind))
            entry.badge = NSMenuItemBadge(count: counts[kind] ?? 0)
        }

        menu.addItem(.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: "Date"))
        for age in [nil] + SearchFilter.Age.allCases.map(Optional.some) {
            add(menuItem(age?.title ?? "Any time") { [weak self] in
                guard let self else { return }
                var next = filter
                next.age = age
                setFilter(next)
            }, on: filter.age == age)
        }

        menu.addItem(.separator())
        let apps = NSMenuItem(title: filter.appID.map { "App: \(AppIcons.name(for: $0))" } ?? "App", action: nil, keyEquivalent: "")
        apps.image = NSImage(systemSymbolName: "app", accessibilityDescription: nil)
        apps.submenu = makeAppMenu()
        add(apps, on: filter.appID != nil)

        menu.addItem(.separator())
        let clear = menuItem("Clear Filters", symbol: "xmark.circle") { [weak self] in self?.setFilter(SearchFilter()) }
        clear.isEnabled = filter.isActive
        menu.addItem(clear)
        return menu
    }

    /// The apps the lists being searched hold copies from, the most copied from first.
    private func makeAppMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let held = places.flatMap { place -> [ClipItem] in
            switch place {
            case .history: store.items
            case .board(let id): pinboards.board(id)?.items ?? []
            }
        }
        var counts: [String: (name: String, n: Int)] = [:]
        for item in held {
            guard let id = item.appID else { continue }
            counts[id, default: (item.appName ?? AppIcons.name(for: id), 0)].n += 1
        }
        if let chosen = filter.appID, counts[chosen] == nil { counts[chosen] = (AppIcons.name(for: chosen), 0) }
        let any = menuItem("Any App") { [weak self] in
            guard let self else { return }
            var next = filter
            next.appID = nil
            setFilter(next)
        }
        any.state = filter.appID == nil ? .on : .off
        menu.addItem(any)
        let ordered = counts.sorted { ($0.value.n, $1.value.name) > ($1.value.n, $0.value.name) }.prefix(14)
        if !ordered.isEmpty { menu.addItem(.separator()) }
        for (id, entry) in ordered {
            let line = menuItem("\(entry.name)   \(entry.n)") { [weak self] in
                guard let self else { return }
                var next = filter
                next.appID = id
                setFilter(next)
            }
            if let icon = AppIcons.icon(for: id)?.copy() as? NSImage {
                icon.size = NSSize(width: 16, height: 16)
                line.image = icon
            }
            line.state = filter.appID == id ? .on : .off
            menu.addItem(line)
        }
        return menu
    }

    // MARK: Marking several

    /// The marked copies, in the order shown.
    var markedItems: [ClipItem] { results.filter { marked.contains($0.id) } }

    /// The marked copies when there are two or more; the actions on a selection of several only apply then.
    var bulk: [ClipItem] {
        let items = markedItems
        return items.count >= 2 ? items : []
    }

    private func marksChanged() {
        view.cards.marked = marked
        view.hints.hints = HintsView.adapted(bulk.isEmpty ? (narrowed ? HintsView.searchHints : currentBoard == nil ? HintsView.historyHints : HintsView.pinboardHints) : HintsView.markedHints, for: layout)
        view.count.stringValue = marked.isEmpty ? (narrowed ? "\(results.count) of \(places.reduce(0) { $0 + count(in: $1) })" : "\(results.count) items") : "\(marked.count) selected"
    }

    /// ⌘-click: marks a copy, or takes its mark off.
    func toggleMark(at i: Int) {
        guard results.indices.contains(i) else { return }
        let id = results[i].id
        if marked.contains(id) { marked.remove(id) } else { marked.insert(id) }
        markAnchor = marked.isEmpty ? nil : id // nothing marked: nothing for a ⇧-range to start from
        markBase = marked
        select(i)
        marksChanged()
    }

    /// The next ⇧-range starts from the selected copy, not from a copy marked some moves ago.
    private func forgetMarkAnchor() {
        markAnchor = nil
        markBase = []
    }

    /// ⇧-click: marks every copy from the one the range started at (the last one clicked or marked, else the selected one) to this
    /// one. Going back shrinks the range; what was marked before it began stays marked.
    func markRange(to i: Int) {
        guard results.indices.contains(i) else { return }
        let start: Int
        if let id = markAnchor, let found = results.firstIndex(where: { $0.id == id }) {
            start = found
        } else {
            start = view.cards.selected
            markAnchor = results.indices.contains(start) ? results[start].id : nil
            markBase = marked
        }
        var range = Set<UUID>()
        for n in min(start, i)...max(start, i) where results.indices.contains(n) { range.insert(results[n].id) }
        marked = markBase.union(range)
        select(i)
        marksChanged()
    }

    /// ⇧←/⇧→: marks the copy the selection leaves and the one it reaches.
    private func extendMarks(by step: Int) {
        guard !results.isEmpty else { return }
        let target = max(0, min(results.count - 1, view.cards.selected + step))
        markRange(to: target) // from the range's anchor, or from the selected copy if a plain move forgot it
        view.cards.scrollSelectionToVisible()
    }

    /// ⇧⌘C: the marked copies, or the selected one, become a Paste Stack, to be pasted one at a time with ⌘V.
    func startStackFromSelection() {
        let items = markedItems.isEmpty ? (selectedItem.map { [$0] } ?? []) : markedItems
        guard !items.isEmpty else { return }
        hide()
        startStack(items)
        clearMarks()
    }

    /// The menu of a marked card while several are marked: what can be done to all of them.
    private func bulkMenu() -> NSMenu {
        let items = bulk, menu = NSMenu(), n = items.count
        menu.addItem(menuItem("Paste \(n) Items", symbol: "doc.on.clipboard") { [weak self] in self?.pasteMarked() })
        let joined = NSMenuItem(title: "Paste Joined By", action: nil, keyEquivalent: "")
        joined.image = NSImage(systemSymbolName: "text.append", accessibilityDescription: nil)
        let separators = NSMenu()
        for separator in MultiPaste.Separator.allCases {
            separators.addItem(menuItem(separator.title) { [weak self] in self?.pasteMarked(joinedBy: separator) })
        }
        joined.submenu = separators
        menu.addItem(joined)
        if let words = transformableText(of: items) {
            let pasteAs = NSMenuItem(title: "Paste as", action: nil, keyEquivalent: "")
            pasteAs.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: nil)
            pasteAs.submenu = makeTransformMenu(for: words)
            menu.addItem(pasteAs)
        }
        menu.addItem(menuItem("Copy \(n) Items", symbol: "doc.on.doc") { [weak self] in self?.copyMarked() })
        menu.addItem(menuItem("Start Paste Stack", symbol: "square.stack.3d.up") { [weak self] in self?.startStackFromSelection() })
        menu.addItem(.separator())
        if items.contains(where: { !pinboards.owns($0.id) }) {
            menu.addItem(menuItem("Pin \(n) Items", symbol: "pin") { [weak self] in self?.pinMarked() })
        }
        menu.addItem(menuItem("Delete \(n) Items", symbol: "trash") { [weak self] in self?.deleteMarked() })
        menu.addItem(.separator())
        menu.addItem(menuItem("Clear Selection", symbol: "xmark.circle") { [weak self] in self?.clearMarks() })
        return menu
    }

    func clearMarks() {
        marked = []
        forgetMarkAnchor()
        marksChanged()
    }

    /// ↩ with several marked: one text, the copies in order, a line apart (or as the menu says).
    func pasteMarked(joinedBy separator: MultiPaste.Separator = .lineBreak) {
        guard let combined = combinedItem(joinedBy: separator) else { return }
        hide()
        choose(combined, true)
    }

    /// ⌘C with several marked.
    func copyMarked(joinedBy separator: MultiPaste.Separator = .lineBreak) {
        guard let combined = combinedItem(joinedBy: separator) else { return }
        hide()
        copy(combined)
    }

    /// The marked copies as one new text copy, kept in the history (a picture has no words and is left out).
    private func combinedItem(joinedBy separator: MultiPaste.Separator) -> ClipItem? {
        guard let text = MultiPaste.joined(bulk, separator: separator) else {
            announce("There are no words in what is marked", "exclamationmark")
            return nil
        }
        let combined = ClipItem.text(text, appName: "Combined")
        store.add(combined)
        return combined
    }

    /// ⌘P with several marked: every one still only in the history goes to the pinboard last used.
    private func pinMarked() {
        let fresh = bulk.filter { !pinboards.owns($0.id) }
        guard !fresh.isEmpty else { return }
        let board = lastPinboard.flatMap { pinboards.board($0) } ?? pinboards.boards.first ?? pinboards.addBoard(named: "Pinboard")
        let pinned = fresh.reversed().filter { pinboards.pin($0, from: store, to: board.id) != nil } // each goes to the front: oldest first keeps the order
        remember(board.id)
        announce(pinned.count == 1 ? "Pinned to \(board.name)" : "Pinned \(pinned.count) to \(board.name)", "pin")
        clearMarks()
    }

    /// ⌘⌫ with several marked: each is deleted from where it lives; what was written by hand on a pinboard is asked about once.
    private func deleteMarked() {
        let items = bulk
        let handwritten = items.filter { pinboards.owns($0.id) && ($0.name != nil || $0.trigger != nil) }
        if !handwritten.isEmpty {
            var yes = false
            stepAside {
                yes = confirm("Delete \(items.count) items?", "\(handwritten.count) of them \(handwritten.count == 1 ? "was" : "were") named or had an abbreviation. They are deleted for good.", "Delete")
                return nil
            }
            guard yes else { return }
        }
        for item in items { if pinboards.owns(item.id) { pinboards.remove(item.id) } else { store.remove(item.id) } }
        clearMarks()
    }

    // MARK: Preview

    func togglePreview() {
        guard !layout.hasPreviewPane else { return } // the list shows the big view all the time
        previewing.toggle()
        syncPreview()
    }

    /// Shows the preview of the selected copy above the tray, or takes it away: it is only there while the tray is, and while
    /// something is selected.
    private func syncPreview() {
        if layout.hasPreviewPane { // the big view is part of the tray: nothing floats
            previewing = false
            previewPanel.orderOut(nil)
            view.showPane(selectedItem.map { PreviewContent.make(for: $0, files: source) })
            return
        }
        guard previewing, let item = selectedItem else {
            previewing = false
            previewPanel.orderOut(nil)
            return
        }
        guard isShowing else { return }
        let tray = panel.frame
        let area = (NSScreen.screens.first { $0.frame.intersects(tray) } ?? NSScreen.main)?.visibleFrame ?? tray.insetBy(dx: -200, dy: -400)
        let frame = layout.previewFrame(tray: tray, in: area, atStart: atStart) ?? PreviewPanel.frame(above: tray, in: area)
        previewPanel.present(PreviewContent.make(for: item, files: source), at: frame)
    }

    // MARK: Pictures

    /// A quarter turn, wherever the picture lives.
    func rotate(_ item: ClipItem, clockwise: Bool) {
        let turned = pinboards.owns(item.id) ? pinboards.rotateImage(item.id, clockwise: clockwise) : store.rotateImage(item.id, clockwise: clockwise)
        if !turned { announce("That picture can't be turned", "exclamationmark") }
    }

    // MARK: Colours

    /// A colour card's menu: the colour in other forms, and lighter, darker and opposite versions of it. What is chosen goes on
    /// the clipboard and into the history.
    private func addColorItems(for color: ColorValue, to menu: NSMenu) {
        let copyAs = NSMenuItem(title: "Copy Colour as", action: nil, keyEquivalent: "")
        copyAs.image = NSImage(systemSymbolName: "eyedropper", accessibilityDescription: nil)
        let forms = NSMenu()
        for format in ColorValue.Format.allCases {
            let written = color.string(format)
            forms.addItem(menuItem("\(format.title)   \(written)") { [weak self] in self?.copyColorText(written) })
        }
        copyAs.submenu = forms
        menu.addItem(copyAs)
        let adjust = NSMenuItem(title: "Adjust Colour", action: nil, keyEquivalent: "")
        adjust.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: nil)
        let versions = NSMenu()
        for (name, made) in [("Lighter", color.lighter()), ("Darker", color.darker()), ("Opposite", color.complementary)] {
            let entry = menuItem("\(name)   \(made.hex)") { [weak self] in self?.copyColorText(made.hex) }
            entry.image = colorDot(made.nsColor)
            versions.addItem(entry)
        }
        adjust.submenu = versions
        menu.addItem(adjust)
    }

    private func copyColorText(_ text: String) { copyDerivedText(text, appName: "Colour") }

    /// Text made from a copy (a colour in another form, a file's path, a clean link): kept in the history and put on the clipboard.
    private func copyDerivedText(_ text: String, appName: String) {
        let item = ClipItem.text(text, appName: appName)
        store.add(item)
        hide()
        copy(item)
    }

    // MARK: Paste as…

    /// The words a change would be made to: the copies' own text (several are joined a line apart); nil for pictures.
    private func transformableText(of items: [ClipItem]) -> String? {
        guard let text = MultiPaste.joined(items, separator: .lineBreak), !text.isEmpty else { return nil }
        return text
    }

    /// ⌥↩: the menu of changes for the selected copy, or for all the marked ones together.
    func showTransformMenu() {
        let items = bulk.isEmpty ? (selectedItem.map { [$0] } ?? []) : bulk
        guard let text = transformableText(of: items) else {
            announce("A picture has no words to change", "exclamationmark")
            return
        }
        let card = view.cards.frame(ofCard: view.cards.selected)
        presentMenu(makeTransformMenu(for: text), view.cards, NSPoint(x: card.minX + 10, y: card.minY + 36))
    }

    /// The changes in groups, each with what it would give (the start of it, for short text) and greyed out when it can't be done
    /// to this text or would change nothing. The one used last comes first.
    func makeTransformMenu(for text: String) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let preview = text.count <= 5_000
        // A long text is not tried on all the changes just to grey some out (a log of 200,000 characters would freeze the tray as
        // the menu opened); it is found out when one is chosen, and the tray says so.
        func entry(_ transform: TextTransform, title: String? = nil) -> NSMenuItem {
            let result = preview ? TextTransform.result(transform, on: text) : nil
            let item = menuItem(title ?? transform.title) { [weak self] in self?.paste(transform, on: text) }
            item.isEnabled = !preview || result != nil
            if preview, let result, #available(macOS 14.4, *) {
                let line = result.split(whereSeparator: \.isNewline).first.map(String.init) ?? result
                item.subtitle = line.count > 44 ? String(line.prefix(44)) + "…" : line
            }
            return item
        }
        if let id = lastTransform, let last = TextTransform.named(id), !preview || TextTransform.result(last, on: text) != nil {
            let again = entry(last, title: "Again: \(last.title)")
            again.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
            menu.addItem(again)
            menu.addItem(.separator())
        }
        for group in TextTransform.Group.allCases {
            let parent = NSMenuItem(title: group.rawValue, action: nil, keyEquivalent: "")
            parent.image = NSImage(systemSymbolName: group.symbol, accessibilityDescription: nil)
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            for transform in TextTransform.transforms(in: group) { submenu.addItem(entry(transform)) }
            parent.submenu = submenu
            parent.isEnabled = submenu.items.contains { $0.isEnabled }
            menu.addItem(parent)
        }
        return menu
    }

    /// Pastes `text` changed: the result is kept in the history and goes into the app in front as plain text.
    func paste(_ transform: TextTransform, on text: String) {
        guard let result = TextTransform.result(transform, on: text) else {
            announce("\(transform.title) can't be done to this text", "exclamationmark")
            return
        }
        lastTransform = transform.id
        rememberTransform(transform.id)
        let changed = ClipItem.text(result, appName: "Changed")
        store.add(changed)
        hide()
        choose(changed, true)
    }

    // MARK: Files and links

    private func existingFiles(of item: ClipItem) -> [URL] {
        item.files.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// A file card's menu: show it in Finder, open it, copy where it is or what it is called.
    private func addFileItems(for item: ClipItem, to menu: NSMenu) {
        let existing = existingFiles(of: item), many = item.files.count > 1
        let reveal = menuItem("Reveal in Finder", symbol: "folder") { [weak self] in
            self?.hide()
            self?.reveal(existing)
        }
        let open = menuItem(many ? "Open Files" : "Open", symbol: "arrow.up.forward.app") { [weak self] in
            self?.hide()
            self?.openURLs(existing)
        }
        reveal.isEnabled = !existing.isEmpty
        open.isEnabled = !existing.isEmpty
        menu.addItem(reveal)
        menu.addItem(open)
        menu.addItem(menuItem(many ? "Copy Paths" : "Copy Path", symbol: "arrow.turn.down.right") { [weak self] in
            self?.copyDerivedText(item.files.joined(separator: "\n"), appName: "Path")
        })
        menu.addItem(menuItem(many ? "Copy Names" : "Copy Name", symbol: "textformat") { [weak self] in
            self?.copyDerivedText(item.files.map { ($0 as NSString).lastPathComponent }.joined(separator: "\n"), appName: "Name")
        })
    }

    /// A link card's menu: open it, copy it without tracking, as Markdown, or just its site.
    private func addLinkItems(for item: ClipItem, to menu: NSMenu) {
        let text = item.text ?? ""
        if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            menu.addItem(menuItem("Open in Browser", symbol: "safari") { [weak self] in
                self?.hide()
                self?.openURLs([url])
            })
        }
        if let clean = LinkTools.cleaned(text) {
            menu.addItem(menuItem("Copy Link Without Tracking", symbol: "sparkles") { [weak self] in self?.copyDerivedText(clean, appName: "Clean link") })
        }
        if let markdown = LinkTools.markdown(for: text) {
            menu.addItem(menuItem("Copy as Markdown Link", symbol: "chevron.left.forwardslash.chevron.right") { [weak self] in self?.copyDerivedText(markdown, appName: "Markdown link") })
        }
        if let domain = LinkTools.domain(of: text) {
            menu.addItem(menuItem("Copy Site Name", symbol: "globe") { [weak self] in self?.copyDerivedText(domain, appName: "Site") })
        }
    }

    /// ⌘O: opens the selected link in the browser, or the selected files. False for anything else.
    func openSelected() -> Bool {
        guard let item = selectedItem else { return false }
        switch item.kind {
        case .link:
            guard let url = URL(string: (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
            hide()
            openURLs([url])
            return true
        case .files:
            let existing = existingFiles(of: item)
            guard !existing.isEmpty else {
                announce(item.files.count == 1 ? "That file is no longer there" : "Those files are no longer there", "exclamationmark")
                return true
            }
            hide()
            openURLs(existing)
            return true
        default:
            return false
        }
    }

    // MARK: Menus

    private func menu(for i: Int) -> NSMenu? {
        guard results.indices.contains(i) else { return nil }
        if !bulk.isEmpty, marked.contains(results[i].id) { return bulkMenu() } // right-click on one of several marked
        let item = results[i], menu = NSMenu()
        menu.autoenablesItems = false // "Reveal in Finder" and "Open" are greyed by hand when the files are gone
        // By the item, not its place in the row: a copy may arrive while the menu is open and move every card along.
        menu.addItem(menuItem("Preview", symbol: "eye") { [weak self] in
            self?.previewing = true
            self?.syncPreview()
        })
        menu.addItem(menuItem(marked.contains(item.id) ? "Deselect" : "Select", symbol: "checkmark.circle") { [weak self] in
            guard let self, let at = results.firstIndex(where: { $0.id == item.id }) else { return }
            toggleMark(at: at)
        })
        menu.addItem(menuItem("Paste", symbol: "doc.on.clipboard") { [weak self] in self?.chooseItem(item, plain: false) })
        if item.kind != .image {
            menu.addItem(menuItem("Paste as Plain Text", symbol: "textformat") { [weak self] in self?.chooseItem(item, plain: true) })
        } else {
            menu.addItem(menuItem("Paste as File", symbol: "doc") { [weak self] in self?.chooseItem(item, plain: true) }) // ⇧↩
        }
        menu.addItem(menuItem("Copy", symbol: "doc.on.doc") { [weak self] in
            self?.hide()
            self?.copy(item)
        })
        if let words = transformableText(of: [item]) {
            let pasteAs = NSMenuItem(title: "Paste as", action: nil, keyEquivalent: "")
            pasteAs.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: nil)
            pasteAs.submenu = makeTransformMenu(for: words)
            menu.addItem(pasteAs)
        }
        if item.kind == .color, let color = ColorValue(item.text ?? "") { addColorItems(for: color, to: menu) }
        if item.kind == .files { addFileItems(for: item, to: menu) }
        if item.kind == .link { addLinkItems(for: item, to: menu) }
        if narrowed {
            menu.addItem(menuItem("Show in \(originName(of: item))", symbol: "arrow.turn.down.right") { [weak self] in self?.jump(to: item) })
        }
        if item.kind == .image {
            menu.addItem(menuItem("Rotate Right", symbol: "rotate.right") { [weak self] in self?.rotate(item, clockwise: true) })
            menu.addItem(menuItem("Rotate Left", symbol: "rotate.left") { [weak self] in self?.rotate(item, clockwise: false) })
            menu.addItem(menuItem("Copy Text from Picture", symbol: "text.viewfinder") { [weak self] in
                self?.hide()
                self?.readPicture(item)
            })
        }
        menu.addItem(.separator())
        if !pinboards.owns(item.id) {
            let pinTo = NSMenuItem(title: "Pin to", action: nil, keyEquivalent: "")
            pinTo.image = NSImage(systemSymbolName: "pin", accessibilityDescription: nil)
            let boards = NSMenu()
            for board in pinboards.boards {
                let entry = menuItem(board.name) { [weak self] in self?.pin(item, to: board.id) }
                entry.image = colorDot(board.color.color)
                boards.addItem(entry)
            }
            if !pinboards.boards.isEmpty { boards.addItem(.separator()) }
            boards.addItem(menuItem("New Pinboard…", symbol: "plus") { [weak self] in self?.newBoard(pinning: item) })
            pinTo.submenu = boards
            menu.addItem(pinTo)
            menu.addItem(menuItem("Edit…", symbol: "pencil") { [weak self] in self?.edit(item, board: nil) })
            menu.addItem(.separator())
            menu.addItem(menuItem("Delete", symbol: "trash") { [weak self] in self?.delete(item) })
        } else {
            menu.addItem(menuItem("Edit…", symbol: "pencil") { [weak self] in self?.edit(item, board: nil) })
            let others = pinboards.boards.filter { $0.id != pinboards.boardID(containing: item.id) }
            if !others.isEmpty {
                let moveTo = NSMenuItem(title: "Move to", action: nil, keyEquivalent: "")
                moveTo.image = NSImage(systemSymbolName: "arrow.right", accessibilityDescription: nil)
                let boards = NSMenu()
                for board in others {
                    let entry = menuItem(board.name) { [weak self] in
                        if self?.pinboards.move(item.id, to: board.id) == true { self?.announce("Moved to \(board.name)", "arrow.right") }
                    }
                    entry.image = colorDot(board.color.color)
                    boards.addItem(entry)
                }
                moveTo.submenu = boards
                menu.addItem(moveTo)
            }
            menu.addItem(.separator())
            menu.addItem(menuItem("Remove from Pinboard", symbol: "trash") { [weak self] in self?.delete(item) })
        }
        return menu
    }

    private func menu(forTab tab: TrayTab) -> NSMenu? {
        guard case .board(let id) = tab, let board = pinboards.board(id), let place = pinboards.boards.firstIndex(where: { $0.id == id }) else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false // "Move Left" and "Move Right" are greyed by hand: automatic enabling would switch them back on
        menu.addItem(menuItem("Rename…", symbol: "pencil") { [weak self] in self?.renameBoard(id) })
        let colors = NSMenuItem(title: "Colour", action: nil, keyEquivalent: "")
        colors.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: nil)
        let palette = NSMenu()
        for color in PinboardColor.allCases {
            let entry = menuItem(color.title) { [weak self] in self?.pinboards.recolor(id, to: color) }
            entry.image = colorDot(color.color)
            entry.state = color == board.color ? .on : .off
            palette.addItem(entry)
        }
        colors.submenu = palette
        menu.addItem(colors)
        menu.addItem(.separator())
        let left = menuItem("Move Left", symbol: "arrow.left") { [weak self] in self?.pinboards.moveBoard(id, by: -1) }
        left.isEnabled = place > 0
        let right = menuItem("Move Right", symbol: "arrow.right") { [weak self] in self?.pinboards.moveBoard(id, by: 1) }
        right.isEnabled = place < pinboards.boards.count - 1
        menu.addItem(left)
        menu.addItem(right)
        menu.addItem(.separator())
        menu.addItem(menuItem("Delete Pinboard…", symbol: "trash") { [weak self] in self?.deleteBoard(id) })
        return menu
    }

    // MARK: Keys and clicks

    /// The key that types `letter` on the Latin layout in use (⌘P is that key, whatever the layout prints on it).
    private func key(_ letter: Character, _ fallback: Int) -> Int { KeyboardLayout.keyCode(forCharacter: letter) ?? fallback }

    /// The tray's keys; true if the key was used. Everything else is typing into the search field.
    func handle(_ event: NSEvent) -> Bool {
        if isComposing() { return false } // the input method has these keys while text is being composed
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let code = Int(event.keyCode)
        if flags == .command, code == kVK_Delete || code == kVK_ForwardDelete { // ⌘⌫ deletes the item (or all marked); plain ⌫ edits the search
            if bulk.isEmpty { deleteSelected() } else { deleteMarked() }
            return true
        }
        if flags == [.command, .shift], code == key("c", kVK_ANSI_C) { // ⇧⌘C: a Paste Stack from what is marked (or the selected copy)
            startStackFromSelection()
            return true
        }
        if code == kVK_Space, flags.isEmpty, view.search.stringValue.isEmpty, selectedItem != nil { // a space is typing once there are words
            togglePreview()
            return true
        }
        switch code {
        case kVK_Escape: // closes the preview, then clears the words, then the filters, then closes the tray
            if previewing {
                previewing = false
                syncPreview()
            } else if !marked.isEmpty {
                clearMarks()
            } else if !view.search.stringValue.isEmpty {
                view.search.stringValue = ""
                reload(selecting: 0)
            } else if filter.isActive {
                setFilter(SearchFilter())
            } else {
                hide()
            }
            return true
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            // Which arrows move the selection depends on how the copies are laid out: ← → along a shelf, ↑ ↓ down a list, all four in a
            // grid. The others are left to the search field (← → move its caret in a list).
            let arrow: TrayLayout.Arrow = code == kVK_LeftArrow ? .left : code == kVK_RightArrow ? .right : code == kVK_UpArrow ? .up : .down
            guard let unit = layout.step(for: arrow, columns: view.cards.columns) else { return false }
            let direction = unit < 0 ? -1 : 1
            if flags == [.command, .option] { // ⌥⌘ and an arrow: move the pinned item along
                reorderSelected(by: direction)
                return true
            }
            if flags == .shift { // ⇧ and an arrow: marks the copies passed over
                extendMarks(by: unit)
                return true
            }
            forgetMarkAnchor() // a plain move: the next ⇧-range starts where the selection is then
            if flags.contains(.command) { // ⌘ and an arrow: the first and the last
                select(direction < 0 ? 0 : results.count - 1)
                view.cards.scrollSelectionToVisible()
            } else {
                move(by: unit * (flags.contains(.option) ? 5 : 1))
            }
            return true
        case kVK_Home, kVK_End:
            forgetMarkAnchor()
            select(code == kVK_Home ? 0 : results.count - 1)
            view.cards.scrollSelectionToVisible()
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if flags == .option { // ⌥↩: paste it changed (see TextTransform)
                showTransformMenu()
                return true
            }
            chooseCard(view.cards.selected, plain: flags.contains(.shift), fromReturn: true)
            return true
        case kVK_Tab: // Tab and ⇧Tab: the next and the previous tab
            switchTab(by: flags.contains(.shift) ? -1 : 1)
            return true
        default: break
        }
        guard flags == .command else { return false }
        if code == kVK_ANSI_LeftBracket || code == kVK_ANSI_RightBracket {
            switchTab(by: code == kVK_ANSI_LeftBracket ? -1 : 1)
            return true
        }
        // By key, not by what it types: on a French keyboard the 1 key types "&", on a Russian one the C key types "с".
        // The digits are the number row; the letters are whichever key types them on the Latin layout in use.
        if let n = Self.digitKeys.firstIndex(of: code) {
            chooseCard(n, plain: false)
            return true
        }
        if code == key("c", kVK_ANSI_C), copyChosen() { return true }
        if code == key("j", kVK_ANSI_J), let item = selectedItem, narrowed { // from a search result to where it lives
            jump(to: item)
            return true
        }
        if code == key("y", kVK_ANSI_Y), selectedItem != nil { // Quick Look's key
            togglePreview()
            return true
        }
        if code == key("f", kVK_ANSI_F) {
            showFilterMenu()
            return true
        }
        if code == key("o", kVK_ANSI_O), openSelected() { return true } // a link in the browser, files in their apps
        if code == key("r", kVK_ANSI_R), let item = selectedItem, item.kind == .image { // a quarter turn to the right
            rotate(item, clockwise: true)
            return true
        }
        if code == key("t", kVK_ANSI_T), let item = selectedItem, item.kind == .image { // the words in a picture
            hide()
            readPicture(item)
            return true
        }
        if code == key("p", kVK_ANSI_P) {
            if bulk.isEmpty { pinSelected() } else { pinMarked() }
            return true
        }
        if code == key("e", kVK_ANSI_E) {
            editSelected()
            return true
        }
        if code == key("n", kVK_ANSI_N) {
            if currentBoard == nil { newTextItem() } else { newSnippet() } // the open tab decides, whatever is being searched
            return true
        }
        return false
    }

    private static let digitKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    /// A click outside the tray, or another app coming forward, closes it.
    private func watchForOutsideClicks() {
        if let click = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in self?.hide() }) {
            monitors.append(click)
        }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, Date().timeIntervalSince(shownAt) > 0.4 else { return } // the app behind a dialog we closed comes forward just now
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier != Bundle.main.bundleIdentifier { hide() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.hide() })
    }
}
