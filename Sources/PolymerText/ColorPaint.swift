// COLR v1 colour glyphs: paint graphs (layers, solid fills, linear, radial
// and sweep gradients, glyph clips, transforms, nested colour glyphs and
// composite modes), rendered by our own code to a premultiplied image. COLR
// v0 layers render through the same path as solid fills.
//
// Variable paints (the `PaintVar…` formats) are drawn at their default
// values: deltas from the item variation store are not applied yet.
import PolymerBase

/// A rendered colour glyph: premultiplied, sRGB-encoded RGBA in 0...1, row-major.
public struct ColorGlyphImage: Sendable {
    /// Pixel position of the top-left corner.
    public var left: Int
    public var top: Int
    public var width: Int
    public var height: Int
    public var pixels: [Float]

    /// The premultiplied pixel at (x, y) relative to the image.
    public subscript(x: Int, y: Int) -> (r: Float, g: Float, b: Float, a: Float) {
        let i = (y * width + x) * 4
        return (pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3])
    }
}

extension FontFace {
    /// True when glyph `g` is a colour glyph of the `COLR` table (version 0 layers or a version 1 paint graph).
    public func hasColorPaint(_ g: GlyphID) -> Bool {
        guard let r = ColorPaintRenderer(font: self, palette: 0, foreground: .white) else { return false }
        return r.basePaint(g) != nil || r.v0Layers(g) != nil
    }

    /// Renders colour glyph `g` whose origin (baseline-left) sits at pixel (x, y), y down,
    /// at `pixelSize` pixels per em, with CPAL palette `palette` and `foreground` for
    /// entries that use the text colour. Nil when the glyph is not a colour glyph.
    public func renderColorGlyph(_ g: GlyphID, pixelSize: Double, x: Double, y: Double,
                                 palette: Int = 0, foreground: Color = .white) -> ColorGlyphImage? {
        guard let r = ColorPaintRenderer(font: self, palette: palette, foreground: foreground) else { return nil }
        return r.render(g, pixelSize: pixelSize, x: x, y: y)
    }
}

/// How a `PaintComposite` combines its source over its backdrop (OpenType COLR v1 numbering).
public enum ColorCompositeMode: Int, Sendable, CaseIterable {
    case clear, source, destination, sourceOver, destinationOver, sourceIn, destinationIn, sourceOut, destinationOut
    case sourceAtop, destinationAtop, xor, plus, screen, overlay, darken, lighten, colorDodge, colorBurn
    case hardLight, softLight, difference, exclusion, multiply, hue, saturation, color, luminosity
}

extension ColorCompositeMode {
    /// `source` composited onto `backdrop` (premultiplied RGBA layers of the same size).
    public func apply(_ source: [Float], onto backdrop: [Float]) -> [Float] {
        var out = backdrop
        ColorCompositing.composite(source, onto: &out, mode: self)
        return out
    }
}

struct ColorPaintRenderer {
    let font: FontFace
    let d: [UInt8]
    let colr: Int
    let version: UInt16
    let cpal: CPALTable?
    let palette: Int
    let foreground: Color

    init?(font: FontFace, palette: Int, foreground: Color) {
        guard let c = font.table("COLR") else { return nil }
        self.font = font
        d = font.data
        colr = c.offset
        version = font.data.u16(at: c.offset)
        cpal = font.table("CPAL").flatMap { CPALTable(data: font.data, offset: $0.offset, length: $0.length) }
        self.palette = palette
        self.foreground = foreground
    }

    // MARK: Lookup

    /// Absolute offset of glyph `g`'s root paint in the BaseGlyphList (COLR v1), or nil.
    func basePaint(_ g: GlyphID) -> Int? {
        guard version >= 1 else { return nil }
        let listOffset = Int(d.u32(at: colr + 14))
        guard listOffset != 0 else { return nil }
        let list = colr + listOffset
        var lo = 0, hi = Int(d.u32(at: list))
        while lo < hi {
            let mid = (lo + hi) / 2
            let r = list + 4 + 6 * mid
            let id = d.u16(at: r)
            if id == g { return list + Int(d.u32(at: r + 2)) }
            if id < g { lo = mid + 1 } else { hi = mid }
        }
        return nil
    }

