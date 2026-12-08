import AppKit
import UniformTypeIdentifiers

/// How long ago something was copied, in a word or two.
enum Age {
    static func label(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if calendar.isDate(date, inSameDayAs: now) { return "\(Int(seconds / 3600))h" }
        let today = calendar.startOfDay(for: now)
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        if let weekAgo = calendar.date(byAdding: .day, value: -6, to: today), date >= weekAgo {
            return calendar.shortWeekdaySymbols[calendar.component(.weekday, from: date) - 1]
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = calendar.component(.year, from: date) == calendar.component(.year, from: now) ? "d MMM" : "d MMM yyyy"
        return formatter.string(from: date)
    }
}

extension NSColor {
    /// How bright the colour looks, 0 (black) to 1 (white): to pick text that reads on it.
    var brightness709: CGFloat {
        guard let c = usingColorSpace(.sRGB) else { return 0.5 }
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
    }
}

/// The icon of the app a copy came from, and the colour that icon mostly is (it tints the card's top band).
enum AppIcons {
    private static var icons: [String: NSImage] = [:]
    private static var tints: [String: NSColor] = [:]

    static func icon(for appID: String?) -> NSImage? {
        guard let appID else { return nil }
        if let known = icons[appID] { return known }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[appID] = icon
        return icon
    }

    /// The app's name as Finder shows it; the last part of its bundle ID if the app isn't installed.
    static func name(for appID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) else { return appID.split(separator: ".").last.map(String.init) ?? appID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func tint(for appID: String?) -> NSColor {
        guard let appID else { return .systemGray }
        if let known = tints[appID] { return known }
        let tint = icon(for: appID).map(averageColor) ?? .systemGray
        tints[appID] = tint
        return tint
    }

    /// The icon's colour averaged over its opaque pixels.
    private static func averageColor(of image: NSImage) -> NSColor {
        let side = 16
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return .systemGray }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        var red = 0.0, green = 0.0, blue = 0.0, weight = 0.0
        for y in 0..<side {
            for x in 0..<side {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let a = Double(c.alphaComponent)
                red += Double(c.redComponent) * a
                green += Double(c.greenComponent) * a
                blue += Double(c.blueComponent) * a
                weight += a
            }
        }
        guard weight > 0 else { return .systemGray }
        return NSColor(deviceRed: red / weight, green: green / weight, blue: blue / weight, alpha: 1)
    }
}

/// A file's icon: its own when it is there, else the one for its type (a copied file may be gone since).
enum FileIcons {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(forPath path: String) -> NSImage {
        if let known = cache.object(forKey: path as NSString) { return known }
        let icon: NSImage
        if FileManager.default.fileExists(atPath: path) {
            icon = NSWorkspace.shared.icon(forFile: path)
        } else {
            icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: (path as NSString).pathExtension) ?? .data)
        }
        cache.setObject(icon, forKey: path as NSString)
        return icon
    }
}

/// The small copies of pictures, kept in memory while the panel shows them.
final class ThumbnailCache {
    private let cache = NSCache<NSString, NSImage>()

    func image(for item: ClipItem, in store: any ItemFiles) -> NSImage? {
        let key = (item.imageFile ?? item.id.uuidString) as NSString // a turned picture is a new file: nothing stale
        if let known = cache.object(forKey: key) { return known }
        guard let url = store.thumbnailURL(for: item), let image = NSImage(contentsOf: url) ?? store.imageURL(for: item).flatMap({ NSImage(contentsOf: $0) }) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// A short message at the top right of the screen with the pointer: what Pasteit just did, or why it can't.
final class Toast {
    static let shared = Toast()
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private var hiding: DispatchWorkItem?

    private init() {
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
    }

    static func show(_ text: String, symbol: String = "checkmark", tint: NSColor = .systemGreen, detail: String? = nil) {
        shared.display(text, symbol: symbol, tint: tint, detail: detail)
    }

    private func display(_ text: String, symbol: String, tint: NSColor, detail: String?) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        let view = ToastView(text, symbol: symbol, tint: tint, detail: detail), size = view.intrinsicContentSize
        let area = screen.visibleFrame
        hiding?.cancel()
        panel.applySharingPreference()
        panel.contentView = view
        // Fully visible at once, also stopping a fade-out still running from the toast before (it would fade this one away).
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.alphaValue = 1
        panel.setFrame(CGRect(x: area.maxX - size.width - 14, y: area.maxY - size.height - 14, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        let hide = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; self.panel.animator().alphaValue = 0 }) {
                if self.panel.alphaValue < 0.01 { self.panel.orderOut(nil) }
            }
        }
        hiding = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + (detail == nil ? 1.6 : 3.2), execute: hide)
    }
}

