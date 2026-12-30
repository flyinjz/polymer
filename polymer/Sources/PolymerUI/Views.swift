// Built-in leaf views: Text, Color, Rectangle, Spacer, Divider.
import PolymerBase
import PolymerText
import PolymerRender

/// Text in the environment's font and colour. Wraps to the width it is
/// offered; `lineLimit`, or a height too short for every line, caps the
/// lines and cuts the rest with an ellipsis (where: `.truncationMode`).
/// `Text + Text` joins styled parts into one paragraph.
public struct Text: View, PrimitiveView {
    struct Run: Equatable { var string: String; var attributes: TextRunAttributes }
    let string: String
    var attributes = TextRunAttributes()
    /// Parts joined after the first with `+`.
    var rest: [Run] = []
    public init(_ string: String) { self.string = string }

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? TextNode) ?? TextNode()
        n.isInert = !c.environment.allowsHitTesting
        let e = c.environment
        let first = resolved(string, attributes, e)
        let others = rest.isEmpty ? [] : rest.map { resolved($0.string, $0.attributes, e) }
        n.update(first, others, lineLimit: e.lineLimit, truncation: e.textAttributes.truncationMode)
        if n.colorAnimation.set(first.color, animation: c.animation) { c.tree.registerAnimatable(n) }
        n.options = e.textRendering
        n.alignment = e.multilineTextAlignment
        n.shadow = e.textAttributes.shadow
        return n
    }
}

final class TextNode: Node, AnimatableTicking {
    /// The first run's colour as drawn: it glides to a new colour set under an animation.
    var colorAnimation = AnimatedColor(.white)
    var isAnimating: Bool { colorAnimation.isActive }
    func tick(_ dt: Double) -> Bool { colorAnimation.step(dt) }
    private(set) var first = ResolvedTextRun(string: "", font: nil, color: .white, style: .plain)
    /// Runs after the first (`Text + Text`); empty for plain text.
    private(set) var others: [ResolvedTextRun] = []
    private(set) var lineLimit: Int?
    private(set) var truncation: TextTruncationMode = .tail
    var string: String { others.isEmpty ? first.string : others.reduce(first.string) { $0 + $1.string } }
    var font: Font? { first.font }
    var color: Color { first.color }
    var options: TextRenderingOptions = .standard
    var alignment: TextAlignment = .leading
    var shadow: TextShadow?
    /// Line layouts for recent widths (points) and line limits; emptied when the text, font or limit changes.
    private var layouts: [(width: Double?, limit: Int?, lines: [TextLine])] = []
    private var configured = false

    func update(_ first: ResolvedTextRun, _ others: [ResolvedTextRun], lineLimit: Int?, truncation: TextTruncationMode) {
        if configured, first == self.first, others == self.others, lineLimit == self.lineLimit, truncation == self.truncation { return }
        let relayout = !configured || first.string != self.first.string || first.font != self.first.font
            || first.style != self.first.style || others != self.others || lineLimit != self.lineLimit || truncation != self.truncation
        configured = true
        self.first = first; self.others = others; self.lineLimit = lineLimit; self.truncation = truncation
        if relayout { layouts.removeAll(keepingCapacity: true); partsCache.removeAll() }
        if first.font == nil || others.contains(where: { $0.font == nil }) {
            Logger("PolymerUI").warning("Text(\"\(string)\") has no font; set one with .font(Font(face, size:)) on it or an ancestor")
        }
    }

    override var role: String { "Text" }
    override var detail: String { "\"\(string)\"" }
    override var isHitTarget: Bool { true }

    /// Lines wrapped to `width` points (nil: only explicit line breaks). Offered
    /// a `height` too short for them all, the text keeps the lines that fit (at
    /// least one) and the last of them ends in an ellipsis, as in SwiftUI.
    func lines(_ font: Font, width: Double?, height: Double?) -> [TextLine] {
        var all = layout(font, width: width, limit: lineLimit)
        // Frames snap to whole pixels, so at 125 % or 150 % a text is offered up to a pixel less than it asked for: that
        // neither wraps nor cuts it.
        if let width, all.count > 1 || all.contains(where: \.truncated) {
            let whole = layout(font, width: nil, limit: lineLimit)
            if whole.allSatisfy({ !$0.truncated && $0.width <= width + 1 / scale }) { all = whole }
        }
        let line = lineHeight(font)
        // A font of size 0 (a view squeezed to nothing) has no lines to count.
        guard let height, height.isFinite, line > 0 else { return all }
        let fit = max(1, Int(min(1e9, (height + 1e-6) / line)))
        return all.count > fit ? layout(font, width: width, limit: fit) : all
    }