    /// COLR v0 layers of glyph `g` (glyph, palette entry), or nil.
    func v0Layers(_ g: GlyphID) -> [(GlyphID, UInt16)]? {
        let n = Int(d.u16(at: colr + 2)), base = colr + Int(d.u32(at: colr + 4)), layers = colr + Int(d.u32(at: colr + 8))
        var lo = 0, hi = n
        while lo < hi {
            let mid = (lo + hi) / 2
            let r = base + 6 * mid
            let id = d.u16(at: r)
            if id == g {
                let first = Int(d.u16(at: r + 2)), count = Int(d.u16(at: r + 4))
                return (0..<count).map { (d.u16(at: layers + 4 * (first + $0)), d.u16(at: layers + 4 * (first + $0) + 2)) }
            }
            if id < g { lo = mid + 1 } else { hi = mid }
        }
        return nil
    }

    /// The glyph's ClipBox in font units (xMin, yMin, xMax, yMax), if the ClipList has one.
    func clipBox(_ g: GlyphID) -> (Double, Double, Double, Double)? {
        guard version >= 1 else { return nil }
        let off = Int(d.u32(at: colr + 22))
        guard off != 0 else { return nil }
        let list = colr + off
        let n = Int(d.u32(at: list + 1))
        for k in 0..<n {
            let r = list + 5 + 7 * k
            guard g >= d.u16(at: r), g <= d.u16(at: r + 2) else { continue }
            let box = list + u24(r + 4)
            return (Double(d.i16(at: box + 1)), Double(d.i16(at: box + 3)), Double(d.i16(at: box + 5)), Double(d.i16(at: box + 7)))
        }
        return nil
    }

    func u24(_ p: Int) -> Int { Int(d.u8(at: p)) << 16 | Int(d.u8(at: p + 1)) << 8 | Int(d.u8(at: p + 2)) }
    func f2dot14(_ p: Int) -> Double { Double(d.i16(at: p)) / 16384 }
    func fixed(_ p: Int) -> Double { Double(d.i32(at: p)) / 65536 }
    func fword(_ p: Int) -> Double { Double(d.i16(at: p)) }

    /// Premultiplied colour of palette entry `index` with extra `alpha`.
    func color(_ index: UInt16, alpha: Double) -> (Float, Float, Float, Float) {
        let c = cpal?.resolveColor(paletteIndex: palette, entryIndex: index, foreground: foreground) ?? foreground
        let a = Float(max(0, min(1, c.opacity * alpha)))
        return (Float(c.red) * a, Float(c.green) * a, Float(c.blue) * a, a)
    }

    // MARK: Rendering

    /// A premultiplied RGBA layer covering the output rectangle.
    struct Layer {
        var px: [Float]
        init(_ n: Int) { px = [Float](repeating: 0, count: n * 4) }
    }

    /// Output rectangle in pixels.
    struct Box { let x: Int, y: Int, w: Int, h: Int }

    func render(_ g: GlyphID, pixelSize: Double, x: Double, y: Double) -> ColorGlyphImage? {
        let root = basePaint(g)
        let layers = root == nil ? v0Layers(g) : nil
        guard root != nil || layers != nil else { return nil }
        let s = pixelSize / Double(font.unitsPerEm)
        let m = AffineTransform(a: s, b: 0, c: 0, d: -s, tx: x, ty: y)
        // Output: the ClipBox, else the font's glyph bounds.
        let b = clipBox(g) ?? (Double(font.glyphBounds.xMin), Double(font.glyphBounds.yMin),
                               Double(font.glyphBounds.xMax), Double(font.glyphBounds.yMax))
        let corners = [Point(x: b.0, y: b.1), Point(x: b.2, y: b.1), Point(x: b.0, y: b.3), Point(x: b.2, y: b.3)].map(m.apply)
        let x0 = Int(corners.map(\.x).min()!.rounded(.down)), x1 = Int(corners.map(\.x).max()!.rounded(.up))
        let y0 = Int(corners.map(\.y).min()!.rounded(.down)), y1 = Int(corners.map(\.y).max()!.rounded(.up))
        guard x1 > x0, y1 > y0 else { return nil }
        let box = Box(x: x0, y: y0, w: x1 - x0, h: y1 - y0)
        var out = Layer(box.w * box.h)
        if let root {
            paint(root, m, box, &out, depth: 0)
        } else if let layers {
            for (glyph, entry) in layers {
                let c = color(entry, alpha: 1)
                glyphLayer(glyph, m, box, &out) { tmp in fillSolid(c, box, &tmp) }
            }
        }
        // Clip to the box (glyph masks can reach past it).
        return ColorGlyphImage(left: box.x, top: box.y, width: box.w, height: box.h, pixels: out.px)
    }

