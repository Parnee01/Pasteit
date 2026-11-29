import AppKit

/// What the preview shows for one copy: a title, a line saying where it came from, and the thing itself, large.
struct PreviewContent: Equatable {
    enum Body: Equatable {
        case text(String)
        case link(String)
        case color(String) // as written
        case image(URL?)
        case files([String])
    }

    var title: String
    var detail: String
    var body: Body

    /// Very long text is cut here: the preview is for reading, not for a whole book.
    static let textLimit = 20_000

    static func make(for item: ClipItem, files source: any ItemFiles) -> PreviewContent {
        let from = [item.appName ?? "Unknown app", Age.label(for: item.date)]
        let title = item.label.isEmpty ? "Untitled" : item.label
        switch item.kind {
        case .text:
            let all = item.text ?? ""
            let shown = String(all.prefix(textLimit)) + (all.count > textLimit ? "\n…" : "")
            return PreviewContent(title: title, detail: (from + ["\(all.count) characters"]).joined(separator: " · "), body: .text(shown))
        case .link:
            return PreviewContent(title: title, detail: from.joined(separator: " · "), body: .link(item.text ?? ""))
        case .color:
            return PreviewContent(title: title, detail: from.joined(separator: " · "), body: .color(item.text ?? ""))
        case .image:
            let size = item.imageSize.map { "\(Int($0.width)) × \(Int($0.height))" }
            return PreviewContent(title: title, detail: (from + [size].compactMap { $0 }).joined(separator: " · "), body: .image(source.imageURL(for: item)))
        case .files:
            let count = item.files.count == 1 ? "1 file" : "\(item.files.count) files"
            return PreviewContent(title: title, detail: (from + [count]).joined(separator: " · "), body: .files(item.files))
        }
    }
}

/// The preview's picture of a colour: a swatch, with the colour written in each form beneath.
private final class SwatchView: NSView {
    var color: NSColor = .systemGray { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 16, yRadius: 16)
        color.setFill()
        shape.fill()
        NSColor.labelColor.withAlphaComponent(0.14).setStroke()
        shape.stroke()
    }
}

/// The big view of one copy: text you can scroll and select, a picture, a colour with its forms, the files.
final class PreviewView: NSView {
    static let pad: CGFloat = 22, headerHeight: CGFloat = 58, cornerRadius: CGFloat = 24

