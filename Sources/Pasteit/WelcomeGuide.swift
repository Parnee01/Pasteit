import AppKit
import SwiftUI

/// Pasteit's pages on the web: the guide (the welcome guide's last step and Settings' help open it) and the page where
/// people who like Pasteit can buy its maker a coffee (Settings' support section opens it).
enum Pasteit {
    static let guideURL = URL(string: "https://github.com/Parnee01/Pasteit#readme")!
    static let coffeeURL = URL(string: "https://buymeacoffee.com/parneeai20w")!
}

/// The welcome guide's steps, in the order they are shown.
enum WelcomeStep: Int, CaseIterable {
    case welcome, reading, opening, pasting, pinboards, screenText, places, done

    var title: String {
        switch self {
        case .welcome: "Welcome to Pasteit"
        case .reading: "Let Pasteit read your copies"
        case .opening: "Open your clipboard"
        case .pasting: "Let Pasteit paste for you"
        case .pinboards: "Pinboards and snippets"
        case .screenText: "Copy text from the screen"
        case .places: "Where things are"
        case .done: "You’re set"
        }
    }

    var symbol: String {
        switch self {
        case .welcome: "hand.wave"
        case .reading: "doc.on.clipboard"
        case .opening: ShortcutSlot.tray.symbol
        case .pasting: "keyboard"
        case .pinboards: "pin"
        case .screenText: ShortcutSlot.capture.symbol
        case .places: AppDelegate.menuBarSymbol
        case .done: "checkmark.circle"
        }
    }

    /// The steps that show a permission's status, looked at again every second while the step is on screen.
    var showsStatus: Bool { [.reading, .pasting, .pinboards, .screenText].contains(self) }

    /// A step Pasteit works without.
    var isOptional: Bool { self == .screenText }

    var next: WelcomeStep? { WelcomeStep(rawValue: rawValue + 1) }
    var previous: WelcomeStep? { WelcomeStep(rawValue: rawValue - 1) }
}

/// One thing to do in Pasteit: its symbol, what it is, and its keys (none for what has no key).
struct HowTo: Equatable {
    let symbol: String
    let title: String
    let keys: [String]

    /// Settings' "How to use Pasteit", with the keys as they are now.
    static func help(tray: KeyCombo = Prefs.hotKey, capture: KeyCombo = Prefs.captureHotKey, stack: KeyCombo = Prefs.stackHotKey,
                     layout: TrayLayout = Prefs.trayLayout) -> [HowTo] {
        [HowTo(symbol: ShortcutSlot.tray.symbol, title: "Open the clipboard", keys: [tray.label]),
         HowTo(symbol: "return", title: "Choose a copy and paste it", keys: [layout.arrowKeys, "↩"]),
         HowTo(symbol: "textformat", title: "Paste as plain text", keys: ["⇧↩"]),
         HowTo(symbol: "magnifyingglass", title: "Search: start typing in the clipboard", keys: []),
         HowTo(symbol: "pin", title: "Pin a copy to a pinboard", keys: ["⌘P"]),
         HowTo(symbol: "text.cursor", title: "Type a snippet's abbreviation in any app", keys: []),
         HowTo(symbol: ShortcutSlot.stack.symbol, title: "Start or end a Paste Stack", keys: [stack.label]),
         HowTo(symbol: "wand.and.stars", title: "Paste as… (changed first)", keys: ["⌥↩"]),
         HowTo(symbol: ShortcutSlot.capture.symbol, title: "Copy text from the screen", keys: [capture.label])]
    }

    /// The clipboard's own keys, for the guide's "Open your clipboard".
    static func trayKeys(tray: KeyCombo = Prefs.hotKey, layout: TrayLayout = Prefs.trayLayout) -> [HowTo] {
        [HowTo(symbol: ShortcutSlot.tray.symbol, title: "Open the clipboard", keys: [tray.label]),
         HowTo(symbol: "arrow.left.arrow.right", title: "Choose a copy", keys: [layout.arrowKeys]),
         HowTo(symbol: "return", title: "Paste it where you were typing", keys: ["↩"]),
         HowTo(symbol: "textformat", title: "Paste it as plain text", keys: ["⇧↩"]),
         HowTo(symbol: "xmark", title: "Close the clipboard", keys: ["esc"])]
    }