    /// Draws paint `p` (absolute offset) with transform `m` (paint space to pixels) source-over onto `out`.
    func paint(_ p: Int, _ m: AffineTransform, _ box: Box, _ out: inout Layer, depth: Int) {
        guard depth < 64 else { return }
        let format = d.u8(at: p)
        switch format {
        case 1:   // PaintColrLayers
            let n = Int(d.u8(at: p + 1)), first = Int(d.u32(at: p + 2))
            let list = colr + Int(d.u32(at: colr + 18))
            for k in 0..<n {
                paint(list + Int(d.u32(at: list + 4 + 4 * (first + k))), m, box, &out, depth: depth + 1)
            }
        case 2, 3:   // PaintSolid, PaintVarSolid
            fillSolid(color(d.u16(at: p + 1), alpha: f2dot14(p + 3)), box, &out)
        case 4...9:  // linear, radial and sweep gradients (and their Var forms)
            fillGradient(p, m, box, &out)
        case 10:     // PaintGlyph
            let child = p + u24(p + 1)
            glyphLayer(d.u16(at: p + 4), m, box, &out) { tmp in paint(child, m, box, &tmp, depth: depth + 1) }
        case 11:     // PaintColrGlyph
            if let r = basePaint(d.u16(at: p + 1)) { paint(r, m, box, &out, depth: depth + 1) }
        case 12...31:
            let child = p + u24(p + 1)
            paint(child, transform(p, format).concatenating(m), box, &out, depth: depth + 1)
        case 32:     // PaintComposite
            var source = Layer(box.w * box.h), backdrop = Layer(box.w * box.h)
            paint(p + u24(p + 1), m, box, &source, depth: depth + 1)
            paint(p + u24(p + 5), m, box, &backdrop, depth: depth + 1)
            let mode = ColorCompositeMode(rawValue: Int(d.u8(at: p + 4))) ?? .sourceOver
            ColorCompositing.composite(source.px, onto: &backdrop.px, mode: mode)
            over(backdrop, &out)
        default:
            break
        }
    }

    /// The transform of paint formats 12 to 31, in paint space (applied before the parent's).
    func transform(_ p: Int, _ format: UInt8) -> AffineTransform {
        func around(_ t: AffineTransform, _ cx: Double, _ cy: Double) -> AffineTransform {
            AffineTransform.translation(x: -cx, y: -cy).concatenating(t).concatenating(.translation(x: cx, y: cy))
        }
        func rotation(_ turnsOf180: Double) -> AffineTransform {
            let a = turnsOf180 * Double.pi
            let c = Math.cos(a), s = Math.sin(a)
            return AffineTransform(a: c, b: s, c: -s, d: c, tx: 0, ty: 0)
        }
        func skew(_ x: Double, _ y: Double) -> AffineTransform {
            // Angles are counter-clockwise in units of 180 degrees; skewing x leans toward -x as y grows.
            AffineTransform(a: 1, b: ColorMath.tan(y * Double.pi), c: -ColorMath.tan(x * Double.pi), d: 1, tx: 0, ty: 0)
        }
        switch format {
        case 12, 13:
            let t = p + u24(p + 4)
            return AffineTransform(a: fixed(t), b: fixed(t + 4), c: fixed(t + 8), d: fixed(t + 12), tx: fixed(t + 16), ty: fixed(t + 20))
        case 14, 15: return .translation(x: fword(p + 4), y: fword(p + 6))
        case 16, 17: return .scale(x: f2dot14(p + 4), y: f2dot14(p + 6))
        case 18, 19: return around(.scale(x: f2dot14(p + 4), y: f2dot14(p + 6)), fword(p + 8), fword(p + 10))
        case 20, 21: return .scale(x: f2dot14(p + 4), y: f2dot14(p + 4))
        case 22, 23: return around(.scale(x: f2dot14(p + 4), y: f2dot14(p + 4)), fword(p + 6), fword(p + 8))
        case 24, 25: return rotation(f2dot14(p + 4))
        case 26, 27: return around(rotation(f2dot14(p + 4)), fword(p + 6), fword(p + 8))
        case 28, 29: return skew(f2dot14(p + 4), f2dot14(p + 6))
        case 30, 31: return around(skew(f2dot14(p + 4), f2dot14(p + 6)), fword(p + 8), fword(p + 10))
        default: return .identity
        }
    }

