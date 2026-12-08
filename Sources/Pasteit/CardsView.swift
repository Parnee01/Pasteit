import AppKit

/// The copies, one card or line each, in the style the tray's layout asks for: a row of cards that scrolls sideways (the shelf), a
/// column of short cards, a grid of cards, or one line each. Only the ones in view are drawn, so a long history costs nothing. A
/// copy can be dragged out: onto a pinboard's tab to pin it, or into another app.
final class CardsView: NSView, NSDraggingSource {
    static let cardSize = CGSize(width: 192, height: 184), gap: CGFloat = 14, verticalInset: CGFloat = 8, pad: CGFloat = PasteView.pad
    /// The short card of the side panel, and the lines of the list and the compact tray; how far in they sit from the edge.
    static let columnCardHeight: CGFloat = 108, columnPad: CGFloat = 16
    static let rowHeight: CGFloat = 44, compactRowHeight: CGFloat = 34, rowPad: CGFloat = 10
    /// Extra room above and below the cards that the tray lends this view (it reaches into the header and the footer, which draw
    /// nothing there), so a selected card's big soft shadow is not cut off at the view's edge.
    static let shadowRoom: CGFloat = 12
    static let band: CGFloat = 34, footer: CGFloat = 26

    var files: (any ItemFiles)? // where the pictures of these items are
    var boardColor: NSColor? // set while the cards are a pinboard's: their top band takes its colour, and abbreviations show
    var marked: Set<UUID> = [] { didSet { needsDisplay = true } } // copies marked for a bulk action (⌘-click, ⇧-click, ⇧←/→)
    var onModifiedClick: (Int, NSEvent.ModifierFlags) -> Void = { _, _ in } // a click with ⌘ or ⇧ held: marks and does not choose
    var pinColors: [UUID: NSColor] = [:] // pinned items, each with its pinboard's colour: for results that mix History and pinboards
    var narrowed = false // a search or filter is on: the empty message says so
    var emptyTitle = "Nothing copied yet", emptyNote = "Copy something and it shows up here."
    var query = ""
    /// How the copies are laid out and drawn; the tray sets it with its layout.
    var style: ItemStyle = .shelf { didSet { if style != oldValue { layoutItems() } } }
    var items: [ClipItem] = [] { didSet { layoutItems() } }
    /// The tray's colours (TrayLook).
    var look: TrayLook = .classic { didSet { needsDisplay = true } }
    var selected = 0 { didSet { if selected != oldValue { needsDisplay = true } } }
    var onSelect: (Int) -> Void = { _ in }
    var onChoose: (Int, Bool) -> Void = { _, _ in } // index, as plain text
    var menuFor: (Int) -> NSMenu? = { _ in nil }
    var dragItems: (Int) -> [NSPasteboardItem] = { _ in [] } // what card i puts on the dragging pasteboard
    var onDragEnded: (NSDragOperation, NSPoint) -> Void = { _, _ in } // how it ended, and where on screen
    private let thumbnails = ThumbnailCache()
    private var pressed: (id: UUID, at: CGPoint)?
    private var dragging = false

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Where the copies are

    /// The width the copies have to fill: what shows of this view (it is as wide as the list for the styles that run downward).
    private var visibleWidth: CGFloat { enclosingScrollView?.contentView.bounds.width ?? bounds.width }

    /// How many copies a row of the grid holds; 1 in the other styles (the shelf is one row, the others one column).
    var columns: Int { style == .grid ? TrayLayout.gridColumns(forWidth: visibleWidth) : 1 }

    /// How big one copy is drawn.
    private var itemSize: CGSize {
        let width = visibleWidth
        switch style {
        case .shelf: return Self.cardSize
        case .column: return CGSize(width: max(0, width - 2 * Self.columnPad), height: Self.columnCardHeight)
        case .grid:
            let n = CGFloat(columns)
            return CGSize(width: max(0, (width - 2 * Self.pad - (n - 1) * TrayLayout.gridGap) / n), height: Self.cardSize.height)
        case .rows: return CGSize(width: max(0, width - 2 * Self.rowPad), height: Self.rowHeight)
        case .compactRows: return CGSize(width: max(0, width - 2 * Self.rowPad), height: Self.compactRowHeight)
        }
    }

    private var spacing: CGFloat {
        switch style {
        case .shelf, .grid: return Self.gap
        case .column: return 10
        case .rows, .compactRows: return 2
        }
    }

    private var leading: CGFloat {
        switch style {
        case .shelf, .grid: return Self.pad
        case .column: return Self.columnPad
        case .rows, .compactRows: return Self.rowPad
        }
    }

    /// Room above the first copy: cards have shadows that must not be cut off, lines have none.
    private var topInset: CGFloat {
        switch style {
        case .shelf: return Self.verticalInset + Self.shadowRoom
        case .column, .grid: return 10 // the list's view starts where the header ends, so a card's shadow has this much room
        case .rows, .compactRows: return 4
        }
    }

