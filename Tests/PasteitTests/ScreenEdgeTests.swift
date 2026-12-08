import CoreGraphics
import Testing
@testable import Pasteit

// "Open from a screen edge": when the pointer counts as pushed against the chosen edge.

// A 1440 x 900 laptop with a 1920 x 1080 display to its right, bottoms level (AppKit's coordinates: y goes up).
private let laptop = CGRect(x: 0, y: 0, width: 1440, height: 900)
private let display = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
private let screens = [laptop, display]

@Test func theOuterEdgeCountsButAnEdgeLeadingToAnotherDisplayDoesNot() {
    #expect(ScreenEdge.right.isPushed(at: CGPoint(x: 3359, y: 500), screens: screens))
    #expect(!ScreenEdge.right.isPushed(at: CGPoint(x: 1439, y: 500), screens: screens)) // the pointer goes on to the display
    #expect(ScreenEdge.left.isPushed(at: CGPoint(x: 0, y: 450), screens: screens))
    #expect(!ScreenEdge.left.isPushed(at: CGPoint(x: 1441, y: 450), screens: screens))
}

@Test func theTopOfTheLaptopCountsOnlyWhereNothingIsAbove() {
    #expect(ScreenEdge.top.isPushed(at: CGPoint(x: 700, y: 900), screens: screens))
    #expect(ScreenEdge.top.isPushed(at: CGPoint(x: 2000, y: 1080), screens: screens))
    #expect(!ScreenEdge.top.isPushed(at: CGPoint(x: 2000, y: 900), screens: screens)) // the display goes higher there
    #expect(ScreenEdge.bottom.isPushed(at: CGPoint(x: 700, y: 0), screens: screens))
}

@Test func cornersAndTheMiddleOfTheScreenDoNotCount() {
    #expect(!ScreenEdge.right.isPushed(at: CGPoint(x: 3359, y: 5), screens: screens))
    #expect(!ScreenEdge.right.isPushed(at: CGPoint(x: 3359, y: 1075), screens: screens))
    #expect(!ScreenEdge.right.isPushed(at: CGPoint(x: 3000, y: 500), screens: screens))
    #expect(!ScreenEdge.top.isPushed(at: CGPoint(x: 10, y: 900), screens: screens))
    #expect(!ScreenEdge.left.isPushed(at: CGPoint(x: -50, y: 500), screens: screens)) // off every screen
}
