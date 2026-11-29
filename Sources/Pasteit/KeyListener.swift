import AppKit
import Carbon.HIToolbox

/// A source of key presses for the snippet engine: the real keyboard, or one made up in a test.
protocol KeyStream: AnyObject {
    var onKey: (TypedKey) -> Void { get set }
    var isRunning: Bool { get }
    /// Starts listening; false if macOS won't allow it.
    func start() -> Bool
    func stop()
}

/// Listens to the keyboard for the snippet engine. It only listens (it can't change or hold back a key), needs Input
/// Monitoring, and never sees what is typed into a password field: macOS keeps those from every listener. Only the kind of
/// key press leaves this class; nothing is stored, logged or sent.
final class KeyListener: KeyStream {
    var onKey: (TypedKey) -> Void = { _ in }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    var isRunning: Bool { tap != nil }

    static var hasPermission: Bool { CGPreflightListenEventAccess() }
    static func requestPermission() { _ = CGRequestListenEventAccess() }

    func start() -> Bool {
        guard tap == nil else { return true }
        let keys = CGEventMask(1) << CGEventType.keyDown.rawValue
        let clicks = [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown].reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            if let context { Unmanaged<KeyListener>.fromOpaque(context).takeUnretainedValue().receive(type, event) }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: keys | clicks,
                                          callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    deinit { stop() }

    func receive(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput: // macOS switches a slow tap off: switch it back on
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            onKey(.other) // keys were missed meanwhile: what was gathered no longer says what is before the caret
        case .keyDown:
            // Pasteit's own key presses are posted after this tap in the event path, so they should never arrive; this is a second guard.
            guard event.getIntegerValueField(.eventSourceUserData) != Paster.ownEvents else { return }
            var length = 0
            var characters = [UniChar](repeating: 0, count: 8)
            event.keyboardGetUnicodeString(maxStringLength: characters.count, actualStringLength: &length, unicodeString: &characters)
            onKey(KeyTranslator.translate(keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)),
                                          text: String(utf16CodeUnits: characters, count: length), flags: event.flags))
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            onKey(.other) // typing somewhere else now
        default:
            break
        }
    }
}

/// Everything on a pasteboard, to put back after Pasteit has used it to type a snippet.
struct PasteboardSnapshot {
    private let items: [[(type: NSPasteboard.PasteboardType, data: Data)]]

    init(_ pasteboard: NSPasteboard = .general) {
        items = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    func restore(to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        let restored = items.filter { !$0.isEmpty }.map { entries -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { pasteboard.writeObjects(restored) }
    }
}

extension Paster {
    /// Puts text on the pasteboard for a moment, marked as temporary so other clipboard managers leave it out of their history.
    static func writeTransient(_ text: String, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
    }
}

/// Types a snippet into the app in front: presses ⌫ over the abbreviation, pastes the text, moves the caret back, and puts
/// the clipboard as it was (unless something was copied in the meantime). While it does, the clipboard is borrowed, so
/// `isBusy` is true and no second snippet is started.
final class SystemExpansionTarget: ExpansionTarget {
    let pasteboard: NSPasteboard
    /// The pasteboard was written by Pasteit: the history is not to take it for a copy.
    var pasteboardChanged: () -> Void = {}
    /// Called before anything else: the history takes in a copy made a moment ago before the clipboard is covered.
    var beforeWriting: () -> Void = {}
    // The keys and the clock; tests replace them with recorders so no real key is pressed.
    // Nothing is held back while they go out: the user is typing, and the keys held back for the quarter second after each press
    // were lost (the first characters typed after an abbreviation never arrived). A key typed in the few milliseconds between
    // the keys pressed here can land a little out of place; that costs a character's position, not the character.
    var deleteKeys: (Int) -> Void = { Paster.press(kVK_Delete, times: $0, holdingBackTyping: false) }
    var pasteKey: () -> Void = { Paster.pressPaste(holdingBackTyping: false) }
    var leftKeys: (Int) -> Void = { Paster.press(kVK_LeftArrow, times: $0, holdingBackTyping: false) }
    var later: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) }

    private(set) var isBusy = false

    init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    func replace(deleting: Int, with text: String, caretFromEnd: Int?) {
        isBusy = true
        beforeWriting()
        deleteKeys(deleting)
        let saved = PasteboardSnapshot(pasteboard)
        // A moment for the app to take the deletes before the paste comes.
        later(0.06) { [self] in
            Paster.writeTransient(text, to: pasteboard)
            pasteboardChanged()
            let ours = pasteboard.changeCount
            pasteKey()
            if let caretFromEnd, caretFromEnd > 0 { later(0.18) { [self] in leftKeys(caretFromEnd) } }
            later(0.4) { [self] in
                isBusy = false
                guard pasteboard.changeCount == ours else { return } // copied since: that stays
                saved.restore(to: pasteboard)
                pasteboardChanged()
            }
        }
    }
}
