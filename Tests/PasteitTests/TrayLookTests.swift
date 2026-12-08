import AppKit
import Testing
@testable import Pasteit

// The tray's looks: Classic follows the Mac, Dusk is always dark with its own veil and colours.

@Test func classicFollowsTheMacAndDuskIsAlwaysDarkPurple() {
    #expect(TrayLook.classic.appearance == nil)
    #expect(TrayLook.classic.veil == nil)
    #expect(TrayLook.dusk.appearance?.name == .darkAqua)
    let veil = TrayLook.dusk.veil ?? []
    #expect(veil.count >= 2)
    for look in TrayLook.allCases {
        #expect(!look.title.isEmpty)
        #expect(!look.note.isEmpty)
    }
}

@Test func anUnknownSavedLookIsClassic() {
    let saved = UserDefaults.standard.string(forKey: Prefs.trayLookKey)
    defer { UserDefaults.standard.set(saved, forKey: Prefs.trayLookKey) }
    UserDefaults.standard.set("neon", forKey: Prefs.trayLookKey)
    #expect(Prefs.trayLook == .classic)
    UserDefaults.standard.set("dusk", forKey: Prefs.trayLookKey)
    #expect(Prefs.trayLook == .dusk)
}
