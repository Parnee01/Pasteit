import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Pasteit

@Test func ageIsAWordOrTwo() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
    let now = try #require(ISO8601DateFormatter().date(from: "2026-11-20T15:00:00Z")) // a Friday
    func label(_ secondsAgo: TimeInterval) -> String { Age.label(for: now.addingTimeInterval(-secondsAgo), now: now, calendar: calendar) }
    #expect(label(10) == "now")
    #expect(label(5 * 60) == "5m")
    #expect(label(2 * 3600) == "2h")
    #expect(label(20 * 3600) == "Yesterday") // 19:00 the day before
    #expect(label(3 * 86400) == "Tue")
    #expect(label(8 * 86400) == "12 Nov")
    #expect(label(400 * 86400) == "16 Oct 2025")
}

@Test func coloursBecomeScreenColoursAndTellHowBrightTheyLook() throws {
    let orange = try #require(ColorValue("#FF8800")).nsColor
    #expect(orange.redComponent == 1)
    #expect(abs(orange.greenComponent - 0.5333) < 0.001)
    let white = try #require(ColorValue("#FFFFFF")).nsColor
    let black = try #require(ColorValue("#000000")).nsColor
    #expect(white.brightness709 > 0.9)
    #expect(black.brightness709 < 0.1)
}

@Test func menuLinesNameWhatWasCopied() {
    #expect(ClipItem.text("first line\nsecond line").title == "first line")
    #expect(ClipItem.files(["/tmp/a.txt", "/tmp/b.pdf"]).title == "a.txt, b.pdf")
    var picture = ClipItem.image(Data([1]))
    picture.imageSize = CGSize(width: 1280, height: 800)
    #expect(picture.title == "Picture 1280 × 800")
}

@MainActor private func textViews(in view: NSView) -> [NSTextView] {
    (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap { textViews(in: $0) }
}

@Test @MainActor func theSnippetTextBoxTypesExactlyWhatIsTyped() throws {
    _ = NSApplication.shared
    let pinboards = PinboardStore(folder: scratchFolder())
    pinboards.addBoard(named: "A")
    let host = NSHostingView(rootView: ItemEditorView(item: nil, board: nil, pinboards: pinboards, finish: { _ in }))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 700), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView = host
    host.frame = NSRect(x: 0, y: 0, width: 480, height: 700)
    host.layoutSubtreeIfNeeded()
    let boxes = textViews(in: host)
    let box = try #require(boxes.first)
    #expect(boxes.count == 1)
    #expect(!box.isAutomaticQuoteSubstitutionEnabled) // "…" stays straight in code
    #expect(!box.isAutomaticDashSubstitutionEnabled) // -- stays two hyphens
    #expect(!box.isAutomaticTextReplacementEnabled)
    #expect(!box.isRichText)
}

@Test @MainActor func theEditorWindowIsAsTallAsItsFormNotABareTitleBar() throws {
    _ = NSApplication.shared
    let pinboards = PinboardStore(folder: scratchFolder())
    pinboards.addBoard(named: "A")
    let window = ItemEditor.makeWindow(for: ItemEditorView(item: nil, board: nil, pinboards: pinboards, finish: { _ in }), title: "New Snippet")
    let content = try #require(window.contentView)
    #expect(content.frame.height > 300) // it was 0: only the title bar showed
    #expect(content.frame.width == 480)
    #expect(window.title == "New Snippet")
}

@Test @MainActor func panelsCanAskMacOSToStayOutOfScreenSharing() {
    _ = NSApplication.shared
    let panel = PastePanel()
    #expect(panel.sharingType == .readOnly) // as they are by default
    panel.setHiddenFromSharing(true)
    #expect(panel.sharingType == .none)
    panel.setHiddenFromSharing(false)
    #expect(panel.sharingType == .readOnly)
}

@Test func theRetentionChoicesAreForeverThenDaysAndTheyHaveNames() {
    #expect(Prefs.retentionChoices.first == 0)
    #expect(Prefs.retentionChoices == Prefs.retentionChoices.sorted())
    for days in Prefs.retentionChoices { #expect(!SettingsView.retentionName(days).isEmpty) }
    #expect(SettingsView.retentionName(0) == "For ever")
}

@Test @MainActor func textOnAPanelAlwaysContrastsWithTheVeilUnderItInLightAndDarkMode() throws {
    for name in [NSAppearance.Name.aqua, .darkAqua] {
        let appearance = try #require(NSAppearance(named: name))
        var difference: CGFloat = 0
        appearance.performAsCurrentDrawingAppearance {
            difference = abs(NSColor.labelColor.brightness709 - NSColor.windowBackgroundColor.brightness709)
        }
        #expect(difference > 0.6, "\(name.rawValue): text and veil must be far apart in brightness")
    }
}

@Test @MainActor func aPanelsGlassHasTheVeilAboveItAndTheVeilFollowsTheAppearance() throws {
    _ = NSApplication.shared
    let background = makeGlass(cornerRadius: 22, veil: 0.82)
    #expect(background.subviews.count == 2)
    #expect(background.subviews.first === background.base) // the glass at the bottom
    #expect(background.subviews.last === background.veil) // the veil over it, under whatever is drawn on the panel
    #expect(background.veil.hitTest(NSPoint(x: 5, y: 5)) == nil) // never takes a click

    func centre(of appearanceName: NSAppearance.Name) throws -> NSColor {
        let veil = background.veil
        veil.frame = NSRect(x: 0, y: 0, width: 60, height: 40)
        veil.appearance = NSAppearance(named: appearanceName)
        let rep = try #require(veil.bitmapImageRepForCachingDisplay(in: veil.bounds))
        veil.cacheDisplay(in: veil.bounds, to: rep)
        return try #require(rep.colorAt(x: 30, y: 20)?.usingColorSpace(.sRGB))
    }
    let dark = try centre(of: .darkAqua), light = try centre(of: .aqua)
    #expect(dark.alphaComponent > 0.7) // a strong veil for a small note
    #expect(dark.brightness709 < 0.3) // dark mode: a dark veil, so the white text is read against it
    #expect(light.brightness709 > 0.8) // light mode: a light one, for dark text
}

@Test func theMenuBarIconIsASymbolThisMacHas() throws {
    let image = try #require(NSImage(systemSymbolName: AppDelegate.menuBarSymbol, accessibilityDescription: "Pasteit"))
    #expect(image.size.width > 0 && image.size.height > 0)
}

@Test @MainActor func theTrayTellsMacOSItsRoundedCornersSoItsOutlineAndShadowFollowThem() throws {
    // A window that can take the keyboard otherwise gets its outline and shadow around a nearly square shape.
    let panel = PastePanel()
    #expect(panel.canBecomeKey)
    let selector = NSSelectorFromString("_cornerMask")
    #expect(panel.responds(to: selector))
    let mask = try #require(panel.perform(selector)?.takeUnretainedValue() as? NSImage)
    let radius = PasteView.cornerRadius
    #expect(mask.capInsets.top == radius)
    #expect(mask.capInsets.left == radius)
    #expect(mask.resizingMode == .stretch)
    #expect(mask.size.width == 2 * radius + 1)
    // The corner is cut away and the middle is solid.
    let tiff = try #require(mask.tiffRepresentation)
    let rep = try #require(NSBitmapImageRep(data: tiff))
    let corner = try #require(rep.colorAt(x: 0, y: 0)).alphaComponent
    let middle = try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)).alphaComponent
    #expect(corner < 0.05)
    #expect(middle > 0.95)
}
