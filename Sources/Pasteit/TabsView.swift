import AppKit

/// Which list the tray shows: the history, or one pinboard.
enum TrayTab: Hashable {
    case history
    case board(UUID)
}

extension NSPasteboard.PasteboardType {
    /// What a card carries while it is dragged: its item's ID, so a tab can tell what was dropped on it.
    static let pasteitItem = NSPasteboard.PasteboardType("dev.pasteit.item")
}

/// The tabs along the top of the tray: History, a tab for each pinboard (with its colour), and a plus to make another.
/// A card dropped on a pinboard's tab is pinned there.
final class TabsView: NSView {
    struct Entry: Equatable {
        var tab: TrayTab
        var title: String
        var color: NSColor?
        var count: Int? // how many items the list holds, shown after its name
        static func == (a: Entry, b: Entry) -> Bool { a.tab == b.tab && a.title == b.title && a.color == b.color && a.count == b.count }
    }

    static let height: CGFloat = 28, maxTabWidth: CGFloat = 150, minTabWidth: CGFloat = 44

    /// Tighter tabs, for the layouts whose tray is narrow (side panel, list, compact): so four or five of them fit without being cut.
    var dense = false { didSet { if dense != oldValue { layoutTabs() } } }
    private var inset: CGFloat { dense ? 9 : 13 }

    var entries: [Entry] = [] {
        didSet {
            if entries != oldValue { hovered = nil } // the numbers in `hovered` mean other tabs now
            layoutTabs()
        }
    }
    var selected: TrayTab = .history { didSet { needsDisplay = true } }
    /// The selected tab's colour, for a look that has its own; nil for the usual grey.
    var accent: NSColor? { didSet { needsDisplay = true } }
    var onSelect: (TrayTab) -> Void = { _ in }
    var onAdd: () -> Void = {}
    /// A card was dropped on a pinboard's tab: its item's ID and the tab. True if that was taken.
    var onDrop: (UUID, TrayTab) -> Bool = { _, _ in false }
    var menuFor: (TrayTab) -> NSMenu? = { _ in nil }

