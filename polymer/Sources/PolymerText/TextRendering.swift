// Mac-style text rendering: no hinting, exact fractional positions and
// stem darkening by pixels per em, tuned against CoreText.
import PolymerBase

/// Parameters of the text look, tuned against the CoreText references in
/// Tests/Reference/Text (Docs/HANDOFF.md has the measurements).
///
/// Stem darkening grows each glyph's outline by `slope * ppem` pixels in
/// width, up to `maxGrowth`, and by the same amount in height, upward only
/// (the bottom edge stays put). Like CoreGraphics, light text grows more
/// than dark text: the slope rises with the linear luminance of the text
/// colour. Coverage is then blended as plain source-over in sRGB-encoded
/// values, as CoreGraphics does.
public struct TextRenderingOptions: Hashable, Sendable {
    /// Growth per pixel-per-em for black text.
    public var slopeBlack: Double = 0.0118
    /// Added growth per pixel-per-em for white text (scaled by linear luminance).
    public var slopeLuminance: Double = 0.0191
    /// Largest growth in pixels.
    public var maxGrowth: Double = 0.6
    /// Turns stem darkening off (for comparisons).
    public var stemDarkening: Bool = true

    public init() {}

    public static let standard = TextRenderingOptions()

    /// Outline growth in pixels (width and height alike) for text of the given linear luminance.
    public func growth(ppem: Double, luminance: Double) -> Double {
        guard stemDarkening else { return 0 }
        return min(maxGrowth, ppem * (slopeBlack + slopeLuminance * luminance))
    }
}

/// One positioned glyph of a line. `x` and `advance` are in the units the
/// line was laid out in (pixels or points), relative to the line's origin.
public struct PositionedGlyph: Hashable, Sendable {
    public var glyph: GlyphID
    /// Index of the styled run the glyph belongs to (`TextLayout.lines(runs:)`); 0 for plain text.
    public var run: UInt16 = 0
    public var x: Double
    public var advance: Double
    /// Index, within its paragraph, of the first character the glyph stands for (a ligature stands for several).
    public var cluster: Int
    public init(glyph: GlyphID, x: Double, advance: Double, cluster: Int = 0) {
        self.glyph = glyph; self.x = x; self.advance = advance; self.cluster = cluster
    }
}

/// One line of laid-out text.
public struct TextLine: Hashable, Sendable {
    public var glyphs: [PositionedGlyph]
    /// Width of the visible glyphs: spaces at the end of a wrapped line are not counted.
    public var width: Double
    /// True when the line ends in an ellipsis because text was cut off.
    public var truncated: Bool = false
}

public enum TextLayout {
    /// Glyphs for one line at `pixelSize` per em: character map, advances and pair kerning.
    /// `features` turns default OpenType features off (for example `liga` or `calt`).
    /// Glyphs come in display order: right-to-left runs (Arabic, Hebrew) are reversed.
    /// `style` adds letter spacing and tabular figures.
    public static func line(_ text: String, font: FontFace, pixelSize: Double, features: FontFeatures = .default,
                            style: TextStyle = .plain) -> [PositionedGlyph] {
        let scalars = Array(text.unicodeScalars)
        if style == .plain {
            return VisualOrder.reorder(line(scalars[...], font: font, pixelSize: pixelSize, features: features), scalars)
        }
        var st = style
        if st.features == .default { st.features = features }
        let r = TextRun(text, font: font, pixelSize: pixelSize, style: st)
        return VisualOrder.reorder(styled(line(scalars[...], font: font, pixelSize: pixelSize, features: st.shapingFeatures), r, scalars[...]), scalars)
    }

    static func line(_ scalars: ArraySlice<Unicode.Scalar>, font: FontFace, pixelSize: Double,
                     features: FontFeatures = .default) -> [PositionedGlyph] {
        let scale = pixelSize / Double(font.unitsPerEm)
        let shaped = font.shape(scalars, features: features)
        var out: [PositionedGlyph] = []
        out.reserveCapacity(shaped.count)
        var x = 0.0
        var prev: GlyphID? = nil
        for s in shaped {
            let g = s.glyph
            if let p = prev { x += Double(font.kern(p, g)) * scale }
            let adv = Double(font.advance(g)) * scale
            out.append(PositionedGlyph(glyph: g, x: x, advance: adv, cluster: s.cluster))
            x += adv
            prev = g
        }
        return out
    }

