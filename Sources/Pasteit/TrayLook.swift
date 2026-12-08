import AppKit

/// How the tray looks, chosen in Settings › General: Classic follows the Mac's light or dark mode over clear glass, Dusk is
/// Pasteit's purple: always dark, a deep violet glass, frosted cards with a lilac edge and a lilac selection.
enum TrayLook: String, CaseIterable, Identifiable {
    case classic, dusk

    var id: Self { self }

    var title: String {
        switch self {
        case .classic: "Classic"
        case .dusk: "Dusk"
        }
    }

    var note: String {
        switch self {
        case .classic: "Clear glass that follows the Mac's light or dark mode."
        case .dusk: "Deep purple glass with frosted cards, dark at any time of day."
        }
    }

    /// The appearance the tray is drawn in, or nil to follow the Mac's.
    var appearance: NSAppearance? {
        switch self {
        case .classic: nil
        case .dusk: NSAppearance(named: .darkAqua)
        }
    }

    /// The colours of the tray's veil over the glass, from its top to its bottom; nil for the window's own colour.
    var veil: [NSColor]? {
        switch self {
        case .classic: nil
        case .dusk: [NSColor(srgbRed: 0.33, green: 0.17, blue: 0.62, alpha: 0.9), NSColor(srgbRed: 0.17, green: 0.08, blue: 0.38, alpha: 0.92), NSColor(srgbRed: 0.09, green: 0.04, blue: 0.22, alpha: 0.94)]
        }
    }

    /// The selection ring, the marks of selected copies and the selected tab.
    var accent: NSColor {
        switch self {
        case .classic: .controlAccentColor
        case .dusk: NSColor(srgbRed: 0.74, green: 0.62, blue: 1, alpha: 1)
        }
    }

    /// Behind the selected line of the list and the compact tray, which is written on in white.
    var rowSelection: NSColor {
        switch self {
        case .classic: .controlAccentColor
        case .dusk: NSColor(srgbRed: 0.44, green: 0.28, blue: 0.86, alpha: 1)
        }
    }

    /// A card's fill: a soft white or grey for Classic, frosted for Dusk so the violet shows through.
    func cardFill(dark: Bool) -> NSColor {
        switch self {
        case .classic: dark ? NSColor(white: 0.16, alpha: 0.94) : NSColor(white: 1, alpha: 0.9)
        case .dusk: NSColor(srgbRed: 0.85, green: 0.8, blue: 1, alpha: 0.09)
        }
    }

    /// A card's hairline edge when it is not selected.
    func cardEdge(dark: Bool) -> NSColor {
        switch self {
        case .classic: dark ? NSColor.white.withAlphaComponent(0.1) : NSColor.black.withAlphaComponent(0.08)
        case .dusk: NSColor(srgbRed: 0.8, green: 0.72, blue: 1, alpha: 0.2)
        }
    }

    /// How strongly a card's band takes its app's or pinboard's colour.
    func bandStrength(dark: Bool) -> CGFloat {
        switch self {
        case .classic: dark ? 0.36 : 0.26
        case .dusk: 0.2
        }
    }

    /// The fill of a card's kind label.
    var labelFill: NSColor {
        switch self {
        case .classic: NSColor.labelColor.withAlphaComponent(0.08)
        case .dusk: NSColor(srgbRed: 0.74, green: 0.62, blue: 1, alpha: 0.22)
        }
    }

    /// Behind a code card.
    var codeBackground: NSColor {
        switch self {
        case .classic: NSColor(srgbRed: 0.12, green: 0.118, blue: 0.1, alpha: 0.97)
        case .dusk: NSColor(srgbRed: 0.07, green: 0.04, blue: 0.16, alpha: 0.88)
        }
    }

    /// A card's shadow: Dusk's frosted cards float with a violet glow under the selected one instead of a grey shadow.
    func shadow(selected: Bool, dark: Bool) -> NSColor {
        switch self {
        case .classic: NSColor.black.withAlphaComponent(dark ? 0.45 : (selected ? 0.28 : 0.16))
        case .dusk: selected ? NSColor(srgbRed: 0.6, green: 0.45, blue: 1, alpha: 0.55) : NSColor.black.withAlphaComponent(0.3)
        }
    }
}
