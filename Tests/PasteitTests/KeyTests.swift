import Carbon.HIToolbox
import Testing
@testable import Pasteit

@Test @MainActor func aShortcutIsWrittenTheWayMacOSWritesIt() {
    let combo = KeyCombo(key: kVK_Space, modifiers: controlKey | optionKey | cmdKey)
    #expect(combo.label == "⌃⌥⌘Space")
    #expect(Prefs.defaultHotKey.label.hasPrefix("⌃⌥"))
    let menu = combo.menuKey
    #expect(menu.key == " ")
    #expect(menu.modifiers == [.control, .option, .command])
}

@Test @MainActor func theKeyThatTypesVIsFoundOnTheLayoutInUse() throws {
    let code = try #require(KeyboardLayout.keyCode(forCharacter: "v"))
    let back = KeyboardLayout.character(forKeyCode: code)
    #expect(back == "V")
}

@Test @MainActor func macOSShortcutsAreMatchedExactly() {
    let combo = KeyCombo(key: kVK_ANSI_V, modifiers: controlKey | optionKey)
    #expect(combo.isUsedByMacOS([(kVK_ANSI_V, controlKey | optionKey, true)]))
    #expect(!combo.isUsedByMacOS([(kVK_ANSI_V, controlKey | optionKey, false)]))
    #expect(!combo.isUsedByMacOS([(kVK_ANSI_V, controlKey, true)]))
}

private func layout(_ id: String) -> TISInputSource? {
    let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
    return (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])?.first
}

@Test func aShortcutsKeyIsTheOneThatTypesItsLetterWhileCommandIsHeld() throws {
    // "Dvorak - QWERTY ⌘" types Dvorak but switches to QWERTY while ⌘ is down: ⌘V is QWERTY's V key there.
    let qwertyCommand = try #require(layout("com.apple.keylayout.DVORAK-QWERTYCMD"))
    #expect(KeyboardLayout.keyCode(forCharacter: "v", in: qwertyCommand) == kVK_ANSI_V)
    // Plain Dvorak keeps its letters with ⌘ too (V is where QWERTY has the full stop), and US is US.
    let dvorak = try #require(layout("com.apple.keylayout.Dvorak"))
    #expect(KeyboardLayout.keyCode(forCharacter: "v", in: dvorak) == kVK_ANSI_Period)
    let us = try #require(layout("com.apple.keylayout.US"))
    #expect(KeyboardLayout.keyCode(forCharacter: "v", in: us) == kVK_ANSI_V)
}