    /// Sizes this view to its copies: as wide as they need on the shelf, as tall as they need in the other styles. The tray calls
    /// it again when its own size changes (the grid's columns depend on the width).
    func layoutItems() {
        let visible = enclosingScrollView?.contentView.bounds.size ?? bounds.size
        if style == .shelf {
            let width = Self.pad * 2 + CGFloat(items.count) * (Self.cardSize.width + Self.gap) - Self.gap
            frame.size.width = max(width, visible.width) // its height is the tray's to set
        } else {
            let size = itemSize
            let rows = (items.count + columns - 1) / columns
            let height = 2 * topInset + 6 + CGFloat(rows) * size.height + CGFloat(max(rows - 1, 0)) * spacing
            frame.size = CGSize(width: visible.width, height: max(height, visible.height))
        }
        needsDisplay = true
    }

    func frame(ofCard i: Int) -> CGRect {
        let size = itemSize
        if style == .shelf { return CGRect(x: leading + CGFloat(i) * (size.width + spacing), y: topInset, width: size.width, height: size.height) }
        let n = columns
        return CGRect(x: leading + CGFloat(i % n) * (size.width + spacing), y: topInset + CGFloat(i / n) * (size.height + spacing), width: size.width, height: size.height)
    }

    func scrollSelectionToVisible() {
        guard items.indices.contains(selected) else { return }
        let frame = frame(ofCard: selected)
        scrollToVisible(style == .shelf ? frame.insetBy(dx: -Self.pad, dy: 0) : frame.insetBy(dx: 0, dy: -topInset))
    }

    private func card(at point: CGPoint) -> Int? {
        let size = itemSize
        let i: Int
        if style == .shelf {
            guard point.y >= topInset, point.y <= topInset + size.height else { return nil }
            i = Int(floor((point.x - leading) / (size.width + spacing)))
        } else {
            let row = Int(floor((point.y - topInset) / (size.height + spacing))), column = Int(floor((point.x - leading) / (size.width + spacing)))
            guard row >= 0, column >= 0, column < columns else { return nil }
            i = row * columns + column
        }
        return items.indices.contains(i) && frame(ofCard: i).contains(point) ? i : nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let i = card(at: point) else { return super.mouseDown(with: event) } // not on a copy: it moves the tray
        let held = event.modifierFlags.intersection([.command, .shift])
        if held.contains(.command) || (held.contains(.shift) && event.clickCount == 1) { // marking; a ⇧-double-click is still a plain paste
            onModifiedClick(i, held)
            return
        }
        onSelect(i)
        pressed = (items[i].id, point)
        dragging = false
        if event.clickCount == 2 { onChoose(i, event.modifierFlags.contains(.shift)) }
    }

