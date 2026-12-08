import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

/// What Settings asks of the app.
struct SettingsActions {
    var suspendHotKey: () -> Void // while a new key is typed, Pasteit's own must not catch it
    var resumeHotKey: () -> Void
    var applyHotKey: (ShortcutSlot, KeyCombo) -> String? // switches that shortcut to the key; nil if it worked, else why not (the old key stays)
    var clearHistory: () -> Void
    var copiesOlderThan: (_ days: Int) -> Int // how many copies a retention of that many days would delete now
    var copiesBeyond: (_ limit: Int) -> Int // how many copies keeping only that many would delete now
    var snippetState: () -> SnippetService.State
    var refreshSnippets: (_ prompt: Bool) -> Void // looks again at what is wanted and allowed; with prompt, asks macOS for what is missing
    var snippets: () -> [(item: ClipItem, board: String)] // everything pinned with an abbreviation
    var newSnippet: () -> Void
    var editSnippet: (UUID) -> Void
    var showWelcomeGuide: () -> Void = {}
}

/// Pasteit's settings, one page at a time from a sidebar with a search field: the layout, the shortcuts, snippets, history and
/// privacy, what macOS allows, and help.
struct SettingsView: View {
    @AppStorage(Prefs.historyLimitKey) private var limit = 500
    @AppStorage(Prefs.clearOnQuitKey) private var clearOnQuit = false
    @AppStorage(Prefs.expandSnippetsKey) private var expandSnippets = true
    @AppStorage(Prefs.retentionDaysKey) private var retentionDays = 0
    @AppStorage(Prefs.hideFromSharingKey) private var hideFromSharing = false
    @AppStorage(Prefs.readPicturesKey) private var readPictures = true
    @AppStorage(Prefs.edgeOpenKey) private var edgeOpen = false
    @AppStorage(Prefs.edgeKey) private var edgeName = ScreenEdge.right.rawValue
    @AppStorage(Prefs.edgeWaitKey) private var edgeWait = 0.4
    @State private var allowed = Paster.isAllowed()
    @State private var screenAllowed = ScreenTextCapture.hasPermission
    @State private var reading = ClipboardAccess.state
    @State private var snippetState = SnippetService.State.off
    @State private var snippetList: [(item: ClipItem, board: String)] = []
    @State private var opensAtLogin = SettingsView.isApp && SMAppService.mainApp.status == .enabled
    @State private var ignored = Prefs.ignoredApps
    @State private var page: SettingsPage
    @State private var search = ""
    let actions: SettingsActions

    init(actions: SettingsActions, page: SettingsPage = .general) {
        self.actions = actions
        _page = State(initialValue: page)
    }

