import AppKit
import Foundation
import Testing
@testable import Pasteit

private func symbols(_ caps: [Keycap]) -> [String] { caps.compactMap { if case .symbol(let name, _) = $0 { name } else { nil } } }
private func words(_ caps: [Keycap]) -> [String] { caps.compactMap { if case .text(let text) = $0 { text } else { nil } } }

@Test func eachKeyOfAShortcutGetsACapOfItsOwn() {
    #expect(Keycap.caps(for: "⌘C") == [.symbol(name: "command", fallback: "⌘"), .text("C")])
    #expect(Keycap.caps(for: "⇧⌘C").count == 3)
    #expect(symbols(Keycap.caps(for: "⇧⌘C")) == ["shift", "command"])
    #expect(words(Keycap.caps(for: "⇧⌘C")) == ["C"])
    #expect(symbols(Keycap.caps(for: "⌥⌘←→")) == ["option", "command", "arrow.left", "arrow.right"])
    #expect(symbols(Keycap.caps(for: "⇧↩")) == ["shift", "return"])
    #expect(symbols(Keycap.caps(for: "⌘⌫")) == ["command", "delete.left"])
    #expect(Keycap.caps(for: "↩") == [.symbol(name: "return", fallback: "↩")])
    #expect(Keycap.caps(for: "esc") == [.text("esc")]) // a word keeps its case and stays one cap
    #expect(Keycap.caps(for: "space") == [.text("space")])
    #expect(Keycap.caps(for: "⌘1–9") == [.symbol(name: "command", fallback: "⌘"), .text("1–9")]) // a range is one cap
    #expect(Keycap.caps(for: "⌘j") == [.symbol(name: "command", fallback: "⌘"), .text("J")]) // letters are capitals, as on a keyboard
}

@Test func everyShortcutShownInTheTrayDrawsOnlyRealKeys() {
    let all = HintsView.historyHints + HintsView.pinboardHints + HintsView.markedHints + HintsView.searchHints
    for hint in all {
        let caps = Keycap.caps(for: hint.keys)
        #expect(!caps.isEmpty, "\(hint.keys)")
        for name in symbols(caps) { #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name) is an SF Symbol on this macOS") }
        for word in words(caps) { #expect(!word.contains(where: { "⌘⇧⌥⌃↩⌫←→↑↓".contains($0) }), "\(hint.keys): a modifier left inside a text cap") }
    }
}

@Test func capsAreSquareForASymbolAndWiderForAWord() {
    let square = HintsView.width(of: .symbol(name: "command", fallback: "⌘"))
    #expect(square == HintsView.capHeight)
    #expect(HintsView.width(of: .text("C")) == HintsView.capHeight) // one letter: also square
    #expect(HintsView.width(of: .text("space")) > HintsView.capHeight)
    #expect(HintsView.width(of: .text("1–9")) > HintsView.width(of: .text("C")))
}

@Test func hintsFitByTighteningThenDroppingFromTheEndKeepingFirstAndLast() {
    let widths: [CGFloat] = Array(repeating: 100, count: 6)
    let roomy = HintsView.layout(widths: widths, available: 1_000)
    #expect(roomy.keep == [0, 1, 2, 3, 4, 5])
    #expect(roomy.gap == HintsView.wideGap)
    let tighter = HintsView.layout(widths: widths, available: 100 * 6 + HintsView.tightGap * 5 + 1) // fits only with the tight gap
    #expect(tighter.keep == [0, 1, 2, 3, 4, 5])
    #expect(tighter.gap == HintsView.tightGap)
    let fewer = HintsView.layout(widths: widths, available: 100 * 4 + HintsView.tightGap * 3 + 1)
    #expect(fewer.keep == [0, 1, 2, 5]) // dropped from the second to last backwards: Return and Esc stay
    #expect(fewer.gap == HintsView.tightGap)
    let tiny = HintsView.layout(widths: widths, available: 50)
    #expect(tiny.keep == [0, 5]) // never fewer than the first and the last
}
