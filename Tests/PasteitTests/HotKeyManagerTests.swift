import Carbon.HIToolbox
import Testing
@testable import Pasteit

/// macOS's side of the shortcut, made up: keys other apps hold, and the keys Pasteit holds.
private final class FakeKeys {
    var heldByOthers: Set<KeyCombo> = []
    var heldByClip: [UInt32: KeyCombo] = [:]
    private var next: UInt32 = 0

    func claim(_ combo: KeyCombo, _ action: @escaping () -> Void) -> (id: UInt32?, status: OSStatus) {
        // Exclusive, as Pasteit asks: a key already held, even by Pasteit itself, is refused.
        if heldByOthers.contains(combo) || heldByClip.values.contains(combo) { return (nil, hotKeyTaken) }
        next += 1
        heldByClip[next] = combo
        return (next, noErr)
    }

    func release(_ id: UInt32) { heldByClip[id] = nil }

    func manager() -> HotKeyManager { HotKeyManager(action: {}, claim: { self.claim($0, $1) }, release: { self.release($0) }) }
}

private let first = KeyCombo(key: kVK_ANSI_V, modifiers: controlKey | optionKey)
private let second = KeyCombo(key: kVK_ANSI_B, modifiers: controlKey | optionKey)

@Test @MainActor func theShortcutIsClaimedAtLaunch() {
    let keys = FakeKeys()
    let manager = keys.manager()
    let why = manager.use(first)
    #expect(why == nil)
    #expect(manager.held == first)
    #expect(manager.problem == nil)
}

@Test @MainActor func aShortcutAnotherAppHoldsSaysWhyAndIsRememberedAsWanted() {
    let keys = FakeKeys()
    keys.heldByOthers = [first]
    let manager = keys.manager()
    let why = manager.use(first)
    #expect(why != nil)
    #expect(manager.held == nil)
    #expect(manager.wanted == first)
    #expect(manager.problem?.contains("another app") == true)
}

@Test @MainActor func switchingToAFreeKeyLetsGoOfTheOldOne() {
    let keys = FakeKeys()
    let manager = keys.manager()
    manager.use(first)
    let why = manager.use(second)
    #expect(why == nil)
    #expect(manager.held == second)
    #expect(Array(keys.heldByClip.values) == [second])
}

@Test @MainActor func switchingToATakenKeyLeavesTheOldOneInUse() {
    let keys = FakeKeys()
    keys.heldByOthers = [second]
    let manager = keys.manager()
    manager.use(first)
    let why = manager.use(second)
    #expect(why != nil)
    #expect(manager.held == first)
    #expect(manager.wanted == first)
    #expect(manager.problem == nil)
    #expect(Array(keys.heldByClip.values) == [first])
}

@Test @MainActor func theSameKeyAgainChangesNothing() {
    let keys = FakeKeys()
    let manager = keys.manager()
    manager.use(first)
    let why = manager.use(first)
    #expect(why == nil)
    #expect(keys.heldByClip.count == 1)
}

@Test @MainActor func suspendingLetsGoOfTheKeyAndResumingTakesItBack() {
    let keys = FakeKeys()
    let manager = keys.manager()
    manager.use(first)
    manager.suspend()
    #expect(manager.suspended)
    #expect(keys.heldByClip.isEmpty) // the key can be typed in Settings meanwhile
    manager.resume()
    #expect(!manager.suspended)
    #expect(manager.held == first)
}

@Test @MainActor func resumingToAKeyThatWasTakenInTheMeantimeSaysSo() {
    let keys = FakeKeys()
    let manager = keys.manager()
    manager.use(first)
    manager.suspend()
    keys.heldByOthers = [first]
    manager.resume()
    #expect(manager.held == nil)
    #expect(manager.problem != nil)
}
