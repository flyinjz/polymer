// Canvas: immediate-mode drawing inside the retained tree (spectrum bars,
// the EQ response graph, waveforms). The renderer records into the node's
// own command list, which is replayed into the display list each frame; it
// runs again only when the view was evaluated again or its size changed, so
// an unchanged canvas costs a copy of its commands and damages nothing.
import PolymerBase
import PolymerRender
import PolymerText

/// Where a canvas draws: paths, rectangles and text, in the canvas's own
/// coordinates (0,0 is its top-left corner, in points). SwiftUI's `GraphicsContext`.
public struct GraphicsContext {
    /// What a fill or stroke paints with.
    public enum Shading: Equatable, Sendable {
        case color(Color)
    }

    enum Command {
        case rect(Rect, Color)
        case path(Path, Color)
        case glyphs([PositionedGlyph], FontFace, Double, Point, Color, TextRenderingOptions)
    }

    var commands: [Command]
    /// The environment of the canvas: `draw(_:at:anchor:)` takes its font and colour from here.
    public let environment: EnvironmentValues
    /// Multiplies the opacity of everything drawn after it is set (0...1).
    public var opacity: Double = 1
    private var origin = Point.zero

    init(commands: [Command], environment: EnvironmentValues) {
        self.commands = commands; self.environment = environment
    }

    /// Moves everything drawn after it by (x, y) points.
    public mutating func translateBy(x: Double, y: Double) { origin = origin + Point(x: x, y: y) }

    private func color(_ s: Shading) -> Color {
        switch s { case .color(let c): return opacity < 1 ? c.opacity(min(max(opacity, 0), 1)) : c }
    }

    private func moved(_ r: Rect) -> Rect { r.offsetBy(dx: origin.x, dy: origin.y) }

    /// Fills `path` (non-zero winding). A path made with `Path(rect:)` is recorded as a rectangle, the cheapest fill.
    public mutating func fill(_ path: Path, with shading: Shading) {
        let c = color(shading)
        guard c.opacity > 0, !path.isEmpty else { return }
        if let r = Self.axisRect(path) { commands.append(.rect(moved(r), c)); return }
        commands.append(.path(origin == .zero ? path : path.applying(.translation(x: origin.x, y: origin.y)), c))
    }

    /// Strokes `path` with a line `lineWidth` points wide (butt ends, round joins).
    public mutating func stroke(_ path: Path, with shading: Shading, lineWidth: Double = 1) {
        let c = color(shading)
        guard c.opacity > 0, lineWidth > 0, !path.isEmpty else { return }
        let outline = Self.strokeOutline(path, width: lineWidth)
        guard !outline.isEmpty else { return }
        commands.append(.path((origin == .zero ? outline : outline.applying(.translation(x: origin.x, y: origin.y))), c))
    }

    /// Draws one line of `text` in the canvas's font and foreground colour, with the point of
    /// its box given by `anchor` (`.center` by default) at `point`.
    public mutating func draw(_ text: Text, at point: Point, anchor: UnitPoint = .center) {
        guard let font = environment.font else {
            Logger("PolymerUI").warning("Canvas draws Text(\"\(text.string)\") without a font; set .font(...) on the Canvas or an ancestor")
            return
        }
        let c = color(.color(environment.foregroundColor))
        guard c.opacity > 0, let line = TextLayout.lines(text.string, font: font.face, pixelSize: font.size, maxWidth: nil, lineLimit: 1).first else { return }
        // Snapped to whole pixels as `Text` is (the canvas's own origin is pixel-aligned).
        let s = environment.displayScale
        let x = ((point.x + origin.x - line.width * anchor.x) * s).rounded() / s
        let baseline = ((point.y + origin.y - font.lineHeight * anchor.y + font.ascent) * s).rounded() / s
        commands.append(.glyphs(line.glyphs, font.face, font.size, Point(x: x, y: baseline), c, environment.textRendering))
    }

    /// The rectangle `path` describes when it is exactly one axis-aligned rectangle.
    static func axisRect(_ path: Path) -> Rect? {
        let e = path.elements
        guard e.count == 5, case .move(let a) = e[0], case .line(let b) = e[1], case .line(let c) = e[2],
              case .line(let d) = e[3], case .close = e[4] else { return nil }
        guard a.y == b.y, b.x == c.x, c.y == d.y, d.x == a.x, a.x < b.x, a.y < d.y else { return nil }
        return Rect(x: a.x, y: a.y, width: b.x - a.x, height: d.y - a.y)
    }

