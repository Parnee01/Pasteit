import AppKit

/// A button that runs a closure.
private final class ClosureButton: NSButton {
    var onClick: () -> Void = {}

    convenience init(symbol: String, tip: String, onClick: @escaping () -> Void) {
        self.init(frame: .zero)
        self.onClick = onClick
        isBordered = false
        imagePosition = .imageOnly
        toolTip = tip
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?.withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        contentTintColor = .secondaryLabelColor
        target = self
        action = #selector(fire)
    }

    @objc private func fire() { onClick() }
}

/// The drawing and the mouse of the stack's rows. It sits on top of the glass: a view's own drawing is covered by its subviews.
private final class StackCanvas: NSView {
    var entries: [StackEntry] = []
    var collecting = false
    var onPasteNow: (UUID) -> Void = { _ in }
    var onDiscard: (UUID) -> Void = { _ in }
    var onMoveToFront: (UUID) -> Void = { _ in }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var shownRows: Int { min(entries.count, StackPanelView.maxRows) }

    /// The row under a point, if any.
    func row(at point: CGPoint) -> Int? {
        let i = Int(floor((point.y - StackPanelView.headerHeight) / StackPanelView.rowHeight))
        return point.y >= StackPanelView.headerHeight && i >= 0 && i < shownRows ? i : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 2, let i = row(at: convert(event.locationInWindow, from: nil)) else { return }
        onPasteNow(entries[i].id) // double-click: that one now, out of turn
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let i = row(at: convert(event.locationInWindow, from: nil)) else { return nil }
        let id = entries[i].id, menu = NSMenu()
        menu.addItem(menuItem("Paste Now", symbol: "doc.on.clipboard") { [weak self] in self?.onPasteNow(id) })
        if i > 0 { menu.addItem(menuItem("Make It Next", symbol: "arrow.up.to.line") { [weak self] in self?.onMoveToFront(id) }) }
        menu.addItem(.separator())
        menu.addItem(menuItem("Remove", symbol: "trash") { [weak self] in self?.onDiscard(id) })
        return menu
    }

    override func draw(_ dirtyRect: NSRect) {
        let pad: CGFloat = 16, headerHeight = StackPanelView.headerHeight, rowHeight = StackPanelView.rowHeight
        draw("Paste Stack", at: CGPoint(x: pad, y: 11), font: .systemFont(ofSize: 14, weight: .semibold), color: .labelColor)
        let sub = entries.isEmpty ? "Waiting for what you copy" : "\(entries.count) left" + (collecting ? " · adding what you copy" : "")
        draw(sub, at: CGPoint(x: pad, y: 29), font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor)

        if entries.isEmpty {
            draw("Copy something to add it here.", at: CGPoint(x: pad, y: headerHeight + 8), font: .systemFont(ofSize: 13), color: .secondaryLabelColor)
        }
        for i in 0..<shownRows {
            let r = CGRect(x: 8, y: headerHeight + CGFloat(i) * rowHeight, width: bounds.width - 16, height: rowHeight)
            if i == 0 {
                NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
                NSBezierPath(roundedRect: r.insetBy(dx: 0, dy: 1), xRadius: 9, yRadius: 9).fill()
            }
            drawRow(entries[i].item, number: i + 1, next: i == 0, in: r)
        }

        let footerY = bounds.height - StackPanelView.footerHeight + 9
        draw("⌘V pastes the next · ⌃⌥⌘V pastes all", at: CGPoint(x: pad, y: footerY), font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        if entries.count > StackPanelView.maxRows {
            let more = NSAttributedString(string: "+\(entries.count - StackPanelView.maxRows) more", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
            more.draw(at: CGPoint(x: bounds.width - pad - more.size().width, y: footerY))
        }
    }

    private func drawRow(_ item: ClipItem, number: Int, next: Bool, in r: CGRect) {
        draw("\(number)", at: CGPoint(x: r.minX + 8, y: r.midY - 8), font: .monospacedDigitSystemFont(ofSize: 11, weight: .medium), color: .tertiaryLabelColor)
        let icon = CGRect(x: r.minX + 28, y: r.midY - 9, width: 18, height: 18)
        if let app = AppIcons.icon(for: item.appID) {
            app.draw(in: icon, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else if let symbol = NSImage(systemSymbolName: item.kind.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .regular)) {
            // A symbol is a template image: `set()` does not tint it (it came out black), so it is filled with the colour, at its own
            // size (not stretched to the box) and on whole pixels.
            let scale = min(1, 14 / max(symbol.size.width, symbol.size.height))
            let tinted = NSImage(size: symbol.size, flipped: false) { rect in
                symbol.draw(in: rect)
                NSColor.secondaryLabelColor.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            let target = backingAlignedRect(CGRect(x: icon.midX - symbol.size.width * scale / 2, y: icon.midY - symbol.size.height * scale / 2,
                                                   width: symbol.size.width * scale, height: symbol.size.height * scale), options: .alignAllEdgesNearest)
            tinted.draw(in: target, from: .zero, operation: .sourceOver, fraction: 0.8, respectFlipped: true, hints: nil)
        }
        let line = item.label.trimmingCharacters(in: .whitespacesAndNewlines)
        var right = r.maxX - 10
        if next {
            let tag = NSAttributedString(string: "Next", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.controlAccentColor])
            tag.draw(at: CGPoint(x: right - tag.size().width, y: r.midY - tag.size().height / 2))
            right -= tag.size().width + 8
        }
        let text = NSAttributedString(string: line.isEmpty ? "(blank)" : line, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor, .paragraphStyle: Self.truncating])
        text.draw(in: CGRect(x: icon.maxX + 8, y: r.midY - 8, width: max(0, right - icon.maxX - 8), height: 16))
    }

    private static let truncating: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    private func draw(_ text: String, at point: CGPoint, font: NSFont, color: NSColor) {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]).draw(at: point)
    }
}