    public static func width(_ glyphs: [PositionedGlyph]) -> Double {
        guard let l = glyphs.last else { return 0 }
        return l.x + l.advance
    }

    /// Lines of text wrapped to `maxWidth` (nil: only explicit line breaks).
    ///
    /// Lines break at UAX #14 opportunities (spaces, hyphens, dashes, slashes,
    /// zero-width spaces, CJK/ideographic boundaries) while respecting glue/joiners
    /// and punctuation rules; a word wider than the line breaks between characters.
    /// With a `lineLimit`, text that doesn't fit ends in an ellipsis. Always returns
    /// at least one line.
    public static func lines(_ text: String, font: FontFace, pixelSize: Double, maxWidth: Double? = nil,
                             lineLimit: Int? = nil, style: TextStyle = .plain,
                             truncation: TextTruncationMode = .tail) -> [TextLine] {
        lines(runs: [TextRun(text, font: font, pixelSize: pixelSize, style: style)], maxWidth: maxWidth,
              lineLimit: lineLimit, truncation: truncation)
    }

    /// Lines of styled runs set one after another (SwiftUI `Text + Text`).
    /// Each glyph's `run` names the run it came from; the runs wrap as one
    /// paragraph. `truncation` says where the last allowed line is cut.
    public static func lines(runs: [TextRun], maxWidth: Double? = nil, lineLimit: Int? = nil,
                             truncation: TextTruncationMode = .tail) -> [TextLine] {
        guard !runs.isEmpty else { return [TextLine(glyphs: [], width: 0)] }
        var scalars: [Unicode.Scalar] = []
        var starts: [Int] = [0]
        for r in runs { scalars += r.text.unicodeScalars; starts.append(scalars.count) }
        var lines: [TextLine] = []
        let limit = max(1, lineLimit ?? Int.max)
        var start = 0
        // One paragraph per explicit line break.
        while true {
            var end = start
            while end < scalars.count, !isHardBreak(scalars[end]) { end += 1 }
            let para = start == 0 && end == scalars.count ? scalars : Array(scalars[start..<end])
            let glyphs = shapeParagraph(runs, starts: starts, scalars, start..<end)
            // Most text fits on its line: where it could break only matters when it doesn't.
            let whole = maxWidth.map { fits(glyphs, in: $0) } ?? true
            let breaks = whole ? [] : UnicodeLineBreak.breakOpportunities(in: para)
            var nextStart = end
            if end < scalars.count {
                if scalars[end] == "\r", end + 1 < scalars.count, scalars[end + 1] == "\n" {
                    nextStart = end + 2
                } else {
                    nextStart = end + 1
                }
            }
            let lastParagraph = end >= scalars.count
            var s = 0
            repeat {
                let e = whole ? (end: glyphs.count, next: glyphs.count)
                    : lineEnd(glyphs, para, breaks: breaks, from: s, maxWidth: maxWidth!)
                // The last allowed line, with text left over, is cut with an ellipsis.
                if lines.count == limit - 1, e.next < glyphs.count || !lastParagraph {
                    lines.append(truncation == .tail
                        ? truncated(glyphs, para, from: s, maxWidth: maxWidth, runs: runs)
                        : truncated(glyphs, para, from: s, maxWidth: maxWidth, runs: runs, mode: truncation))
                    return lines
                }
                var l = slice(glyphs, s..<e.end)
                l.glyphs = VisualOrder.reorder(l.glyphs, para)
                lines.append(l)
                s = e.next
            } while s < glyphs.count
            if lastParagraph { break }
            start = nextStart
        }
        return lines
    }