    /// The menu bar menu's main items with their keys, for the guide's "Where things are".
    static func menu(tray: KeyCombo = Prefs.hotKey, capture: KeyCombo = Prefs.captureHotKey, pause: KeyCombo = Prefs.pauseHotKey,
                     stack: KeyCombo = Prefs.stackHotKey) -> [HowTo] {
        [HowTo(symbol: ShortcutSlot.tray.symbol, title: MenuTitle.showClipboard, keys: [tray.label]),
         HowTo(symbol: ShortcutSlot.capture.symbol, title: MenuTitle.copyText, keys: [capture.label]),
         HowTo(symbol: ShortcutSlot.pause.symbol, title: MenuTitle.pause, keys: [pause.label]),
         HowTo(symbol: ShortcutSlot.stack.symbol, title: MenuTitle.startStack, keys: [stack.label]),
         HowTo(symbol: "gearshape", title: MenuTitle.settings, keys: ["⌘,"]),
         HowTo(symbol: "hand.wave", title: MenuTitle.welcomeGuide, keys: [])]
    }

    /// What is in the clipboard itself, for the guide's "Where things are".
    static let inTray = [HowTo(symbol: "wand.and.stars", title: "Paste as…: on a copy, to change it first", keys: ["⌥↩"]),
                         HowTo(symbol: "magnifyingglass", title: "Search: start typing", keys: [])]
}

/// Where Pasteit stands on each permission, as the guide shows it.
struct WelcomeStatus: Equatable {
    var reading: ClipboardAccess.State
    var pasting: Bool
    var snippetsOn: Bool
    var snippets: SnippetService.State
    var screen: Bool
}

/// What the guide asks of the app.
struct WelcomeGuideActions {
    var status: () -> WelcomeStatus
    var askSnippets: () -> Void // asks macOS for what typed snippets are missing
    var close: () -> Void
}

/// The welcome guide: eight short steps with Back, Next and Skip. It opens by itself on the first launch, and from the menu
/// and Settings after that.
struct WelcomeGuideView: View {
    static let size = CGSize(width: 560, height: 440)

    let actions: WelcomeGuideActions
    @State private var step: WelcomeStep
    @State private var status: WelcomeStatus
    // Watched so the keys shown follow a change made in Settings meanwhile; the values themselves are read from Prefs.
    @AppStorage(Prefs.hotKeyKey) private var trayKey: Data?
    @AppStorage(Prefs.captureHotKeyKey) private var captureKey: Data?
    @AppStorage(Prefs.pauseHotKeyKey) private var pauseKey: Data?
    @AppStorage(Prefs.stackHotKeyKey) private var stackKey: Data?
    @AppStorage(Prefs.trayLayoutKey) private var layoutName = TrayLayout.shelf.rawValue

    init(actions: WelcomeGuideActions, start: WelcomeStep = .welcome) {
        self.actions = actions
        _step = State(initialValue: start)
        _status = State(initialValue: actions.status())
    }

