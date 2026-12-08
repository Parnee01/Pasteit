import AppKit
import Carbon.HIToolbox

/// Pasteit's panel: borderless and never activating Pasteit, so the app you were in stays in front and gets the paste, but it
/// takes the keyboard while it's open (a non-activating panel can) so you can search and choose with the keys.
final class PastePanel: NSPanel {
    /// Sees every key first; true if it was used (arrows, Return, ⌘1…): the search field never gets those.
    var keyHandler: (NSEvent) -> Bool = { _ in false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// The tray's corner shape, for macOS to draw its outline and shadow around. A borderless window that can take the keyboard
    /// gets them around a nearly square shape instead of what it draws, so the tray sat on a dark square plate with a light
    /// edge behind its rounded corners. AppKit asks a window for this mask by a method that isn't public; if a later macOS
    /// stops asking, the tray only loses this fix.
    @objc func _cornerMask() -> NSImage? { Self.cornerMask }

    static let cornerMask: NSImage = {
        let radius = PasteView.cornerRadius
        let image = NSImage(size: NSSize(width: 2 * radius + 1, height: 2 * radius + 1), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius) // only the middle stretches
        image.resizingMode = .stretch
        return image
    }()

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler(event) { return }
        super.sendEvent(event)
    }
}

/// The tray: the tabs and a search field, the copies (as cards in a row, a column or a grid, or as lines, by the layout), and the
/// keys along the bottom. In the list layout the selected copy is shown large beside the lines.
final class PasteView: NSView {
    static let pad: CGFloat = 18, headerHeight: CGFloat = 54, footerHeight: CGFloat = 36, cornerRadius: CGFloat = 26
    static let searchWidth: CGFloat = 240, filterWidth: CGFloat = 30
    /// How wide the list is in the list layout, before the big view of the selected copy begins.
    static let listWidth: CGFloat = 400

    let glass = makeGlass(cornerRadius: PasteView.cornerRadius)
    let tabs = TabsView()
    let pills = KindPillsView()
    let search = NSSearchField()
    let filterButton = NSButton()
    let count = NSTextField(labelWithString: "")
    let scroll = CardScrollView()
    let cards = CardsView()
    let hints = HintsView()
    /// The big view of the selected copy (list layout only).
    let pane = PreviewView()
    private let divider = NSView()

    /// The tray's colours (Settings › General › Look); set before it is shown.
    var look: TrayLook = .classic {
        didSet {
            guard look != oldValue else { return }
            appearance = look.appearance
            glass.veil.colors = look.veil
            cards.look = look
            pills.accent = look.rowSelection
            tabs.accent = look == .classic ? nil : look.accent
        }
    }

