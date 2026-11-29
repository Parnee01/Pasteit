import AppKit
import Foundation
import Testing
@testable import Pasteit

@Test func aColourIsReadInEveryWrittenForm() throws {
    let blue = ColorValue(red: 34, green: 139, blue: 230)
    #expect(ColorValue("#228BE6") == blue)
    #expect(ColorValue("#228be6") == blue)
    #expect(ColorValue(" rgb(34, 139, 230) ") == blue)
    #expect(ColorValue("rgb(34 139 230)") == blue)
    #expect(ColorValue("rgba(34, 139, 230, 0.5)") == blue) // transparency is not kept
    #expect(ColorValue("#fff") == ColorValue(red: 255, green: 255, blue: 255))
    #expect(ColorValue("#0f8") == ColorValue(red: 0, green: 255, blue: 136))
    let fromHSL = try #require(ColorValue("hsl(208, 80%, 52%)"))
    #expect(abs(fromHSL.red - 34) <= 2 && abs(fromHSL.green - 139) <= 2 && abs(fromHSL.blue - 230) <= 2) // rounding in the percentages
    #expect(ColorValue("hsl(0deg 100% 50%)") == ColorValue(red: 255, green: 0, blue: 0))
    #expect(ColorValue("rgb(34 139 230 / 50%)") == blue) // the modern spacing with a transparency
    #expect(ColorValue("RGB(34,139,230)") == blue)
}

@Test func thingsThatAreNotOneColourAreNotColours() {
    for text in ["", "#12", "#12345", "#gggggg", "rgb(300, 0, 0)", "rgb(1, 2)", "hsl(400, 10%, 10%)", "hsl(10, 120%, 10%)", "red",
                 "color: #fff", "#fff #000", "Color(red: 0.1, green: 0.2, blue: 0.3)",
                 "#+ABCDE", "#-12345", "#12 345", // not hex digits
                 "rgb(1,2 3)", "rgb(1 2,3)", "hsl(10, 20% 30%)", // mixed separators
                 "rgb(1,\n2,\n3)", "rgb(1, 2, 3)\nrgb(4, 5, 6)"] { // more than one line
        #expect(ColorValue(text) == nil, "\(text)")
    }
}

@Test func aColourIsWrittenInEachForm() {
    let blue = ColorValue(red: 34, green: 139, blue: 230)
    #expect(blue.string(.hex) == "#228BE6")
    #expect(blue.string(.rgb) == "rgb(34, 139, 230)")
    #expect(blue.string(.hsl) == "hsl(208, 80%, 52%)")
    #expect(blue.string(.swiftUI) == "Color(red: 0.133, green: 0.545, blue: 0.902)")
    let red = ColorValue(red: 255, green: 0, blue: 0)
    #expect(red.string(.hsl) == "hsl(0, 100%, 50%)")
    let grey = ColorValue(red: 128, green: 128, blue: 128)
    #expect(grey.string(.hsl) == "hsl(0, 0%, 50%)")
    #expect(ColorValue.Format.allCases.count == 4)
}

@Test func everyFormReadsBackAsTheSameColourWithinRounding() throws {
    for color in [ColorValue(red: 0, green: 0, blue: 0), ColorValue(red: 255, green: 255, blue: 255), ColorValue(red: 200, green: 30, blue: 90),
                  ColorValue(red: 12, green: 180, blue: 240)] {
        #expect(ColorValue(color.string(.hex)) == color)
        #expect(ColorValue(color.string(.rgb)) == color)
        let viaHSL = try #require(ColorValue(color.string(.hsl)))
        #expect(abs(viaHSL.red - color.red) <= 3 && abs(viaHSL.green - color.green) <= 3 && abs(viaHSL.blue - color.blue) <= 3)
    }
}

@Test func lighterDarkerAndOppositeMoveTheColourTheWayTheyShould() {
    let blue = ColorValue(red: 34, green: 139, blue: 230)
    #expect(blue.lighter().hsl.lightness > blue.hsl.lightness)
    #expect(blue.darker().hsl.lightness < blue.hsl.lightness)
    #expect(abs(blue.lighter().hsl.hue - blue.hsl.hue) < 2) // the same colour, only lighter
    #expect(ColorValue(red: 255, green: 0, blue: 0).complementary == ColorValue(red: 0, green: 255, blue: 255))
    #expect(ColorValue(red: 255, green: 255, blue: 255).lighter() == ColorValue(red: 255, green: 255, blue: 255)) // stops at white
    #expect(ColorValue(red: 0, green: 0, blue: 0).darker() == ColorValue(red: 0, green: 0, blue: 0))
}

@Test func textThatIsAColourIsTakenForOneInAnyWrittenForm() {
    #expect(ClipItem.kind(ofText: "#FF8800") == .color)
    #expect(ClipItem.kind(ofText: "rgb(255, 136, 0)") == .color)
    #expect(ClipItem.kind(ofText: "hsl(32, 100%, 50%)") == .color)
    #expect(ClipItem.kind(ofText: "rgb(255, 136, 0) is orange") == .text)
}

@Test @MainActor func aColourCardOffersOtherFormsAndAdjustmentsAndTheChoiceIsCopiedAndKept() throws {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("#228BE6"))
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    controller.prepare()
    var copied: [String] = []
    controller.copy = { copied.append($0.text ?? "") }
    let menu = try #require(controller.currentView.cards.menuFor(0))
    let copyAs = try #require(menu.items.first { $0.title == "Copy Colour as" }?.submenu)
    #expect(copyAs.items.map(\.title) == ["Hex   #228BE6", "RGB   rgb(34, 139, 230)", "HSL   hsl(208, 80%, 52%)",
                                          "SwiftUI   Color(red: 0.133, green: 0.545, blue: 0.902)"])
    (copyAs.items[1].target as? MenuAction)?.fire()
    #expect(copied == ["rgb(34, 139, 230)"])
    #expect(store.items.first?.text == "rgb(34, 139, 230)") // kept in the history too, as a colour
    #expect(store.items.first?.kind == .color)
    let adjust = try #require(menu.items.first { $0.title == "Adjust Colour" }?.submenu)
    #expect(adjust.items.map { $0.title.components(separatedBy: "   ")[0] } == ["Lighter", "Darker", "Opposite"])
    (adjust.items[2].target as? MenuAction)?.fire()
    #expect(copied.last == ColorValue(red: 34, green: 139, blue: 230).complementary.hex)
}

@Test @MainActor func aTextCardHasNoColourMenu() throws {
    _ = NSApplication.shared
    let store = ClipStore(folder: scratchFolder())
    store.add(.text("not a colour"))
    let controller = PasteController(store: store, pinboards: PinboardStore(folder: scratchFolder()))
    controller.prepare()
    let menu = try #require(controller.currentView.cards.menuFor(0))
    #expect(!menu.items.contains { $0.title == "Copy Colour as" || $0.title == "Adjust Colour" })
}