    /// Opening at login needs an app bundle, which a `swift run` build isn't.
    private static let isApp = Bundle.main.bundleURL.pathExtension == "app"

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Form {
                Section {
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(page.title).font(.title2.weight(.semibold)).foregroundStyle(.primary)
                        Text(page.summary).font(.callout).foregroundStyle(.secondary)
                    }
                    .textCase(nil)
                    .padding(.bottom, 6)
                }
                content(of: page)
            }
            .formStyle(.grouped)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 720, idealWidth: 720, minHeight: 480, idealHeight: 600)
        .onAppear { refreshSnippets() }
        .onReceive(NotificationCenter.default.publisher(for: .pasteitSnippetsChanged)) { _ in refreshSnippets() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            allowed = Paster.isAllowed() // it may have been turned on in System Settings meanwhile
            screenAllowed = ScreenTextCapture.hasPermission
            reading = ClipboardAccess.state
            refreshSnippets()
            opensAtLogin = Self.isApp && SMAppService.mainApp.status == .enabled
        }
    }

    /// The search field and the list of pages; the Permissions page has an orange dot while something it needs is not allowed.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Search settings", text: $search)
                .textFieldStyle(.roundedBorder)
                .onChange(of: search) { _, text in
                    if !page.matches(text), let first = SettingsPage.allCases.first(where: { $0.matches(text) }) { page = first }
                }
            let shown = SettingsPage.allCases.filter { $0.matches(search) }
            if shown.isEmpty {
                Text("No setting has “\(search)”.").font(.callout).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
            ForEach(shown) { item in
                Button { page = item } label: { sidebarRow(item) }
                    .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 14)
        .frame(width: 200)
        .background(.background.secondary)
    }

    private func sidebarRow(_ item: SettingsPage) -> some View {
        let selected = item == page
        return HStack(spacing: 9) {
            Image(systemName: item.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(item.tint, in: RoundedRectangle(cornerRadius: 6))
            Text(item.title).fontWeight(selected ? .semibold : .regular)
            Spacer(minLength: 0)
            if item == .permissions && needsPermission {
                Circle().fill(.orange).frame(width: 8, height: 8).help("Something here is not allowed yet")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.accentColor.opacity(0.18) : .clear))
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    /// Reading copies and pasting are what Pasteit is for; Screen Recording only serves one command, so it gets no dot.
    private var needsPermission: Bool { reading != .allowed || !allowed }

    @ViewBuilder private func content(of page: SettingsPage) -> some View {
        switch page {
        case .general:
            Section {
                TrayLookPicker()
            } header: {
                Text("Look")
            } footer: {
                Text("The colours of the clipboard. It takes effect the next time you open it.").foregroundStyle(.secondary)
            }

            Section {
                TrayLayoutPicker()
            } header: {
                Text("Clipboard layout")
            } footer: {
                Text("How the clipboard looks when you open it. The copies, search, pinboards and keys are the same in all of them, and it takes effect the next time you open it.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Open the clipboard from a screen edge", isOn: $edgeOpen)
                Picker("Edge", selection: $edgeName) {
                    ForEach(ScreenEdge.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .disabled(!edgeOpen)
                Picker("Hold the pointer there for", selection: $edgeWait) {
                    ForEach(Prefs.edgeWaits, id: \.self) { Text("\($0.formatted()) s").tag($0) }
                }
                .disabled(!edgeOpen)
            } header: {
                Text("Screen edge")
            } footer: {
                Text("Push the pointer against the edge and hold it there: the clipboard opens, as with its shortcut. The corners are left for macOS's hot corners, and an edge that leads to another display doesn't count. Nothing happens while you drag something there.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Open Pasteit at login", isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin))
                    .disabled(!Self.isApp)
            } header: {
                Text("Login")
            } footer: {
                if !Self.isApp {
                    Text("Available in Pasteit.app (scripts/install.sh).").foregroundStyle(.secondary)
                }
            }
        case .shortcuts:
            Section {
                ForEach(ShortcutSlot.allCases, id: \.self) { slot in ShortcutRow(slot: slot, actions: actions) }
            } header: {
                Text("Shortcuts")
            } footer: {
                Text("Click a key, then type the new one. It needs ⌃ or ⌘. Esc cancels. The clipboard's key also closes it again.")
                    .foregroundStyle(.secondary)
            }
        case .snippets:
            Section {
                Toggle("Type snippets when I type their abbreviation", isOn: $expandSnippets)
                    .onChange(of: expandSnippets) { _, on in
                        actions.refreshSnippets(on) // asks macOS for what is missing only when it was turned on
                        snippetState = actions.snippetState()
                    }
                SnippetStatusRow(enabled: expandSnippets, state: snippetState) { actions.refreshSnippets(true) }
                ForEach(snippetList, id: \.item.id) { entry in
                    HStack(spacing: 10) {
                        Text(entry.item.trigger ?? "")
                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(entry.item.label).lineLimit(1)
                            Text(entry.board).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Edit") { actions.editSnippet(entry.item.id) }
                    }
                }
                Button("New Snippet…") { actions.newSnippet() }
            } header: {
                Text("Snippets")
            } footer: {
                Text("Pasteit listens to the keyboard only while this is on and a snippet has an abbreviation. It keeps just the last few characters in memory to spot one, and never saves or sends what you type. It never sees a password field.")
                    .foregroundStyle(.secondary)
            }
        case .privacy:
            Section {
                Picker("Keep the last", selection: Binding(get: { limit }, set: { chooseLimit($0) })) {
                    ForEach(Prefs.limits, id: \.self) { Text("\($0) items").tag($0) }
                }
                Picker("Keep copies for", selection: Binding(get: { retentionDays }, set: { chooseRetention($0) })) {
                    ForEach(Prefs.retentionChoices, id: \.self) { Text(Self.retentionName($0)).tag($0) }
                }
                Toggle("Read the words in pictures, so search finds them", isOn: $readPictures)
                Toggle("Clear the history when Pasteit quits", isOn: $clearOnQuit)
                Button("Clear History…", role: .destructive) { actions.clearHistory() }
            } header: {
                Text("History")
            } footer: {
                Text("Everything stays on this Mac, in ~/Library/Application Support/Pasteit. Nothing is sent anywhere. Older copies are deleted on their own; pinned items are never removed. The words found in a picture are read on this Mac and kept with the picture until it goes.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Hide Pasteit from screen sharing and recordings", isOn: $hideFromSharing)
            } header: {
                Text("Privacy")
            } footer: {
                Text("Asks macOS to keep the clipboard, its notes, the snippet editor and Pasteit's dialogs out of screen sharing, recordings and screenshots, so what you copied does not show on a call. Some screen-sharing apps ignore this on newer versions of macOS, and the menu bar's list of recent copies can't be hidden: check with a test call before you rely on it.")
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(ignored, id: \.self) { id in
                    HStack {
                        AppLabel(bundleID: id)
                        Spacer()
                        Button {
                            ignored.removeAll { $0 == id }
                            Prefs.ignoredApps = ignored
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Keep copies from this app again")
                    }
                }
                Button("Add App…") { chooseApp() }
            } header: {
                Text("Never keep copies from")
            } footer: {
                Text("Copies that a password manager marks as secret are never kept, whatever is listed here.")
                    .foregroundStyle(.secondary)
            }
        case .permissions:
            Section {
                ReadingStatusRow(state: $reading)
            } header: {
                Text("Reading the clipboard")
            } footer: {
                Text(ReadingStatusRow.note(reading)).foregroundStyle(.secondary)
            }

            Section {
                PastingStatusRow(allowed: allowed)
            } header: {
                Text("Pasting")
            } footer: {
                Text(PastingStatusRow.note(allowed)).foregroundStyle(.secondary)
            }

            Section {
                ScreenStatusRow(allowed: screenAllowed)
            } header: {
                Text("Copy text from the screen")
            } footer: {
                Text(ScreenStatusRow.note(screenAllowed)).foregroundStyle(.secondary)
            }
        case .help:
            HowToSection(showWelcomeGuide: actions.showWelcomeGuide)
            SupportSection()
        }
    }

    private func refreshSnippets() {
        actions.refreshSnippets(false)
        snippetState = actions.snippetState()
        snippetList = actions.snippets()
    }

    static func openPrivacyPane(_ name: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(name)") { NSWorkspace.shared.open(url) }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier, !ignored.contains(id) else { continue }
            ignored.append(id)
        }
        Prefs.ignoredApps = ignored
    }

    private func setOpensAtLogin(_ on: Bool) {
        do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch { NSSound.beep() }
        opensAtLogin = SMAppService.mainApp.status == .enabled
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    /// A smaller limit deletes the oldest copies at once: it says how many first, and nothing changes if the answer is no.
    private func chooseLimit(_ new: Int) {
        let doomed = actions.copiesBeyond(new)
        if doomed > 0, !HotKeyRecorder.ask("Delete \(doomed) older \(doomed == 1 ? "copy" : "copies")?",
                                            "Only the last \(new) copies are kept, so the oldest \(doomed == 1 ? "one is" : "\(doomed) are") deleted from this Mac now, and this can't be undone. Pinned items are kept.", button: "Delete") { return }
        limit = new
    }

    /// A shorter time deletes copies at once: it says how many first, and nothing changes if the answer is no.
    private func chooseRetention(_ days: Int) {
        let doomed = days > 0 ? actions.copiesOlderThan(days) : 0
        if doomed > 0, !HotKeyRecorder.ask("Delete \(doomed) older \(doomed == 1 ? "copy" : "copies")?",
                                            "Copies older than \(Self.retentionName(days).lowercased()) are deleted from this Mac now, and this can't be undone. Pinned items are kept.", button: "Delete") { return }
        retentionDays = days
    }

    static func retentionName(_ days: Int) -> String {
        switch days {
        case 0: "For ever"
        case 1: "1 day"
        case 7: "1 week"
        case 30: "1 month"
        case 90: "3 months"
        case 365: "1 year"
        default: "\(days) days"
        }
    }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
    }
}

/// Settings › General › Look: each look as a small picture of the tray, to pick one.
struct TrayLookPicker: View {
    @AppStorage(Prefs.trayLookKey) private var lookName = TrayLook.classic.rawValue

    private var chosen: TrayLook { TrayLook(rawValue: lookName) ?? .classic }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ForEach(TrayLook.allCases) { look in
                    let selected = look == chosen
                    Button { lookName = look.rawValue } label: {
                        VStack(spacing: 6) {
                            LookSample(look: look).frame(width: 132, height: 62)
                            Text(look.title).font(.caption).fontWeight(selected ? .semibold : .regular)
                        }
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 12).fill(selected ? Color.accentColor.opacity(0.13) : Color.clear))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: selected ? 2 : 1))
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(look.title)
                    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                }
            }
            Text(chosen.note).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// A tiny tray in a look's colours: its glass, three cards and the selected one's ring.