    /// Lines for a width and a line limit; recent answers are kept.
    private func layout(_ font: Font, width: Double?, limit: Int?) -> [TextLine] {
        for l in layouts where l.width == width && l.limit == limit { return l.lines }
        // Lines that wrapped no tighter than this width allows are its answer too.
        if let width {
            for l in layouts where l.limit == limit && l.width ?? .infinity >= width && TextLayout.holds(l.lines, in: width) {
                return l.lines
            }
        }
        let l: [TextLine]
        let resolved = resolvedRuns(font)
        if resolved.count == 1 && resolved[0].font.face === font.face && resolved[0].font.size == font.size {
            l = TextLayout.lines(first.string, font: font.face, pixelSize: font.size, maxWidth: width, lineLimit: limit,
                                 style: first.style, truncation: truncation)
        } else {
            let runs = resolved.map { TextRun($0.string, font: $0.font.face, pixelSize: $0.font.size, style: $0.style) }
            l = TextLayout.lines(runs: runs, maxWidth: width, lineLimit: limit, truncation: truncation)
        }
        if layouts.count >= 6 { layouts.removeFirst() }
        layouts.append((width, limit, l))
        return l
    }

    /// Expands `first` + `others` across `Font.fallbacks` only when a scalar is missing from its face.
    private func resolvedRuns(_ font: Font) -> [(string: String, font: Font, color: Color, usePrimaryColor: Bool, style: TextStyle)] {
        let source = [first] + others
        var needsSplit = false
        for (idx, run) in source.enumerated() {
            let f = run.font ?? font
            if idx > 0 { needsSplit = true }
            if !f.fallbacks.isEmpty {
                for scalar in run.string.unicodeScalars {
                    if scalar.value >= 0x20 && f.face.glyph(for: scalar) == 0 { needsSplit = true; break }
                }
            }
            if needsSplit { break }
        }
        if !needsSplit {
            return [(first.string, first.font ?? font, first.color, true, first.style)]
        }
        var out: [(string: String, font: Font, color: Color, usePrimaryColor: Bool, style: TextStyle)] = []
        for (idx, run) in source.enumerated() {
            let base = run.font ?? font
            let primaryColor = idx == 0
            if base.fallbacks.isEmpty {
                out.append((run.string, base, run.color, primaryColor, run.style))
                continue
            }
            var currentFace = base.face
            var chunk = ""
            for scalar in run.string.unicodeScalars {
                let chosen: FontFace
                if scalar.value < 0x20 || base.face.glyph(for: scalar) != 0 {
                    chosen = base.face
                } else if let fb = base.fallbacks.first(where: { $0.glyph(for: scalar) != 0 }) {
                    chosen = fb
                } else {
                    chosen = base.face
                }
                if chosen !== currentFace {
                    if !chunk.isEmpty {
                        out.append((chunk, Font(currentFace, size: base.size), run.color, primaryColor, run.style))
                        chunk = ""
                    }
                    currentFace = chosen
                }
                chunk.unicodeScalars.append(scalar)
            }
            if !chunk.isEmpty {
                out.append((chunk, Font(currentFace, size: base.size), run.color, primaryColor, run.style))
            }
        }
        return out.isEmpty ? [(first.string, first.font ?? font, first.color, true, first.style)] : out
    }

    /// A styled line split into stretches of one run each; kept per line.
    private var partsCache: [TextLine: [(run: Int, glyphs: [PositionedGlyph])]] = [:]