    /// Paints `fill` into a fresh layer, keeps it only inside glyph `g`'s outline, and draws that onto `out`.
    func glyphLayer(_ g: GlyphID, _ m: AffineTransform, _ box: Box, _ out: inout Layer, _ fill: (inout Layer) -> Void) {
        let outline = font.outline(g)
        guard !outline.isEmpty else { return }
        let mask = Rasterizer.rasterize(outline.applying(m).flattened(tolerance: 0.01))
        guard mask.width > 0 else { return }
        var tmp = Layer(box.w * box.h)
        fill(&tmp)
        let x0 = max(box.x, mask.left), x1 = min(box.x + box.w, mask.left + mask.width)
        let y0 = max(box.y, mask.top), y1 = min(box.y + box.h, mask.top + mask.height)
        guard x0 < x1, y0 < y1 else { return }
        var y = y0
        while y < y1 {
            var x = x0
            while x < x1 {
                let c = mask.coverage[(y - mask.top) * mask.width + (x - mask.left)]
                if c > 0 {
                    let i = ((y - box.y) * box.w + (x - box.x)) * 4
                    let k = 1 - tmp.px[i + 3] * c
                    out.px[i] = tmp.px[i] * c + out.px[i] * k
                    out.px[i + 1] = tmp.px[i + 1] * c + out.px[i + 1] * k
                    out.px[i + 2] = tmp.px[i + 2] * c + out.px[i + 2] * k
                    out.px[i + 3] = tmp.px[i + 3] * c + out.px[i + 3] * k
                }
                x += 1
            }
            y += 1
        }
    }

    func over(_ src: Layer, _ out: inout Layer) {
        var i = 0
        while i < out.px.count {
            let k = 1 - src.px[i + 3]
            out.px[i] = src.px[i] + out.px[i] * k
            out.px[i + 1] = src.px[i + 1] + out.px[i + 1] * k
            out.px[i + 2] = src.px[i + 2] + out.px[i + 2] * k
            out.px[i + 3] = src.px[i + 3] + out.px[i + 3] * k
            i += 4
        }
    }

    func fillSolid(_ c: (Float, Float, Float, Float), _ box: Box, _ out: inout Layer) {
        var i = 0
        let k = 1 - c.3
        while i < out.px.count {
            out.px[i] = c.0 + out.px[i] * k
            out.px[i + 1] = c.1 + out.px[i + 1] * k
            out.px[i + 2] = c.2 + out.px[i + 2] * k
            out.px[i + 3] = c.3 + out.px[i + 3] * k
            i += 4
        }
    }

    /// A colour line: extend mode and stops sorted by offset (premultiplied colours).
    struct ColorLine {
        var extend: UInt8
        var stops: [(t: Double, c: (Float, Float, Float, Float))]

        /// The colour at `t`, or nil when there are no stops.
        func at(_ t: Double) -> (Float, Float, Float, Float)? {
            guard let first = stops.first, let last = stops.last else { return nil }
            var t = t
            let t0 = first.t, t1 = last.t, span = t1 - t0
            if span > 0 {
                switch extend {
                case 1:   // repeat
                    t = t0 + ColorMath.mod(t - t0, span)
                case 2:   // reflect
                    let u = ColorMath.mod(t - t0, 2 * span)
                    t = t0 + (u > span ? 2 * span - u : u)
                default: break
                }
            }
            if t <= t0 { return first.c }
            if t >= t1 { return last.c }
            var k = 1
            while k < stops.count, stops[k].t < t { k += 1 }
            let a = stops[k - 1], b = stops[k]
            let f = Float(b.t > a.t ? (t - a.t) / (b.t - a.t) : 1)
            return (a.c.0 + (b.c.0 - a.c.0) * f, a.c.1 + (b.c.1 - a.c.1) * f,
                    a.c.2 + (b.c.2 - a.c.2) * f, a.c.3 + (b.c.3 - a.c.3) * f)
        }
    }

