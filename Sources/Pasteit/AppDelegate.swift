import AppKit
import SwiftUI

/// Titles in the menu bar menu that the welcome guide names too, so the two always agree.
enum MenuTitle {
    static let showClipboard = "Show Clipboard", copyText = "Copy Text from the Screen…", startStack = "Start Paste Stack"
    static let pause = "Pause Clipboard History", settings = "Settings…", welcomeGuide = "Welcome Guide…"
}

/// The menu bar item and its menu, the shortcut, and what happens when an item is chosen.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var store: ClipStore!
    private var pinboards: PinboardStore!
    private let editor = ItemEditor()
    private var snippetService: SnippetService!
    private var watcher: ClipboardWatcher!
    private var pictureText: PictureTextIndexer!
    private let stackPresenter = StackPanelPresenter()
    private var stackService: PasteStackService!
    private var controller: PasteController!
    private var keyManagers: [ShortcutSlot: HotKeyManager] = [:] // one per global shortcut
    private let screenText = ScreenTextCapture()
    private var capturingText = false
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private let edgeWatcher = EdgeWatcher()
    private var guideWindow: NSWindow?
    private var askedAccessibility = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMainMenu()
        store = ClipStore(folder: Prefs.storeFolder, limit: Prefs.historyLimit)
        store.retention = Prefs.retention
        PictureFiles.sweep() // files made for pasting pictures, a day ago or more
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            self?.store.expire()
            PictureFiles.sweep()
        }
        watcher = ClipboardWatcher(store: store)
        watcher.rules = Prefs.rules
        watcher.isPaused = Prefs.paused
        pinboards = PinboardStore(folder: Prefs.pinboardFolder)
        controller = PasteController(store: store, pinboards: pinboards)
        controller.choose = { [weak self] item, plain in self?.paste(item, plain: plain) }
        controller.copy = { [weak self] item in self?.copyOnly(item) }
        controller.willShow = { [weak self] in
            self?.watcher.catchUp()
            self?.store.expire()
            self?.stackPresenter.suspend() // the Paste Stack panel would sit on the tray's corner
        }
        controller.didHide = { [weak self] in
            guard let self else { return }
            stackPresenter.resume(stackIsRunning: stackService.isActive)
        }
        controller.announce = { message, symbol in Toast.show(message, symbol: symbol, tint: .controlAccentColor) }
        controller.askName = { title, message, initial in Prompt.name(title, message, initial: initial) }
        controller.confirm = { title, message, button in Prompt.confirm(title, message, button: button) }
        controller.openEditor = { [weak self] item, board, done in
            guard let self else { return done(.cancelled) }
            editor.open(item: item, board: board, pinboards: pinboards, history: store) { [weak self] result in
                if case .savedOnPinboard = result { self?.snippetService.refresh(prompt: true) } // an abbreviation may have been given
                done(result)
            }
        }
        controller.lastPinboard = Prefs.lastPinboard
        controller.rememberPinboard = { Prefs.lastPinboard = $0 }
        pictureText = PictureTextIndexer(store: store, pinboards: pinboards)
        pictureText.isEnabled = { Prefs.readPictures }
        store.onChange = { [weak self] in
            self?.controller.storeChanged()
            self?.pictureText.scan() // a new picture's words are read in the background
        }
        controller.readPicture = { [weak self] item in self?.copyPictureText(item) }
        controller.lastTransform = Prefs.lastTransform
        controller.rememberTransform = { Prefs.lastTransform = $0 }
        controller.reveal = { NSWorkspace.shared.activateFileViewerSelecting($0) }
        controller.openURLs = { urls in urls.forEach { NSWorkspace.shared.open($0) } }
        pictureText.scan() // pictures copied before: read once, at low priority
        pinboards.onChange = { [weak self] in
            self?.controller.pinboardsChanged()
            self?.pictureText.scan() // a pinned picture (or one just turned) is read
            self?.snippetService.refresh()
            NotificationCenter.default.post(name: .pasteitSnippetsChanged, object: nil)
        }

        let typer = SystemExpansionTarget()
        typer.pasteboardChanged = { [weak self] in self?.watcher.skipCurrent() }
        typer.beforeWriting = { [weak self] in self?.watcher.catchUp() } // a copy from a moment ago goes into the history first
        let expander = SnippetExpander(target: typer)
        // Not while the tray is open, nor while one of Pasteit's own windows has the keyboard: typing an abbreviation into
        // the search field or the editor is not a request to expand it.
        expander.canExpand = { [weak self] in !(self?.controller.isShowing ?? false) && !NSApp.isActive }
        snippetService = SnippetService(stream: KeyListener(), expander: expander)
        snippetService.isEnabled = { Prefs.expandSnippets }
        snippetService.snippets = { [weak self] in self?.pinboards.snippets ?? [] }
        snippetService.refresh()
        // Permission granted in System Settings while Pasteit is in the background: listening starts within a few seconds.
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.stackService.checkHealth() // a Paste Stack whose key watcher died says so
            guard let service = self?.snippetService, service.state == .needsInputMonitoring || service.state == .needsAccessibility else { return }
            service.refresh()
        }
        edgeWatcher.open = { [weak self] in
            guard let self, !controller.isShowing else { return }
            controller.show()
        }
        edgeWatcher.configure(on: Prefs.edgeOpen, edge: Prefs.edge, wait: Prefs.edgeWait)
        let actions: [ShortcutSlot: () -> Void] = [.tray: { [weak self] in self?.controller.toggle() },
                                                  .capture: { [weak self] in self?.copyTextFromScreen() },
                                                  .pause: { [weak self] in self?.togglePause(announcing: true) },
                                                  .stack: { [weak self] in self?.stackService.toggle() }]
        // A saved key can equal a newer shortcut's default: the newer one moves (and says so) rather than silently not working.
        var movedNote: String?
        for change in ShortcutSlot.resolve(Dictionary(uniqueKeysWithValues: ShortcutSlot.allCases.map { ($0, $0.combo) })) {
            change.slot.combo = change.to
            movedNote = "\(change.from.label) was already in use, so “\(change.slot.title)” now uses \(change.to.label)."
        }
        for slot in ShortcutSlot.allCases {
            let manager = HotKeyManager(action: actions[slot] ?? {})
            manager.use(slot.combo)
            keyManagers[slot] = manager
        }
        makeStack()
        watcher.start()
        makeStatusItem()
        // On the main thread whoever changed a setting: this touches windows and the menu bar.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.defaultsChanged() }
        if let movedNote { Toast.show("A shortcut was moved", symbol: "keyboard", tint: .systemOrange, detail: movedNote) }
        if let problem = shortcutProblem { Toast.show("Pasteit's shortcut can't work", symbol: "exclamationmark", tint: .systemOrange, detail: problem) }
        if ClipboardAccess.state == .denied {
            Toast.show("Pasteit can't read what you copy", symbol: "exclamationmark", tint: .systemOrange, detail: "Allow it in System Settings › Privacy & Security.")
        }
        if Prefs.welcomeAtLaunch() { openWelcomeGuide() } // the first time: what to allow, the key that opens the clipboard, where things are
    }

    /// The Paste Stack: copies it collects, how a chosen one is put on the clipboard and pasted, and the panel's buttons.
    private func makeStack() {
        let service = PasteStackService(interceptor: PasteKeyTap(), presenter: stackPresenter)
        service.hasAccessibility = { Paster.isAllowed() }
        service.write = { [weak self] item in
            guard let self else { return false }
            let written = write(item, plain: false).written
            if written { watcher.skipCurrent() } // what the stack puts on the clipboard is not a new copy to collect
            return written
        }
        service.writeText = { [weak self] text in
            Paster.writeText(text)
            self?.watcher.skipCurrent()
        }
        service.pressPaste = { [weak self] in
            Paster.pressPaste(holdingBackTyping: false) // the keys that follow are yours: none are dropped
            self?.snippetService.expander.reset() // the stack's ⌘V is swallowed before the key listener: what was typed before it no longer leads up to an abbreviation
        }
        service.pasteitHasKeyboard = { NSApp.keyWindow != nil } // a ⌘V in the tray's search box, the editor or Settings is theirs
        service.changeCount = { NSPasteboard.general.changeCount }
        service.collectionWarning = { Prefs.paused ? "The history is paused, so what you copy is not added." : nil }
        service.catchUp = { [weak self] in self?.watcher.catchUp() }
        service.announce = { message, symbol, detail in Toast.show(message, symbol: symbol, tint: .controlAccentColor, detail: detail) }
        stackService = service
        stackPresenter.panel.content.onPasteNow = { service.pasteNow($0) }
        stackPresenter.panel.content.onDiscard = { service.discard($0) }
        stackPresenter.panel.content.onMoveToFront = { service.moveToFront($0) }
        stackPresenter.panel.content.onUndo = { service.undo() }
        stackPresenter.panel.content.onEnd = { service.end() }
        watcher.onCopy = { item in service.collect(item) }
        controller.startStack = { items in service.start(with: items) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stackService.end(announcing: false)
        if Prefs.clearOnQuit {
            store.clear()
            PictureFiles.removeAll() // files made for pasting pictures go with the history
        } else {
            store.flush()
        } // a change still waiting to be written goes out now
        pinboards.flush()
    }

    /// Opening Pasteit again (from Finder or Spotlight) while it runs: its settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    /// An accessory app shows no menu bar, but a main menu still decides what ⌘A, ⌘V, ⌘X and ⌘Z do in the tray's search
    /// field and what ⌘W does in Settings. Its Copy goes through `copyFromMenu`: a menu takes ⌘C before the tray's window sees it,
    /// and in the tray ⌘C copies the chosen card; everywhere else (the snippet editor, Settings) it is the usual Copy.
    private func makeMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appItem.submenu = appMenu
        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        let copyItem = edit.addItem(withTitle: "Copy", action: #selector(copyFromMenu(_:)), keyEquivalent: "c")
        copyItem.target = self
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }

    @objc private func copyFromMenu(_ sender: Any?) {
        if controller.hasKeyboard {
            controller.copyChosen()
        } else {
            NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: sender)
        }
    }

    // MARK: Settings changed

    private func defaultsChanged() {
        store.limit = Prefs.historyLimit
        watcher.rules = Prefs.rules
        watcher.isPaused = Prefs.paused
        refreshIcon()
        snippetService.refresh()
        settingsWindow?.applySharingPreference() // windows already open follow the setting too
        guideWindow?.applySharingPreference()
        editor.applySharingPreference()
        if Prefs.readPictures {
            pictureText.scan() // the setting may have just been turned on
        } else {
            store.clearPictureText() // turned off: what was read from pictures is forgotten, not left to turn up in searches
            pinboards.clearPictureText()
        }
        store.retention = Prefs.retention
        edgeWatcher.configure(on: Prefs.edgeOpen, edge: Prefs.edge, wait: Prefs.edgeWait)
        for (slot, manager) in keyManagers where !manager.suspended && manager.wanted != slot.combo { manager.use(slot.combo) }
    }

    // MARK: Choosing an item

    /// Where an item's pictures and formatted copies are: with the pinboards for what is pinned, else with the history.
    private func files(for item: ClipItem) -> any ItemFiles { pinboards.owns(item.id) ? pinboards : store }

    /// Writes an item for pasting. A template has its placeholders filled in first. False if it can't be written; the caret
    /// is how far back to move it once pasted (a template's {cursor}).
    private func write(_ item: ClipItem, plain: Bool) -> (written: Bool, caret: Int?) {
        if item.isTemplate, let template = item.text {
            let filled = Placeholders.fill(template, clipboard: { NSPasteboard.general.string(forType: .string) })
            Paster.writeText(filled.text)
            return (true, filled.caretFromEnd)
        }
        return (Paster.write(item, from: files(for: item), plain: plain), nil)
    }

    /// Puts the item on the clipboard and, when Pasteit may press keys, pastes it into the app that was in front.
    private func paste(_ item: ClipItem, plain: Bool) {
        watcher.catchUp() // a copy made in the last instant goes into the history before it is written over
        let (written, caret) = write(item, plain: plain)
        guard written else { return itemGone(item) }
        watcher.skipCurrent()
        store.promote(item.id) // only what is in the history moves
        guard Paster.isAllowed() else { return explainAccessibility() }
        if NSApp.isActive { NSApp.deactivate() } // after Settings or an alert Pasteit is the app in front, and ⌘V would go to Pasteit
        // The tray has just closed: a moment for the app behind it to be the one that has the keyboard.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            Paster.pressPaste()
            if let caret, caret > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { Paster.pressLeft(caret) } }
        }
    }

    private func copyOnly(_ item: ClipItem) {
        watcher.catchUp()
        guard write(item, plain: false).written else { return itemGone(item) }
        watcher.skipCurrent()
        store.promote(item.id)
        Toast.show("Copied", symbol: "doc.on.doc")
    }

    /// The item's picture file is missing: nothing was put on the clipboard, and the item goes.
    private func itemGone(_ item: ClipItem) {
        if pinboards.owns(item.id) { pinboards.remove(item.id) } else { store.remove(item.id) }
        Toast.show("That picture is no longer stored", symbol: "exclamationmark", tint: .systemOrange)
    }

    private func explainAccessibility() {
        Toast.show("Copied", symbol: "doc.on.clipboard", tint: .systemOrange, detail: "Turn on Pasteit in Accessibility settings, and it pastes for you.")
        if !askedAccessibility { // macOS's own explanation, once a launch
            askedAccessibility = true
            _ = Paster.isAllowed(prompt: true)
        }
    }

    // MARK: Menu bar

    /// The menu bar icon: a paper clip (an SF Symbol, which macOS tints for a light or dark menu bar).
    static let menuBarSymbol = "paperclip"

    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: Self.menuBarSymbol, accessibilityDescription: "Pasteit")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        refreshIcon()
    }

    /// Dimmed while the history is paused.
    private func refreshIcon() {
        statusItem?.button?.appearsDisabled = Prefs.paused
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false // "Clear History…" and the empty notes are greyed by hand
        @discardableResult
        func add(_ title: String, _ symbol: String?, _ action: Selector?, key: String = "", modifiers: NSEvent.ModifierFlags = []) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = self
            item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            return item
        }
        let combo = Prefs.hotKey.menuKey
        add(MenuTitle.showClipboard, ShortcutSlot.tray.symbol, #selector(showClipboard), key: combo.key, modifiers: combo.modifiers)
        let capture = Prefs.captureHotKey.menuKey
        add(MenuTitle.copyText, ShortcutSlot.capture.symbol, #selector(copyTextFromScreenItem), key: capture.key, modifiers: capture.modifiers)
        if let problem = shortcutProblem {
            let note = add("Shortcut can't work", "exclamationmark.triangle", #selector(showSettings))
            if #available(macOS 14.4, *) { note.subtitle = problem }
        }
        switch ClipboardAccess.state {
        case .allowed: break
        case .asks:
            let ask = add("Allow Reading Copies…", "hand.raised", #selector(allowReading))
            if #available(macOS 14.4, *) { ask.subtitle = "macOS asks before Pasteit may read what you copy" }
        case .denied:
            let blocked = add("Reading Copies Is Blocked…", "xmark.octagon", #selector(openPrivacy))
            if #available(macOS 14.4, *) { blocked.subtitle = "Allow Pasteit in System Settings › Privacy & Security" }
        }
        if !Paster.isAllowed() {
            let allow = add("Allow Pasting Automatically…", "hand.raised", #selector(allowPasting))
            if #available(macOS 14.4, *) { allow.subtitle = "Without it, Pasteit only copies" }
        }
        menu.addItem(.separator())
        let recent = store.items.prefix(8)
        if recent.isEmpty {
            add("Nothing copied yet", nil, nil).isEnabled = false
        } else {
            menu.addItem(NSMenuItem.sectionHeader(title: "Recent"))
            for item in recent {
                let line = item.title.count > 42 ? String(item.title.prefix(42)) + "…" : item.title
                let entry = menu.addItem(withTitle: line.isEmpty ? "(blank)" : line, action: #selector(pasteRecent(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = item.id
                if let icon = AppIcons.icon(for: item.appID)?.copy() as? NSImage {
                    icon.size = NSSize(width: 16, height: 16)
                    entry.image = icon
                }
            }
        }
        if !pinboards.boards.isEmpty {
            menu.addItem(.separator())
            menu.addItem(NSMenuItem.sectionHeader(title: "Pinboards"))
            for board in pinboards.boards {
                let entry = menu.addItem(withTitle: board.name, action: nil, keyEquivalent: "")
                entry.image = colorDot(board.color.color)
                let sub = NSMenu()
                for item in board.items.prefix(14) {
                    let line = item.label.count > 40 ? String(item.label.prefix(40)) + "…" : item.label
                    let row = sub.addItem(withTitle: line.isEmpty ? "(blank)" : line, action: #selector(pasteRecent(_:)), keyEquivalent: "")
                    row.target = self
                    row.representedObject = item.id
                    if let trigger = item.trigger, #available(macOS 14.4, *) { row.subtitle = trigger }
                }
                if board.items.isEmpty { sub.addItem(withTitle: "Nothing pinned yet", action: nil, keyEquivalent: "").isEnabled = false }
                entry.submenu = sub
            }
        }
        add("New Snippet…", "plus.square", #selector(newSnippet))
        menu.addItem(.separator())
        let stackKey = Prefs.stackHotKey.menuKey
        add(stackService.isActive ? "End Paste Stack (\(stackService.stack.entries.count) left)" : MenuTitle.startStack, "square.stack.3d.up", #selector(toggleStackItem),
            key: stackKey.key, modifiers: stackKey.modifiers)
        let pauseKey = Prefs.pauseHotKey.menuKey
        add(Prefs.paused ? "Resume Clipboard History" : MenuTitle.pause, Prefs.paused ? "play.circle" : "pause.circle", #selector(togglePauseItem),
            key: pauseKey.key, modifiers: pauseKey.modifiers)
        add("Clear History…", "trash", #selector(askClearHistory)).isEnabled = !store.items.isEmpty
        menu.addItem(.separator())
        add(MenuTitle.welcomeGuide, "hand.wave", #selector(showWelcomeGuide))
        add(MenuTitle.settings, "gearshape", #selector(showSettings), key: ",", modifiers: .command)
        let quit = add("Quit Pasteit", "power", #selector(NSApplication.terminate(_:)), key: "q", modifiers: .command)
        quit.target = NSApp
    }

    @objc private func showClipboard() { controller.show() }

    @objc private func copyTextFromScreenItem() { copyTextFromScreen() }

    /// You drag a box over text on the screen; Pasteit reads the text in it (on this Mac), copies it and keeps it in the history.
    /// The picture is never kept.
    private func copyTextFromScreen() {
        guard !capturingText else { return }
        guard ScreenTextCapture.hasPermission else {
            ScreenTextCapture.requestPermission() // macOS's own explanation, with Pasteit's name on it
            Toast.show("Pasteit can't see the screen yet", symbol: "exclamationmark", tint: .systemOrange,
                       detail: "Allow it under Screen & System Audio Recording in System Settings › Privacy & Security.")
            return
        }
        capturingText = true
        controller.hide()
        watcher.catchUp() // a copy from a moment ago goes into the history before the clipboard is written over
        screenText.capture { [weak self] text in
            guard let self else { return }
            capturingText = false
            guard let text else { return } // the selection was cancelled
            keepReadText(text, appName: "Screen text", copied: "Copied text from the screen", none: "No text found there",
                         hint: "Drag a box around the words, a little larger than the text.")
        }
    }

    /// ⌘T on a picture: its words go to the clipboard and the history. Words already read for search are used as they are.
    private func copyPictureText(_ item: ClipItem) {
        guard let url = files(for: item).imageURL(for: item) else { return itemGone(item) }
        let clipboardThen = NSPasteboard.general.changeCount
        func finish(_ text: String) {
            // search finds the picture by it from now on (only if it is still that picture: it may have been turned meanwhile)
            if pinboards.owns(item.id) { pinboards.setPictureText(text, for: item.id, ifImageFile: item.imageFile) } else { store.setPictureText(text, for: item.id, ifImageFile: item.imageFile) }
            // Reading can take a few seconds (the first time, much longer): if you copied something meanwhile, that stays on the
            // clipboard and the words go to the history only.
            let overwrite = NSPasteboard.general.changeCount == clipboardThen
            keepReadText(text, appName: "Picture text", copied: overwrite ? "Copied the text in the picture" : "Text read: in your history",
                         none: "No text found in this picture", hint: nil, writeClipboard: overwrite)
        }
        if let known = item.pictureText, !known.isEmpty { return finish(known) }
        Toast.show("Reading the picture…", symbol: "text.viewfinder")
        DispatchQueue.global(qos: .userInitiated).async {
            let text = TextRecognizer.recognize(fileAt: url)
            DispatchQueue.main.async { finish(text) }
        }
    }

    /// Words read from the screen or a picture: onto the clipboard, into the history, with a note saying what was copied.
    private func keepReadText(_ text: String, appName: String, copied: String, none: String, hint: String?, writeClipboard: Bool = true) {
        guard !text.isEmpty else { return Toast.show(none, symbol: "text.viewfinder", tint: .systemOrange, detail: hint) }
        if writeClipboard {
            Paster.writeText(text)
            watcher.skipCurrent()
        }
        store.add(.text(text, appID: "com.apple.screencaptureui", appName: appName))
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        Toast.show(copied, symbol: "text.viewfinder", detail: line.count > 70 ? String(line.prefix(70)) + "…" : line)
    }

    @objc private func pasteRecent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let item = store.items.first(where: { $0.id == id }) ?? pinboards.item(id) else { return }
        paste(item, plain: false)
    }

    /// A snippet written from scratch, on the pinboard last used (one is made if there is none).
    @objc private func newSnippet() {
        let board = Prefs.lastPinboard.flatMap { pinboards.board($0)?.id } ?? pinboards.boards.first?.id ?? pinboards.addBoard(named: "Snippets").id
        editor.open(item: nil, board: board, pinboards: pinboards, history: store) { [weak self] result in
            if result.wasSaved { self?.snippetService.refresh(prompt: true) }
        }
    }

    @objc private func toggleStackItem() { stackService.toggle() }

    @objc private func togglePauseItem() { togglePause(announcing: false) }

    /// Pauses or resumes collecting copies. From the key there is no menu to show it, so it says so.
    private func togglePause(announcing: Bool) {
        Prefs.paused.toggle()
        if announcing {
            Toast.show(Prefs.paused ? "History paused" : "History resumed", symbol: Prefs.paused ? "pause.circle" : "play.circle", tint: Prefs.paused ? .systemOrange : .systemGreen,
                       detail: Prefs.paused ? "Nothing you copy is kept until you resume." : nil)
        }
    }

    /// Why a shortcut doesn't work, if one doesn't.
    private var shortcutProblem: String? { ShortcutSlot.allCases.compactMap { keyManagers[$0]?.problem }.first }

    @objc private func allowReading() {
        ClipboardAccess.askNow() // macOS asks now, with Pasteit's name on it
        openSettings()
    }

    @objc private func openPrivacy() { ClipboardAccess.openPrivacySettings() }

    @objc private func allowPasting() {
        _ = Paster.isAllowed(prompt: true)
        SettingsView.openAccessibilitySettings()
    }

    @objc private func askClearHistory() {
        guard !store.items.isEmpty else { return }
        NSApp.activate()
        let alert = NSAlert()
        alert.window.applySharingPreference()
        alert.alertStyle = .warning
        alert.messageText = "Clear the clipboard history?"
        let kept = pinboards.boards.contains { !$0.items.isEmpty } ? " Pinned items are kept." : ""
        alert.informativeText = "All \(store.items.count) items are deleted from this Mac, and this can't be undone." + kept
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn {
            store.clear()
            PictureFiles.removeAll()
        }
    }

    // MARK: Settings window

    @objc private func showSettings() { openSettings() }

    private func openSettings() {
        if settingsWindow == nil {
            let actions = SettingsActions(suspendHotKey: { [weak self] in self?.keyManagers.values.forEach { $0.suspend() } },
                                          resumeHotKey: { [weak self] in self?.keyManagers.values.forEach { $0.resume() } },
                                          applyHotKey: { [weak self] slot, combo in
                                              guard let self else { return nil }
                                              if let clash = slot.clash(combo, with: Dictionary(uniqueKeysWithValues: slot.others.map { ($0, $0.combo) })) { return clash }
                                              let why = keyManagers[slot]?.use(combo)
                                              if why == nil { slot.combo = combo }
                                              return why
                                          },
                                          clearHistory: { [weak self] in self?.askClearHistory() },
                                          copiesOlderThan: { [weak self] days in self?.store.count(olderThan: TimeInterval(days) * 86_400) ?? 0 },
                                          copiesBeyond: { [weak self] limit in self?.store.count(beyond: limit) ?? 0 },
                                          snippetState: { [weak self] in self?.snippetService.state ?? .off },
                                          refreshSnippets: { [weak self] prompt in self?.snippetService.refresh(prompt: prompt) },
                                          snippets: { [weak self] in
                                              guard let self else { return [] }
                                              let withAbbreviation = Set(pinboards.snippets.map(\.id))
                                              return pinboards.boards.flatMap { board in board.items.filter { withAbbreviation.contains($0.id) }.map { ($0, board.name) } }
                                          },
                                          newSnippet: { [weak self] in self?.newSnippet() },
                                          editSnippet: { [weak self] id in
                                              guard let self, let item = pinboards.item(id) else { return }
                                              editor.open(item: item, board: nil, pinboards: pinboards, history: store) { [weak self] result in
                                                  if result.wasSaved { self?.snippetService.refresh(prompt: true) }
                                              }
                                          },
                                          showWelcomeGuide: { [weak self] in self?.openWelcomeGuide() })
            let host = NSHostingController(rootView: SettingsView(actions: actions))
            let window = NSWindow(contentViewController: host)
            window.title = "Pasteit Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            // A sidebar and one page at a time, never taller than the screen: a long page scrolls inside the window.
            let room = (NSScreen.main?.visibleFrame.height ?? 800) - 90
            window.setContentSize(NSSize(width: 720, height: min(600, room)))
            window.isReleasedWhenClosed = false
            window.applySharingPreference()
            window.center()
            settingsWindow = window
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                self?.keyManagers.values.forEach { $0.resume() } // closed while waiting for a new key: the old ones come back
                DispatchQueue.main.async { NSApp.deactivate() } // and the app that was in front gets the keyboard again
            }
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Welcome guide

    @objc private func showWelcomeGuide() { openWelcomeGuide() }

    /// The welcome guide, from its first step. One at a time: asked for again while open, it comes to the front.
    private func openWelcomeGuide() {
        if guideWindow == nil {
            let actions = WelcomeGuideActions(status: { [weak self] in
                                                  self?.snippetService.refresh() // a permission given meanwhile starts the listening
                                                  return WelcomeStatus(reading: ClipboardAccess.state, pasting: Paster.isAllowed(), snippetsOn: Prefs.expandSnippets,
                                                                       snippets: self?.snippetService.readiness ?? .off, screen: ScreenTextCapture.hasPermission)
                                              },
                                              askSnippets: { [weak self] in self?.snippetService.askForMissing() },
                                              close: { [weak self] in self?.guideWindow?.close() })
            let window = NSWindow(contentViewController: NSHostingController(rootView: WelcomeGuideView(actions: actions)))
            window.title = "Welcome to Pasteit"
            window.styleMask = [.titled, .closable]
            window.setContentSize(WelcomeGuideView.size)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.applySharingPreference()
            window.center()
            guideWindow = window
        }
        NSApp.activate()
        guideWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === guideWindow else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if guideWindow === window { guideWindow = nil } // the next opening starts from the first step; the status checks stop with it
            if settingsWindow?.isVisible != true { NSApp.deactivate() } // the app that was in front gets the keyboard again
        }
    }
}