private struct LookSample: View {
    let look: TrayLook

    var body: some View {
        Canvas { context, size in
            let tray = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 10)
            if let veil = look.veil {
                context.fill(tray, with: .linearGradient(Gradient(colors: veil.map { Color(nsColor: $0.withAlphaComponent(1)) }), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            } else {
                context.fill(tray, with: .color(Color(nsColor: .windowBackgroundColor)))
                context.stroke(tray, with: .color(.secondary.opacity(0.3)))
            }
            let dark = look.appearance != nil
            let w = (size.width - 4 * 8) / 3, h = size.height - 20
            for i in 0..<3 {
                let card = Path(roundedRect: CGRect(x: 8 + CGFloat(i) * (w + 8), y: 10, width: w, height: h), cornerRadius: 5)
                context.fill(card, with: .color(Color(nsColor: look.cardFill(dark: dark))))
                context.stroke(card, with: .color(Color(nsColor: i == 1 ? look.accent : look.cardEdge(dark: dark))), lineWidth: i == 1 ? 2 : 1)
            }
        }
    }
}

/// "How to use Pasteit", at the top of Settings: the main things to do with their keys as they are now, and the way to the guides.
struct HowToSection: View {
    let showWelcomeGuide: () -> Void
    // Watched so the keys shown follow a shortcut or layout changed further down; the values themselves are read from Prefs.
    @AppStorage(Prefs.hotKeyKey) private var trayKey: Data?
    @AppStorage(Prefs.captureHotKeyKey) private var captureKey: Data?
    @AppStorage(Prefs.stackHotKeyKey) private var stackKey: Data?
    @AppStorage(Prefs.trayLayoutKey) private var layoutName = TrayLayout.shelf.rawValue

