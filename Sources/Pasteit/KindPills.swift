import AppKit

/// The row of pills in the header of the shelf and the grid: All and each kind the open lists hold, with how many there are.
/// A click shows only that kind (All, or the same pill again, shows everything); the filter menu still does the rest.
final class KindPillsView: NSView {
    struct Pill: Equatable {
        var kind: ClipItem.Kind? // nil: All
        var count: Int
        var title: String { kind?.title ?? "All" }
    }

    /// All first, then each kind there is at least one of, in the filter menu's order.
    static func pills(of items: [ClipItem]) -> [Pill] {
        let counts = SearchFilter.kindCounts(items)
        return [Pill(kind: nil, count: items.count)] + SearchFilter.kindOrder.compactMap { kind in counts[kind].map { Pill(kind: kind, count: $0) } }
    }

    /// The kinds shown after a click on `pill`, when `chosen` are shown now.
    static func choosing(_ pill: Pill, now chosen: Set<ClipItem.Kind>) -> Set<ClipItem.Kind> {
        guard let kind = pill.kind, chosen != [kind] else { return [] }
        return [kind]
    }

    var pills: [Pill] = [] { didSet { if pills != oldValue { layoutPills() } } }
    var chosen: Set<ClipItem.Kind> = [] { didSet { needsDisplay = true } }
    var accent: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    var onChoose: (Pill) -> Void = { _ in }

    private(set) var rects: [CGRect] = []
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium), countFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
    static let height: CGFloat = 26, gap: CGFloat = 6

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// How wide the row is with every pill.
    var fittingWidth: CGFloat { rects.last.map(\.maxX) ?? 0 }

    private func label(_ pill: Pill, ink: NSColor, quiet: NSColor) -> NSAttributedString {
        let text = NSMutableAttributedString(string: pill.title, attributes: [.font: Self.font, .foregroundColor: ink])
        text.append(NSAttributedString(string: " \(pill.count.formatted())", attributes: [.font: Self.countFont, .foregroundColor: quiet]))
        return text
    }

    private func layoutPills() {
        var x: CGFloat = 0
        rects = pills.map { pill in
            let width = ceil(label(pill, ink: .labelColor, quiet: .secondaryLabelColor).size().width) + 20
            defer { x += width + Self.gap }
            return CGRect(x: x, y: 0, width: width, height: Self.height)
        }
        needsDisplay = true
    }

    private func isOn(_ pill: Pill) -> Bool { pill.kind.map { chosen.contains($0) } ?? chosen.isEmpty }

    override func draw(_ dirtyRect: NSRect) {
        for (pill, r) in zip(pills, rects) {
            let on = isOn(pill)
            let shape = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: r.height / 2, yRadius: r.height / 2)
            (on ? accent : NSColor.labelColor.withAlphaComponent(0.06)).setFill()
            shape.fill()
            if !on {
                NSColor.labelColor.withAlphaComponent(0.1).setStroke()
                shape.stroke()
            }
            let text = label(pill, ink: on ? .white : .labelColor, quiet: on ? NSColor.white.withAlphaComponent(0.75) : .secondaryLabelColor)
            text.draw(at: CGPoint(x: r.midX - text.size().width / 2, y: r.midY - text.size().height / 2))
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let i = rects.firstIndex(where: { $0.contains(point) }) else { return super.mouseDown(with: event) }
        onChoose(pills[i])
    }
}