    /// How the tray is laid out; set before it is shown.
    var trayLayout: TrayLayout = .shelf {
        didSet { if trayLayout != oldValue { applyLayout() } }
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Takes hold of the tray's window to move it (tests replace this: no real drag runs in them).
    var windowDragger: (NSEvent) -> Void = { $0.window?.performDrag(with: $0) }

    /// A press on the tray that nothing in it uses (its edge, the gaps in the header, the footer, between the copies) moves the tray.
    /// It goes back to the layout's own place the next time it opens.
    override func mouseDown(with event: NSEvent) { windowDragger(event) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(glass)
        addSubview(tabs)
        addSubview(pills)
        filterButton.isBordered = false
        filterButton.imagePosition = .imageOnly
        filterButton.toolTip = "Filters (⌘F)"
        filterButton.focusRingType = .none
        addSubview(filterButton)
        setFilterActive(false)
        search.placeholderString = "Search"
        search.focusRingType = .none
        search.font = .systemFont(ofSize: 14)
        search.sendsSearchStringImmediately = true
        addSubview(search)
        count.font = .systemFont(ofSize: 12)
        count.textColor = .secondaryLabelColor
        addSubview(count)
        scroll.documentView = cards
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        addSubview(scroll)
        pane.embedded = true
        pane.isHidden = true
        addSubview(pane)
        divider.wantsLayer = true
        divider.isHidden = true
        addSubview(divider)
        addSubview(hints)
        applyLayout()
    }

    required init?(coder: NSCoder) { nil }

    /// The height of the shelf, the layout this started as.
    static var height: CGFloat { headerHeight + CardsView.cardSize.height + 2 * CardsView.verticalInset + footerHeight }

    /// The footer is a little shorter in the compact tray.
    private var footerHeight: CGFloat { trayLayout == .compact ? 32 : Self.footerHeight }

    /// What the layout changes in how the views behave; where they go is `layout()`.
    private func applyLayout() {
        cards.style = trayLayout.itemStyle
        let sideways = trayLayout == .shelf
        scroll.scrollsSideways = sideways
        scroll.hasVerticalScroller = !sideways
        scroll.horizontalScrollElasticity = sideways ? .allowed : .none
        scroll.verticalScrollElasticity = sideways ? .none : .allowed
        pane.isHidden = !trayLayout.hasPreviewPane
        divider.isHidden = !trayLayout.hasPreviewPane
        tabs.dense = trayLayout != .shelf && trayLayout != .grid
        switch trayLayout {
        case .shelf, .grid, .list: hints.reserve = 210 // the item count lives at the left, and the same room is kept at the right
        case .side: hints.reserve = 96
        case .compact: hints.reserve = 80
        }
        needsLayout = true
    }

    /// Shows the big view of `content` beside the lines (the list layout); nothing if there is none.
    func showPane(_ content: PreviewContent?) {
        guard trayLayout.hasPreviewPane else { return }
        pane.isHidden = content == nil
        if let content, pane.content != content { pane.show(content) }
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        divider.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
        let room = CardsView.shadowRoom // the list's view reaches this far into the header and the footer, for the cards' shadows
        let footer = footerHeight
        // The funnel is 31 tall at y 11: its 17 pt symbol is 19 pt high, so it centres on a whole point (30 tall put it on a half).
        switch trayLayout {
        case .shelf, .grid:
            // The pills sit just left of the funnel when the tabs still have all the room they want; otherwise they stay hidden.
            let header = max(0, bounds.width - 2 * Self.pad - Self.searchWidth - Self.filterWidth - 22)
            let pillsWidth = pills.fittingWidth, besideTabs: CGFloat = 20
            pills.isHidden = pills.pills.count < 2 || header - pillsWidth - besideTabs < tabs.naturalWidth
            tabs.frame = CGRect(x: Self.pad, y: 13, width: pills.isHidden ? header : header - pillsWidth - besideTabs, height: TabsView.height)
            pills.frame = CGRect(x: Self.pad + header - pillsWidth, y: 14, width: pillsWidth, height: KindPillsView.height)
            filterButton.frame = CGRect(x: bounds.width - Self.pad - Self.searchWidth - Self.filterWidth - 6, y: 11, width: Self.filterWidth, height: 31)
            search.frame = CGRect(x: bounds.width - Self.pad - Self.searchWidth, y: 13, width: Self.searchWidth, height: 28)
            count.frame = CGRect(x: Self.pad, y: bounds.height - footer + 9, width: 190, height: 16)
            if trayLayout == .shelf {
                scroll.frame = CGRect(x: 0, y: Self.headerHeight - room, width: bounds.width, height: CardsView.cardSize.height + 2 * CardsView.verticalInset + 2 * room)
                cards.frame.size.height = scroll.frame.height
            } else { // the grid's list runs from the header to the footer
                scroll.frame = CGRect(x: 0, y: Self.headerHeight, width: bounds.width, height: max(0, bounds.height - Self.headerHeight - footer))
            }
        case .side:
            pills.isHidden = true // narrow: the filter menu has the kinds
            let pad: CGFloat = 16
            tabs.frame = CGRect(x: pad, y: 14, width: bounds.width - 2 * pad, height: TabsView.height)
            search.frame = CGRect(x: pad, y: 52, width: bounds.width - 2 * pad - Self.filterWidth - 4, height: 30)
            filterButton.frame = CGRect(x: bounds.width - pad - Self.filterWidth, y: 51, width: Self.filterWidth, height: 31)
            count.frame = CGRect(x: pad, y: bounds.height - footer + 9, width: 90, height: 16)
            scroll.frame = CGRect(x: 0, y: 90, width: bounds.width, height: max(0, bounds.height - 90 - footer))
        case .list:
            pills.isHidden = true
            let pad: CGFloat = 14, listWidth = Self.listWidth
            search.frame = CGRect(x: pad, y: 14, width: listWidth - 2 * pad - Self.filterWidth - 4, height: 32)
            filterButton.frame = CGRect(x: listWidth - pad - Self.filterWidth, y: 13, width: Self.filterWidth, height: 31)
            tabs.frame = CGRect(x: pad, y: 54, width: listWidth - 2 * pad, height: TabsView.height)
            count.frame = CGRect(x: Self.pad, y: bounds.height - footer + 9, width: 190, height: 16)
            scroll.frame = CGRect(x: 0, y: 92, width: listWidth, height: max(0, bounds.height - 92 - footer))
            pane.frame = CGRect(x: listWidth, y: 0, width: max(0, bounds.width - listWidth), height: max(0, bounds.height - footer))
            divider.frame = CGRect(x: listWidth, y: 16, width: 1, height: max(0, bounds.height - footer - 32))
        case .compact:
            pills.isHidden = true
            let pad: CGFloat = 12
            search.frame = CGRect(x: pad, y: 12, width: bounds.width - 2 * pad - Self.filterWidth - 4, height: 30)
            filterButton.frame = CGRect(x: bounds.width - pad - Self.filterWidth, y: 11, width: Self.filterWidth, height: 31)
            tabs.frame = CGRect(x: pad, y: 50, width: bounds.width - 2 * pad, height: TabsView.height)
            count.frame = CGRect(x: pad + 2, y: bounds.height - footer + 8, width: 90, height: 16)
            scroll.frame = CGRect(x: 0, y: 84, width: bounds.width, height: max(0, bounds.height - 84 - footer))
        }
        hints.frame = CGRect(x: 0, y: bounds.height - footer, width: bounds.width, height: footer)
        if trayLayout != .shelf { cards.layoutItems() } // the grid's columns, and how tall the copies make the list, depend on the width
    }

    /// The funnel next to the search box: filled and in the accent colour while a filter is on.
    func setFilterActive(_ active: Bool) {
        let name = active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
        filterButton.image = NSImage(systemSymbolName: name, accessibilityDescription: "Filters")?.withSymbolConfiguration(.init(pointSize: 17, weight: .regular))
        filterButton.contentTintColor = active ? .controlAccentColor : .secondaryLabelColor
    }

    /// Shows `items`; `total` is how many the lists hold (more than `items` while a search or filter narrows them).
    func show(_ items: [ClipItem], selected: Int, total: Int, query: String, narrowed: Bool? = nil, files: any ItemFiles) {
        let narrowed = narrowed ?? !query.isEmpty
        cards.files = files
        cards.query = query
        cards.items = items
        cards.selected = selected
        count.stringValue = !narrowed ? (total == 1 ? "1 item" : "\(total) items") : "\(items.count) of \(total)"
        cards.scrollSelectionToVisible()
    }
}

/// A scroll view for the copies. For a row of cards the wheel scrolls it sideways, so a mouse works as well as a trackpad; in a
/// column, a grid or a list it scrolls the way a wheel does.
final class CardScrollView: NSScrollView {
    var scrollsSideways = true