    func colorLine(_ p: Int, variable: Bool) -> ColorLine {
        let n = Int(d.u16(at: p + 1)), size = variable ? 10 : 6
        var stops: [(t: Double, c: (Float, Float, Float, Float))] = (0..<n).map { k in
            let s = p + 3 + size * k
            return (f2dot14(s), color(d.u16(at: s + 2), alpha: f2dot14(s + 4)))
        }
        // Stable sort by offset keeps stops with equal offsets in font order (hard colour changes).
        stops = stops.enumerated().sorted { $0.element.t != $1.element.t ? $0.element.t < $1.element.t : $0.offset < $1.offset }.map(\.element)
        return ColorLine(extend: d.u8(at: p), stops: stops)
    }

    /// Linear (4, 5), radial (6, 7) and sweep (8, 9) gradients over the whole box,
    /// evaluated in paint space at each pixel centre, interpolated premultiplied.
    func fillGradient(_ p: Int, _ m: AffineTransform, _ box: Box, _ out: inout Layer) {
        let format = d.u8(at: p)
        let line = colorLine(p + u24(p + 1), variable: format % 2 == 1)
        guard !line.stops.isEmpty, let inv = ColorMath.inverse(m) else { return }
        // t for a paint-space point, or nil where the gradient paints nothing.
        let t: (Point) -> Double?
        switch format {
        case 4, 5:
            let p0 = Point(x: fword(p + 4), y: fword(p + 6)), p1 = Point(x: fword(p + 8), y: fword(p + 10))
            let p2 = Point(x: fword(p + 12), y: fword(p + 14))
            // p0→p1 projected onto the normal of p0→p2 (the spec's rotation point).
            let n = Point(x: -(p2.y - p0.y), y: p2.x - p0.x)
            let nn = n.x * n.x + n.y * n.y
            var v = Point(x: p1.x - p0.x, y: p1.y - p0.y)
            if nn > 0 {
                let k = (v.x * n.x + v.y * n.y) / nn
                v = Point(x: n.x * k, y: n.y * k)
            }
            let vv = v.x * v.x + v.y * v.y
            guard vv > 0 else { return }
            t = { q in ((q.x - p0.x) * v.x + (q.y - p0.y) * v.y) / vv }
        case 6, 7:
            let c0 = Point(x: fword(p + 4), y: fword(p + 6)), r0 = Double(d.u16(at: p + 8))
            let c1 = Point(x: fword(p + 10), y: fword(p + 12)), r1 = Double(d.u16(at: p + 14))
            t = { q in ColorMath.radialT(q, c0, r0, c1, r1) }
        default:
            let c = Point(x: fword(p + 4), y: fword(p + 6))
            let start = (f2dot14(p + 8) + 1) * 180, end = (f2dot14(p + 10) + 1) * 180
            guard end != start else { return }
            t = { q in
                var deg = ColorMath.atan2(q.y - c.y, q.x - c.x) * 180 / Double.pi
                if deg < 0 { deg += 360 }
                return (deg - start) / (end - start)
            }
        }
        var y = 0
        while y < box.h {
            var x = 0
            while x < box.w {
                let q = inv.apply(Point(x: Double(box.x + x) + 0.5, y: Double(box.y + y) + 0.5))
                if let tv = t(q), let c = line.at(tv) {
                    let i = (y * box.w + x) * 4
                    let k = 1 - c.3
                    out.px[i] = c.0 + out.px[i] * k
                    out.px[i + 1] = c.1 + out.px[i + 1] * k
                    out.px[i + 2] = c.2 + out.px[i + 2] * k
                    out.px[i + 3] = c.3 + out.px[i + 3] * k
                }
                x += 1
            }
            y += 1
        }
    }
}

