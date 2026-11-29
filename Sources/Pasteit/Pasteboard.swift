import AppKit
import Carbon.HIToolbox

/// What one copy held, ready for the store.
struct Capture {
    var item: ClipItem
    var imageData: Data?
    var rich: [String: Data]
}

/// Reads what was just copied from a pasteboard.
enum PasteboardReader {
    static let maxText = 200_000 // characters: past this it is almost surely a mistake, and the history file (rewritten on every copy) would swell
    static let maxImage = 40_000_000 // bytes
    static let maxTIFF = 120_000_000 // a picture offered only as TIFF is uncompressed: this much becomes about maxImage as PNG
    static let maxRich = 2_000_000

    /// What a look at the pasteboard found: a copy, nothing (yet: an app may still be adding to it), or one past the limits.
    enum Outcome {
        case captured(Capture), nothing, tooBig
    }

    /// Files first (Finder also puts their names there as text), then text (a spreadsheet's cells come with a picture
    /// too), then a picture. Nil if there is nothing worth keeping.
    static func read(_ pasteboard: NSPasteboard, appID: String?, appName: String?) -> Capture? {
        if case .captured(let capture) = outcome(pasteboard, appID: appID, appName: appName) { return capture }
        return nil
    }

    static func outcome(_ pasteboard: NSPasteboard, appID: String?, appName: String?) -> Outcome {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            let paths = urls.map { ($0 as NSURL).filePathURL?.path ?? $0.path } // a file reference (Finder's) becomes a path
            return .captured(Capture(item: .files(paths, appID: appID, appName: appName), imageData: nil, rich: [:]))
        }
        if let string = pasteboard.string(forType: .string), !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard string.utf16.count <= maxText else { return .tooBig }
            var rich: [String: Data] = [:]
            for type in [NSPasteboard.PasteboardType.rtf, .html] {
                if let data = pasteboard.data(forType: type), data.count <= maxRich { rich[type.rawValue] = data }
            }
            return .captured(Capture(item: .text(string, appID: appID, appName: appName), imageData: nil, rich: rich))
        }
        switch picture(from: pasteboard) {
        case .png(let png): return .captured(Capture(item: .image(png, appID: appID, appName: appName), imageData: png, rich: [:]))
        case .tooBig: return .tooBig
        case .none: return .nothing
        }
    }

    private enum Picture { case png(Data), tooBig, none }

    private static func picture(from pasteboard: NSPasteboard) -> Picture {
        if let png = pasteboard.data(forType: .png) { return png.count <= maxImage ? .png(png) : .tooBig }
        guard let tiff = pasteboard.data(forType: .tiff) else { return .none }
        guard tiff.count <= maxTIFF else { return .tooBig } // not decoded first: a canvas of hundreds of MB would stall the menu bar
        guard let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return .none }
        return png.count <= maxImage ? .png(png) : .tooBig
    }
}

/// Watches the general pasteboard: macOS has no "something was copied" notification, so it looks at the change count ten
/// times a second, the way clipboard managers do.
final class ClipboardWatcher {
    let pasteboard: NSPasteboard
    let store: ClipStore
    var rules = IgnoreRules()
    /// Called with the copy just stored (or moved to the front): what a Paste Stack collects.
    var onCopy: (ClipItem) -> Void = { _ in }
    var isPaused = false
    /// The app in front when something was copied; replaced in tests.
    var source: () -> (id: String?, name: String?) = {
        let app = NSWorkspace.shared.frontmostApplication
        return (app?.bundleIdentifier, app?.localizedName)
    }
    /// How long a new copy is left alone before it is read. Apps write a copy in steps (clear the pasteboard, then add each
    /// type, the "secret" marker last), and a read in between would see half of it. Zero in tests.
    var settle: TimeInterval = 0.12

    private struct Pending {
        var count: Int // the change count of the copy
        var since: Date // when it was noticed, or when it was last found empty
        var app: (id: String?, name: String?) // who was in front when it was noticed, not when it is read
        var tries = 0
    }

    private var seen: Int
    private var pending: Pending?
    private var timer: Timer?

    init(pasteboard: NSPasteboard = .general, store: ClipStore) {
        self.pasteboard = pasteboard
        self.store = store
        seen = pasteboard.changeCount
    }

    func start() {
        stop()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.poll() }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// What the pasteboard holds now is Pasteit's own doing (an item put back to paste it): not a new copy.
    func skipCurrent() {
        seen = pasteboard.changeCount
        pending = nil
    }

    /// Stores the copy noticed since the last look, once it has settled. True if something was stored.
    @discardableResult
    func poll(now: Date = Date()) -> Bool {
        notice(now: now)
        guard let pending, now.timeIntervalSince(pending.since) >= settle else { return false }
        return read(pending, now: now)
    }

    /// Reads a copy that has not settled yet, now: before the tray opens, or before an item is written over the pasteboard,
    /// so the newest copy is neither missing from the tray nor lost.
    @discardableResult
    func catchUp() -> Bool {
        let now = Date()
        notice(now: now)
        guard let pending else { return false }
        return read(pending, now: now)
    }

