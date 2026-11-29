import AppKit
import Carbon.HIToolbox

/// One place in a Paste Stack: a copy, with an identity of its own so the same copy can be in the stack twice.
struct StackEntry: Identifiable, Equatable {
    let id = UUID()
    let item: ClipItem
}

/// The copies waiting to be pasted one at a time, first in line first. While it is collecting, each new copy joins the end;
/// the first paste stops that. What was pasted or taken out can be brought back.
final class PasteStack {
    private(set) var entries: [StackEntry] = []
    private(set) var collecting = false
    private var undoable: [(entry: StackEntry, index: Int)] = [] // the most recent last
    var onChange: () -> Void = {}

    var isEmpty: Bool { entries.isEmpty }
    var canUndo: Bool { !undoable.isEmpty }
    var items: [ClipItem] { entries.map(\.item) }

    /// Starts afresh with `items`; new copies join at the end until the first paste.
    func start(with items: [ClipItem]) {
        entries = items.map { StackEntry(item: $0) }
        undoable = []
        collecting = true
        onChange()
    }

    /// A new copy, while collecting.
    func append(_ item: ClipItem) {
        guard collecting else { return }
        entries.append(StackEntry(item: item))
        onChange()
    }

    func stopCollecting() {
        guard collecting else { return }
        collecting = false
        onChange()
    }

    /// Takes the first in line.
    func pop() -> StackEntry? {
        guard !entries.isEmpty else { return nil }
        let entry = entries.removeFirst()
        undoable.append((entry, 0))
        onChange()
        return entry
    }

    /// Takes one out from wherever it is (pasting it out of turn, or discarding it).
    func remove(_ id: UUID) -> StackEntry? {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return nil }
        let entry = entries.remove(at: i)
        undoable.append((entry, i))
        onChange()
        return entry
    }

    func moveToFront(_ id: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == id }), i > 0 else { return }
        entries.insert(entries.remove(at: i), at: 0)
        onChange()
    }

    /// Puts back the last one pasted or taken out, where it was.
    @discardableResult
    func undo() -> Bool {
        guard let last = undoable.popLast() else { return false }
        entries.insert(last.entry, at: min(last.index, entries.count))
        onChange()
        return true
    }

    func clear() {
        entries = []
        undoable = []
        collecting = false
        onChange()
    }
}

/// Watches ⌘V while a stack is on: the real one is an event tap, tests use one that is pressed by hand.
protocol PasteInterceptor: AnyObject {
    /// ⌘V was pressed (`isRepeat`: the key is being held down): true if the stack dealt with it (the key is then not passed on).
    var onPaste: (_ isRepeat: Bool) -> Bool { get set }
    /// ⌃⌥⌘V was pressed: paste everything left, at once.
    var onPasteAll: (_ isRepeat: Bool) -> Bool { get set }
    var isRunning: Bool { get }
    /// Whether it is really watching: false if macOS has switched it off and it can't be switched back on.
    var isHealthy: Bool { get }
    /// False if macOS won't allow it.
    func start() -> Bool
    func stop()
}

/// Shows the stack to the user: the real one is a small panel, tests use one that records.
protocol StackPresenter: AnyObject {
    func show(_ stack: PasteStack)
    func hide()
}

/// Runs a Paste Stack: copy several things (or start from marked copies), then ⌘V pastes the first, the next ⌘V the second, and so
/// on; ⌃⌥⌘V pastes what is left in one go. It ends when the stack is empty or you end it.
final class PasteStackService {
    /// Pastes closer together than this are spaced out: the app must have read the clipboard before it holds the next item.
    static let pasteGap: TimeInterval = 0.15
    /// After a stack ends its tap stays on a moment, taking the repeats of a ⌘V still held down.
    static let grace: TimeInterval = 0.6

    let stack = PasteStack()
    private(set) var isActive = false
    private let interceptor: PasteInterceptor
    private let presenter: StackPresenter
    private var pacingUntil = Date.distantPast
    private var lastWrittenCount: Int? // the clipboard's change count after the stack last wrote it
    private var graceUntil = Date.distantPast