extension NSWindow {
    /// Asks macOS to leave this window out of screen sharing, recordings and screenshots, or not.
    func setHiddenFromSharing(_ hidden: Bool) { sharingType = hidden ? .none : .readOnly }

    /// As the setting says.
    func applySharingPreference() { setHiddenFromSharing(Prefs.hideFromSharing) }
}

/// A veil of the window's own colour, or of a look's colours (TrayLook.veil) from top to bottom. It is drawn by a view of its
/// own because a view's own drawing is hidden by its subviews.
final class GlassVeil: NSView {
    let alpha: CGFloat, radius: CGFloat
    var colors: [NSColor]? { didSet { needsDisplay = true } }

    init(alpha: CGFloat, radius: CGFloat) {
        self.alpha = alpha
        self.radius = radius
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil } // never in the way of the mouse

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        if let colors, let gradient = NSGradient(colors: colors) { return gradient.draw(in: shape, angle: -90) } // top to bottom
        NSColor.windowBackgroundColor.withAlphaComponent(alpha).setFill()
        shape.fill()
    }
}

/// The bottom layer of Pasteit's panels: glass where macOS 26 has it, a blurred material before, and over it a veil of the
/// window's colour. Glass turns light or dark by what is behind it, while the text on it follows the system appearance: with
/// the Mac in dark mode and a white page behind, white text sat on light glass and could not be read. The veil follows the
/// same appearance as the text, so the two always contrast. `veil` is how strong it is (0 to 1).
final class GlassBackground: NSView {
    let base: NSView
    let veil: GlassVeil

    init(cornerRadius: CGFloat, veil strength: CGFloat) {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            base = glass
        } else {
            let hud = NSVisualEffectView()
            hud.material = .popover
            hud.state = .active
            hud.wantsLayer = true
            hud.layer?.cornerRadius = cornerRadius
            hud.layer?.masksToBounds = true
            base = hud
        }
        veil = GlassVeil(alpha: strength, radius: cornerRadius)
        super.init(frame: .zero)
        addSubview(base)
        addSubview(veil) // above the glass, below whatever is drawn on the panel
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        base.frame = bounds
        veil.frame = bounds
    }
}

func makeGlass(cornerRadius: CGFloat, veil: CGFloat = 0.5) -> GlassBackground { GlassBackground(cornerRadius: cornerRadius, veil: veil) }

private final class ToastView: NSView {
    private let glass = makeGlass(cornerRadius: 22, veil: 0.82) // a small note over any page: read before it is pretty
    private let words: NSAttributedString, symbol: NSImage?, tint: NSColor, note: NSAttributedString?

    init(_ text: String, symbol: String, tint: NSColor, detail: String?) {
        words = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor])
        note = detail.map { NSAttributedString(string: $0, attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.secondaryLabelColor]) }
        self.symbol = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .bold))
        self.tint = tint
        super.init(frame: .zero)
        addSubview(glass)
        let ink = ToastInk(self)
        addSubview(ink)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        let width = max(words.size().width, note?.size().width ?? 0)
        return NSSize(width: ceil(width) + 66, height: note == nil ? 44 : 58)
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        subviews.last?.frame = bounds
    }

    func drawContents(in bounds: NSRect) {
        let dot = CGRect(x: 8, y: (bounds.height - 28) / 2, width: 28, height: 28)
        tint.withAlphaComponent(0.18).setFill()
        NSBezierPath(ovalIn: dot).fill()
        if let symbol {
            let tinted = NSImage(size: symbol.size, flipped: false) { rect in
                symbol.draw(in: rect)
                self.tint.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: CGRect(x: dot.midX - symbol.size.width / 2, y: dot.midY - symbol.size.height / 2, width: symbol.size.width, height: symbol.size.height),
                        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let size = words.size(), x = dot.maxX + 10
        if let note {
            words.draw(at: CGPoint(x: x, y: bounds.height / 2 - size.height + 1))
            note.draw(at: CGPoint(x: x, y: bounds.height / 2 + 1))
        } else {
            words.draw(at: CGPoint(x: x, y: (bounds.height - size.height) / 2))
        }
    }
}

/// What is written on the toast's glass, above it.
private final class ToastInk: NSView {
    private unowned let owner: ToastView
    init(_ owner: ToastView) {
        self.owner = owner
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) { owner.drawContents(in: bounds) }
}