    override func scrollWheel(with event: NSEvent) {
        if !scrollsSideways || event.hasPreciseScrollingDeltas || abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) { return super.scrollWheel(with: event) }
        var origin = contentView.bounds.origin
        origin.x -= event.scrollingDeltaY * 4
        origin.x = max(0, min(origin.x, (documentView?.frame.width ?? 0) - contentView.bounds.width))
        let scale = window?.backingScaleFactor ?? 2
        origin.x = (origin.x * scale).rounded() / scale // whole pixels, so the cards' edges stay sharp while the wheel moves them
        contentView.scroll(to: origin)
        reflectScrolledClipView(contentView)
    }
}

/// One key as it is drawn on a cap of its own: a symbol (the ⌘ of ⌘C, the return key's arrow) or a few characters.
enum Keycap: Equatable {
    case symbol(name: String, fallback: String) // an SF Symbol, and the character to write if this macOS lacks it
    case text(String)

    private static let symbols: [Character: (name: String, fallback: String)] = [
        "⌘": ("command", "⌘"), "⇧": ("shift", "⇧"), "⌥": ("option", "⌥"), "⌃": ("control", "⌃"), "↩": ("return", "↩"), "⌫": ("delete.left", "⌫"),
        "←": ("arrow.left", "←"), "→": ("arrow.right", "→"), "↑": ("arrow.up", "↑"), "↓": ("arrow.down", "↓"),
    ]