enum ColorMath {
    static func mod(_ a: Double, _ b: Double) -> Double {
        let r = a - b * (a / b).rounded(.down)
        return r < 0 ? r + b : r
    }

    static func inverse(_ m: AffineTransform) -> AffineTransform? {
        let det = m.a * m.d - m.b * m.c
        guard abs(det) > 1e-12 else { return nil }
        let a = m.d / det, b = -m.b / det, c = -m.c / det, d = m.a / det
        return AffineTransform(a: a, b: b, c: c, d: d, tx: -(m.tx * a + m.ty * c), ty: -(m.tx * b + m.ty * d))
    }

    static func tan(_ x: Double) -> Double { Math.sin(x) / Math.cos(x) }

    /// atan2 in radians, -pi...pi, from a minimax polynomial on 0...1 (error below 1e-5 rad).
    static func atan2(_ y: Double, _ x: Double) -> Double {
        if x == 0 && y == 0 { return 0 }
        let ax = abs(x), ay = abs(y)
        let a = min(ax, ay) / max(ax, ay)
        let s = a * a
        var r = ((-0.0464964749 * s + 0.15931422) * s - 0.327622764) * s * a + a
        if ay > ax { r = Double.pi / 2 - r }
        if x < 0 { r = Double.pi - r }
        return y < 0 ? -r : r
    }

    /// Two-point conical gradient: the largest t whose circle (c0→c1, r0→r1, radius ≥ 0) passes through q.
    static func radialT(_ q: Point, _ c0: Point, _ r0: Double, _ c1: Point, _ r1: Double) -> Double? {
        let cdx = c1.x - c0.x, cdy = c1.y - c0.y, dr = r1 - r0
        let pdx = q.x - c0.x, pdy = q.y - c0.y
        let a = cdx * cdx + cdy * cdy - dr * dr
        let b = pdx * cdx + pdy * cdy + r0 * dr
        let c = pdx * pdx + pdy * pdy - r0 * r0
        if abs(a) < 1e-9 {
            guard abs(b) > 1e-12 else { return nil }
            let t = c / (2 * b)
            return r0 + t * dr >= 0 ? t : nil
        }
        let disc = b * b - a * c
        guard disc >= 0 else { return nil }
        let root = disc.squareRoot()
        let t1 = (b + root) / a, t2 = (b - root) / a
        let hi = max(t1, t2), lo = min(t1, t2)
        if r0 + hi * dr >= 0 { return hi }
        if r0 + lo * dr >= 0 { return lo }
        return nil
    }
}

/// Porter-Duff and W3C blend modes on premultiplied RGBA layers.
enum ColorCompositing {
    static func composite(_ src: [Float], onto dst: inout [Float], mode: ColorCompositeMode) {
        var i = 0
        while i < dst.count {
            let s = (src[i], src[i + 1], src[i + 2], src[i + 3])
            let b = (dst[i], dst[i + 1], dst[i + 2], dst[i + 3])
            let r = pixel(s, b, mode)
            dst[i] = r.0; dst[i + 1] = r.1; dst[i + 2] = r.2; dst[i + 3] = r.3
            i += 4
        }
    }

    typealias RGBA = (Float, Float, Float, Float)