    static func isHardBreak(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x0A...0x0D, 0x85, 0x2028, 0x2029: true
        default: false
        }
    }

    /// True when every glyph of a line that starts at `g[0]` ends within `maxWidth`.
    static func fits(_ g: [PositionedGlyph], in maxWidth: Double) -> Bool {
        guard let x0 = g.first?.x else { return true }
        return g.allSatisfy { $0.x + $0.advance - x0 <= maxWidth + 1e-9 }
    }

    /// Whether `lines`, laid out for a wider line, come out the same for `maxWidth`:
    /// nothing was cut and every line fits, so each still ends where it did.
    public static func holds(_ lines: [TextLine], in maxWidth: Double) -> Bool {
        lines.allSatisfy { !$0.truncated && $0.width <= maxWidth + 1e-9 && fits($0.glyphs, in: maxWidth) }
    }

    static func isSpace(_ s: Unicode.Scalar) -> Bool { s == " " || s == "\t" || s == "\u{200B}" }

    /// Where the line starting at glyph `s` ends: `end` is past its last visible
    /// glyph, `next` is where the following line starts.
    static func lineEnd(
        _ g: [PositionedGlyph], _ text: [Unicode.Scalar],
        breaks: [UnicodeLineBreak.BreakOpportunity], from s: Int, maxWidth: Double
    ) -> (end: Int, next: Int) {
        guard s < g.count else { return (s, s) }
        let x0 = g[s].x
        var breakEnd: Int? = nil, breakNext = 0
        var i = s
        while i < g.count {
            let ci = g[i].cluster
            if isSpace(text[ci]) {
                // A run of spaces hangs past the edge; record a break when UAX #14 allows one after it.
                var j = i
                while j < g.count, isSpace(text[g[j].cluster]) { j += 1 }
                if i > s {
                    if j < g.count {
                        let cj = g[j].cluster
                        if cj < breaks.count, breaks[cj] != .prohibited {
                            breakEnd = i; breakNext = j
                        }
                    } else {
                        breakEnd = i; breakNext = j
                    }
                }
                i = j
                continue
            }
            if i > s, ci < breaks.count, breaks[ci] != .prohibited, !isSpace(text[g[i - 1].cluster]) {
                breakEnd = i; breakNext = i
            }
            if g[i].x + g[i].advance - x0 > maxWidth + 1e-9, i > s {
                if let b = breakEnd { return (b, breakNext) }
                return (i, i)
            }
            i += 1
        }
        // The rest fits; spaces at the very end of a paragraph stay part of it.
        return (g.count, g.count)
    }

    static func slice(_ g: [PositionedGlyph], _ r: Range<Int>) -> TextLine {
        guard !r.isEmpty else { return TextLine(glyphs: [], width: 0) }
        let x0 = g[r.lowerBound].x
        if x0 == 0, r.count == g.count { return TextLine(glyphs: g, width: width(g)) }
        let glyphs = g[r].map { var q = $0; q.x -= x0; return q }
        return TextLine(glyphs: glyphs, width: width(glyphs))
    }

    static func ellipsis(font: FontFace, pixelSize: Double, at x: Double) -> [PositionedGlyph] {
        let scale = pixelSize / Double(font.unitsPerEm)
        let g = font.glyph(for: "\u{2026}")
        if g != 0 { return [PositionedGlyph(glyph: g, x: x, advance: Double(font.advance(g)) * scale)] }
        let dot = font.glyph(for: "."), adv = Double(font.advance(dot)) * scale
        return (0..<3).map { PositionedGlyph(glyph: dot, x: x + Double($0) * adv, advance: adv) }
    }

    /// The last allowed line when text is left over: as many glyphs as fit before an ellipsis.
    static func truncated(_ g: [PositionedGlyph], _ text: [Unicode.Scalar], from s: Int, maxWidth: Double?,
                          runs: [TextRun]) -> TextLine {
        let run = g.indices.contains(s) ? Int(g[s].run) : 0
        let dotsWidth = width(ellipsis(runs[run], at: 0))
        var e = g.count
        if let maxWidth, s < g.count {
            let x0 = g[s].x
            e = s
            while e < g.count, g[e].x + g[e].advance - x0 + dotsWidth <= maxWidth + 1e-9 { e += 1 }
        }
        while e > s, isSpace(text[g[e - 1].cluster]) { e -= 1 }
        var l = slice(g, s..<e)
        l.glyphs = VisualOrder.reorder(l.glyphs, text)
        l.glyphs += ellipsis(runs[run], at: l.width).map { var d = $0; d.run = UInt16(run); return d }
        l.width = width(l.glyphs)
        l.truncated = true
        return l
    }
}