    /// "⇧⌘C" is three caps, ⇧ and ⌘ and C: each key of a shortcut gets its own, as on a keyboard. "esc" and "space" are one cap
    /// with the word; "1–9" is one cap.
    static func caps(for keys: String) -> [Keycap] {
        if keys == "esc" || keys == "space" { return [.text(keys)] }
        var caps: [Keycap] = [], run = ""
        func flush() {
            if !run.isEmpty { caps.append(.text(run.uppercased())) }
            run = ""
        }
        for character in keys {
            if let known = symbols[character] {
                flush()
                caps.append(.symbol(name: known.name, fallback: known.fallback))
            } else {
                run.append(character)
            }
        }
        flush()
        return caps
    }
}

/// The key hints along the bottom of the tray: each key on a cap of its own, then what it does.
final class HintsView: NSView {
    typealias Hint = (keys: String, label: String)

    static let historyHints: [Hint] = [("↩", "Paste"), ("space", "Preview"), ("⇧↩", "Plain text"), ("⌥↩", "Paste as…"), ("⌘1–9", "Quick paste"), ("⌘C", "Copy"), ("⌘P", "Pin"), ("⌘E", "Edit"), ("⌘⌫", "Delete"), ("esc", "Close")]
    static let pinboardHints: [Hint] = [("↩", "Paste"), ("space", "Preview"), ("⇧↩", "Plain text"), ("⌥↩", "Paste as…"), ("⌘C", "Copy"), ("⌘E", "Edit"), ("⌘N", "New snippet"), ("⌥⌘←→", "Reorder"), ("⌘⌫", "Remove"), ("esc", "Close")]
    static let markedHints: [Hint] = [("↩", "Paste all"), ("⇧⌘C", "Paste Stack"), ("⌘C", "Copy"), ("⌘P", "Pin"), ("⌘⌫", "Delete"), ("esc", "Clear")]
    static let searchHints: [Hint] = [("↩", "Paste"), ("⌘J", "Show in context"), ("⌘F", "Filters"), ("⌘C", "Copy"), ("⌘P", "Pin"), ("esc", "Clear")]

    /// The hints as they read in a layout: the arrows that reorder run up and down where the copies do, and the list shows the big
    /// view all the time, so it has no Space.
    static func adapted(_ hints: [Hint], for layout: TrayLayout) -> [Hint] {
        let vertical = layout.step(for: .left) == nil
        return hints.filter { !(layout.hasPreviewPane && $0.keys == "space") }.map { vertical ? ($0.keys.replacingOccurrences(of: "←→", with: "↑↓"), $0.label) : $0 }
    }

    static let capHeight: CGFloat = 21, capGap: CGFloat = 3, labelGap: CGFloat = 7, wideGap: CGFloat = 22, tightGap: CGFloat = 12
    /// Kept clear at each side: the item count lives on the left.
    var reserve: CGFloat = 210 { didSet { needsDisplay = true } }