    var body: some View {
        Section {
            ForEach(HowTo.help(), id: \.title) { HowToRow(entry: $0) }
            HStack {
                Button("Show the Welcome Guide") { showWelcomeGuide() }
                Button("Open the Online Guide") { NSWorkspace.shared.open(Pasteit.guideURL) }
                Spacer()
            }
        } header: {
            Text("How to use Pasteit")
        }
    }
}

/// "Support Pasteit", under "How to use Pasteit": Pasteit is free, and this button opens its Buy Me a Coffee page in the browser.
struct SupportSection: View {
    var body: some View {
        Section {
            HStack(spacing: 12) {
                Text("Pasteit is free, with every feature included. If it saves you time, you can buy me a coffee.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { NSWorkspace.shared.open(Pasteit.coffeeURL) } label: {
                    Label("Buy Me a Coffee", systemImage: "cup.and.saucer.fill")
                }
                .buttonStyle(CoffeeButtonStyle())
            }
        } header: {
            Text("Support Pasteit")
        }
    }
}

/// Yellow with dark writing, as on Pasteit's website, whether or not the window is in front (a prominent system button turns
/// grey in a window that is not, and its dark writing would then be lost in dark mode).
private struct CoffeeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Color(red: 0.16, green: 0.13, blue: 0))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(Color(red: 1, green: 0.82, blue: 0.16).opacity(configuration.isPressed ? 0.75 : 1)))
            .contentShape(Capsule())
    }
}