    private let glass = makeGlass(cornerRadius: PreviewView.cornerRadius, veil: 0.6)
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let words = NSTextView()
    private let picture = NSImageView()
    private let swatch = SwatchView()
    private(set) var content: PreviewContent?
    /// Part of the tray (the list layout's big view), not a panel of its own: no glass behind it.
    var embedded = false { didSet { glass.isHidden = embedded } }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(glass)
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        addSubview(title)
        addSubview(detail)
        words.isEditable = false
        words.isSelectable = true
        words.drawsBackground = false
        words.textContainerInset = NSSize(width: 0, height: 2)
        words.textContainer?.lineFragmentPadding = 0 // the words line up with the title above them
        words.isVerticallyResizable = true
        words.isHorizontallyResizable = false
        words.textContainer?.widthTracksTextView = true
        scroll.documentView = words
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        addSubview(scroll)
        picture.imageScaling = .scaleProportionallyDown // a small picture stays its own size (a 64 pt icon is not blown up to blur)
        picture.imageAlignment = .alignCenter
        addSubview(picture)
        addSubview(swatch)
    }

    required init?(coder: NSCoder) { nil }

    /// Beside the lines of the list the words, the link or the colour speak for themselves: only the line saying where it came from
    /// is above them. A picture and some files keep their title.
    private var titleIsRedundant: Bool {
        guard embedded else { return false }
        switch content?.body {
        case .text, .link, .color: return true
        default: return false
        }
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        let pad = embedded ? 30 : Self.pad
        let quiet = titleIsRedundant
        title.isHidden = quiet
        title.frame = CGRect(x: pad, y: embedded ? 24 : 16, width: bounds.width - 2 * pad, height: 22)
        detail.frame = CGRect(x: pad, y: quiet ? 24 : (embedded ? 46 : 38), width: bounds.width - 2 * pad, height: 16)
        let top = quiet ? 58 : (embedded ? 74 : Self.headerHeight + 6)
        let area = CGRect(x: pad, y: top, width: bounds.width - 2 * pad, height: max(0, bounds.height - top - pad))
        picture.frame = area
        if case .color = content?.body {
            swatch.frame = CGRect(x: area.minX, y: area.minY, width: area.width, height: min(170, area.height * 0.5))
            scroll.frame = CGRect(x: area.minX, y: swatch.frame.maxY + 14, width: area.width, height: max(0, area.maxY - swatch.frame.maxY - 14))
        } else {
            scroll.frame = area
        }
        words.frame.size.width = scroll.contentSize.width
    }

    func show(_ new: PreviewContent) {
        content = new
        title.stringValue = new.title
        detail.stringValue = new.detail
        picture.isHidden = true
        swatch.isHidden = true
        scroll.isHidden = false
        switch new.body {
        case .text(let text):
            let bump: CGFloat = embedded ? 3 : 0 // beside the lines the big view is the whole point: bigger type
            setWords(text, font: Self.looksLikeCode(text) ? .monospacedSystemFont(ofSize: 13 + bump / 1.5, weight: .regular) : .systemFont(ofSize: 15 + bump))
        case .link(let url):
            setWords(url, font: .systemFont(ofSize: embedded ? 20 : 17, weight: .medium), color: .linkColor)
        case .color(let written):
            let value = ColorValue(written)
            swatch.isHidden = false
            swatch.color = value?.nsColor ?? .systemGray
            setWords(ColorValue.Format.allCases.compactMap { format in value.map { "\(format.title)   \($0.string(format))" } }.joined(separator: "\n"),
                     font: .monospacedSystemFont(ofSize: 14, weight: .regular))
        case .image(let url):
            scroll.isHidden = true
            picture.isHidden = false
            picture.image = url.flatMap { NSImage(contentsOf: $0) }
        case .files(let paths):
            setWords(paths.joined(separator: "\n"), font: .systemFont(ofSize: 14))
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func setWords(_ text: String, font: NSFont, color: NSColor = .labelColor) {
        words.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
        words.scroll(.zero)
    }

    /// Text that looks like code is shown in a fixed-width font.
    static func looksLikeCode(_ text: String) -> Bool {
        text.contains("{") || text.contains(";\n") || text.contains("\n    ") || text.contains("\n\t") || text.hasPrefix("$ ")
    }
}

/// A floating panel with the preview, above the tray. It never takes the keyboard: the tray keeps it.
final class PreviewPanel: NSPanel {
    let preview = PreviewView()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        contentView = preview
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Where the panel goes: centred over the tray, resting on its top edge, and as tall as the room above allows.
    static func frame(above tray: CGRect, in area: CGRect) -> CGRect {
        let width = min(760, area.width - 60)
        let room = area.maxY - tray.maxY - 12 - 14
        let height = max(220, min(540, room))
        let x = min(max(tray.midX - width / 2, area.minX + 14), area.maxX - width - 14)
        return CGRect(x: x, y: tray.maxY + 12, width: width, height: height)
    }

    func present(_ content: PreviewContent, above tray: CGRect) {
        let area = (NSScreen.screens.first { $0.frame.intersects(tray) } ?? NSScreen.main)?.visibleFrame ?? tray.insetBy(dx: -200, dy: -400)
        present(content, at: Self.frame(above: tray, in: area))
    }

    /// Shows the preview in `frame` (the tray's layout says where: above it, beside it, or over it).
    func present(_ content: PreviewContent, at frame: CGRect) {
        setFrame(frame, display: true)
        // Not again for what it already shows (a tray refresh would put a long text back at its top, and reload its picture).
        if !isVisible || preview.content != content { preview.show(content) }
        applySharingPreference()
        orderFrontRegardless()
        invalidateShadow()
    }
}
