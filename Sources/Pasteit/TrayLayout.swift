import AppKit

/// How a copy is drawn in the tray's list of copies.
enum ItemStyle: Equatable {
    case shelf // a card, in one row that scrolls sideways
    case column // a short wide card, in one column that scrolls up and down
    case grid // the shelf's card, in rows and columns
    case rows // one line each, with a big preview of the selected copy beside them
    case compactRows // one line each, tighter

    /// Whether the copies run along a row (and the wheel scrolls sideways) or down a column.
    var runsSideways: Bool { self == .shelf }
    var isRows: Bool { self == .rows || self == .compactRows }
}

/// The five ways to show the tray. The copies, the search, the tabs and pinboards, the filters, ⌘1-9, the marks and the Paste
/// Stack are the same in all of them; what differs is where the tray opens, how a copy is drawn, how many show at once, and which
/// arrow keys move the selection.
enum TrayLayout: String, CaseIterable, Identifiable {
    case shelf, side, grid, list, compact

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shelf: return "Shelf"
        case .side: return "Side panel"
        case .grid: return "Grid"
        case .list: return "List with preview"
        case .compact: return "Compact"
        }
    }

    /// One line for Settings.
    var note: String {
        switch self {
        case .shelf: return "Cards in a row along the bottom or top of the screen."
        case .side: return "A tall strip on the left or right edge, cards stacked downward."
        case .grid: return "A window in the middle of the screen with cards in rows and columns."
        case .list: return "One line for each copy, and the selected one shown large beside them."
        case .compact: return "A small list under the pointer, one line for each copy."
        }
    }

    var itemStyle: ItemStyle {
        switch self {
        case .shelf: return .shelf
        case .side: return .column
        case .grid: return .grid
        case .list: return .rows
        case .compact: return .compactRows
        }
    }

    /// Whether the selected copy is shown large beside the list all the time (so Space has nothing more to show).
    var hasPreviewPane: Bool { self == .list }

    /// The two edges the tray can open at, when the layout has a choice: (the usual one, the other).
    var edgeNames: (usual: String, other: String)? {
        switch self {
        case .shelf: return ("Bottom", "Top")
        case .side: return ("Right", "Left")
        default: return nil
        }
    }

    // MARK: Keys

    enum Arrow { case left, right, up, down }

    /// How far an arrow key moves the selection in this layout, in copies (negative: towards the first); nil if the key is not
    /// this layout's, so the search field keeps it (← and → move its caret in a list). `columns` is how many copies a grid row holds.
    func step(for arrow: Arrow, columns: Int = 1) -> Int? {
        switch self {
        case .shelf:
            switch arrow {
            case .left: return -1
            case .right: return 1
            default: return nil
            }
        case .grid:
            switch arrow {
            case .left: return -1
            case .right: return 1
            case .up: return -max(columns, 1)
            case .down: return max(columns, 1)
            }
        case .side, .list, .compact:
            switch arrow {
            case .up: return -1
            case .down: return 1
            default: return nil
            }
        }
    }

    /// The arrows that move the selection in this layout, as the welcome guide and Settings' help write them.
    var arrowKeys: String {
        (step(for: .left) != nil ? "←→" : "") + (step(for: .up) != nil ? "↑↓" : "")
    }

    // MARK: Where it goes

    /// How big the tray is on a screen whose usable area (without the menu bar and the Dock) is `area`.
    func size(in area: CGRect) -> CGSize {
        switch self {
        case .shelf: return CGSize(width: min(area.width - 28, 1700), height: PasteView.height)
        case .side: return CGSize(width: 372, height: max(360, area.height - 28))
        case .grid: return CGSize(width: min(area.width - 80, 1100), height: min(area.height - 100, 700))
        case .list: return CGSize(width: min(area.width - 80, 1120), height: min(area.height - 140, 620))
        case .compact: return CGSize(width: 364, height: min(area.height - 60, 460))
        }
    }

    /// Where the tray goes: `atStart` is the top of a shelf or the left of a side panel; a compact tray drops from `pointer`.
    func frame(in area: CGRect, atStart: Bool, pointer: CGPoint) -> CGRect {
        let size = size(in: area)
        switch self {
        case .shelf:
            return CGRect(x: area.midX - size.width / 2, y: atStart ? area.maxY - 14 - size.height : area.minY + 14, width: size.width, height: size.height)
        case .side:
            return CGRect(x: atStart ? area.minX + 14 : area.maxX - 14 - size.width, y: area.minY + 14, width: size.width, height: size.height)
        case .grid, .list:
            return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2 + area.height * 0.03, width: size.width, height: size.height)
        case .compact:
            let x = min(max(pointer.x - 28, area.minX + 8), area.maxX - size.width - 8)
            let y = max(area.minY + 8, min(pointer.y - 6 - size.height, area.maxY - 8 - size.height)) // under the pointer, kept on the screen
            return CGRect(x: x, y: y, width: size.width, height: size.height)
        }
    }

    /// Where the tray starts when it opens, from which it moves (and fades) into `target`: a shelf and a side panel come in from
    /// the edge they stay at, the others grow a little.
    func startFrame(for target: CGRect, atStart: Bool) -> CGRect {
        switch self {
        case .shelf: return target.offsetBy(dx: 0, dy: atStart ? 22 : -22)
        case .side: return target.offsetBy(dx: atStart ? -24 : 24, dy: 0)
        case .grid, .list, .compact: return target.insetBy(dx: target.width * 0.02, dy: target.height * 0.02)
        }
    }

    /// Where the big preview (Space) goes, or nil if the layout shows it already. It never covers the tray, except in a grid,
    /// whose tray is most of the screen.
    func previewFrame(tray: CGRect, in area: CGRect, atStart: Bool) -> CGRect? {
        switch self {
        case .list:
            return nil
        case .shelf:
            if !atStart { return PreviewPanel.frame(above: tray, in: area) }
            let room = tray.minY - area.minY - 12 - 14
            let height = max(220, min(540, room))
            let width = min(760, area.width - 60)
            let x = min(max(tray.midX - width / 2, area.minX + 14), area.maxX - width - 14)
            return CGRect(x: x, y: max(area.minY + 14, tray.minY - 12 - height), width: width, height: height)
        case .side, .compact:
            let width = min(self == .side ? 620 : 520, area.width - 60), height = min(self == .side ? 560 : 440, area.height - 28)
            let leftRoom = tray.minX - 12 - area.minX - 14, rightRoom = area.maxX - 14 - tray.maxX - 12
            let toLeft = leftRoom >= width || leftRoom >= rightRoom
            let x = toLeft ? max(area.minX + 14, tray.minX - 12 - width) : min(area.maxX - 14 - width, tray.maxX + 12)
            let y = self == .side ? area.midY - height / 2 : max(area.minY + 14, min(tray.maxY - height, area.maxY - 14 - height))
            return CGRect(x: x, y: y, width: width, height: height)
        case .grid:
            let width = min(760, tray.width - 60), height = min(540, tray.height - 60)
            return CGRect(x: tray.midX - width / 2, y: tray.midY - height / 2, width: width, height: height)
        }
    }

    /// The narrowest a grid's card is drawn, and the space between cards.
    static let gridMinCardWidth: CGFloat = 216, gridGap: CGFloat = 14

    /// How many columns a grid of this width holds (the cards stretch to fill the row).
    static func gridColumns(forWidth width: CGFloat) -> Int {
        let usable = width - 2 * PasteView.pad
        return max(2, Int((usable + gridGap) / (gridMinCardWidth + gridGap)))
    }
}
