import AppKit
import Carbon.HIToolbox
import Testing
@testable import Pasteit

/// A controller over a store of the given texts, newest first, filled but never shown (no window comes up in a test).
@MainActor private func controller(with texts: [String]) -> (controller: PasteController, store: ClipStore) {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    for text in texts.reversed() { store.add(.text(text)) }
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    controller.prepare()
    return (controller, store)
}

private func key(_ code: Int, _ characters: String = "", flags: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                     characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code))!
}

@Test @MainActor func arrowsMoveTheSelectionAndStopAtTheEnds() {
    let (controller, _) = controller(with: ["a", "b", "c"])
    #expect(controller.selectedItem?.text == "a")
    let used = controller.handle(key(kVK_RightArrow))
    #expect(used)
    #expect(controller.selectedItem?.text == "b")
    _ = controller.handle(key(kVK_RightArrow))
    _ = controller.handle(key(kVK_RightArrow)) // already at the last one
    #expect(controller.selectedItem?.text == "c")
    _ = controller.handle(key(kVK_LeftArrow, flags: .command))
    #expect(controller.selectedItem?.text == "a")
    _ = controller.handle(key(kVK_RightArrow, flags: .command))
    #expect(controller.selectedItem?.text == "c")
    _ = controller.handle(key(kVK_LeftArrow, flags: .option)) // five at a time, but never past the first
    #expect(controller.selectedItem?.text == "a")
}

@Test @MainActor func returnPastesAndShiftReturnPastesPlain() {
    let (controller, _) = controller(with: ["a", "b"])
    var texts: [String] = [], plains: [Bool] = []
    controller.choose = { item, plain in
        texts.append(item.text ?? "")
        plains.append(plain)
    }
    _ = controller.handle(key(kVK_Return))
    _ = controller.handle(key(kVK_RightArrow))
    _ = controller.handle(key(kVK_Return, flags: .shift))
    #expect(texts == ["a", "b"])
    #expect(plains == [false, true])
}

@Test @MainActor func commandDigitsPasteThatCardAndIgnoreMissingOnes() {
    let (controller, _) = controller(with: ["a", "b", "c"])
    var texts: [String] = []
    controller.choose = { item, _ in texts.append(item.text ?? "") }
    _ = controller.handle(key(kVK_ANSI_2, "2", flags: .command))
    _ = controller.handle(key(kVK_ANSI_9, "9", flags: .command)) // there is no ninth
    _ = controller.handle(key(kVK_ANSI_1, "1", flags: .command))
    #expect(texts == ["b", "a"])
}

@Test @MainActor func typingNarrowsTheListAndEscapeClearsTheSearchBeforeClosing() {
    let (controller, _) = controller(with: ["pricing page", "meeting notes", "price list"])
    controller.currentView.search.stringValue = "pric"
    controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    let narrowed = controller.currentView.cards.items.map { $0.text ?? "" }
    #expect(narrowed == ["pricing page", "price list"])
    let used = controller.handle(key(kVK_Escape))
    #expect(used)
    #expect(controller.currentView.search.stringValue.isEmpty)
    #expect(controller.currentView.cards.items.count == 3)
}

@Test @MainActor func commandBackspaceDeletesTheSelectedItemButPlainBackspaceEditsTheSearch() {
    let (controller, store) = controller(with: ["a", "b", "c"])
    _ = controller.handle(key(kVK_RightArrow))
    let deleted = controller.handle(key(kVK_Delete, flags: .command))
    #expect(deleted)
    #expect(store.items.map { $0.text ?? "" } == ["a", "c"])
    let editing = controller.handle(key(kVK_Delete)) // left to the search field
    #expect(!editing)
}

@Test @MainActor func commandCCopiesWithoutPastingAndTypingIsLeftToTheSearch() {
    let (controller, _) = controller(with: ["a", "b"])
    var copied: [String] = [], pasted = 0
    controller.copy = { copied.append($0.text ?? "") }
    controller.choose = { _, _ in pasted += 1 }
    _ = controller.handle(key(kVK_ANSI_C, "c", flags: .command))
    #expect(copied == ["a"])
    #expect(pasted == 0)
    let typing = controller.handle(key(kVK_ANSI_A, "a"))
    #expect(!typing)
}

@Test @MainActor func returnEscapeAndArrowsBelongToTheInputMethodWhileTextIsBeingComposed() {
    let (controller, _) = controller(with: ["a", "b"])
    controller.isComposing = { true } // kana, pinyin or hangul half typed
    var chosen = 0
    controller.choose = { _, _ in chosen += 1 }
    let enter = controller.handle(key(kVK_Return))
    let escape = controller.handle(key(kVK_Escape))
    let right = controller.handle(key(kVK_RightArrow))
    #expect(!enter)
    #expect(!escape)
    #expect(!right)
    #expect(chosen == 0)
    #expect(controller.selectedItem?.text == "a")
}

@Test @MainActor func quickPasteAndCopyGoByKeyNotByWhatTheKeyTypes() throws {
    let (controller, _) = controller(with: ["a", "b"])
    var pasted: [String] = [], copied: [String] = []
    controller.choose = { item, _ in pasted.append(item.text ?? "") }
    controller.copy = { copied.append($0.text ?? "") }
    _ = controller.handle(key(kVK_ANSI_2, "é", flags: .command)) // the 2 key of a French keyboard types "é" (and 1 types "&")
    let c = try #require(KeyboardLayout.keyCode(forCharacter: "c"))
    _ = controller.handle(key(c, "с", flags: .command)) // a Russian layout's C key types a Cyrillic "с"
    #expect(pasted == ["b"])
    #expect(copied == ["a"])
}

@Test @MainActor func theTrayAsksForTheNewestCopyBeforeItOpens() {
    let (controller, _) = controller(with: ["a"])
    var asked = 0
    controller.willShow = { asked += 1 }
    controller.willShow()
    #expect(asked == 1)
}