    override func mouseDragged(with event: NSEvent) {
        // The card pressed, by what it is: a copy arriving since then may have moved every card along.
        guard let pressed, !dragging, let index = items.firstIndex(where: { $0.id == pressed.id }) else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - pressed.at.x, point.y - pressed.at.y) > 5 else { return }
        dragging = true
        let pasteboardItems = dragItems(index)
        guard !pasteboardItems.isEmpty else { return }
        let frame = frame(ofCard: index)
        let draggingItems = pasteboardItems.enumerated().map { n, pasteboardItem -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: pasteboardItem)
            item.setDraggingFrame(frame, contents: n == 0 ? snapshot(of: frame) : nil) // one picture, however many files
            return item
        }
        beginDraggingSession(with: draggingItems, event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        pressed = nil
        dragging = false
    }

    /// A card as a picture, to drag along with the pointer.
    private func snapshot(of frame: CGRect) -> NSImage {
        guard let rep = bitmapImageRepForCachingDisplay(in: frame) else { return NSImage(size: frame.size) }
        cacheDisplay(in: frame, to: rep)
        let image = NSImage(size: frame.size)
        image.addRepresentation(rep)
        return image
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        pressed = nil
        dragging = false
        onDragEnded(operation, screenPoint)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let i = card(at: convert(event.locationInWindow, from: nil)) else { return nil }
        onSelect(i)
        return menuFor(i)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard !items.isEmpty else { return drawEmpty() }
        let size = itemSize
        let first: Int, last: Int
        if style == .shelf {
            let stride = size.width + spacing
            first = max(0, Int((dirtyRect.minX - leading) / stride))
            last = min(items.count - 1, Int((dirtyRect.maxX - leading) / stride))
        } else { // the rows of copies the dirty part touches
            let stride = size.height + spacing, n = columns
            first = max(0, Int((dirtyRect.minY - topInset) / stride)) * n
            last = min(items.count - 1, (Int((dirtyRect.maxY - topInset) / stride) + 1) * n - 1)
        }
        guard first <= last else { return }
        for i in first...last {
            switch style {
            case .shelf, .grid: drawCard(i)
            case .column: drawColumnCard(i)
            case .rows, .compactRows: drawRow(i)
            }
        }
    }

    private func drawEmpty() {
        let visible = enclosingScrollView?.contentView.bounds ?? bounds
        let title = !narrowed ? emptyTitle : query.isEmpty ? "Nothing matches the filters" : "No matches for “\(query)”"
        let note = !narrowed ? emptyNote : "Try fewer words, or part of a file name, or clear the filters (⌘F)."
        let head = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 16, weight: .semibold), .foregroundColor: NSColor.labelColor])
        let sub = NSAttributedString(string: note, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor])
        let y = visible.midY - 22
        head.draw(at: CGPoint(x: visible.midX - head.size().width / 2, y: y))
        sub.draw(at: CGPoint(x: visible.midX - sub.size().width / 2, y: y + 26))
    }


    private func drawCard(_ i: Int) { withCardLook(items[i]) { drawCardContents(i, code: $0, paint: $1) } }

    /// A code card is dark in light mode too, like an editor; a colour card is the colour itself, written on in dark or white
    /// by how light it is. Everything on them is drawn as in that mode, so the usual label colours can be read.
    private func withCardLook(_ item: ClipItem, _ draw: (CodeText.Language?, ColorValue?) -> Void) {
        let code = language(of: item)
        let paint = item.kind == .color ? ColorValue(item.text ?? "") : nil
        let name: NSAppearance.Name? = code != nil ? .darkAqua : paint.map { $0.nsColor.brightness709 > 0.62 ? .aqua : .darkAqua }
        guard let name, let appearance = NSAppearance(named: name) else { return draw(nil, nil) }
        appearance.performAsCurrentDrawingAppearance { draw(code, paint) }
    }

    private func drawCardContents(_ i: Int, code: CodeText.Language?, paint: ColorValue?) {
        let item = items[i], r = frame(ofCard: i), isSelected = i == selected
        let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let shape = NSBezierPath(roundedRect: r, xRadius: 16, yRadius: 16)
        fillCard(shape, selected: isSelected, dark: dark, fill: paint?.nsColor ?? (code != nil ? look.codeBackground : nil))

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        drawBand(item, in: CGRect(x: r.minX, y: r.minY, width: r.width, height: Self.band), dark: dark, wash: paint == nil ? nil : NSColor.black.withAlphaComponent(0.12))
        var body = CGRect(x: r.minX, y: r.minY + Self.band, width: r.width, height: r.height - Self.band - Self.footer).insetBy(dx: 12, dy: 8)
        let labelled = drawKindLabels(item, code: code, paint: paint, at: CGPoint(x: body.minX, y: body.minY))
        body = CGRect(x: body.minX, y: labelled + 6, width: body.width, height: body.maxY - labelled - 6)
        switch item.kind {
        case .text where code != nil: drawCode(item.text ?? "", language: code ?? .shell, in: body)
        case .text: drawText(item.text ?? "", in: body)
        case .link: drawLink(item.text ?? "", in: body)
        case .color where paint != nil: drawColorNames(paint ?? ColorValue(red: 0, green: 0, blue: 0), in: body)
        case .color: drawColor(item.text ?? "", in: body.insetBy(dx: -2, dy: 0))
        case .image: drawImage(item, in: body.insetBy(dx: -2, dy: 0))
        case .files: drawFiles(item, in: body)
        }
        drawFooter(item, index: i, code: code, in: CGRect(x: r.minX, y: r.maxY - Self.footer, width: r.width, height: Self.footer))
        NSGraphicsContext.restoreGraphicsState()
        strokeCard(item, in: r, radius: 16, shape: shape, selected: isSelected, dark: dark)
    }

    // MARK: Kind labels

    /// The small labels at the top of a card: what it is ("Swift" for code, else its kind) and "Pinned" for a pinned copy seen
    /// among the history. Returns where the labels end, so the card's contents start under them.
    private func drawKindLabels(_ item: ClipItem, code: CodeText.Language?, paint: ColorValue?, at origin: CGPoint) -> CGFloat {
        var labels: [(String, NSColor, NSColor)] = [(Self.kindName(item.kind, code: code).uppercased(), code == nil && paint == nil ? look.labelFill : NSColor.labelColor.withAlphaComponent(0.1), .secondaryLabelColor)]
        if pinColors[item.id] != nil, boardColor == nil { // on a pinboard's tab everything is pinned, so it isn't said
            labels.append(("PINNED", NSColor(srgbRed: 1, green: 0.82, blue: 0.16, alpha: 0.9), NSColor(srgbRed: 0.35, green: 0.25, blue: 0, alpha: 1)))
        }
        var x = origin.x
        for (text, fill, ink) in labels { x = drawLabel(text, fill: fill, ink: ink, at: CGPoint(x: x, y: origin.y)).maxX + 5 }
        return origin.y + 16
    }

    /// One small label: capitals on a rounded fill, 16 points high. Returns where it was drawn.
    @discardableResult
    private func drawLabel(_ text: String, fill: NSColor, ink: NSColor, at origin: CGPoint) -> CGRect {
        let written = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 9.5, weight: .bold), .foregroundColor: ink, .kern: 0.4])
        let chip = CGRect(x: origin.x, y: origin.y, width: ceil(written.size().width) + 12, height: 16)
        fill.setFill()
        NSBezierPath(roundedRect: chip, xRadius: 5, yRadius: 5).fill()
        written.draw(at: CGPoint(x: chip.minX + 6, y: chip.midY - written.size().height / 2))
        return chip
    }

    static func kindName(_ kind: ClipItem.Kind, code: CodeText.Language?) -> String {
        if let code { return code.title }
        switch kind {
        case .text: return "Text"
        case .link: return "Link"
        case .color: return "Colour"
        case .image: return "Picture"
        case .files: return "Files"
        }
    }

    // MARK: Code cards

    private var languages: [UUID: (text: String, language: CodeText.Language?)] = [:] // the guess for each text, made once

    /// The language of a text copy that is code, or nil; remembered per item, and guessed again if its text was edited.
    func language(of item: ClipItem) -> CodeText.Language? {
        guard item.kind == .text, let text = item.text else { return nil }
        if let known = languages[item.id], known.text == text { return known.language }
        let guess = CodeText.language(of: text)
        languages[item.id] = (text, guess)
        return guess
    }

    /// The code in a small monospaced type, its keywords, strings, comments and numbers in colour, as an editor shows it.
    private func drawCode(_ text: String, language: CodeText.Language, in r: CGRect) {
        let shown = String(text.trimmingCharacters(in: .newlines).prefix(700))
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail // one line per line of code, cut with "…" where the card ends
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let code = NSMutableAttributedString(string: shown, attributes: [.font: font, .foregroundColor: NSColor(srgbRed: 0.91, green: 0.89, blue: 0.83, alpha: 1), .paragraphStyle: style])
        for (range, token) in CodeText.tokens(in: shown, language: language) {
            code.addAttribute(.foregroundColor, value: Self.ink(for: token), range: range)
        }
        code.draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private static func ink(for token: CodeText.Token) -> NSColor {
        switch token {
        case .keyword: NSColor(srgbRed: 1, green: 0.48, blue: 0.7, alpha: 1)
        case .string: NSColor(srgbRed: 1, green: 0.83, blue: 0.47, alpha: 1)
        case .comment: NSColor(srgbRed: 0.5, green: 0.54, blue: 0.48, alpha: 1)
        case .number: NSColor(srgbRed: 0.79, green: 0.65, blue: 1, alpha: 1)
        case .tag: NSColor(srgbRed: 0.48, green: 0.82, blue: 1, alpha: 1)
        }
    }

    /// A card's soft shadow and its fill (a bigger shadow under the selected one).
    private func fillCard(_ shape: NSBezierPath, selected: Bool, dark: Bool, fill: NSColor? = nil) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = selected ? 16 : 9
        shadow.shadowOffset = NSSize(width: 0, height: 3) // this view is flipped: positive is down
        shadow.shadowColor = look.shadow(selected: selected, dark: dark)
        shadow.set()
        (fill ?? look.cardFill(dark: dark)).setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// What goes over a card's contents: the wash and ring of a marked one, the accent ring of the selected one, else a hairline edge.
    private func strokeCard(_ item: ClipItem, in r: CGRect, radius: CGFloat, shape: NSBezierPath, selected: Bool, dark: Bool) {
        if marked.contains(item.id) { // marked for a bulk action: a wash and a ring in the accent colour
            look.accent.withAlphaComponent(dark ? 0.2 : 0.13).setFill()
            shape.fill()
            look.accent.withAlphaComponent(0.8).setStroke()
            let mark = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: radius - 1, yRadius: radius - 1)
            mark.lineWidth = 2
            mark.stroke()
        }
        if selected {
            look.accent.setStroke()
            let ring = NSBezierPath(roundedRect: r.insetBy(dx: 1.5, dy: 1.5), xRadius: radius - 1.5, yRadius: radius - 1.5)
            ring.lineWidth = 3
            ring.stroke()
        } else {
            look.cardEdge(dark: dark).setStroke()
            let edge = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
            edge.lineWidth = 1
            edge.stroke()
        }
    }

    // MARK: The side panel's short card

    private static let columnBand: CGFloat = 28, columnFooter: CGFloat = 22

    /// A short, wide card: the band, one or two lines of what was copied (a swatch, a picture or the files at its left), and the
    /// footer.
    private func drawColumnCard(_ i: Int) { withCardLook(items[i]) { drawColumnContents(i, code: $0, paint: $1) } }

    private func drawColumnContents(_ i: Int, code: CodeText.Language?, paint: ColorValue?) {
        let item = items[i], r = frame(ofCard: i), isSelected = i == selected
        let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let shape = NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14)
        fillCard(shape, selected: isSelected, dark: dark, fill: paint?.nsColor ?? (code != nil ? look.codeBackground : nil))
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        drawBand(item, in: CGRect(x: r.minX, y: r.minY, width: r.width, height: Self.columnBand), dark: dark, wash: paint == nil ? nil : NSColor.black.withAlphaComponent(0.12))
        let body = CGRect(x: r.minX + 12, y: r.minY + Self.columnBand + 7, width: r.width - 24, height: r.height - Self.columnBand - Self.columnFooter - 12)
        if let code, let text = item.text {
            drawCode(text, language: code, in: body)
        } else if let paint {
            let hex = NSAttributedString(string: paint.hex, attributes: [.font: NSFont.systemFont(ofSize: 20, weight: .bold), .foregroundColor: NSColor.labelColor])
            hex.draw(at: CGPoint(x: body.minX, y: body.midY - hex.size().height / 2))
            let x = body.minX + ceil(hex.size().width) + 12
            draw(paint.string(.rgb) + "\n" + paint.string(.hsl), in: CGRect(x: x, y: body.midY - 15, width: max(0, body.maxX - x), height: 30),
                 font: .monospacedSystemFont(ofSize: 10.5, weight: .medium), color: .secondaryLabelColor, lines: 2)
        } else {
            drawColumnBody(item, in: body)
        }
        drawFooter(item, index: i, code: code, label: Self.kindName(item.kind, code: code).uppercased(), in: CGRect(x: r.minX, y: r.maxY - Self.columnFooter, width: r.width, height: Self.columnFooter))
        NSGraphicsContext.restoreGraphicsState()
        strokeCard(item, in: r, radius: 14, shape: shape, selected: isSelected, dark: dark)
    }

    private func drawColumnBody(_ item: ClipItem, in b: CGRect) {
        switch item.kind {
        case .text:
            let shown = String(trimmed(item.text).prefix(300))
            let short = !shown.contains("\n") && shown.count <= 26
            draw(shown, in: b, font: .systemFont(ofSize: short ? 17 : 13.5, weight: short ? .medium : .regular), color: .labelColor, lines: short ? 1 : 2)
        case .link:
            let text = trimmed(item.text)
            let host = (URL(string: text)?.host ?? text).replacingOccurrences(of: "www.", with: "")
            let badge = CGRect(x: b.minX, y: b.midY - 13, width: 26, height: 26)
            look.accent.withAlphaComponent(0.16).setFill()
            NSBezierPath(ovalIn: badge).fill()
            if let link = NSImage(systemSymbolName: "link", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .bold)) {
                symbol(link, in: badge, color: look.accent)
            }
            let x = b.minX + 36, width = max(0, b.maxX - x)
            let rest = text.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
            draw(host, in: CGRect(x: x, y: b.minY + 2, width: width, height: 18), font: .systemFont(ofSize: 14.5, weight: .semibold), color: .labelColor, lines: 1)
            draw(rest, in: CGRect(x: x, y: b.minY + 22, width: width, height: 15), font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor, lines: 1)
        case .color:
            let swatch = CGRect(x: b.minX, y: b.minY, width: 88, height: b.height).integral
            (ColorValue(item.text ?? "")?.nsColor ?? .systemGray).setFill()
            let shape = NSBezierPath(roundedRect: swatch.insetBy(dx: 0.5, dy: 0.5), xRadius: 8.5, yRadius: 8.5)
            shape.fill()
            NSColor.labelColor.withAlphaComponent(0.12).setStroke()
            shape.stroke()
            let written = trimmed(item.text)
            draw(written.hasPrefix("#") ? written.uppercased() : written, in: CGRect(x: swatch.maxX + 12, y: b.midY - 10, width: max(0, b.maxX - swatch.maxX - 12), height: 20),
                 font: .monospacedSystemFont(ofSize: 15, weight: .semibold), color: .labelColor, lines: 1)
        case .image:
            drawImage(item, in: b)
        case .files:
            let shown = Array(item.files.prefix(3)), icon: CGFloat = 32, step = icon * 0.62
            for (n, path) in shown.enumerated().reversed() { // the first file in front
                FileIcons.icon(forPath: path).draw(in: CGRect(x: b.minX + CGFloat(n) * step, y: b.midY - icon / 2, width: icon, height: icon), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            let x = b.minX + icon + CGFloat(max(shown.count - 1, 0)) * step + 12
            let names = item.files.prefix(2).map { ($0 as NSString).lastPathComponent }.joined(separator: "\n") + (item.files.count > 2 ? "\n+ \(item.files.count - 2) more" : "")
            draw(names, in: CGRect(x: x, y: b.minY, width: max(0, b.maxX - x), height: b.height), font: .systemFont(ofSize: 12), color: .labelColor, lines: 3)
        }
    }

    private func trimmed(_ text: String?) -> String { (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: The lines of the list and the compact tray

    /// One line: what it is (the app's icon, a swatch, a thumbnail, a file's icon), what it says, how long ago, and its ⌘ number.
    private func drawRow(_ i: Int) {
        let item = items[i], r = frame(ofCard: i), isSelected = i == selected
        let compact = style == .compactRows
        let isMarked = marked.contains(item.id)
        let ink: NSColor = isSelected ? .white : .labelColor
        let quiet: NSColor = isSelected ? NSColor.white.withAlphaComponent(0.78) : .secondaryLabelColor
        let shape = NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9)
        if isSelected {
            look.rowSelection.setFill()
            shape.fill()
        } else if isMarked {
            look.accent.withAlphaComponent(0.16).setFill()
            shape.fill()
        }
        if isMarked { // a bar along the left edge: marked for a bulk action
            (isSelected ? NSColor.white : look.accent).setFill()
            NSBezierPath(roundedRect: CGRect(x: r.minX + 3, y: r.minY + 9, width: 3, height: r.height - 18), xRadius: 1.5, yRadius: 1.5).fill()
        }

        // The right end first, so the title knows how much room it has: ⌘ number, then the age, then an abbreviation.
        var right = r.maxX - 12
        if i < 9 {
            let chip = "⌘\(i + 1)"
            let width = ceil(NSAttributedString(string: chip, attributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .medium)]).size().width) + 12
            let box = CGRect(x: right - width, y: r.midY - 9, width: width, height: 18)
            (isSelected ? NSColor.white.withAlphaComponent(0.2) : NSColor.labelColor.withAlphaComponent(0.08)).setFill()
            NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
            draw(chip, in: box.offsetBy(dx: 0, dy: 1.5), font: .systemFont(ofSize: 10.5, weight: .medium), color: quiet, lines: 1, align: .center)
            right = box.minX - 8
        }
        if !compact {
            let age = NSAttributedString(string: Age.label(for: item.date), attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: quiet])
            let width = ceil(age.size().width)
            age.draw(at: CGPoint(x: right - width, y: r.midY - age.size().height / 2))
            right -= width + 10
        }
        if (pinColors[item.id] ?? boardColor) != nil, let trigger = item.trigger, !trigger.isEmpty { // a snippet's abbreviation
            let font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold)
            let width = min(ceil(NSAttributedString(string: trigger, attributes: [.font: font]).size().width) + 12, 90)
            let box = CGRect(x: right - width, y: r.midY - 9, width: width, height: 18)
            (isSelected ? NSColor.white.withAlphaComponent(0.2) : NSColor.labelColor.withAlphaComponent(0.08)).setFill()
            NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
            draw(trigger, in: CGRect(x: box.minX + 6, y: box.minY + 2, width: width - 12, height: 14), font: font, color: ink, lines: 1)
            right = box.minX - 8
        }

        if let code = language(of: item) { // code: its language, in a small label
            let tag = NSAttributedString(string: code.title.uppercased(), attributes: [.font: NSFont.systemFont(ofSize: 9.5, weight: .bold), .kern: 0.4])
            let width = ceil(tag.size().width) + 12
            drawLabel(code.title.uppercased(), fill: isSelected ? NSColor.white.withAlphaComponent(0.2) : look.labelFill, ink: quiet, at: CGPoint(x: right - width, y: r.midY - 8))
            right -= width + 8
        }

        let side: CGFloat = compact ? 18 : 22
        let lead = CGRect(x: r.minX + 12, y: r.midY - side / 2, width: side, height: side)
        drawRowLead(item, in: lead, selected: isSelected)
        let x = lead.maxX + 10
        draw(item.label, in: CGRect(x: x, y: r.midY - 8.5, width: max(0, right - x), height: 17), font: .systemFont(ofSize: compact ? 13 : 13.5), color: ink, lines: 1)
    }

    /// The small picture at the left of a line.
    private func drawRowLead(_ item: ClipItem, in lead: CGRect, selected: Bool) {
        switch item.kind {
        case .color:
            (ColorValue(item.text ?? "")?.nsColor ?? .systemGray).setFill()
            let shape = NSBezierPath(roundedRect: lead.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            shape.fill()
            (selected ? NSColor.white.withAlphaComponent(0.6) : NSColor.labelColor.withAlphaComponent(0.15)).setStroke()
            shape.stroke()
        case .image:
            guard let files, let image = thumbnails.image(for: item, in: files) else { return }
            let size = image.size, fit = min(lead.width / size.width, lead.height / size.height)
            let box = CGRect(x: lead.midX - size.width * fit / 2, y: lead.midY - size.height * fit / 2, width: size.width * fit, height: size.height * fit).integral
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).addClip()
            image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        case .files:
            FileIcons.icon(forPath: item.files.first ?? "").draw(in: lead, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        default:
            if let icon = AppIcons.icon(for: item.appID) {
                icon.draw(in: lead, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else if let image = NSImage(systemSymbolName: (pinColors[item.id] ?? boardColor) != nil ? "pin.fill" : item.kind.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .semibold)) {
                symbol(image, in: lead, color: selected ? .white : .secondaryLabelColor)
            }
        }
    }

    /// The band along the top: the app's colour (a pinboard's, for pinned items), the app's icon and the name given to the
    /// item or the app's, and the abbreviation of a snippet or how long ago.
    private func drawBand(_ item: ClipItem, in r: CGRect, dark: Bool, wash: NSColor? = nil) {
        let pinned = pinColors[item.id] ?? boardColor
        (wash ?? (pinned ?? AppIcons.tint(for: item.appID)).withAlphaComponent(look.bandStrength(dark: dark))).setFill()
        r.fill()
        var right = r.maxX - 12
        if pinned != nil, let trigger = item.trigger, !trigger.isEmpty {
            let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
            let width = min(ceil(NSAttributedString(string: trigger, attributes: [.font: font]).size().width) + 14, 96)
            let chip = CGRect(x: right - width, y: r.midY - 10, width: width, height: 20)
            NSColor.labelColor.withAlphaComponent(0.1).setFill()
            NSBezierPath(roundedRect: chip, xRadius: 6, yRadius: 6).fill()
            draw(trigger, in: CGRect(x: chip.minX + 7, y: chip.minY + 3.5, width: width - 14, height: 14), font: font, color: NSColor.labelColor.withAlphaComponent(0.85), lines: 1)
            right = chip.minX - 8
        } else {
            let age = NSAttributedString(string: Age.label(for: item.date), attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
            let width = ceil(age.size().width)
            age.draw(at: CGPoint(x: right - width, y: r.midY - age.size().height / 2))
            right -= width + 8
        }
        var x = r.minX + 12
        if let icon = AppIcons.icon(for: item.appID) {
            icon.draw(in: CGRect(x: x, y: r.midY - 11, width: 22, height: 22), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += 28
        } else if pinned != nil, let pin = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .semibold)) {
            symbol(pin, in: CGRect(x: x, y: r.midY - 11, width: 22, height: 22), color: .secondaryLabelColor)
            x += 28
        }
        let name = item.name.flatMap { $0.isEmpty ? nil : $0 } ?? item.appName ?? (pinned != nil ? "Pinned" : "Unknown app")
        draw(name, in: CGRect(x: x, y: r.midY - 8, width: max(0, right - x), height: 16), font: .systemFont(ofSize: 12, weight: .semibold), color: .labelColor, lines: 1)
    }

    /// The type for a text card. A short text starts big and a long one small, then it steps down until its longest word fits
    /// across the card (a 25-character path with no spaces would otherwise be cut mid-word at the big size).
    static func textFont(for shown: String, width: CGFloat) -> NSFont {
        let oneLine = !shown.contains("\n")
        let start: CGFloat = oneLine && shown.count <= 28 ? 21 : (oneLine && shown.count <= 90 ? 15 : 12.5)
        let words = shown.split(whereSeparator: \.isWhitespace).map(String.init)
        var font = NSFont.systemFont(ofSize: start, weight: start == 21 ? .medium : .regular)
        for size in [CGFloat(21), 15, 12.5].filter({ $0 <= start }) {
            font = NSFont.systemFont(ofSize: size, weight: size == 21 ? .medium : .regular)
            let widest = words.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            if widest <= width { break }
        }
        return font
    }

    private func drawText(_ text: String, in r: CGRect) {
        let shown = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(700))
        draw(shown, in: r, font: Self.textFont(for: shown, width: r.width), color: .labelColor)
    }

    private func drawLink(_ text: String, in r: CGRect) {
        let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
        let host = (url?.host ?? text).replacingOccurrences(of: "www.", with: "")
        // The card's LINK label says what it is, so the address starts at the top.
        draw(host, in: CGRect(x: r.minX, y: r.minY + 2, width: r.width, height: 38), font: .systemFont(ofSize: 15, weight: .semibold), color: .labelColor, lines: 2)
        let rest = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
        draw(rest, in: CGRect(x: r.minX, y: r.minY + 44, width: r.width, height: r.height - 44), font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor)
    }

    private func drawColor(_ text: String, in r: CGRect) {
        let color = ColorValue(text)?.nsColor ?? .systemGray
        let swatch = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 9.5, yRadius: 9.5) // the 1 pt edge stays inside the swatch
        color.setFill()
        swatch.fill()
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        swatch.lineWidth = 1
        swatch.stroke()
        let ink: NSColor = color.brightness709 > 0.62 ? NSColor(white: 0, alpha: 0.75) : .white
        let written = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = NSAttributedString(string: written.hasPrefix("#") ? written.uppercased() : written,
                                       attributes: [.font: NSFont.monospacedSystemFont(ofSize: written.count > 12 ? 13 : 17, weight: .semibold), .foregroundColor: ink])
        label.draw(at: CGPoint(x: r.midX - label.size().width / 2, y: r.midY - label.size().height / 2))
    }

    /// A colour card's writing: the hex in large type at the bottom, with its RGB and HSL forms under it.
    private func drawColorNames(_ paint: ColorValue, in r: CGRect) {
        let ink = NSColor.labelColor, soft = NSColor.secondaryLabelColor
        let small = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        draw(paint.string(.hsl), in: CGRect(x: r.minX, y: r.maxY - 16, width: r.width, height: 16), font: small, color: soft, lines: 1)
        draw(paint.string(.rgb), in: CGRect(x: r.minX, y: r.maxY - 32, width: r.width, height: 16), font: small, color: soft, lines: 1)
        draw(paint.hex, in: CGRect(x: r.minX, y: r.maxY - 66, width: r.width, height: 32), font: .systemFont(ofSize: 26, weight: .bold), color: ink, lines: 1)
    }

    private func drawImage(_ item: ClipItem, in r: CGRect) {
        guard let files, let image = thumbnails.image(for: item, in: files) else { return }
        let size = image.size, fit = min(r.width / size.width, r.height / size.height)
        let box = CGRect(x: r.midX - size.width * fit / 2, y: r.midY - size.height * fit / 2, width: size.width * fit, height: size.height * fit).integral // whole pixels, so the 1 pt edge is sharp
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).addClip()
        image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.labelColor.withAlphaComponent(0.14).setStroke()
        let edge = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        edge.lineWidth = 1
        edge.stroke()
    }

    private func drawFiles(_ item: ClipItem, in r: CGRect) {
        let shown = Array(item.files.prefix(3))
        let icon: CGFloat = shown.count == 1 ? 60 : 44, step: CGFloat = shown.count == 1 ? 0 : icon * 0.66
        let rowWidth = icon + CGFloat(shown.count - 1) * step
        for (n, path) in shown.enumerated().reversed() { // the first file is in front, so it is drawn last
            let x = r.midX - rowWidth / 2 + CGFloat(n) * step
            FileIcons.icon(forPath: path).draw(in: CGRect(x: x, y: r.minY + 2, width: icon, height: icon), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let names = item.files.prefix(3).map { ($0 as NSString).lastPathComponent }.joined(separator: "\n")
        let more = item.files.count > 3 ? "\n+ \(item.files.count - 3) more" : ""
        draw(names + more, in: CGRect(x: r.minX, y: r.minY + icon + 10, width: r.width, height: r.height - icon - 10), font: .systemFont(ofSize: 11.5), color: .labelColor, align: .center)
    }

    /// The line at the bottom: what it is (and, with `label`, a kind label before it, for cards with no room for one at the top),
    /// and its ⌘ number.
    private func drawFooter(_ item: ClipItem, index: Int, code: CodeText.Language? = nil, label: String? = nil, in r: CGRect) {
        let meta: String
        switch item.kind {
        case .text where code != nil:
            let lines = (item.text ?? "").trimmingCharacters(in: .newlines).components(separatedBy: "\n").count
            meta = "\(code?.title ?? "Code") · \(lines == 1 ? "1 line" : "\(lines) lines")"
        case .text: meta = (item.text?.count ?? 0) == 1 ? "1 character" : "\((item.text?.count ?? 0).formatted()) characters"
        case .link: meta = URL(string: (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines))?.scheme.map { $0.uppercased() } ?? "Link"
        case .color: meta = "Colour"
        case .image: meta = item.imageSize.map { "\(Int($0.width)) × \(Int($0.height))" } ?? "Picture"
        case .files: meta = item.files.count == 1 ? "1 file" : "\(item.files.count) files"
        }
        let shownMeta = item.isTemplate ? "Template · " + meta : meta
        let chip = index < 9 ? "⌘\(index + 1)" : nil
        let chipWidth = chip.map { NSAttributedString(string: $0, attributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .medium)]).size().width + 12 } ?? 0
        var x = r.minX + 12
        if let label {
            x = drawLabel(label, fill: look.labelFill, ink: .secondaryLabelColor, at: CGPoint(x: x, y: r.midY - 8)).maxX + 7
            if code != nil || item.kind == .color { // the label already says it
                let tail = shownMeta.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
                return finishFooter(tail, x: x, r: r, chip: chip, chipWidth: chipWidth)
            }
        }
        finishFooter(shownMeta, x: x, r: r, chip: chip, chipWidth: chipWidth)
    }

    private func finishFooter(_ shownMeta: String, x: CGFloat, r: CGRect, chip: String?, chipWidth: CGFloat) {
        draw(shownMeta, in: CGRect(x: x, y: r.midY - 8, width: max(0, r.maxX - 12 - chipWidth - x), height: 16), font: .systemFont(ofSize: 11), color: .secondaryLabelColor, lines: 1)
        if let chip {
            let box = CGRect(x: r.maxX - 12 - chipWidth, y: r.midY - 9, width: chipWidth, height: 18)
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
            draw(chip, in: box.offsetBy(dx: 0, dy: 1.5), font: .systemFont(ofSize: 10.5, weight: .medium), color: .secondaryLabelColor, lines: 1, align: .center)
        }
    }

    // MARK: Drawing helpers

    private func draw(_ text: String, in r: CGRect, font: NSFont, color: NSColor, lines: Int? = nil, align: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping // wrapped lines, the last one cut with "…"
        style.alignment = align
        let rect = lines.map { CGRect(x: r.minX, y: r.minY, width: r.width, height: min(r.height, ceil(font.boundingRectForFont.height) * CGFloat($0))) } ?? r
        NSString(string: text).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                    attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    private func symbol(_ image: NSImage, in r: CGRect, color: NSColor) {
        let tinted = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: CGRect(x: r.midX - image.size.width / 2, y: r.midY - image.size.height / 2, width: image.size.width, height: image.size.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

