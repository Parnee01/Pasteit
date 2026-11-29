import AppKit
import SwiftUI

/// A plain text box for a snippet's text. SwiftUI's TextEditor turns straight quotes into curly ones and -- into a dash, which
/// would change a snippet that holds code; this one types exactly what is typed.
struct SnippetTextEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        view.drawsBackground = false // the form draws the box around it
        view.textContainerInset = NSSize(width: 4, height: 6)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        if let view = scroll.documentView as? NSTextView, view.string != text { view.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { text.wrappedValue = view.string }
        }
    }
}

/// The window for editing a pinned item, or writing a new snippet: its name, its text, the abbreviation that types it, and
/// whether {date}, {time}, {clipboard} and {cursor} are filled in when it is used.
/// How the editor ended.
enum EditorResult: Equatable {
    case cancelled
    case savedOnPinboard(UUID) // a snippet or pinned item, on this pinboard
    case savedInHistory // a copy in the history, or a new text item there

    var wasSaved: Bool { self != .cancelled }
}

struct ItemEditorView: View {
    let item: ClipItem? // nil: something new
    let pinboards: PinboardStore
    /// Set when what is edited lives in the history: only its name and text then, with nothing about abbreviations or pinboards.
    let history: ClipStore?
    let finish: (EditorResult) -> Void

    @State private var name: String
    @State private var text: String
    @State private var trigger: String
    @State private var isTemplate: Bool
    @State private var board: UUID
    @State private var failure: String?

    init(item: ClipItem?, board: UUID?, pinboards: PinboardStore, history: ClipStore? = nil, finish: @escaping (EditorResult) -> Void) {
        self.item = item
        self.pinboards = pinboards
        self.history = history
        self.finish = finish
        _name = State(initialValue: item?.name ?? "")
        _text = State(initialValue: item?.text ?? "")
        _trigger = State(initialValue: item?.trigger ?? "")
        _isTemplate = State(initialValue: item?.isTemplate ?? true)
        _board = State(initialValue: item.flatMap { pinboards.boardID(containing: $0.id) } ?? board ?? pinboards.boards.first?.id ?? UUID())
    }

    private var inHistory: Bool { history != nil }
    private var editsText: Bool { item.map { [.text, .link, .color].contains($0.kind) } ?? true }
    private var cleanTrigger: String { trigger.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var problem: String? { !inHistory && editsText && !cleanTrigger.isEmpty ? pinboards.triggerProblem(cleanTrigger, for: item?.id) : nil }
    private var canSave: Bool { problem == nil && (!editsText || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name, prompt: Text("Optional"))
            } footer: {
                Text("Shown on the card, in place of the app's name.").foregroundStyle(.secondary)
            }

            if editsText && inHistory {
                Section {
                    SnippetTextEditor(text: $text)
                        .frame(minHeight: 150)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
                } header: {
                    Text("Text")
                } footer: {
                    Text(item == nil ? "It is added to the history, ready to paste." : "Changing the text drops its formatting. The copy stays where it is in the history.")
                        .foregroundStyle(.secondary)
                }
            } else if editsText {
                Section {
                    SnippetTextEditor(text: $text)
                        .frame(minHeight: 150)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
                } header: {
                    Text("Text")
                }

                Section {
                    TextField("Abbreviation", text: $trigger, prompt: Text(";sig"))
                    if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
                } header: {
                    Text("Type it anywhere to put this text there")
                } footer: {
                    Text("Start it with a mark such as ; or : so it can't turn up in a word. Leave it empty to paste this snippet from the tray only.")
                        .foregroundStyle(.secondary)
                }

                Section {
                    Toggle("Fill in placeholders when it is used", isOn: $isTemplate)
                } footer: {
                    Text(Placeholders.help).foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Text("Pictures and files can be named. Their content can't be edited.").foregroundStyle(.secondary)
                }
            }

            if !inHistory {
                Section {
                    Picker("Pinboard", selection: $board) {
                        ForEach(pinboards.boards) { board in
                            Label { Text(board.name) } icon: { Image(nsImage: colorDot(board.color.color)) }.tag(board.id)
                        }
                    }
                }
            }

            HStack {
                if let failure { Text(failure).font(.callout).foregroundStyle(.red) }
                Spacer()
                Button("Cancel") { finish(.cancelled) }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
    }

    /// Saves, unless the item or the pinboard was deleted while this window was open: then it says so and keeps the text.
    private func save() {
        if let history {
            if let item {
                guard history.items.contains(where: { $0.id == item.id }) else { return failure = "This item was deleted in the meantime." }
                history.update(item.id, name: name, text: editsText ? text : nil)
            } else {
                var written = ClipItem.text(text, appName: "Written by you")
                written.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name.trimmingCharacters(in: .whitespacesAndNewlines)
                history.add(written)
            }
            return finish(.savedInHistory)
        }
        if let item {
            guard pinboards.owns(item.id) else { return failure = "This item was deleted in the meantime." }
            if pinboards.boardID(containing: item.id) != board, !pinboards.move(item.id, to: board) { return lostBoard() }
            pinboards.update(item.id, name: name, text: editsText ? text : nil, trigger: editsText ? cleanTrigger : nil, isTemplate: editsText ? isTemplate : nil)
        } else if pinboards.addSnippet(text: text, name: name, trigger: cleanTrigger, isTemplate: isTemplate, to: board) == nil {
            return lostBoard()
        }
        finish(.savedOnPinboard(board))
    }

    private func lostBoard() {
        failure = "That pinboard was deleted. Choose another."
        if let first = pinboards.boards.first { board = first.id }
    }
}

/// Keeps the editor's window: one at a time.
final class ItemEditor {
    private var window: NSWindow?
    private var closing: NSObjectProtocol?