/// What the Paste Stack panel shows: a header, one row for each copy waiting (the first is next), and the keys at the bottom.
final class StackPanelView: NSView {
    static let width: CGFloat = 340, rowHeight: CGFloat = 34, headerHeight: CGFloat = 50, footerHeight: CGFloat = 32
    static let maxRows = 7

    private let glass = makeGlass(cornerRadius: 20, veil: 0.6)
    private let canvas = StackCanvas()
    private lazy var undoButton = ClosureButton(symbol: "arrow.uturn.backward.circle", tip: "Put back the last one pasted") { [weak self] in self?.onUndo() }
    private lazy var endButton = ClosureButton(symbol: "xmark.circle", tip: "End the Paste Stack") { [weak self] in self?.onEnd() }

    var onUndo: () -> Void = {}
    var onEnd: () -> Void = {}
    var onPasteNow: (UUID) -> Void {
        get { canvas.onPasteNow }
        set { canvas.onPasteNow = newValue }
    }
    var onDiscard: (UUID) -> Void {
        get { canvas.onDiscard }
        set { canvas.onDiscard = newValue }
    }
    var onMoveToFront: (UUID) -> Void {
        get { canvas.onMoveToFront }
        set { canvas.onMoveToFront = newValue }
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(glass)
        addSubview(canvas) // above the glass, or the glass would cover what it draws
        addSubview(undoButton)
        addSubview(endButton)
    }

    required init?(coder: NSCoder) { nil }

    var entries: [StackEntry] { canvas.entries }
    var collecting: Bool { canvas.collecting }
    var shownRows: Int { canvas.shownRows }

    /// The height for `rows` rows (an empty stack still shows one line saying what to do).
    static func height(rows: Int) -> CGFloat { headerHeight + CGFloat(max(rows, 1)) * rowHeight + footerHeight }

    func update(entries: [StackEntry], collecting: Bool, canUndo: Bool) {
        canvas.entries = entries
        canvas.collecting = collecting
        undoButton.isEnabled = canUndo
        undoButton.alphaValue = canUndo ? 1 : 0.35
        canvas.needsDisplay = true
        needsLayout = true
    }

    func row(at point: CGPoint) -> Int? { canvas.row(at: point) }

    override func layout() {
        super.layout()
        glass.frame = bounds
        canvas.frame = bounds
        endButton.frame = CGRect(x: bounds.width - 40, y: 12, width: 26, height: 26)
        undoButton.frame = CGRect(x: bounds.width - 70, y: 12, width: 26, height: 26)
    }
}

/// The panel with the stack in it: bottom right of the screen the pointer is on, above everything but never taking the keyboard.
final class StackPanel: NSPanel {
    let content = StackPanelView()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        contentView = content
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Sized for its rows and kept at the bottom right; it stays where it is once shown, growing and shrinking upward.
    func place() {
        let height = StackPanelView.height(rows: content.shownRows)
        if isVisible {
            setFrame(CGRect(x: frame.minX, y: frame.minY, width: StackPanelView.width, height: height), display: true)
            return
        }
        let mouse = NSEvent.mouseLocation
        let area = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main)?.visibleFrame ?? .zero
        setFrame(CGRect(x: area.maxX - StackPanelView.width - 16, y: area.minY + 16, width: StackPanelView.width, height: height), display: true)
        applySharingPreference()
        orderFrontRegardless()
    }
}

/// Shows a Paste Stack in the panel.
final class StackPanelPresenter: StackPresenter {
    let panel = StackPanel()
    /// True while the tray is open. The tray and this panel both sit at the bottom of the screen, so the panel would be drawn
    /// over the tray's corner (and above it: it is the same level or higher). It keeps its rows up to date meanwhile.
    private(set) var suspended = false

    func show(_ stack: PasteStack) {
        panel.content.update(entries: stack.entries, collecting: stack.collecting, canUndo: stack.canUndo)
        if !suspended { panel.place() }
    }

    func hide() { panel.orderOut(nil) }

    /// The tray opens: the panel goes away, the stack goes on.
    func suspend() {
        suspended = true
        panel.orderOut(nil)
    }

    /// The tray closed: the panel comes back if a stack is still running.
    func resume(stackIsRunning: Bool) {
        suspended = false
        if stackIsRunning { panel.place() }
    }
}