    var hints: [Hint] = HintsView.historyHints { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    private static let labelFont = NSFont.systemFont(ofSize: 12)
    private static let capFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

    /// How wide a cap is: a square for a symbol or one character, wider for a word.
    static func width(of cap: Keycap) -> CGFloat {
        switch cap {
        case .symbol: return capHeight
        case .text(let text): return max(capHeight, ceil(NSAttributedString(string: text, attributes: [.font: capFont]).size().width) + 12)
        }
    }

    /// Which hints fit in `available` points, and the gap between them: the wide gap if all fit, else the tight one, else the
    /// hints are dropped from the second-to-last backwards (the first and the last, Return and Esc, stay).
    static func layout(widths: [CGFloat], available: CGFloat) -> (keep: [Int], gap: CGFloat) {
        func total(_ kept: [Int], _ gap: CGFloat) -> CGFloat { kept.reduce(0) { $0 + widths[$1] } + gap * CGFloat(max(kept.count - 1, 0)) }
        var kept = Array(widths.indices)
        if total(kept, wideGap) <= available { return (kept, wideGap) }
        while total(kept, tightGap) > available, kept.count > 2 { kept.remove(at: kept.count - 2) }
        return (kept, tightGap)
    }

    private func groupWidth(_ hint: Hint) -> CGFloat {
        let caps = Keycap.caps(for: hint.keys).map(Self.width(of:))
        let label = NSAttributedString(string: hint.label, attributes: [.font: Self.labelFont]).size().width
        return caps.reduce(0, +) + Self.capGap * CGFloat(max(caps.count - 1, 0)) + Self.labelGap + ceil(label)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !hints.isEmpty else { return }
        let fit = Self.layout(widths: hints.map(groupWidth), available: bounds.width - 2 * reserve)
        let shown = fit.keep.map { hints[$0] }
        let total = shown.reduce(0) { $0 + groupWidth($1) } + fit.gap * CGFloat(max(shown.count - 1, 0))
        var x = ((bounds.width - total) / 2).rounded(.down) // a whole point, so the caps' outlines are not drawn across two pixels
        let top = ((bounds.height - Self.capHeight) / 2 - 2).rounded(.down)
        for hint in shown {
            for (n, cap) in Keycap.caps(for: hint.keys).enumerated() {
                if n > 0 { x += Self.capGap }
                let rect = CGRect(x: x, y: top, width: Self.width(of: cap), height: Self.capHeight)
                drawCap(cap, in: rect)
                x = rect.maxX
            }
            x += Self.labelGap
            let label = NSAttributedString(string: hint.label, attributes: [.font: Self.labelFont, .foregroundColor: NSColor.secondaryLabelColor])
            label.draw(at: CGPoint(x: x, y: top + (Self.capHeight - label.size().height) / 2))
            x += ceil(label.size().width) + fit.gap
        }
    }

    private func drawCap(_ cap: Keycap, in rect: CGRect) {
        let shape = NSBezierPath(roundedRect: rect, xRadius: 5.5, yRadius: 5.5)
        NSColor.labelColor.withAlphaComponent(0.09).setFill()
        shape.fill()
        NSColor.labelColor.withAlphaComponent(0.1).setStroke()
        shape.lineWidth = 0.5
        shape.stroke()
        let ink = NSColor.labelColor.withAlphaComponent(0.88)
        switch cap {
        case .symbol(let name, let fallback):
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10.5, weight: .semibold)) else {
                return drawWord(fallback, in: rect, color: ink)
            }
            let size = image.size, scale = min(1, 12.5 / max(size.width, size.height))
            let target = backingAlignedRect(CGRect(x: rect.midX - size.width * scale / 2, y: rect.midY - size.height * scale / 2, width: size.width * scale, height: size.height * scale),
                                            options: .alignAllEdgesNearest) // on whole pixels: the symbol stays crisp
            let tinted = NSImage(size: size, flipped: false) { bounds in
                image.draw(in: bounds)
                ink.set()
                bounds.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        case .text(let text):
            drawWord(text, in: rect, color: ink)
        }
    }

    private func drawWord(_ text: String, in rect: CGRect, color: NSColor) {
        let word = NSAttributedString(string: text, attributes: [.font: Self.capFont, .foregroundColor: color])
        let size = word.size()
        word.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }
}