    private(set) var rects: [CGRect] = []
    private(set) var addRect: CGRect = .zero
    private(set) var hovered: Int?
    private var dropTarget: Int?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.pasteitItem])
        clipsToBounds = true // with many pinboards the row must not run under the filter button and the search box
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        layoutTabs()
    }

    private static let font = NSFont.systemFont(ofSize: 13, weight: .medium)

    private static let countFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

    /// The tab's name, and its count in smaller, fainter type.
    private func label(of entry: Entry, ink: NSColor) -> NSAttributedString {
        let text = NSMutableAttributedString(string: entry.title, attributes: [.font: Self.font, .foregroundColor: ink])
        if let count = entry.count, !dense { // a narrow tray needs the room for the names
            text.append(NSAttributedString(string: "  \(count.formatted())", attributes: [.font: Self.countFont, .foregroundColor: NSColor.tertiaryLabelColor,
                                                                                         .baselineOffset: 0.5]))
        }
        return text
    }

    /// How wide the row is when no tab is squeezed: the tabs, their gaps and the plus.
    var naturalWidth: CGFloat { entries.map(width(of:)).reduce(0, +) + 4 * CGFloat(entries.count) + Self.height }

    private func width(of entry: Entry) -> CGFloat {
        let text = ceil(label(of: entry, ink: .labelColor).size().width)
        return min(text + (entry.color == nil ? 2 * inset : 2 * inset + 14), Self.maxTabWidth)
    }

    /// The tabs' widths when `room` is all the row has for them: each is squeezed by the same share, none below `minTabWidth`.
    /// With no room known yet (a view not laid out), or when all fit, they keep the width they asked for.
    static func fit(_ wanted: [CGFloat], room: CGFloat) -> [CGFloat] {
        let total = wanted.reduce(0, +)
        guard room > 0, total > room else { return wanted }
        return wanted.map { max(minTabWidth, ($0 * room / total).rounded(.down)) }
    }

    private func layoutTabs() {
        // Room for the tabs: the row less the plus and the 4 pt after each tab.
        let widths = Self.fit(entries.map(width(of:)), room: bounds.width - Self.height - 4 * CGFloat(entries.count))
        var x: CGFloat = 0
        rects = widths.map { w in
            defer { x += w + 4 }
            return CGRect(x: x, y: 0, width: w, height: Self.height)
        }
        addRect = CGRect(x: x, y: 0, width: Self.height, height: Self.height)
        needsDisplay = true
    }

    /// Forgets which tab the pointer was over (the tray is opening or closing, so the pointer may be anywhere).
    func clearHover() { setHovered(nil) }

    /// The tab at a point, if one is there.
    func tab(at point: CGPoint) -> TrayTab? {
        zip(entries, rects).first { $0.1.contains(point) }?.0.tab
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        for (i, (entry, r)) in zip(entries, rects).enumerated() {
            let isSelected = entry.tab == selected, isDrop = i == dropTarget
            let shape = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
            if isSelected {
                (accent?.withAlphaComponent(0.32) ?? NSColor.labelColor.withAlphaComponent(0.13)).setFill()
                shape.fill()
            } else if i == hovered || isDrop {
                NSColor.labelColor.withAlphaComponent(0.07).setFill()
                shape.fill()
            }
            if isDrop {
                NSColor.controlAccentColor.setStroke()
                let ring = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: r.height / 2 - 1, yRadius: r.height / 2 - 1)
                ring.lineWidth = 2
                ring.stroke()
            }
            var x = r.minX + inset
            if let color = entry.color {
                color.setFill()
                NSBezierPath(ovalIn: CGRect(x: x, y: r.midY - 4, width: 8, height: 8)).fill()
                x += 14
            }
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let ink = isSelected || isDrop ? NSColor.labelColor : NSColor.secondaryLabelColor
            let text = NSMutableAttributedString(attributedString: label(of: entry, ink: ink))
            text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
            text
                .draw(with: CGRect(x: x, y: r.midY - 8, width: max(0, r.maxX - inset - x), height: 17), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        let plus = hovered == entries.count ? NSColor.labelColor.withAlphaComponent(0.07) : .clear
        plus.setFill()
        NSBezierPath(ovalIn: addRect).fill()
        if let image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New pinboard")?.withSymbolConfiguration(.init(pointSize: 12, weight: .semibold)) {
            let tinted = NSImage(size: image.size, flipped: false) { rect in
                image.draw(in: rect)
                NSColor.secondaryLabelColor.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            // On whole pixels: the 13 × 12 symbol in the 28 pt circle would otherwise sit on a half point and blur.
            let target = backingAlignedRect(CGRect(x: addRect.midX - image.size.width / 2, y: addRect.midY - image.size.height / 2, width: image.size.width, height: image.size.height),
                                            options: .alignAllEdgesNearest)
            tinted.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    // MARK: Mouse

    private func index(at point: CGPoint) -> Int? {
        if let i = rects.firstIndex(where: { $0.contains(point) }) { return i }
        return addRect.contains(point) ? entries.count : nil
    }

    override func mouseMoved(with event: NSEvent) { setHovered(index(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { setHovered(nil) }

    private func setHovered(_ i: Int?) {
        guard i != hovered else { return }
        hovered = i
        needsDisplay = true
    }

    /// A press on a tab or the plus is answered when the button comes up; a press on the empty part of the row moves the tray.
    override func mouseDown(with event: NSEvent) {
        if index(at: convert(event.locationInWindow, from: nil)) == nil { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let i = index(at: point) else { return }
        if i == entries.count { onAdd() } else { onSelect(entries[i].tab) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let tab = tab(at: convert(event.locationInWindow, from: nil)) else { return nil }
        return menuFor(tab)
    }

    // MARK: Dropping a card

    private func pinboardTabIndex(for sender: NSDraggingInfo) -> Int? {
        guard sender.draggingPasteboard.availableType(from: [.pasteitItem]) != nil,
              let i = rects.firstIndex(where: { $0.contains(convert(sender.draggingLocation, from: nil)) }),
              case .board = entries[i].tab else { return nil }
        return i
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let target = pinboardTabIndex(for: sender)
        if target != dropTarget {
            dropTarget = target
            needsDisplay = true
        }
        return target == nil ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropTarget = nil
        needsDisplay = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer {
            dropTarget = nil
            needsDisplay = true
        }
        guard let i = pinboardTabIndex(for: sender), let text = sender.draggingPasteboard.string(forType: .pasteitItem), let id = UUID(uuidString: text) else { return false }
        return onDrop(id, entries[i].tab)
    }
}

/// What a card puts on the dragging pasteboard: its ID (for a tab to read), and the item itself, so it can be dropped into
/// other apps too.
enum ItemDragPayload {
    static func pasteboardItems(for item: ClipItem, files source: any ItemFiles) -> [NSPasteboardItem] {
        let main = NSPasteboardItem()
        main.setString(item.id.uuidString, forType: .pasteitItem)
        var more: [NSPasteboardItem] = []
        switch item.kind {
        case .text, .link, .color:
            main.setString(item.text ?? "", forType: .string)
            for (type, data) in source.richData(for: item) { main.setData(data, forType: NSPasteboard.PasteboardType(type)) }
        case .image:
            if let url = source.imageURL(for: item), let data = try? Data(contentsOf: url) { main.setData(data, forType: .png) }
            // Also as a file, for Finder, chats and upload boxes that take files and not picture data.
            if let file = PictureFiles.export(item, from: source) { main.setString(file.absoluteString, forType: .fileURL) }
        case .files:
            for (n, path) in item.files.enumerated() {
                let url = URL(fileURLWithPath: path).absoluteString
                if n == 0 {
                    main.setString(url, forType: .fileURL)
                } else {
                    let extra = NSPasteboardItem()
                    extra.setString(url, forType: .fileURL)
                    more.append(extra)
                }
            }
        }
        return [main] + more
    }
}
