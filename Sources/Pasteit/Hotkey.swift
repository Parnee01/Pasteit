import AppKit
import Carbon.HIToolbox

/// A key and its modifiers, in Carbon's terms: what RegisterEventHotKey takes and what settings saves.
struct KeyCombo: Codable, Hashable {
    var key: Int // virtual key code
    var modifiers: Int // cmdKey | optionKey | controlKey | shiftKey

    /// As macOS writes it: ⌃⌥⇧⌘, then the key as the current keyboard layout labels it.
    var label: String {
        let marks = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")].filter { modifiers & $0.0 != 0 }.map(\.1)
        return marks.joined() + Self.keyName(key)
    }

    static func keyName(_ key: Int) -> String {
        let named = [kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Space: "Space",
                     kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦"]
        if let name = named[key] { return name }
        if let f = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12].firstIndex(of: key) {
            return "F\(f + 1)"
        }
        return KeyboardLayout.character(forKeyCode: key) ?? "Key \(key)"
    }

    /// The key equivalent and modifiers a menu item shows for it.
    var menuKey: (key: String, modifiers: NSEvent.ModifierFlags) {
        let arrows = [kVK_LeftArrow: NSLeftArrowFunctionKey, kVK_RightArrow: NSRightArrowFunctionKey,
                      kVK_UpArrow: NSUpArrowFunctionKey, kVK_DownArrow: NSDownArrowFunctionKey]
        let key = arrows[key].flatMap { UnicodeScalar($0).map(String.init) } ?? (self.key == kVK_Space ? " " : Self.keyName(self.key).lowercased())
        var flags: NSEvent.ModifierFlags = []
        if modifiers & controlKey != 0 { flags.insert(.control) }
        if modifiers & optionKey != 0 { flags.insert(.option) }
        if modifiers & shiftKey != 0 { flags.insert(.shift) }
        if modifiers & cmdKey != 0 { flags.insert(.command) }
        return (key, flags)
    }

    /// Whether macOS's own shortcuts (`system`: code, Carbon modifiers, enabled) use this key.
    func isUsedByMacOS(_ system: [(key: Int, modifiers: Int, enabled: Bool)]) -> Bool {
        let fn = 1 << 17 // kEventKeyModifierFnMask
        return system.contains { $0.enabled && $0.key == key && $0.modifiers & ~fn == modifiers && $0.modifiers & fn == 0 }
    }

    /// macOS's own keyboard shortcuts (System Settings › Keyboard › Keyboard Shortcuts), the enabled ones and the rest.
    static func systemShortcuts() -> [(key: Int, modifiers: Int, enabled: Bool)] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let entries = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let key = entry["kHISymbolicHotKeyCode"] as? Int, let modifiers = entry["kHISymbolicHotKeyModifiers"] as? Int else { return nil }
            return (key, modifiers, entry["kHISymbolicHotKeyEnabled"] as? Bool ?? false)
        }
    }
}

/// Which key types which letter on the keyboard layout in use. The text-input APIs this asks macOS for must be called on the
/// main thread (a shortcut's label, for one, is drawn there).
enum KeyboardLayout {
    /// What typing key `code` gives, upper-cased; nil if it types nothing. Tries the layout in use, then the latest
    /// Latin one (a Cyrillic layout's shortcuts still go by Latin letters).
    static func character(forKeyCode code: Int) -> String? {
        for source in sources() {
            if let text = translate(code, with: source) { return text.uppercased() }
        }
        return nil
    }

    /// The key that types `character` (one letter or digit) while ⌘ is held, on the Latin layout in use; nil if there is none.
    /// Every caller presses or watches for a ⌘ shortcut, and a layout such as "Dvorak - QWERTY ⌘" moves the letters while ⌘ is
    /// down: there ⌘V is QWERTY's V key, not the key that types v.
    static func keyCode(forCharacter character: Character) -> Int? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return keyCode(forCharacter: character, in: source)
    }

    static func keyCode(forCharacter character: Character, in source: TISInputSource) -> Int? {
        let wanted = String(character).uppercased()
        return (0..<128).first { translate($0, with: source, command: true)?.uppercased() == wanted }
    }

    private static func sources() -> [TISInputSource] {
        [TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource()].compactMap { $0?.takeRetainedValue() }
    }

    private static func translate(_ code: Int, with source: TISInputSource, command: Bool = false) -> String? {
        guard let layoutData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(layoutData).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0, length = 0, chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes -> OSStatus in
            guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return OSStatus(paramErr) }
            let modifiers = command ? UInt32((cmdKey >> 8) & 0xFF) : 0 // UCKeyTranslate takes the modifiers shifted right by 8
            return UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), modifiers, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: chars, count: length)
        return text.unicodeScalars.allSatisfy({ $0.value >= 0x20 }) ? text : nil // not a control character
    }
}

/// RegisterEventHotKey's answer when another app holds the key exclusively (eventHotKeyExistsErr).
let hotKeyTaken: OSStatus = -9878

/// Global shortcuts through Carbon: no extra permission, they fire whichever app is in front, and the keystroke is
/// consumed. A global NSEvent monitor can only watch, so the front app would get it too.
private var hotKeys: [UInt32: (ref: EventHotKeyRef?, action: () -> Void)] = [:]
private var lastHotKeyID: UInt32 = 0

/// Claims a global shortcut, exclusively unless asked otherwise. Returns its ID for unregisterHotKey and macOS's answer.
func claimHotKey(_ combo: KeyCombo, exclusive: Bool = true, _ action: @escaping () -> Void) -> (id: UInt32?, status: OSStatus) {
    if lastHotKeyID == 0 {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            hotKeys[id.id]?.action()
            return OSStatus(noErr)
        }, 1, &spec, nil, nil)
    }
    lastHotKeyID += 1
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(UInt32(combo.key), UInt32(combo.modifiers), EventHotKeyID(signature: 0x5053_4954 /* "PSIT" */, id: lastHotKeyID),
                                     GetApplicationEventTarget(), exclusive ? OptionBits(kEventHotKeyExclusive) : 0, &ref)
    guard status == noErr else { return (nil, status) }
    hotKeys[lastHotKeyID] = (ref, action)
    return (lastHotKeyID, status)
}

/// Removes a shortcut from claimHotKey.
func unregisterHotKey(_ id: UInt32) {
    guard let ref = hotKeys.removeValue(forKey: id)?.ref else { return }
    UnregisterEventHotKey(ref)
}