    private func parts(_ line: TextLine) -> [(run: Int, glyphs: [PositionedGlyph])] {
        if let p = partsCache[line] { return p }
        var out: [(run: Int, glyphs: [PositionedGlyph])] = []
        var s = 0
        while s < line.glyphs.count {
            let r = Int(line.glyphs[s].run)
            var e = s + 1
            while e < line.glyphs.count, Int(line.glyphs[e].run) == r { e += 1 }
            out.append((r, Array(line.glyphs[s..<e])))
            s = e
        }
        if partsCache.count >= 32 { partsCache.removeAll(keepingCapacity: true) }
        partsCache[line] = out
        return out
    }

    func ceilToPixel(_ v: Double) -> Double { (v * scale).rounded(.up) / scale }

    /// Distance between baselines: the tallest run's line height rounded up to whole pixels, so lines are evenly spaced.
    func lineHeight(_ font: Font) -> Double { ceilToPixel(maxLineHeight(font)) }

    private func maxLineHeight(_ font: Font) -> Double {
        others.reduce(font.lineHeight) { max($0, $1.font?.lineHeight ?? 0) }
    }

    private func maxAscent(_ font: Font) -> Double {
        others.reduce(font.ascent) { max($0, $1.font?.ascent ?? 0) }
    }

    override func sizeThatFits(_ p: ProposedViewSize) -> Size {
        guard let font else { return .zero }
        let width = p.width.flatMap { $0.isFinite ? $0 : nil }
        let ls = lines(font, width: width, height: p.height)
        let widest = ls.reduce(0) { max($0, $1.width) }
        return Size(width: ceilToPixel(widest), height: lineHeight(font) * Double(ls.count))
    }

    override func draw(_ list: inout DisplayList) {
        guard let font, list.isVisible(frame) else { return }
        var ls = lines(font, width: frame.width, height: frame.height)
        // The same pixel for a wrapped text: its lines stay as measured.
        if ls.contains(where: \.truncated) {
            let pixel = 1 / scale
            let whole = lines(font, width: frame.width + pixel, height: frame.height + pixel)
            if !whole.contains(where: \.truncated) { ls = whole }
        }
        let lh = lineHeight(font)
        let top = frame.minY + (frame.height - lh * Double(ls.count)) / 2 + (lh - maxLineHeight(font)) / 2 + maxAscent(font)
        for (i, line) in ls.enumerated() {
            // Baselines and line starts sit on whole pixels; glyphs keep their exact positions within the line.
            let baseline = ((top + Double(i) * lh) * scale).rounded() / scale
            let slack = max(0, frame.width - line.width)
            let dx: Double = switch alignment { case .leading: 0; case .center: slack / 2; case .trailing: slack }
            let x = ((frame.minX + dx) * scale).rounded() / scale
            let resolved = resolvedRuns(font)
            if resolved.count == 1 && resolved[0].font.face === font.face && resolved[0].font.size == font.size {
                list.drawText(line.glyphs, font: font.face, size: font.size, at: Point(x: x, y: baseline),
                              color: colorAnimation.current, options: options, shadow: shadow)
                continue
            }
            // One draw per stretch of glyphs from the same run (split once, when laid out).
            for part in parts(line) {
                let run = part.run < resolved.count ? resolved[part.run] : resolved[0]
                list.drawText(part.glyphs, font: run.font.face, size: run.font.size, at: Point(x: x, y: baseline),
                              color: run.usePrimaryColor ? colorAnimation.current : run.color, options: options, shadow: shadow)
            }
        }
    }
}

/// A colour fills the space it is offered.
extension Color: View, PrimitiveView {
    public var body: Never { fatalError("Color is a built-in view") }
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? FillNode) ?? FillNode()
        n.isInert = !c.environment.allowsHitTesting
        n.setColor(self, c); n.name = "Color"
        return n
    }
}

/// A rectangle filled with the foreground colour.
public struct Rectangle: View, PrimitiveView {
    public init() {}
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? FillNode) ?? FillNode()
        n.isInert = !c.environment.allowsHitTesting
        n.setColor(c.environment.foregroundColor, c); n.name = "Rectangle"
        return n
    }
}

