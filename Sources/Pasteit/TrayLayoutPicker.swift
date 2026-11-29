import SwiftUI

/// Settings: the five ways to show the tray as small pictures, to pick one, with the edge to open at for the two that have a choice.
struct TrayLayoutPicker: View {
    @AppStorage(Prefs.trayLayoutKey) private var layoutName = TrayLayout.shelf.rawValue
    @AppStorage(Prefs.shelfAtTopKey) private var shelfAtTop = false
    @AppStorage(Prefs.sideAtLeftKey) private var sideAtLeft = false

    private var chosen: TrayLayout { TrayLayout(rawValue: layoutName) ?? .shelf }

    private func atStart(_ layout: TrayLayout) -> Bool { layout == .shelf ? shelfAtTop : layout == .side ? sideAtLeft : false }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80, maximum: 96), spacing: 8, alignment: .top)], alignment: .leading, spacing: 8) {
                ForEach(TrayLayout.allCases) { layout in tile(layout) }
            }
            Text(chosen.note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let edges = chosen.edgeNames {
                Picker("Opens at", selection: Binding(get: { atStart(chosen) }, set: { setEdge($0) })) {
                    Text(edges.usual).tag(false)
                    Text(edges.other).tag(true)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
        }
        .padding(.vertical, 4)
    }

    private func setEdge(_ start: Bool) {
        switch chosen {
        case .shelf: shelfAtTop = start
        case .side: sideAtLeft = start
        default: break
        }
    }

    private func tile(_ layout: TrayLayout) -> some View {
        let selected = layout == chosen
        return Button { layoutName = layout.rawValue } label: {
            VStack(spacing: 6) {
                LayoutDiagram(layout: layout, atStart: atStart(layout))
                    .frame(width: 66, height: 44)
                Text(layout.title)
                    .font(.caption2)
                    .fontWeight(selected ? .semibold : .regular)
                    .multilineTextAlignment(.center)
                    .frame(width: 70, height: 26, alignment: .top)
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 12).fill(selected ? Color.accentColor.opacity(0.13) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(layout.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// A tiny screen with the tray drawn where the layout puts it, in the shape it has (cards, lines or a column).
struct LayoutDiagram: View {
    let layout: TrayLayout
    var atStart = false

    var body: some View {
        Canvas { context, size in
            let screen = CGRect(origin: .zero, size: size)
            context.fill(Path(roundedRect: screen, cornerRadius: 6), with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.85, blue: 0.45), Color(red: 0.9, green: 0.62, blue: 0.2)]),
                                                                                              startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
            context.fill(Path(roundedRect: CGRect(x: size.width * 0.1, y: size.height * 0.16, width: size.width * 0.8, height: size.height * 0.62), cornerRadius: 3), with: .color(.white.opacity(0.45)))
            let tray = trayRect(in: size)
            context.fill(Path(roundedRect: tray, cornerRadius: 4), with: .color(Color(white: 0.13, opacity: 0.92)))
            drawContents(in: tray, context: &context)
        }
    }

    private func trayRect(in size: CGSize) -> CGRect {
        let w = size.width, h = size.height
        switch layout {
        case .shelf: return CGRect(x: w * 0.05, y: atStart ? h * 0.06 : h * 0.60, width: w * 0.9, height: h * 0.34)
        case .side: return CGRect(x: atStart ? w * 0.04 : w * 0.68, y: h * 0.06, width: w * 0.28, height: h * 0.88)
        case .grid: return CGRect(x: w * 0.16, y: h * 0.13, width: w * 0.68, height: h * 0.74)
        case .list: return CGRect(x: w * 0.12, y: h * 0.14, width: w * 0.76, height: h * 0.72)
        case .compact: return CGRect(x: w * 0.60, y: h * 0.07, width: w * 0.30, height: h * 0.62)
        }
    }

    private func drawContents(in tray: CGRect, context: inout GraphicsContext) {
        let card = GraphicsContext.Shading.color(.white.opacity(0.82)), accent = GraphicsContext.Shading.color(.accentColor)
        func box(_ r: CGRect, _ shading: GraphicsContext.Shading, _ radius: CGFloat = 1.5) { context.fill(Path(roundedRect: r, cornerRadius: radius), with: shading) }
        let inner = tray.insetBy(dx: tray.width * 0.05, dy: tray.height * 0.12)
        switch layout {
        case .shelf:
            let n = 4, gap = inner.width * 0.04, w = (inner.width - gap * CGFloat(n - 1)) / CGFloat(n)
            for i in 0..<n { box(CGRect(x: inner.minX + CGFloat(i) * (w + gap), y: inner.minY, width: w, height: inner.height), i == 1 ? accent : card, 2) }
        case .side:
            let n = 3, gap = inner.height * 0.07, h = (inner.height - gap * CGFloat(n - 1)) / CGFloat(n)
            for i in 0..<n { box(CGRect(x: inner.minX, y: inner.minY + CGFloat(i) * (h + gap), width: inner.width, height: h), i == 1 ? accent : card, 2) }
        case .grid:
            let columns = 3, rows = 2, gap = inner.width * 0.05
            let w = (inner.width - gap * CGFloat(columns - 1)) / CGFloat(columns), h = (inner.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
            for r in 0..<rows { for c in 0..<columns { box(CGRect(x: inner.minX + CGFloat(c) * (w + gap), y: inner.minY + CGFloat(r) * (h + gap), width: w, height: h), r == 0 && c == 1 ? accent : card, 2) } }
        case .list:
            let listWidth = inner.width * 0.42, n = 5, gap = inner.height * 0.06, h = (inner.height - gap * CGFloat(n - 1)) / CGFloat(n)
            for i in 0..<n { box(CGRect(x: inner.minX, y: inner.minY + CGFloat(i) * (h + gap), width: listWidth, height: h), i == 1 ? accent : card.self, 1.5) }
            box(CGRect(x: inner.minX + listWidth + inner.width * 0.06, y: inner.minY, width: inner.width - listWidth - inner.width * 0.06, height: inner.height), card, 2)
        case .compact:
            let n = 5, gap = inner.height * 0.07, h = (inner.height - gap * CGFloat(n - 1)) / CGFloat(n)
            for i in 0..<n { box(CGRect(x: inner.minX, y: inner.minY + CGFloat(i) * (h + gap), width: inner.width, height: h), i == 1 ? accent : card, 1) }
        }
    }
}