/// Whether Pasteit may read the clipboard, and the button that asks: in Settings and the welcome guide.
struct ReadingStatusRow: View {
    @Binding var state: ClipboardAccess.State

    var body: some View {
        HStack {
            switch state {
            case .allowed:
                Label("Pasteit can read what you copy", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .asks:
                Label("macOS asks before Pasteit reads a copy", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Spacer()
                Button("Ask Now") {
                    ClipboardAccess.askNow()
                    state = ClipboardAccess.state
                }
            case .denied:
                Label("macOS blocks Pasteit from reading copies", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                Spacer()
                Button("Open Settings…") { ClipboardAccess.openPrivacySettings() }
            }
        }
    }

    static func note(_ state: ClipboardAccess.State) -> String {
        switch state {
        case .allowed: "Pasteit keeps a history of what you copy, here on this Mac."
        case .asks: "macOS asks before an app reads the clipboard on its own, and Pasteit has to, to keep a history. Click Ask Now and choose Allow. To stop being asked, set Pasteit to Always Allow under “Paste from Other Apps” in System Settings › Privacy & Security."
        case .denied: "Turn Pasteit back on under “Paste from Other Apps” in System Settings › Privacy & Security. Until then it can't see anything you copy."
        }
    }
}

/// Whether Pasteit may press ⌘V for you (Accessibility), and the button that asks: in Settings and the welcome guide.
struct PastingStatusRow: View {
    let allowed: Bool

    var body: some View {
        HStack {
            if allowed {
                Label("Pasteit pastes for you", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Label("Pasteit can only copy", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Spacer()
                Button("Allow…") {
                    _ = Paster.isAllowed(prompt: true)
                    SettingsView.openAccessibilitySettings()
                }
            }
        }
    }

    static func note(_ allowed: Bool) -> String {
        allowed ? "Choose an item and Pasteit presses ⌘V in the app you were using. ⇧↩ pastes it as plain text."
            : "macOS lets an app press keys in other apps only with Accessibility access. Turn on Pasteit in System Settings › Privacy & Security › Accessibility. Until then, a chosen item is copied and you press ⌘V yourself."
    }
}

/// Whether Pasteit may see the screen (Screen Recording) to copy text from it, and the button that asks.
struct ScreenStatusRow: View {
    let allowed: Bool

    var body: some View {
        HStack {
            if allowed {
                Label("Pasteit can read text on your screen", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Label("Pasteit can't see the screen yet", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Spacer()
                Button("Allow…") {
                    ScreenTextCapture.requestPermission()
                    SettingsView.openScreenRecordingSettings()
                }
            }
        }
    }

    static func note(_ allowed: Bool) -> String {
        allowed ? "Press the shortcut or choose it from the menu, drag a box around any text, and Pasteit reads it on this Mac and copies it. The picture is deleted at once; only the text is kept."
            : "Reading text on the screen needs Screen Recording access. Turn on Pasteit in System Settings › Privacy & Security › Screen & System Audio Recording. If it still says no afterwards, quit and open Pasteit again."
    }
}

/// What the keyboard listening for abbreviations is doing, and the button for what it is missing. `allow` asks macOS first;
/// the button then opens the right page of System Settings.
struct SnippetStatusRow: View {
    let enabled: Bool
    let state: SnippetService.State
    let allow: () -> Void

    var body: some View {
        HStack {
            if !enabled {
                Label("Snippets are only pasted from the tray", systemImage: "keyboard").foregroundStyle(.secondary)
            } else {
                switch state {
                case .off:
                    Label("Give a snippet an abbreviation to type it anywhere", systemImage: "keyboard").foregroundStyle(.secondary)
                case .listening:
                    Label("Listening for abbreviations", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .needsInputMonitoring:
                    Label("Needs Input Monitoring to hear abbreviations", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Spacer()
                    Button("Allow…") {
                        allow()
                        SettingsView.openPrivacyPane("Privacy_ListenEvent")
                    }
                case .needsAccessibility:
                    Label("Needs Accessibility to type for you", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Spacer()
                    Button("Allow…") {
                        allow()
                        SettingsView.openAccessibilitySettings()
                    }
                }
            }
        }
    }
}

/// An app by its icon and name.
struct AppLabel: View {
    let bundleID: String

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: AppIcons.icon(for: bundleID) ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()).resizable().frame(width: 20, height: 20)
            Text(Self.name(of: bundleID))
        }
    }

    static func name(of bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID } // not installed now
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

/// One shortcut in Settings: what it does, its key, and a button to record another.
struct ShortcutRow: View {
    let slot: ShortcutSlot
    let actions: SettingsActions
    @StateObject private var recorder = HotKeyRecorder()
    @State private var combo: KeyCombo

    init(slot: ShortcutSlot, actions: SettingsActions) {
        self.slot = slot
        self.actions = actions
        _combo = State(initialValue: slot.combo)
    }

    var body: some View {
        HStack {
            Label(slot.title, systemImage: slot.symbol)
            Spacer()
            Button {
                recorder.record(slot: slot, actions: actions) { new in combo = new }
            } label: {
                Text(recorder.isRecording ? "Type a shortcut…" : combo.label)
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .frame(width: 130)
            }
            .buttonStyle(.bordered)
            if combo != slot.defaultCombo && !recorder.isRecording {
                Button("Reset") {
                    if let why = actions.applyHotKey(slot, slot.defaultCombo) {
                        HotKeyRecorder.tell("\(slot.defaultCombo.label) can't be used.", why)
                    } else {
                        combo = slot.defaultCombo
                    }
                }
            }
        }
    }
}

/// Records a new key for one of the shortcuts. Pasteit's own shortcuts let go meanwhile, so the keys reach the recorder; a
/// key apps use for their own commands, or one macOS uses, is checked with you first.
final class HotKeyRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var finished: ((KeyCombo) -> Void)?
    private var actions: SettingsActions?
    private var slot = ShortcutSlot.tray

    func record(slot: ShortcutSlot, actions: SettingsActions, finished: @escaping (KeyCombo) -> Void) {
        stop()
        self.slot = slot
        self.actions = actions
        self.finished = finished
        isRecording = true
        actions.suspendHotKey()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.typed(event)
            return nil
        }
        // Clicking away, or closing the window, ends the wait: the key can only be typed here, and Pasteit's own comes back.
        let center = NotificationCenter.default
        observers = [center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.stop() },
                     center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] _ in self?.stop() }]
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if isRecording { actions?.resumeHotKey() }
        isRecording = false
    }

    deinit { stop() }

    private func typed(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if flags.isEmpty, event.keyCode == UInt16(kVK_Escape) { return stop() }
        guard flags.contains(.control) || flags.contains(.command) else { return NSSound.beep() } // needs ⌃ or ⌘
        var modifiers = 0
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.command) { modifiers |= cmdKey }
        let combo = KeyCombo(key: Int(event.keyCode), modifiers: modifiers)
        let done = finished
        stop()
        if modifiers & (controlKey | optionKey) == 0 { // ⌘V, ⇧⌘N…: every app's own commands
            guard Self.ask("Apps use \(combo.label) for their own commands.", "Pasteit would take it from every app while it runs.", button: "Use Anyway") else { return }
        }
        if combo.isUsedByMacOS(KeyCombo.systemShortcuts()) {
            return Self.tell("\(combo.label) is one of macOS's own shortcuts.", "Turn it off in System Settings › Keyboard › Keyboard Shortcuts, or choose another key.")
        }
        if let why = actions?.applyHotKey(slot, combo) { // claimed before the old key is let go: a key another app holds changes nothing
            return Self.tell("\(combo.label) can't be used.", why)
        }
        done?(combo)
    }

    static func ask(_ message: String, _ detail: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func tell(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }
}

extension Notification.Name {
    /// The pinboards changed: the list of snippets in Settings looks again.
    static let pasteitSnippetsChanged = Notification.Name("dev.pasteit.snippetsChanged")
}