    /// The area a stroke covers, as quads along each flattened segment plus octagons at
    /// the joints, all wound the same way so the non-zero fill unites them.
    static func strokeOutline(_ path: Path, width: Double) -> Path {
        let h = width / 2
        var out = Path()
        for poly in polylines(path) {
            guard poly.count > 1 else { continue }
            for i in 1..<poly.count {
                let p0 = poly[i - 1], p1 = poly[i]
                let dx = p1.x - p0.x, dy = p1.y - p0.y
                let len = (dx * dx + dy * dy).squareRoot()
                guard len > 0 else { continue }
                let nx = -dy / len * h, ny = dx / len * h
                out.move(to: Point(x: p0.x + nx, y: p0.y + ny))
                out.line(to: Point(x: p1.x + nx, y: p1.y + ny))
                out.line(to: Point(x: p1.x - nx, y: p1.y - ny))
                out.line(to: Point(x: p0.x - nx, y: p0.y - ny))
                out.close()
                if i < poly.count - 1 {
                    // Round-ish join, wound like the quads (decreasing angle).
                    for k in 0..<8 {
                        let a = -Double(k) * Double.pi / 4
                        let q = Point(x: p1.x + h * Math.cos(a), y: p1.y + h * Math.sin(a))
                        if k == 0 { out.move(to: q) } else { out.line(to: q) }
                    }
                    out.close()
                }
            }
        }
        return out
    }

    /// The path as open polylines (a closed subpath ends at its start), curves cut into short lines.
    static func polylines(_ path: Path) -> [[Point]] {
        var out: [[Point]] = []
        var cur: [Point] = []
        var last = Point.zero, start = Point.zero
        func steps(_ a: Point, _ b: Point) -> Int {
            let d = b - a
            return max(1, min(64, Int(((d.x * d.x + d.y * d.y).squareRoot() / 2).rounded(.up))))
        }
        for e in path.elements {
            switch e {
            case .move(let p):
                if cur.count > 1 { out.append(cur) }
                cur = [p]; last = p; start = p
            case .line(let p):
                cur.append(p); last = p
            case .quad(let c, let p):
                let n = steps(last, c) + steps(c, p)
                for k in 1...n {
                    let t = Double(k) / Double(n), u = 1 - t
                    cur.append(Point(x: u * u * last.x + 2 * u * t * c.x + t * t * p.x, y: u * u * last.y + 2 * u * t * c.y + t * t * p.y))
                }
                last = p
            case .cubic(let c1, let c2, let p):
                let n = steps(last, c1) + steps(c1, c2) + steps(c2, p)
                for k in 1...n {
                    let t = Double(k) / Double(n), u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, cc = 3 * u * t * t, d = t * t * t
                    cur.append(Point(x: a * last.x + b * c1.x + cc * c2.x + d * p.x, y: a * last.y + b * c1.y + cc * c2.y + d * p.y))
                }
                last = p
            case .close:
                if !cur.isEmpty { cur.append(start) }
                if cur.count > 1 { out.append(cur) }
                cur = [start]; last = start
            }
        }
        if cur.count > 1 { out.append(cur) }
        return out
    }
}

/// A view that draws with a closure (SwiftUI's `Canvas`). The renderer runs when the
/// view is evaluated again or its size changes, not every frame; drive it from a
/// `TimelineView` or state for animation.
///
///     Canvas { context, size in
///         context.fill(Path(rect: Rect(x: 0, y: 0, width: size.width, height: 4)), with: .color(.white))
///     }
public struct Canvas: View, PrimitiveView {
    let renderer: @MainActor (inout GraphicsContext, Size) -> Void

    public init(renderer: @escaping @MainActor (inout GraphicsContext, Size) -> Void) {
        self.renderer = renderer
    }

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? CanvasNode) ?? CanvasNode()
        n.isInert = !c.environment.allowsHitTesting
        n.renderer = renderer
        n.environment = c.environment
        n.isStale = true
        return n
    }
}

final class CanvasNode: Node {
    var renderer: (@MainActor (inout GraphicsContext, Size) -> Void)?
    var environment = EnvironmentValues()
    var isStale = true
    private var commands: [GraphicsContext.Command] = []
    private var renderedSize = Size(width: -1, height: -1)
    /// Times the renderer ran, for checks.
    private(set) var renders = 0

    override var role: String { "Canvas" }
    override var isHitTarget: Bool { true }
    override func sizeThatFits(_ p: ProposedViewSize) -> Size { p.replacingUnspecified(Size(width: 10, height: 10)) }

    override func draw(_ list: inout DisplayList) {
        guard list.isVisible(frame) else { return }
        if isStale || frame.size != renderedSize, let renderer {
            commands.removeAll(keepingCapacity: true)
            var ctx = GraphicsContext(commands: commands, environment: environment)
            commands = []   // the context holds the only reference, so appending doesn't copy
            renderer(&ctx, frame.size)
            commands = ctx.commands
            isStale = false
            renderedSize = frame.size
            renders += 1
        }
        list.clipped(to: frame) { l in
            l.translated(by: frame.origin) { l in
                for cmd in commands {
                    switch cmd {
                    case .rect(let r, let c): l.fill(r, c)
                    case .path(let p, let c): l.fill(p, c)
                    case .glyphs(let g, let f, let s, let at, let c, let o): l.drawGlyphs(g, font: f, size: s, at: at, color: c, options: o)
                    }
                }
            }
        }
    }
}
