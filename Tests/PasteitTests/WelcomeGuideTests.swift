import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Pasteit

// MARK: The steps

@Test func theGuideHasItsEightStepsInOrder() {
    let titles = WelcomeStep.allCases.map(\.title)
    let expected = ["Welcome to Pasteit", "Let Pasteit read your copies", "Open your clipboard", "Let Pasteit paste for you",
                    "Pinboards and snippets", "Copy text from the screen", "Where things are", "You’re set"]
    #expect(titles == expected)
}

@Test func nextAndBackWalkTheStepsAndStopAtTheEnds() {
    #expect(WelcomeStep.welcome.previous == nil) // no Back on the first step
    #expect(WelcomeStep.welcome.next == .reading)
    #expect(WelcomeStep.done.next == nil) // Done closes the guide
    #expect(WelcomeStep.done.previous == .places)
    var walked: [WelcomeStep] = []
    var step: WelcomeStep? = .welcome
    while let each = step {
        walked.append(each)
        step = each.next
    }
    #expect(walked == WelcomeStep.allCases)
}

@Test func onlyThePermissionStepsShowALiveStatusAndOnlyScreenTextIsOptional() {
    let withStatus = WelcomeStep.allCases.filter(\.showsStatus)
    #expect(withStatus == [.reading, .pasting, .pinboards, .screenText])
    let optional = WelcomeStep.allCases.filter(\.isOptional)
    #expect(optional == [.screenText])
}

@Test func everySymbolTheGuideAndTheHelpDrawExists() {
    let entries = HowTo.help(tray: Prefs.defaultHotKey, capture: Prefs.defaultCaptureHotKey, stack: Prefs.defaultStackHotKey, layout: .shelf)
        + HowTo.trayKeys(tray: Prefs.defaultHotKey, layout: .shelf) + HowTo.inTray
    let names = WelcomeStep.allCases.map(\.symbol) + entries.map(\.symbol)
    for name in names { #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)") }
}

// MARK: When it opens

/// UserDefaults of its own: the test binary shares the app's bundle ID, so the standard ones would be the user's settings.
private func scratchDefaults() -> (UserDefaults, String) {
    let name = "pasteit-test-" + UUID().uuidString
    return (UserDefaults(suiteName: name)!, name)
}

@Test func theGuideOpensByItselfOnlyOnTheFirstLaunch() {
    let (defaults, name) = scratchDefaults()
    defer { defaults.removePersistentDomain(forName: name) }
    #expect(Prefs.welcomeAtLaunch(defaults))
    #expect(defaults.bool(forKey: Prefs.welcomedKey))
    #expect(!Prefs.welcomeAtLaunch(defaults)) // the second launch
    #expect(!Prefs.welcomeAtLaunch(defaults))
}

@Test func someoneWhoUsedPasteitBeforeTheGuideExistedSeesItOnce() {
    let (defaults, name) = scratchDefaults()
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(true, forKey: "didFirstRun") // what earlier versions saved
    #expect(Prefs.welcomeAtLaunch(defaults))
    #expect(!Prefs.welcomeAtLaunch(defaults))
}

@Test @MainActor func theGuideOpensAgainFromTheMenuAfterTheFirstLaunch() {
    let (defaults, name) = scratchDefaults()
    defer { defaults.removePersistentDomain(forName: name) }
    _ = Prefs.welcomeAtLaunch(defaults)
    var looked = 0
    let status = WelcomeStatus(reading: .asks, pasting: false, snippetsOn: true, snippets: .off, screen: false)
    let actions = WelcomeGuideActions(status: {
        looked += 1
        return status
    }, askSnippets: {}, close: {})
    _ = WelcomeGuideView(actions: actions) // what the menu item and Settings' button open, whatever the flag says
    #expect(looked == 1) // it starts from the permissions as they are
    #expect(!Prefs.welcomeAtLaunch(defaults)) // and opening it does not make it open by itself again
    let menu = HowTo.menu(tray: Prefs.defaultHotKey, capture: Prefs.defaultCaptureHotKey, pause: Prefs.defaultPauseHotKey, stack: Prefs.defaultStackHotKey)
    #expect(menu.contains { $0.title == MenuTitle.welcomeGuide })
}

@Test func theOnlineGuideIsTheProjectsGitHubPage() {
    #expect(Pasteit.guideURL.absoluteString == "https://github.com/Parnee01/Pasteit#readme")
    #expect(Pasteit.guideURL.scheme == "https")
}

// MARK: The keys named

@Test func theArrowsNamedAreTheOnesThatMoveTheSelectionInEachLayout() {
    #expect(TrayLayout.shelf.arrowKeys == "←→")
    #expect(TrayLayout.grid.arrowKeys == "←→↑↓")
    #expect(TrayLayout.side.arrowKeys == "↑↓")
    #expect(TrayLayout.list.arrowKeys == "↑↓")
    #expect(TrayLayout.compact.arrowKeys == "↑↓")
}

@Test @MainActor func theHelpListShowsTheShortcutsInUse() {
    let tray = KeyCombo(key: kVK_ANSI_B, modifiers: cmdKey | shiftKey) // as if changed in Settings
    let capture = KeyCombo(key: kVK_ANSI_X, modifiers: controlKey | optionKey)
    let help = HowTo.help(tray: tray, capture: capture, stack: Prefs.defaultStackHotKey, layout: .grid)
    let titles = help.map(\.title)
    #expect(titles == ["Open the clipboard", "Choose a copy and paste it", "Paste as plain text", "Search: start typing in the clipboard",
                       "Pin a copy to a pinboard", "Type a snippet's abbreviation in any app", "Start or end a Paste Stack",
                       "Paste as… (changed first)", "Copy text from the screen"])
    let keys = Dictionary(uniqueKeysWithValues: help.map { ($0.title, $0.keys) })
    #expect(keys["Open the clipboard"] == [tray.label])
    #expect(keys["Copy text from the screen"] == [capture.label])
    #expect(keys["Start or end a Paste Stack"] == [Prefs.defaultStackHotKey.label])
    #expect(keys["Choose a copy and paste it"] == ["←→↑↓", "↩"]) // the grid's arrows
    #expect(keys["Search: start typing in the clipboard"] == []) // no key: you just type
}

