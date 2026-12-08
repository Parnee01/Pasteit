import Carbon.HIToolbox
import Foundation

/// The settings, saved in UserDefaults. Settings' own controls read and write the same keys (@AppStorage).
enum Prefs {
    static let historyLimitKey = "historyLimit", clearOnQuitKey = "clearOnQuit", pausedKey = "paused"
    static let ignoredAppsKey = "ignoredApps", hotKeyKey = "hotKey", expandSnippetsKey = "expandSnippets"
    static let captureHotKeyKey = "captureHotKey", pauseHotKeyKey = "pauseHotKey", stackHotKeyKey = "stackHotKey"
    static let lastTransformKey = "lastTransform", retentionDaysKey = "retentionDays", hideFromSharingKey = "hideFromSharing", readPicturesKey = "readPictures"

    static let defaultHotKey = KeyCombo(key: kVK_ANSI_V, modifiers: controlKey | optionKey)
    static let defaultCaptureHotKey = KeyCombo(key: kVK_ANSI_C, modifiers: controlKey | optionKey)
    static let defaultPauseHotKey = KeyCombo(key: kVK_ANSI_P, modifiers: controlKey | optionKey)
    static let defaultStackHotKey = KeyCombo(key: kVK_ANSI_S, modifiers: controlKey | optionKey)
    static let trayLayoutKey = "trayLayout", shelfAtTopKey = "shelfAtTop", sideAtLeftKey = "sideAtLeft"
    static let edgeOpenKey = "edgeOpen", edgeKey = "edge", edgeWaitKey = "edgeWait"
    static let trayLookKey = "trayLook"
    static let edgeWaits: [Double] = [0.2, 0.4, 0.8] // seconds held at the edge before the clipboard opens
    static let retentionChoices = [0, 1, 7, 30, 90, 365] // days; 0 is for ever
    static let limits = [100, 250, 500, 1000, 2500, 5000]

    private static var defaults: UserDefaults { .standard }

    /// How the tray looks (see TrayLayout): the shelf unless another is chosen.
    static var trayLayout: TrayLayout {
        get { defaults.string(forKey: trayLayoutKey).flatMap(TrayLayout.init(rawValue:)) ?? .shelf }
        set { defaults.set(newValue.rawValue, forKey: trayLayoutKey) }
    }

    /// Whether the tray opens at the other edge than usual: the top of the screen for a shelf, the left for a side panel.
    static func trayAtStart(for layout: TrayLayout) -> Bool {
        switch layout {
        case .shelf: return defaults.bool(forKey: shelfAtTopKey)
        case .side: return defaults.bool(forKey: sideAtLeftKey)
        default: return false
        }
    }

    /// The tray's look: Classic unless another is chosen.
    static var trayLook: TrayLook { defaults.string(forKey: trayLookKey).flatMap(TrayLook.init(rawValue:)) ?? .classic }

    /// "Open from a screen edge": off unless turned on; the right edge, after 0.4 s, unless another is chosen.
    static var edgeOpen: Bool { defaults.bool(forKey: edgeOpenKey) }
    static var edge: ScreenEdge { defaults.string(forKey: edgeKey).flatMap(ScreenEdge.init(rawValue:)) ?? .right }
    static var edgeWait: TimeInterval {
        let saved = defaults.double(forKey: edgeWaitKey)
        return edgeWaits.contains(saved) ? saved : 0.4
    }

    /// How many copies are kept.
    static var historyLimit: Int {
        let saved = defaults.integer(forKey: historyLimitKey)
        return saved > 0 ? saved : 500
    }

    static var clearOnQuit: Bool { defaults.bool(forKey: clearOnQuitKey) }

    static let welcomedKey = "welcomed"

    /// Whether the welcome guide opens by itself at this launch: only the first time. Answering yes marks it as shown, so it
    /// never opens on its own again; the menu and Settings open it whenever asked, whatever this says.
    static func welcomeAtLaunch(_ defaults: UserDefaults = .standard) -> Bool {
        guard !defaults.bool(forKey: welcomedKey) else { return false }
        defaults.set(true, forKey: welcomedKey)
        return true
    }

    /// Whether typing a snippet's abbreviation puts its text there (on unless turned off).
    static var expandSnippets: Bool { defaults.object(forKey: expandSnippetsKey) as? Bool ?? true }

    static var paused: Bool {
        get { defaults.bool(forKey: pausedKey) }
        set { defaults.set(newValue, forKey: pausedKey) }
    }

    /// Bundle IDs of apps whose copies are never kept.
    static var ignoredApps: [String] {
        get { defaults.stringArray(forKey: ignoredAppsKey) ?? [] }
        set { defaults.set(newValue, forKey: ignoredAppsKey) }
    }