    var body: some View {
        VStack(spacing: 0) {
            page
                .id(step)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 32)
                .padding(.top, 22)
            Divider()
            footer
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .task(id: step) { // a permission given in System Settings shows here within a second; no timer runs on other steps
            guard step.showsStatus else { return }
            while !Task.isCancelled {
                status = actions.status()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func go(to next: WelcomeStep?) {
        guard let next else { return actions.close() }
        withAnimation(.easeInOut(duration: 0.18)) { step = next }
    }

    // MARK: Footer

    private var footer: some View {
        ZStack {
            HStack(spacing: 7) {
                ForEach(WelcomeStep.allCases, id: \.self) { each in
                    Circle()
                        .fill(each == step ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(step.rawValue + 1) of \(WelcomeStep.allCases.count)")
            HStack {
                if step.next != nil {
                    Button("Skip") { actions.close() }
                        .keyboardShortcut(.cancelAction)
                }
                Spacer()
                Button("Back") { go(to: step.previous) }
                    .disabled(step.previous == nil)
                    .opacity(step.previous == nil ? 0 : 1)
                Button(step.next == nil ? "Done" : "Next") { go(to: step.next) }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: Pages

    @ViewBuilder
    private var page: some View {
        switch step {
        case .welcome: welcome
        case .reading: reading
        case .opening: opening
        case .pasting: pasting
        case .pinboards: pinboards
        case .screenText: screenText
        case .places: places
        case .done: done
        }
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)
            Text(step.title).font(.largeTitle.weight(.bold))
            Text("Pasteit keeps what you copy, so you can paste it again with a key.")
                .font(.title3)
            Text("This short guide shows what to allow, the key that opens your clipboard, and where everything is. It takes about a minute.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: 400)
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var reading: some View {
        StepPage(step: step) {
            Text("To keep a history, Pasteit reads each copy as you make it. What you copy stays on this Mac and is never sent anywhere.")
            StepBox { ReadingStatusRow(state: $status.reading) }
            Note(ReadingStatusRow.note(status.reading))
        }
    }

    private var opening: some View {
        StepPage(step: step) {
            Text("Try it now: copy any text, then press \(Prefs.hotKey.label).")
            StepBox {
                ForEach(HowTo.trayKeys(), id: \.title) { entry in
                    HStack(spacing: 12) {
                        KeyCaps(keys: entry.keys).frame(width: 64, alignment: .leading)
                        Text(entry.title)
                        Spacer()
                    }
                }
            }
            Note("Change the key in Settings › Shortcuts, and how the clipboard looks in Settings › Clipboard layout.")
        }
    }

    private var pasting: some View {
        StepPage(step: step) {
            Text("Choose a copy and Pasteit presses ⌘V for you, in the app you were using. macOS allows that only for apps you turn on under Accessibility.")
            StepBox { PastingStatusRow(allowed: status.pasting) }
            Note(PastingStatusRow.note(status.pasting))
        }
    }

    private var pinboards: some View {
        StepPage(step: step) {
            Text("Keep what you need again on a pinboard: choose a copy in the clipboard and press ⌘P. Give a pinned copy an abbreviation, such as ;sig, and typing it in any app puts its text there.")
            StepBox {
                SnippetStatusRow(enabled: status.snippetsOn, state: status.snippets, allow: actions.askSnippets)
            }
            Note("Typed snippets need Input Monitoring, to hear the abbreviation, and Accessibility, to type the text. Pasteit keeps just the last few characters in memory to spot one, and never saves or sends what you type. Make a snippet with New Snippet… in the menu.")
        }
    }

    private var screenText: some View {
        StepPage(step: step) {
            Text("Press \(Prefs.captureHotKey.label), drag a box around any text on the screen, even in a picture or a video, and Pasteit copies the words.")
            StepBox { ScreenStatusRow(allowed: status.screen) }
            Note(ScreenStatusRow.note(status.screen))
            Note("You can skip this: everything else works without it.")
        }
    }

    private var places: some View {
        StepPage(step: step, spacing: 10) { // the longest page: a little tighter, so it ends well above the buttons
            Text("Pasteit lives in the menu bar. Click the paper clip \(Image(systemName: AppDelegate.menuBarSymbol)) for its menu:")
            StepBox(spacing: 4) {
                ForEach(HowTo.menu(), id: \.title) { HowToRow(entry: $0) }
            }
            Text("In the clipboard").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            StepBox(spacing: 4) {
                ForEach(HowTo.inTray, id: \.title) { HowToRow(entry: $0) }
            }
        }
    }

    private var done: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 54))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(step.title).font(.largeTitle.weight(.bold))
            VStack(alignment: .leading, spacing: 8) {
                SymbolLabel("Copy as usual: Pasteit keeps it.", symbol: "doc.on.doc")
                SymbolLabel("Press \(Prefs.hotKey.label) to open your clipboard, and ↩ to paste.", symbol: ShortcutSlot.tray.symbol)
                SymbolLabel("⌘P pins a copy; an abbreviation types a snippet.", symbol: "pin")
                SymbolLabel("Everything else is in the paper clip menu and Settings.", symbol: AppDelegate.menuBarSymbol)
            }
            .padding(.top, 4)
            Button("Open the online guide") { NSWorkspace.shared.open(Pasteit.guideURL) }
                .padding(.top, 6)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A step's page: its symbol and title, then what it says.
private struct StepPage<Content: View>: View {
    let step: WelcomeStep
    var spacing: CGFloat = 14
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            HStack(spacing: 14) {
                Image(systemName: step.symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 44)
                    .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
                Text(step.title).font(.title2.weight(.bold))
                if step.isOptional {
                    Text("Optional")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                }
            }
            .padding(.bottom, 2)
            content
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A box like one of Settings' grouped sections.
private struct StepBox<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08)))
    }
}

/// Smaller, quieter text under a box.
private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }
}

/// A how-to line: symbol, what it is, and its keys on the right.
struct HowToRow: View {
    let entry: HowTo

    var body: some View {
        HStack {
            SymbolLabel(entry.title, symbol: entry.symbol)
            Spacer()
            KeyCaps(keys: entry.keys)
        }
    }
}

/// A label whose symbol sits in a column of fixed width, so the words of several lines start in one place.
struct SymbolLabel: View {
    let title: String
    let symbol: String
    init(_ title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).frame(width: 20)
        }
    }
}

/// Keys drawn as small caps, the way Settings shows a snippet's abbreviation.
struct KeyCaps: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(.system(.callout, design: .rounded).weight(.semibold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }
}