    /// Notes a new copy, and who was in front: that is who copied it, if they switch apps a moment later.
    private func notice(now: Date) {
        let count = pasteboard.changeCount
        guard count != seen else { return }
        seen = count
        pending = Pending(count: count, since: now, app: source())
    }

    private func read(_ copy: Pending, now: Date) -> Bool {
        guard !isPaused, copy.app.id == nil || copy.app.id != Bundle.main.bundleIdentifier else { // never Pasteit's own
            pending = nil
            return false
        }
        let types = pasteboard.types?.map(\.rawValue) ?? []
        guard rules.allows(types: types, appID: copy.app.id) else {
            pending = nil
            return false
        }
        let capture: Capture
        switch PasteboardReader.outcome(pasteboard, appID: copy.app.id, appName: copy.app.name) {
        case .captured(let found):
            capture = found
        case .tooBig: // let go at once: each further look would load all of it again (a picture can be hundreds of MB)
            pending = nil
            return false
        case .nothing: // nothing to keep yet: the app may still be adding types after clearing. A few more looks, then it is let go.
            if copy.tries < 3 {
                pending?.tries = copy.tries + 1
                pending?.since = now
            } else {
                pending = nil
            }
            return false
        }
        guard pasteboard.changeCount == copy.count else { return false } // written again while it was read: the next look starts over
        pending = nil
        guard store.add(capture.item, imageData: capture.imageData, rich: capture.rich) else { return false }
        if let newest = store.items.first { onCopy(newest) }
        return true
    }
}

/// Puts an item back on the pasteboard, and presses ⌘V for it.
enum Paster {
    /// Writes `item` for pasting: as it was copied (with its formatting), or, with `plain`, as bare text (files as their
    /// paths). False, and the pasteboard left as it was, if the item can't be written (its picture file is gone).
    @discardableResult
    /// `plain` writes text without its formatting, and a picture as a file (see PictureFiles) instead of as picture data.
    static func write(_ item: ClipItem, from store: any ItemFiles, plain: Bool = false, to pasteboard: NSPasteboard = .general,
                      exportFolder: URL = PictureFiles.folder) -> Bool {
        switch item.kind {
        case .text, .link, .color:
            let rich = plain ? [:] : store.richData(for: item)
            pasteboard.clearContents()
            for (type, data) in rich { pasteboard.setData(data, forType: NSPasteboard.PasteboardType(type)) } // the richest first, as apps write them
            pasteboard.setString(item.text ?? "", forType: .string)
        case .image:
            // Read before clearing: a missing file must not wipe what is on the clipboard. PNG only: a TIFF of a large picture
            // is tens of megabytes to build, and apps take PNG.
            if plain { // as a file
                guard let file = PictureFiles.export(item, from: store, to: exportFolder) else { return false }
                pasteboard.clearContents()
                pasteboard.writeObjects([file as NSURL])
                return true
            }
            guard let url = store.imageURL(for: item), let data = try? Data(contentsOf: url) else { return false }
            pasteboard.clearContents()
            pasteboard.setData(data, forType: .png)
        case .files:
            pasteboard.clearContents()
            if plain {
                pasteboard.setString(item.files.joined(separator: "\n"), forType: .string)
            } else {
                pasteboard.writeObjects(item.files.map { URL(fileURLWithPath: $0) as NSURL })
            }
        }
        return true
    }

    /// Puts bare text on the pasteboard, as a template is pasted once its placeholders are filled in.
    static func writeText(_ text: String, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Whether Pasteit may press keys in other apps (Accessibility), asking macOS to explain it once when `prompt` is set.
    static func isAllowed(prompt: Bool = false) -> Bool {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary)
    }

    /// Marks the key presses Pasteit sends, so what listens to the keyboard for abbreviations can tell them from the user's.
    static let ownEvents: Int64 = 0x5053_4954 // "PSIT"

    /// Presses a key `times` times in the app in front. While the keys go out, the user's own typing is held back for an
    /// instant so a key still held down (⇧ for a plain paste) can't change what is pressed.
    /// With `holdingBackTyping` off, nothing is held back: a stack pasting while you press Tab and ⌘V in turn must not lose keys.
    static func press(_ keyCode: Int, flags: CGEventFlags = [], times: Int = 1, holdingBackTyping: Bool = true) {
        let source = CGEventSource(stateID: .combinedSessionState)
        if holdingBackTyping {
            source?.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitSystemDefinedEvents],
                                                               state: .eventSuppressionStateSuppressionInterval)
        } else {
            source?.localEventsSuppressionInterval = 0
        }
        for _ in 0..<max(times, 0) {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: down)
                event?.flags = flags
                event?.setIntegerValueField(.eventSourceUserData, value: ownEvents)
                event?.post(tap: .cgAnnotatedSessionEventTap)
            }
        }
    }

    /// Presses ⌘V. The key is the one that types "v" on the current keyboard layout (on Dvorak, say, it isn't where QWERTY
    /// has it).
    static func pressPaste(holdingBackTyping: Bool = true) {
        press(KeyboardLayout.keyCode(forCharacter: "v") ?? kVK_ANSI_V, flags: .maskCommand, holdingBackTyping: holdingBackTyping)
    }

    /// Moves the caret back `count` characters.
    static func pressLeft(_ count: Int) { press(kVK_LeftArrow, times: count) }
}