    static var hotKey: KeyCombo {
        get { defaults.data(forKey: hotKeyKey).flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) } ?? defaultHotKey }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: hotKeyKey) }
    }

    /// The id of the last "Paste as…" change used, offered again at the top of the menu.
    static var lastTransform: String? {
        get { defaults.string(forKey: lastTransformKey) }
        set { defaults.set(newValue, forKey: lastTransformKey) }
    }

    /// How long a copy is kept, in seconds; nil keeps it for ever (pinned items are never removed either way).
    static var retention: TimeInterval? {
        let days = defaults.integer(forKey: retentionDaysKey)
        return days > 0 ? TimeInterval(days) * 86_400 : nil
    }

    /// Whether the words in copied pictures are read, so search can find them (on unless turned off).
    static var readPictures: Bool { defaults.object(forKey: readPicturesKey) as? Bool ?? true }

    /// Whether Pasteit asks macOS to keep its windows out of screen sharing, recordings and screenshots.
    static var hideFromSharing: Bool { defaults.bool(forKey: hideFromSharingKey) }

    /// The key that pauses and resumes the history.
    static var pauseHotKey: KeyCombo {
        get { defaults.data(forKey: pauseHotKeyKey).flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) } ?? defaultPauseHotKey }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: pauseHotKeyKey) }
    }

    /// The key that starts and ends a Paste Stack.
    static var stackHotKey: KeyCombo {
        get { defaults.data(forKey: stackHotKeyKey).flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) } ?? defaultStackHotKey }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: stackHotKeyKey) }
    }

    /// The key that reads text from the screen.
    static var captureHotKey: KeyCombo {
        get { defaults.data(forKey: captureHotKeyKey).flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) } ?? defaultCaptureHotKey }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: captureHotKeyKey) }
    }

    static var rules: IgnoreRules { IgnoreRules(apps: Set(ignoredApps)) }

    /// The pinboard things were last pinned to.
    static var lastPinboard: UUID? {
        get { defaults.string(forKey: "lastPinboard").flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: "lastPinboard") }
    }

    /// Where the history lives: ~/Library/Application Support/Pasteit.
    static var storeFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Pasteit", isDirectory: true)
    }

    /// Where the pinboards live, in a folder of their own: the history can be cleared without touching them.
    static var pinboardFolder: URL { storeFolder.appendingPathComponent("Pinboards", isDirectory: true) }
}

/// Pasteit's global shortcuts: open the clipboard, copy text from the screen, pause the history.
enum ShortcutSlot: CaseIterable {
    case tray, capture, pause, stack

    var title: String {
        switch self {
        case .tray: "Open the clipboard"
        case .capture: "Copy text from the screen"
        case .pause: "Pause or resume the history"
        case .stack: "Start or end a Paste Stack"
        }
    }

    var symbol: String {
        switch self {
        case .tray: "list.clipboard"
        case .capture: "text.viewfinder"
        case .pause: "pause.circle"
        case .stack: "square.stack.3d.up"
        }
    }

    var defaultCombo: KeyCombo {
        switch self {
        case .tray: Prefs.defaultHotKey
        case .capture: Prefs.defaultCaptureHotKey
        case .pause: Prefs.defaultPauseHotKey
        case .stack: Prefs.defaultStackHotKey
        }
    }

    /// The other shortcuts: a key can be used by only one of them.
    var others: [ShortcutSlot] { Self.allCases.filter { $0 != self } }

    /// The key in use, as saved.
    var combo: KeyCombo {
        get {
            switch self {
            case .tray: Prefs.hotKey
            case .capture: Prefs.captureHotKey
            case .pause: Prefs.pauseHotKey
            case .stack: Prefs.stackHotKey
            }
        }
        nonmutating set {
            switch self {
            case .tray: Prefs.hotKey = newValue
            case .capture: Prefs.captureHotKey = newValue
            case .pause: Prefs.pauseHotKey = newValue
            case .stack: Prefs.stackHotKey = newValue
            }
        }
    }

    /// The changes needed so that no two shortcuts share a key: a key already taken by an earlier shortcut (an upgrade can leave a
    /// saved key equal to a newer shortcut's default) is moved by adding ⇧ for the later one, so the one you chose is the one kept.
    static func resolve(_ combos: [ShortcutSlot: KeyCombo]) -> [(slot: ShortcutSlot, from: KeyCombo, to: KeyCombo)] {
        var taken: [KeyCombo] = [], changes: [(slot: ShortcutSlot, from: KeyCombo, to: KeyCombo)] = []
        for slot in allCases {
            guard let combo = combos[slot] else { continue }
            guard taken.contains(combo) else {
                taken.append(combo)
                continue
            }
            let moved = KeyCombo(key: combo.key, modifiers: combo.modifiers | shiftKey)
            if moved != combo, !taken.contains(moved), !combos.values.contains(moved) {
                changes.append((slot, combo, moved))
                taken.append(moved)
            }
        }
        return changes
    }

    /// Why `combo` can't be this shortcut's key because another shortcut (with the keys in `others`) has it; nil if it is free.
    func clash(_ combo: KeyCombo, with others: [ShortcutSlot: KeyCombo]) -> String? {
        guard let taken = others.first(where: { $0.key != self && $0.value == combo })?.key else { return nil }
        return "\(combo.label) is already the shortcut for “\(taken.title)”. Choose another key."
    }
}