@Test @MainActor func everyKeyTheGuideAndTheHelpNameIsARealOne() {
    let trayHints = HintsView.historyHints.map(\.keys) // the keys the open clipboard itself shows and handles
    let shortcuts = ShortcutSlot.allCases.map(\.defaultCombo.label)
    let real = Set(trayHints + shortcuts + [TrayLayout.shelf.arrowKeys])
    let entries = HowTo.help(tray: Prefs.defaultHotKey, capture: Prefs.defaultCaptureHotKey, stack: Prefs.defaultStackHotKey, layout: .shelf)
        + HowTo.trayKeys(tray: Prefs.defaultHotKey, layout: .shelf) + HowTo.inTray
    for entry in entries {
        for key in entry.keys { #expect(real.contains(key), "\(entry.title): \(key)") }
    }
}

@Test @MainActor func whereThingsAreNamesTheMenusItemsWithTheirKeys() {
    let pause = KeyCombo(key: kVK_ANSI_P, modifiers: cmdKey | optionKey)
    let menu = HowTo.menu(tray: Prefs.defaultHotKey, capture: Prefs.defaultCaptureHotKey, pause: pause, stack: Prefs.defaultStackHotKey)
    let titles = menu.map(\.title)
    #expect(titles == [MenuTitle.showClipboard, MenuTitle.copyText, MenuTitle.pause, MenuTitle.startStack, MenuTitle.settings, MenuTitle.welcomeGuide])
    let keys = menu.map(\.keys)
    #expect(keys == [[Prefs.defaultHotKey.label], [Prefs.defaultCaptureHotKey.label], [pause.label], [Prefs.defaultStackHotKey.label], ["⌘,"], []])
}
