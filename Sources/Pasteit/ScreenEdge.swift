import AppKit

/// The edge of the screen that opens the clipboard when the pointer is pushed against it and held there.
enum ScreenEdge: String, CaseIterable, Identifiable {
    case left, right, top, bottom

    var id: Self { self }
    var title: String { rawValue.capitalized }

    /// How far from the edge still counts as at it, and how much of each end is left alone for macOS's hot corners.
    static let reach: CGFloat = 2, cornerRoom: CGFloat = 24

    /// Whether `point` is against this edge of the screen it is on, where no other screen goes on (the pointer can't pass that
    /// edge, so being there means pushing against it), and away from the corners. AppKit's coordinates: y goes up.
    func isPushed(at point: CGPoint, screens: [CGRect]) -> Bool {
        guard let screen = screens.first(where: { point.x >= $0.minX && point.x <= $0.maxX && point.y >= $0.minY && point.y <= $0.maxY }) else { return false }
        let beyond: CGPoint
        switch self {
        case .left:
            guard point.x <= screen.minX + Self.reach, point.y > screen.minY + Self.cornerRoom, point.y < screen.maxY - Self.cornerRoom else { return false }
            beyond = CGPoint(x: screen.minX - 1, y: point.y)
        case .right:
            guard point.x >= screen.maxX - Self.reach, point.y > screen.minY + Self.cornerRoom, point.y < screen.maxY - Self.cornerRoom else { return false }
            beyond = CGPoint(x: screen.maxX + 1, y: point.y)
        case .top:
            guard point.y >= screen.maxY - Self.reach, point.x > screen.minX + Self.cornerRoom, point.x < screen.maxX - Self.cornerRoom else { return false }
            beyond = CGPoint(x: point.x, y: screen.maxY + 1)
        case .bottom:
            guard point.y <= screen.minY + Self.reach, point.x > screen.minX + Self.cornerRoom, point.x < screen.maxX - Self.cornerRoom else { return false }
            beyond = CGPoint(x: point.x, y: screen.minY - 1)
        }
        return !screens.contains { $0.contains(beyond) }
    }
}

/// Watches the pointer while "Open from a screen edge" is on: held against the chosen edge for the chosen time, with no button
/// down, it calls `open` once; the pointer has to leave the edge before it can open again. Nothing runs while the setting is off.
final class EdgeWatcher {
    var open: () -> Void = {}
    private var monitors: [Any] = []
    private var pending: DispatchWorkItem?
    private var armed = true
    private var edge = ScreenEdge.right
    private var wait: TimeInterval = 0.4

    /// Starts, changes or stops the watch to match the settings.
    func configure(on: Bool, edge: ScreenEdge, wait: TimeInterval) {
        self.edge = edge
        self.wait = wait
        if !on { return stop() }
        guard monitors.isEmpty else { return }
        // Pointer moves over other apps come to the global monitor, over Pasteit's own windows to the local one.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in self?.moved() }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] event in self?.moved(); return event }) { monitors.append(local) }
    }

    private func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        pending?.cancel()
        pending = nil
        armed = true
    }

    private var isPushed: Bool { edge.isPushed(at: NSEvent.mouseLocation, screens: NSScreen.screens.map(\.frame)) }

    private func moved() {
        guard isPushed else {
            pending?.cancel()
            pending = nil
            armed = true
            return
        }
        guard armed, pending == nil else { return }
        // The pointer stops at the edge, so no more moves come: a timer decides, and checks again that it is still there.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            pending = nil
            guard isPushed, NSEvent.pressedMouseButtons == 0 else { return } // a drag to the edge is not a request
            armed = false
            open()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }
}