    // What the app supplies.
    /// Puts a copy on the clipboard for pasting; false if it can't (a picture whose file is gone).
    var write: (ClipItem) -> Bool = { _ in false }
    var writeText: (String) -> Void = { _ in }
    var pressPaste: () -> Void = {}
    /// Reads a copy made a moment ago, so it is in the stack before anything is pasted.
    var catchUp: () -> Void = {}
    var hasAccessibility: () -> Bool = { true }
    /// One of Pasteit's own windows has the keyboard: a ⌘V there is the window's, not the stack's.
    var pasteitHasKeyboard: () -> Bool = { false }
    /// The clipboard's change count: a change the stack did not make is a copy of yours.
    var changeCount: () -> Int = { 0 }
    /// Something that keeps copies out of the stack (the history is paused), to say when the stack starts.
    var collectionWarning: () -> String? = { nil }
    var announce: (_ message: String, _ symbol: String, _ detail: String?) -> Void = { _, _, _ in }
    var now: () -> Date = { Date() }
    var later: (_ delay: TimeInterval, _ work: @escaping () -> Void) -> Void = { delay, work in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) }

    init(interceptor: PasteInterceptor, presenter: StackPresenter) {
        self.interceptor = interceptor
        self.presenter = presenter
        interceptor.onPaste = { [weak self] isRepeat in self?.pasteNext(isRepeat: isRepeat) ?? false }
        interceptor.onPasteAll = { [weak self] isRepeat in self?.pasteAll(isRepeat: isRepeat) ?? false }
        stack.onChange = { [weak self] in
            guard let self, isActive else { return }
            presenter.show(stack)
        }
    }

    /// Starts a stack with `items` in it (none: it fills with what you copy next). False if it can't start.
    @discardableResult
    func start(with items: [ClipItem] = []) -> Bool {
        guard hasAccessibility() else {
            announce("Allow Pasteit to press keys first", "exclamationmark", "A Paste Stack pastes with ⌘V, which needs Accessibility access.")
            return false
        }
        if isActive { end(announcing: false) }
        guard interceptor.start() else {
            announce("A Paste Stack can't start", "exclamationmark", "macOS did not let Pasteit watch ⌘V. Check Accessibility in System Settings.")
            return false
        }
        isActive = true
        lastWrittenCount = nil
        pacingUntil = .distantPast
        stack.start(with: items)
        let warning = collectionWarning()
        if items.isEmpty {
            announce("Paste Stack on", "square.stack.3d.up", warning ?? "Copy things one after the other, then paste each with ⌘V.")
        } else {
            announce("Paste Stack of \(items.count)", "square.stack.3d.up", warning ?? "⌘V pastes the first. ⌃⌥⌘V pastes them all.")
        }
        return true
    }

    func end(announcing: Bool = true, message: String = "Paste Stack ended") {
        guard isActive else { return }
        isActive = false
        graceUntil = now().addingTimeInterval(Self.grace)
        // The tap goes off a moment later, and not from inside its own callback: until then a ⌘V still held down is taken, and
        // not pasted again by the app.
        later(Self.grace) { [weak self] in
            guard let self, !isActive else { return }
            interceptor.stop()
        }
        stack.clear()
        presenter.hide()
        if announcing { announce(message, "square.stack.3d.up", nil) }
    }

    func toggle() {
        if isActive { end() } else { start() }
    }

    /// Called now and then: a stack whose tap has died or whose Accessibility was withdrawn can't paste, and says so.
    func checkHealth() {
        guard isActive else { return }
        if !hasAccessibility() || !interceptor.isHealthy {
            end(message: "Paste Stack ended: Pasteit lost its keyboard access")
        }
    }

    /// A new copy: it joins the stack while the stack is collecting.
    func collect(_ item: ClipItem) {
        guard isActive else { return }
        stack.append(item)
    }

    /// ⌘V: pastes the first in line. Not touched when it is not the stack's: nothing in it yet, one of Pasteit's own windows has
    /// the keyboard, or you copied something since the stack last wrote the clipboard (that ⌘V is for what you copied).
    func pasteNext(isRepeat: Bool = false) -> Bool {
        guard isActive else { return isRepeat && now() < graceUntil } // a held ⌘V that outlived the stack
        if pasteitHasKeyboard() { return false }
        guard hasAccessibility() else {
            end(message: "Paste Stack ended: Pasteit can no longer press keys")
            return false
        }
        // A key held down repeats: those repeats are taken without pasting, or a held ⌘V would empty the stack.
        if isRepeat { return !stack.isEmpty }
        catchUp()
        guard !stack.isEmpty else { return false }
        if !stack.collecting, let written = lastWrittenCount, changeCount() != written {
            lastWrittenCount = changeCount() // taken in: the next ⌘V is the stack's again
            return false
        }
        let at = now(), start = max(at, pacingUntil)
        pacingUntil = start.addingTimeInterval(Self.pasteGap)
        guard start > at else { return pasteFirst() }
        later(start.timeIntervalSince(at)) { [weak self] in _ = self?.pasteFirst() } // pressed too soon after the last: it waits its turn
        return true
    }

    /// Takes the first in line (one that can't be written is skipped) and pastes it.
    private func pasteFirst() -> Bool {
        guard isActive else { return false }
        stack.stopCollecting()
        while let entry = stack.pop() {
            if write(entry.item) {
                lastWrittenCount = changeCount()
                pressPaste()
                finishIfEmpty()
                return true
            }
            announce("An item is no longer there", "exclamationmark", nil)
        }
        finishIfEmpty()
        return false
    }

    /// ⌃⌥⌘V: everything left that has words, as one text. Pictures have none: they stay in the stack.
    func pasteAll(isRepeat: Bool = false) -> Bool {
        guard isActive else { return isRepeat && now() < graceUntil }
        if pasteitHasKeyboard() { return false }
        guard hasAccessibility() else {
            end(message: "Paste Stack ended: Pasteit can no longer press keys")
            return false
        }
        if isRepeat { return !stack.isEmpty }
        catchUp()
        guard !stack.isEmpty else { return false }
        let wordy = stack.entries.filter { MultiPaste.joined([$0.item], separator: .none) != nil }
        guard let text = MultiPaste.joined(wordy.map(\.item), separator: .lineBreak) else {
            announce("There are no words in the stack", "exclamationmark", "Pictures are pasted one at a time with ⌘V.")
            return true
        }
        stack.stopCollecting()
        writeText(text)
        lastWrittenCount = changeCount()
        pressPaste()
        for entry in wordy { _ = stack.remove(entry.id) }
        if stack.isEmpty {
            end(announcing: true, message: "Pasted all \(wordy.count)")
        } else {
            announce("Pasted \(wordy.count)", "square.stack.3d.up", "\(stack.entries.count == 1 ? "A picture is" : "\(stack.entries.count) pictures are") left: ⌘V pastes it.")
        }
        return true
    }

    /// Double-click on a row: pastes that one now, out of turn.
    func pasteNow(_ id: UUID) {
        guard isActive, let entry = stack.remove(id) else { return }
        stack.stopCollecting()
        if write(entry.item) {
            lastWrittenCount = changeCount()
            pressPaste()
        } else {
            announce("That item is no longer there", "exclamationmark", nil)
        }
        finishIfEmpty()
    }

    func discard(_ id: UUID) {
        _ = stack.remove(id)
        finishIfEmpty()
    }

    func moveToFront(_ id: UUID) { stack.moveToFront(id) }
    func undo() { stack.undo() }

    private func finishIfEmpty() {
        if stack.isEmpty, !stack.collecting { end(announcing: true, message: "Paste Stack done") }
    }
}