    static func pixel(_ s: RGBA, _ b: RGBA, _ mode: ColorCompositeMode) -> RGBA {
        let sa = s.3, ba = b.3
        func pd(_ fs: Float, _ fb: Float) -> RGBA {
            (s.0 * fs + b.0 * fb, s.1 * fs + b.1 * fb, s.2 * fs + b.2 * fb, sa * fs + ba * fb)
        }
        switch mode {
        case .clear: return (0, 0, 0, 0)
        case .source: return s
        case .destination: return b
        case .sourceOver: return pd(1, 1 - sa)
        case .destinationOver: return pd(1 - ba, 1)
        case .sourceIn: return pd(ba, 0)
        case .destinationIn: return pd(0, sa)
        case .sourceOut: return pd(1 - ba, 0)
        case .destinationOut: return pd(0, 1 - sa)
        case .sourceAtop: return pd(ba, 1 - sa)
        case .destinationAtop: return pd(1 - ba, sa)
        case .xor: return pd(1 - ba, 1 - sa)
        case .plus: return (min(1, s.0 + b.0), min(1, s.1 + b.1), min(1, s.2 + b.2), min(1, sa + ba))
        default: break
        }
        // Blend modes: co = cs(1 - ab) + cb(1 - as) + as·ab·B(Cb, Cs) on unpremultiplied Cs, Cb.
        let cs = sa > 0 ? (s.0 / sa, s.1 / sa, s.2 / sa) : (0, 0, 0)
        let cb = ba > 0 ? (b.0 / ba, b.1 / ba, b.2 / ba) : (0, 0, 0)
        var m: (Float, Float, Float)
        switch mode {
        case .hue, .saturation, .color, .luminosity:
            m = nonSeparable(cb, cs, mode)
        default:
            m = (separable(cb.0, cs.0, mode), separable(cb.1, cs.1, mode), separable(cb.2, cs.2, mode))
        }
        let k = sa * ba
        return (s.0 * (1 - ba) + b.0 * (1 - sa) + k * m.0, s.1 * (1 - ba) + b.1 * (1 - sa) + k * m.1,
                s.2 * (1 - ba) + b.2 * (1 - sa) + k * m.2, sa + ba - k)
    }

    static func separable(_ b: Float, _ s: Float, _ mode: ColorCompositeMode) -> Float {
        switch mode {
        case .multiply: return b * s
        case .screen: return b + s - b * s
        case .overlay: return separable(s, b, .hardLight)
        case .darken: return min(b, s)
        case .lighten: return max(b, s)
        case .colorDodge: return b == 0 ? 0 : (s >= 1 ? 1 : min(1, b / (1 - s)))
        case .colorBurn: return b >= 1 ? 1 : (s <= 0 ? 0 : 1 - min(1, (1 - b) / s))
        case .hardLight: return s <= 0.5 ? b * 2 * s : separable(b, 2 * s - 1, .screen)
        case .softLight:
            if s <= 0.5 { return b - (1 - 2 * s) * b * (1 - b) }
            let dd: Float = b <= 0.25 ? ((16 * b - 12) * b + 4) * b : b.squareRoot()
            return b + (2 * s - 1) * (dd - b)
        case .difference: return abs(b - s)
        case .exclusion: return b + s - 2 * b * s
        default: return s
        }
    }

    typealias RGB = (Float, Float, Float)
    static func lum(_ c: RGB) -> Float { 0.3 * c.0 + 0.59 * c.1 + 0.11 * c.2 }
    static func sat(_ c: RGB) -> Float { max(c.0, c.1, c.2) - min(c.0, c.1, c.2) }
    static func clip(_ c: RGB) -> RGB {
        let l = lum(c), n = min(c.0, c.1, c.2), x = max(c.0, c.1, c.2)
        var r = c
        if n < 0 { r = (l + (r.0 - l) * l / (l - n), l + (r.1 - l) * l / (l - n), l + (r.2 - l) * l / (l - n)) }
        if x > 1 { r = (l + (r.0 - l) * (1 - l) / (x - l), l + (r.1 - l) * (1 - l) / (x - l), l + (r.2 - l) * (1 - l) / (x - l)) }
        return r
    }
    static func setLum(_ c: RGB, _ l: Float) -> RGB {
        let d = l - lum(c)
        return clip((c.0 + d, c.1 + d, c.2 + d))
    }
    static func setSat(_ c: RGB, _ s: Float) -> RGB {
        let x = max(c.0, c.1, c.2), n = min(c.0, c.1, c.2)
        guard x > n else { return (0, 0, 0) }
        func f(_ v: Float) -> Float { v == x ? s : (v == n ? 0 : (v - n) * s / (x - n)) }
        return (f(c.0), f(c.1), f(c.2))
    }
    static func nonSeparable(_ b: RGB, _ s: RGB, _ mode: ColorCompositeMode) -> RGB {
        switch mode {
        case .hue: return setLum(setSat(s, sat(b)), lum(b))
        case .saturation: return setLum(setSat(b, sat(s)), lum(b))
        case .color: return setLum(s, lum(b))
        default: return setLum(b, lum(s))
        }
    }
}