/// Glyph outlines and coverage masks kept between draws. One per renderer;
/// not shared between threads.
///
/// Masks are keyed by the exact fractional pixel offset, so cached and
/// uncached drawing give identical pixels.
public final class GlyphCache {
    struct OutlineKey: Hashable {
        let face: ObjectIdentifier
        let glyph: GlyphID
        let pixelSize: Double
        let growth: Double
    }
    struct MaskKey: Hashable {
        let outline: OutlineKey
        let fx: Double
        let fy: Double
    }

    private var faces: [ObjectIdentifier: FontFace] = [:]
    private var outlines: [OutlineKey: [[Point]]] = [:]
    private var masks: [MaskKey: CoverageMask] = [:]
    /// Most masks (and outlines) kept; the cache is emptied when it fills.
    public var limit = 8192
    public private(set) var hits = 0
    public private(set) var misses = 0

    public init() {}

    func mask(font: FontFace, glyph: GlyphID, pixelSize: Double, growth: Double, fx: Double, fy: Double) -> CoverageMask {
        let ok = OutlineKey(face: ObjectIdentifier(font), glyph: glyph, pixelSize: pixelSize, growth: growth)
        let key = MaskKey(outline: ok, fx: fx, fy: fy)
        if let m = masks[key] { hits += 1; return m }
        misses += 1
        let contours: [[Point]]
        if let c = outlines[ok] { contours = c } else {
            contours = GlyphRenderer.contours(font: font, glyph: glyph, pixelSize: pixelSize, growth: growth)
            if outlines.count >= limit { outlines.removeAll(keepingCapacity: true) }
            outlines[ok] = contours
            faces[ok.face] = font   // keeps the face alive so its identity stays unique
        }
        let m = Rasterizer.rasterize(contours, dx: fx, dy: fy)
        if masks.count >= limit { masks.removeAll(keepingCapacity: true) }
        masks[key] = m
        return m
    }

    public func removeAll() {
        faces.removeAll(); outlines.removeAll(); masks.removeAll()
    }
}

public enum GlyphRenderer {
    /// Coverage of one glyph whose origin (baseline-left) sits at pixel position (x, y), y down.
    ///
    /// The glyph is rasterised at the fractional part of the position and the
    /// mask moved by the whole part, so the same glyph at the same fraction
    /// gives the same pixels anywhere on screen.
    public static func mask(font: FontFace, glyph: GlyphID, pixelSize: Double, x: Double, y: Double,
                            luminance: Double, options: TextRenderingOptions = .standard,
                            cache: GlyphCache? = nil) -> CoverageMask {
        let ix = x.rounded(.down), iy = y.rounded(.down)
        let fx = x - ix, fy = y - iy
        let growth = options.growth(ppem: pixelSize, luminance: luminance)
        var m: CoverageMask
        if let cache {
            m = cache.mask(font: font, glyph: glyph, pixelSize: pixelSize, growth: growth, fx: fx, fy: fy)
        } else {
            m = Rasterizer.rasterize(contours(font: font, glyph: glyph, pixelSize: pixelSize, growth: growth), dx: fx, dy: fy)
        }
        m.left += Int(ix); m.top += Int(iy)
        return m
    }

    /// The glyph's outline as polygons in pixels, origin at the baseline-left, y down, with stem darkening applied.
    static func contours(font: FontFace, glyph: GlyphID, pixelSize: Double, growth: Double) -> [[Point]] {
        let outline = font.outline(glyph)
        if outline.isEmpty { return [] }
        let s = pixelSize / Double(font.unitsPerEm)
        let t = AffineTransform(a: s, b: 0, c: 0, d: -s, tx: 0, ty: 0)
        var contours = outline.applying(t).flattened(tolerance: 0.01)
        guard growth > 0 else { return contours }
        contours = Embolden.apply(contours, x: growth, y: growth)
        // Growth goes upward: the bottom edge stays where it was.
        return contours.map { $0.map { Point(x: $0.x, y: $0.y - growth / 2) } }
    }
}
