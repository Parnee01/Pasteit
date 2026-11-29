import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Pasteit

/// A made-up picture of black text on white, as a screenshot of a page might be: nothing is read from the screen.
private func picture(of text: String, size: CGFloat = 56) -> CGImage {
    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .regular), .foregroundColor: NSColor.black]
    let string = NSAttributedString(string: text, attributes: attributes)
    let box = string.boundingRect(with: NSSize(width: 4000, height: 4000), options: [.usesLineFragmentOrigin])
    let width = Int(ceil(box.width)) + 80, height = Int(ceil(box.height)) + 80
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    string.draw(with: NSRect(x: 40, y: 40, width: box.width + 4, height: box.height + 4), options: [.usesLineFragmentOrigin])
    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

@Test func textInAPictureIsRead() {
    let text = TextRecognizer.recognize(picture(of: "Hello world\nInvoice 2041"))
    let lower = text.lowercased()
    #expect(lower.contains("hello"))
    #expect(lower.contains("world"))
    #expect(lower.contains("invoice"))
    #expect(lower.contains("2041"))
}

@Test func aPictureWithoutTextGivesNothing() {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 120, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    #expect(TextRecognizer.recognize(rep.cgImage!).isEmpty)
    #expect(TextRecognizer.recognize(fileAt: URL(fileURLWithPath: "/nonexistent/picture.png")).isEmpty)
}

@Test @MainActor func cancellingTheSelectionGivesNilAndNothingIsRead() async {
    let capture = ScreenTextCapture()
    var read = 0
    capture.takePicture = { _ in false }
    capture.read = { _ in
        read += 1
        return "never"
    }
    let result = await withCheckedContinuation { continuation in capture.capture { continuation.resume(returning: $0) } }
    #expect(result == nil)
    #expect(read == 0)
}

@Test @MainActor func aSelectionIsReadAndItsPictureIsDeletedBeforeTheAnswerComes() async {
    let capture = ScreenTextCapture()
    var file: URL?
    var existedWhenRead = false
    capture.takePicture = { url in
        file = url
        return (try? makePNG().write(to: url)) != nil
    }
    capture.read = { url in
        existedWhenRead = FileManager.default.fileExists(atPath: url.path)
        return "text on the screen"
    }
    let result = await withCheckedContinuation { continuation in capture.capture { continuation.resume(returning: $0) } }
    #expect(result == "text on the screen")
    #expect(existedWhenRead)
    let kept = file.map { FileManager.default.fileExists(atPath: $0.path) } ?? true
    #expect(!kept) // the picture is gone
}

@Test @MainActor func aSelectionWithNoTextGivesAnEmptyAnswerNotNil() async {
    let capture = ScreenTextCapture()
    capture.takePicture = { url in (try? makePNG().write(to: url)) != nil }
    capture.read = { _ in "" }
    let result = await withCheckedContinuation { continuation in capture.capture { continuation.resume(returning: $0) } }
    #expect(result == "")
}

@Test func eachShortcutHasItsOwnDefaultAndCannotTakeAnotherOnesKey() {
    let defaults = ShortcutSlot.allCases.map(\.defaultCombo)
    #expect(Set(defaults).count == ShortcutSlot.allCases.count) // all different
    #expect(defaults.allSatisfy { $0.label.hasPrefix("⌃⌥") })
    #expect(ShortcutSlot.tray.defaultCombo == Prefs.defaultHotKey)
    #expect(ShortcutSlot.capture.defaultCombo == Prefs.defaultCaptureHotKey)
    #expect(ShortcutSlot.pause.defaultCombo == Prefs.defaultPauseHotKey)
    #expect(ShortcutSlot.capture.others == [.tray, .pause, .stack])
    #expect(ShortcutSlot.stack.defaultCombo == Prefs.defaultStackHotKey)
    let used: [ShortcutSlot: KeyCombo] = [.tray: Prefs.defaultHotKey, .pause: Prefs.defaultPauseHotKey]
    #expect(ShortcutSlot.capture.clash(Prefs.defaultHotKey, with: used) != nil) // the clipboard's key
    #expect(ShortcutSlot.capture.clash(Prefs.defaultPauseHotKey, with: used) != nil) // the pause key
    #expect(ShortcutSlot.capture.clash(Prefs.defaultCaptureHotKey, with: used) == nil)
    let message = ShortcutSlot.capture.clash(Prefs.defaultPauseHotKey, with: used) ?? ""
    #expect(message.contains("Pause or resume the history")) // names what already has the key
    let own: [ShortcutSlot: KeyCombo] = [.capture: Prefs.defaultCaptureHotKey]
    #expect(ShortcutSlot.capture.clash(Prefs.defaultCaptureHotKey, with: own) == nil) // its own key is not a clash
}

@Test @MainActor func twoShortcutManagersWorkSideBySide() {
    var claimed: [KeyCombo] = []
    var next: UInt32 = 1
    let claim: HotKeyManager.Claim = { combo, _ in
        claimed.append(combo)
        next += 1
        return (next, noErr)
    }
    let tray = HotKeyManager(action: {}, claim: claim, release: { _ in })
    let capture = HotKeyManager(action: {}, claim: claim, release: { _ in })
    #expect(tray.use(Prefs.defaultHotKey) == nil)
    #expect(capture.use(Prefs.defaultCaptureHotKey) == nil)
    #expect(claimed == [Prefs.defaultHotKey, Prefs.defaultCaptureHotKey])
    tray.suspend()
    #expect(tray.suspended)
    #expect(!capture.suspended) // each lets go and comes back on its own
}

@Test func aSavedKeyEqualToANewerShortcutsDefaultMovesTheNewerOne() {
    let defaults = Dictionary(uniqueKeysWithValues: ShortcutSlot.allCases.map { ($0, $0.defaultCombo) })
    #expect(ShortcutSlot.resolve(defaults).isEmpty) // the defaults are all different
    var saved = defaults
    saved[.capture] = Prefs.defaultPauseHotKey // chosen for Copy Text from the Screen before the pause key existed
    let changes = ShortcutSlot.resolve(saved)
    #expect(changes.count == 1)
    #expect(changes.first?.slot == .pause) // the later shortcut gives way: the key you chose stays yours
    #expect(changes.first?.from == Prefs.defaultPauseHotKey)
    #expect(changes.first?.to == KeyCombo(key: Prefs.defaultPauseHotKey.key, modifiers: Prefs.defaultPauseHotKey.modifiers | shiftKey))
    var crowded = saved
    crowded[.stack] = KeyCombo(key: Prefs.defaultPauseHotKey.key, modifiers: Prefs.defaultPauseHotKey.modifiers | shiftKey) // the moved-to key is taken too
    let more = ShortcutSlot.resolve(crowded)
    #expect(!more.contains { $0.slot == .stack }) // no shortcut is given a key another one has
}

@Test func theCopiesAFasterRetentionWouldDeleteAreCounted() {
    let store = ClipStore(folder: scratchFolder())
    let now = Date()
    for (text, days) in [("today", 0.0), ("last week", 8.0), ("last month", 40.0)] {
        var item = ClipItem.text(text)
        item.date = now.addingTimeInterval(-days * 86_400)
        store.add(item)
    }
    #expect(store.count(olderThan: 7 * 86_400, now: now) == 2)
    #expect(store.count(olderThan: 30 * 86_400, now: now) == 1)
    #expect(store.count(olderThan: 365 * 86_400, now: now) == 0)
    #expect(store.items.count == 3) // counting deletes nothing
}