final class FillNode: Node, AnimatableTicking {
    private var animated = AnimatedColor(.clear)
    /// The colour drawn now (mid-animation, between the old and the new one).
    var color: Color { animated.current }
    var name = "Color"
    func setColor(_ color: Color, _ c: ResolveContext) {
        if animated.set(color, animation: c.animation) { c.tree.registerAnimatable(self) }
    }
    var isAnimating: Bool { animated.isActive }
    func tick(_ dt: Double) -> Bool { animated.step(dt) }
    override var role: String { name }
    override var detail: String { animated.target.description }
    override var isHitTarget: Bool { animated.target.opacity > 0 }
    override func sizeThatFits(_ p: ProposedViewSize) -> Size {
        // SwiftUI shapes take 10 points when given no size.
        p.replacingUnspecified(Size(width: 10, height: 10))
    }
    override func draw(_ list: inout DisplayList) { if list.isVisible(frame) { list.fill(frame, color) } }
}

/// Flexible space along the enclosing stack's axis.
public struct Spacer: View, PrimitiveView {
    let minLength: Double?
    public init(minLength: Double? = nil) { self.minLength = minLength }
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? SpacerNode) ?? SpacerNode()
        n.minLength = minLength ?? 8; n.axis = c.stackAxis
        return n
    }
}

final class SpacerNode: Node {
    var minLength = 8.0
    var axis: Axis?
    override var role: String { "Spacer" }
    override func sizeThatFits(_ p: ProposedViewSize) -> Size {
        switch axis {
        case .horizontal: Size(width: max(minLength, p.width ?? minLength), height: 0)
        case .vertical: Size(width: 0, height: max(minLength, p.height ?? minLength))
        case nil: Size(width: max(minLength, p.width ?? minLength), height: max(minLength, p.height ?? minLength))
        }
    }
}

/// A 1-point line across the enclosing stack (vertical in an HStack, horizontal otherwise).
public struct Divider: View, PrimitiveView {
    public init() {}
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? DividerNode) ?? DividerNode()
        n.color = c.environment.separatorColor; n.vertical = c.stackAxis == .horizontal
        return n
    }
}

final class DividerNode: Node {
    var color: Color = .clear
    var vertical = false
    override var role: String { "Divider" }
    override func sizeThatFits(_ p: ProposedViewSize) -> Size {
        vertical ? Size(width: 1, height: p.height ?? 0) : Size(width: p.width ?? 0, height: 1)
    }
    override func draw(_ list: inout DisplayList) { if list.isVisible(frame) { list.fill(frame, color) } }
}

// MARK: Images

/// How a view scales to fit a proposed size (SwiftUI's `ContentMode`).
public enum ContentMode: Hashable, Sendable { case fit, fill }

/// A raster image view (SwiftUI's `Image`). Draws at its own pixel size in
/// points unless `.resizable()` is called.
public struct Image: View, PrimitiveView {
    let image: RenderImage
    var isResizable = false
    var filter: ImageFilter = .bilinear

    public init(_ image: RenderImage) { self.image = image }
    public init(_ bitmap: Bitmap) { self.image = RenderImage(bitmap) }

    public func resizable() -> Image {
        var copy = self; copy.isResizable = true; return copy
    }

    public func interpolation(_ filter: ImageFilter) -> Image {
        var copy = self; copy.filter = filter; return copy
    }

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? ImageNode) ?? ImageNode()
        n.isInert = !c.environment.allowsHitTesting
        n.image = image; n.isResizable = isResizable; n.filter = filter
        return n
    }
}

final class ImageNode: Node {
    var image: RenderImage?
    var isResizable = false
    var filter: ImageFilter = .bilinear

    override var role: String { "Image" }
    override var detail: String {
        guard let image else { return "" }
        return "\(image.width)x\(image.height)"
    }
    override var isHitTarget: Bool { image != nil }

    override func sizeThatFits(_ p: ProposedViewSize) -> Size {
        guard let image else { return .zero }
        if !isResizable { return image.size }
        return p.replacingUnspecified(image.size)
    }

    override func draw(_ list: inout DisplayList) {
        guard let image, list.isVisible(frame) else { return }
        list.drawImage(image, in: frame, opacity: 1, filter: filter)
    }
}

