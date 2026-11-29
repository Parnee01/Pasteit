import AppKit

/// Decides when Pasteit listens to the keyboard for abbreviations: only while the setting is on and some snippet has one, and
/// macOS allows it (Input Monitoring to listen, Accessibility to type for you). Otherwise nothing listens at all.
final class SnippetService {
    enum State: Equatable {
        case off // the setting is off, or no snippet has an abbreviation: no keyboard listening
        case listening
        case needsInputMonitoring
        case needsAccessibility
    }

    private(set) var state: State = .off
    private let stream: KeyStream
    let expander: SnippetExpander

    var isEnabled: () -> Bool = { true }
    var snippets: () -> [ClipItem] = { [] }
    var hasAccessibility: () -> Bool = { Paster.isAllowed() }
    var askAccessibility: () -> Void = { _ = Paster.isAllowed(prompt: true) }
    var hasInputMonitoring: () -> Bool = { KeyListener.hasPermission }
    var askInputMonitoring: () -> Void = { KeyListener.requestPermission() }

    private var observers: [NSObjectProtocol] = []

    init(stream: KeyStream, expander: SnippetExpander) {
        self.stream = stream
        self.expander = expander
        stream.onKey = { [weak expander] key in expander?.handle(key) }
        // Typing in one app and then in another is not one run of keys: a switch of app or desktop, by a swipe, a hot corner or a
        // dialog taking focus (none of which is a key or a click), forgets what was typed.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak expander] _ in expander?.reset() })
        }
    }

    deinit { observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver) }

    /// Looks again at what is wanted and allowed, and starts or stops listening. With `prompt` (the user just saved an
    /// abbreviation, or turned snippets on) macOS is asked for what is missing, with its own explanation.
    func refresh(prompt: Bool = false) {
        let list = snippets()
        expander.snippets = list
        guard isEnabled(), !list.isEmpty else { return settle(.off) }
        guard hasAccessibility() else {
            if prompt { askAccessibility() }
            return settle(.needsAccessibility)
        }
        guard hasInputMonitoring() else {
            if prompt { askInputMonitoring() }
            return settle(.needsInputMonitoring)
        }
        settle(stream.isRunning || stream.start() ? .listening : .needsInputMonitoring)
    }

    /// What typed snippets still need from macOS even before any snippet has an abbreviation (the welcome guide comes first):
    /// the state, or, while it is off only for want of an abbreviation, the permission that is missing. Call `refresh` first.
    var readiness: State {
        guard state == .off, isEnabled() else { return state }
        if !hasAccessibility() { return .needsAccessibility }
        if !hasInputMonitoring() { return .needsInputMonitoring }
        return .off
    }

    /// Asks macOS, with its own question, for the permission `readiness` says is missing.
    func askForMissing() {
        switch readiness {
        case .needsAccessibility: askAccessibility()
        case .needsInputMonitoring: askInputMonitoring()
        case .off, .listening: break
        }
    }

    private func settle(_ next: State) {
        if next != .listening {
            stream.stop()
            expander.reset() // nothing typed is kept once listening stops
        }
        state = next
    }
}