/// The real interceptor: an event tap that sees ⌘V before the app does. It is active (it can swallow the key), so it needs
/// Accessibility; it exists only while a stack is on.
final class PasteKeyTap: PasteInterceptor {
    enum Action: Equatable { case next, all }

    var onPaste: (_ isRepeat: Bool) -> Bool = { _ in false }
    var onPasteAll: (_ isRepeat: Bool) -> Bool = { _ in false }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var pasteKey = kVK_ANSI_V

    var isRunning: Bool { tap != nil }
    var isHealthy: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    private var layoutObserver: NSObjectProtocol?

    /// What a key press means to the stack: ⌘V pastes the next, ⌃⌥⌘V pastes all; anything else (⇧⌘V, ⌘C…) is not its business.
    static func action(keyCode: Int, flags: CGEventFlags, pasteKey: Int) -> Action? {
        guard keyCode == pasteKey else { return nil }
        let held = flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        if held == .maskCommand { return .next }
        if held == [.maskCommand, .maskAlternate, .maskControl] { return .all }
        return nil
    }

    func start() -> Bool {
        guard tap == nil else { return true }
        pasteKey = KeyboardLayout.keyCode(forCharacter: "v") ?? kVK_ANSI_V
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let swallowed = Unmanaged<PasteKeyTap>.fromOpaque(context).takeUnretainedValue().receive(type, event)
            return swallowed ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(1) << CGEventType.keyDown.rawValue, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        // Another keyboard layout puts V on another key: ⌘V is the key that types v on the layout now in use.
        layoutObserver = NotificationCenter.default.addObserver(forName: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.pasteKey = KeyboardLayout.keyCode(forCharacter: "v") ?? kVK_ANSI_V
        }
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let layoutObserver { NotificationCenter.default.removeObserver(layoutObserver) }
        layoutObserver = nil
        tap = nil
        source = nil
    }

    deinit { stop() }

    /// True if the key press was dealt with and is not passed on.
    func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput: // macOS switches a slow tap off: switch it back on
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .keyDown:
            guard event.getIntegerValueField(.eventSourceUserData) != Paster.ownEvents, // Pasteit's own ⌘V is the paste itself
                  let action = Self.action(keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)), flags: event.flags, pasteKey: pasteKey) else { return false }
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            return action == .next ? onPaste(isRepeat) : onPasteAll(isRepeat)
        default:
            return false
        }
    }
}