// MARK: Shapes and dark glass

/// A rectangle with rounded corners filled with the foreground colour.
public struct RoundedRectangle: View, PrimitiveView {
    let cornerRadius: Double
    public init(cornerRadius: Double) { self.cornerRadius = cornerRadius }

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? ShapeNode) ?? ShapeNode()
        n.isInert = !c.environment.allowsHitTesting
        n.kind = .roundedRect(cornerRadius)
        n.setColor(c.environment.foregroundColor, c)
        return n
    }
}

/// A circle fitting the smaller side of the offered size, filled with the foreground colour.
public struct Circle: View, PrimitiveView {
    public init() {}
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? ShapeNode) ?? ShapeNode()
        n.isInert = !c.environment.allowsHitTesting
        n.kind = .circle
        n.setColor(c.environment.foregroundColor, c)
        return n
    }
}

/// A pill shape (corner radius half the shorter side), filled with the foreground colour.
public struct Capsule: View, PrimitiveView {
    public init() {}
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? ShapeNode) ?? ShapeNode()
        n.isInert = !c.environment.allowsHitTesting
        n.kind = .capsule
        n.setColor(c.environment.foregroundColor, c)
        return n
    }
}

extension Path: View, PrimitiveView {
    public var body: Never { fatalError("Path is a built-in view") }
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? ShapeNode) ?? ShapeNode()
        n.isInert = !c.environment.allowsHitTesting
        n.kind = .path(self)
        n.setColor(c.environment.foregroundColor, c)
        return n
    }
}

final class ShapeNode: Node, AnimatableTicking {
    enum Kind { case roundedRect(Double), circle, capsule, path(Path) }
    var kind: Kind = .circle
    private var animated = AnimatedColor(.clear)
    var color: Color { animated.current }
    func setColor(_ color: Color, _ c: ResolveContext) {
        if animated.set(color, animation: c.animation) { c.tree.registerAnimatable(self) }
    }
    var isAnimating: Bool { animated.isActive }
    func tick(_ dt: Double) -> Bool { animated.step(dt) }

    override var role: String {
        switch kind {
        case .roundedRect: "RoundedRectangle"
        case .circle: "Circle"
        case .capsule: "Capsule"
        case .path: "Path"
        }
    }
    override var detail: String { animated.target.description }
    override var isHitTarget: Bool { animated.target.opacity > 0 }

    override func sizeThatFits(_ p: ProposedViewSize) -> Size {
        switch kind {
        case .circle:
            let w = p.width ?? 10, h = p.height ?? 10
            let side = min(w, h)
            return Size(width: side, height: side)
        case .roundedRect, .capsule, .path:
            return p.replacingUnspecified(Size(width: 10, height: 10))
        }
    }

    override func draw(_ list: inout DisplayList) {
        guard list.isVisible(frame) else { return }
        switch kind {
        case .roundedRect(let r):
            list.fill(Path(roundedRect: frame, cornerRadius: r), color)
        case .circle:
            let side = min(frame.width, frame.height)
            let rect = Rect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side)
            list.fill(Path(ellipseIn: rect), color)
        case .capsule:
            list.fill(Path(roundedRect: frame, cornerRadius: min(frame.width, frame.height) / 2), color)
        case .path(let p):
            list.fill(p.applying(.translation(x: frame.minX, y: frame.minY)), color)
        }
    }
}

/// Blurs whatever was drawn behind it inside its frame (the building block of dark glass).
public struct BackdropBlur: View, PrimitiveView {
    let radius: Double
    public init(radius: Double) { self.radius = radius }

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? BackdropBlurNode) ?? BackdropBlurNode()
        n.radius = radius
        return n
    }
}

final class BackdropBlurNode: Node {
    var radius: Double = 0
    override var role: String { "BackdropBlur" }
    override var detail: String { "r=\(radius)" }
    override func sizeThatFits(_ p: ProposedViewSize) -> Size { p.replacingUnspecified(Size(width: 10, height: 10)) }
    override func draw(_ list: inout DisplayList) {
        guard radius > 0, list.isVisible(frame) else { return }
        list.backdropBlur(frame, radius: radius)
    }
}
