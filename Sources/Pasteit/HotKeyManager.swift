import Carbon.HIToolbox
import Foundation

/// Pasteit's one global shortcut. A new key is claimed before the old one is let go, so a key another app holds leaves the
/// shortcut as it was. It can also step aside while Settings waits for a key to be typed (that key would otherwise be
/// caught here) and take its key back afterwards.
final class HotKeyManager {
    typealias Claim = (KeyCombo, @escaping () -> Void) -> (id: UInt32?, status: OSStatus)

    private let action: () -> Void
    private let claim: Claim
    private let release: (UInt32) -> Void
    private var id: UInt32?

    private(set) var wanted: KeyCombo? // the key that should be in use
    private(set) var held: KeyCombo? // the key macOS has given Pasteit, if it has
    private(set) var suspended = false
    private(set) var problem: String? // why `wanted` isn't held, when it isn't

    init(action: @escaping () -> Void, claim: @escaping Claim = { claimHotKey($0, $1) }, release: @escaping (UInt32) -> Void = unregisterHotKey) {
        self.action = action
        self.claim = claim
        self.release = release
    }

    /// Switches to `combo`. Nil if it worked; otherwise why not, with the key that was in use still in use.
    @discardableResult
    func use(_ combo: KeyCombo) -> String? {
        suspended = false
        if id != nil, held == combo {
            wanted = combo
            problem = nil
            return nil
        }
        let claimed = claim(combo, action)
        guard let new = claimed.id else {
            let why = Self.reason(for: combo, status: claimed.status)
            if id == nil { // nothing is in use: remember what was asked for, and why it can't work
                wanted = combo
                problem = why
            }
            return why
        }
        if let old = id { release(old) }
        id = new
        held = combo
        wanted = combo
        problem = nil
        return nil
    }

    /// Lets go of the key for a while.
    func suspend() {
        if let id { release(id) }
        id = nil
        held = nil
        suspended = true
    }

    /// Takes the key back after `suspend`.
    func resume() {
        suspended = false
        if id == nil, let wanted { use(wanted) }
    }

    static func reason(for combo: KeyCombo, status: OSStatus) -> String {
        status == hotKeyTaken ? "\(combo.label) is used by another app. Choose another key in Settings."
                              : "macOS refused \(combo.label). Choose another key in Settings."
    }
}