    /// The editor's window, as tall as its form needs but never taller than the screen. A window made around a SwiftUI view does
    /// not take the view's height by itself: without this it comes out as a bare title bar.
    static func makeWindow(for view: ItemEditorView, title: String) -> NSWindow {
        let host = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: host)
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.applySharingPreference()
        let room = (NSScreen.main?.visibleFrame.height ?? 800) - 90
        window.setContentSize(NSSize(width: 480, height: min(host.view.fittingSize.height, room)))
        window.center()
        return window
    }

    /// Whether what is opened lives in the history (so only its name and text are edited): a copy that is not pinned, or a new text
    /// item (no pinboard given).
    static func editsHistory(item: ClipItem?, board: UUID?, pinboards: PinboardStore) -> Bool {
        board == nil && !(item.map { pinboards.owns($0.id) } ?? false)
    }

    /// The setting for keeping windows out of screen sharing changed: the editor, if open, follows.
    func applySharingPreference() { window?.applySharingPreference() }

    /// Opens the editor; `done` is called once, when it closes, with how it ended. What is not pinned (and is not for a pinboard)
    /// lives in the history: that is edited with only its name and text.
    func open(item: ClipItem?, board: UUID?, pinboards: PinboardStore, history: ClipStore, done: @escaping (EditorResult) -> Void) {
        if let old = window { // one at a time: the old one is cancelled
            window = nil
            old.close()
        }
        var finished = false
        let finish: (EditorResult) -> Void = { [weak self] saved in
            guard !finished else { return }
            finished = true
            if let closing = self?.closing { NotificationCenter.default.removeObserver(closing) }
            let window = self?.window
            self?.window = nil
            window?.close()
            // The app that was in front gets the keyboard back, unless another editor has just taken this one's place, or Settings
            // (which can open the editor too) is still open and should stay in front.
            DispatchQueue.main.async { [weak self] in
                let anotherWindowOpen = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
                if self?.window == nil, !anotherWindowOpen { NSApp.deactivate() }
            }
            done(saved)
        }
        let inHistory = Self.editsHistory(item: item, board: board, pinboards: pinboards)
        let view = ItemEditorView(item: item, board: board, pinboards: pinboards, history: inHistory ? history : nil, finish: finish)
        let window = Self.makeWindow(for: view, title: item != nil ? "Edit" : inHistory ? "New Text Item" : "New Snippet")
        self.window = window
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in finish(.cancelled) } // the red button: cancelled
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
