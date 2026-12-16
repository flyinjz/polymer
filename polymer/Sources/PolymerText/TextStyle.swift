// Per-run text style (tabular figures, letter spacing) and truncation modes.
import PolymerBase

/// How a run of text is set beyond its font: OpenType features, letter
/// spacing and tabular figures. Spacing is in the units the text is laid
/// out in (points for views).
public struct TextStyle: Hashable, Sendable {
    public var features: FontFeatures = .default
    /// Space added after every glyph; ligatures stay (SwiftUI `kerning`).
    public var kerning: Double = 0
    /// Space added after every glyph with optional ligatures off (SwiftUI `tracking`). Wins over `kerning`.
    public var tracking: Double = 0
    /// Digits all take the same width: the font's `tnum` feature, else the widest digit, centred.
    public var monospacedDigits = false

    public init(features: FontFeatures = .default, kerning: Double = 0, tracking: Double = 0, monospacedDigits: Bool = false) {
        self.features = features; self.kerning = kerning; self.tracking = tracking; self.monospacedDigits = monospacedDigits
    }

    public static let plain = TextStyle()

    /// Space added after each glyph.
    public var spacing: Double { tracking != 0 ? tracking : kerning }

    /// Features the shaper applies: tracking turns ligatures off, tabular figures turn `tnum` on.
    var shapingFeatures: FontFeatures {
        guard tracking != 0 || monospacedDigits else { return features }
        var f = features
        if tracking != 0 { f.off.formUnion(["liga", "clig"]) }
        if monospacedDigits { f.on.insert("tnum") }
        return f
    }
}

/// Where text that doesn't fit is cut for the ellipsis (SwiftUI `Text.TruncationMode`).
public enum TextTruncationMode: Hashable, Sendable { case head, middle, tail }

/// One styled run of a paragraph: its text, face, size and style.
public struct TextRun: Hashable, Sendable {
    public var text: String
    public var font: FontFace
    public var pixelSize: Double
    public var style: TextStyle
    public init(_ text: String, font: FontFace, pixelSize: Double, style: TextStyle = .plain) {
        self.text = text; self.font = font; self.pixelSize = pixelSize; self.style = style
    }
    public static func == (a: TextRun, b: TextRun) -> Bool {
        a.text == b.text && a.font === b.font && a.pixelSize == b.pixelSize && a.style == b.style
    }
    public func hash(into h: inout Hasher) { h.combine(text); h.combine(ObjectIdentifier(font)); h.combine(pixelSize); h.combine(style) }
}

extension FontFace {
    /// Width every digit takes for tabular figures when the font has no `tnum`
    /// feature (the widest of 0-9); nil when `tnum` does the job.
    func tabularDigitFallback(pixelSize: Double) -> Double? {
        if let substitution, substitution.hasFeature(data, "tnum") { return nil }
        var widest = 0
        for v in UInt32(0x30)...0x39 { widest = max(widest, Int(advance(glyph(for: Unicode.Scalar(v)!)))) }
        return Double(widest) * pixelSize / Double(unitsPerEm)
    }
}

extension TextLayout {
    /// Applies letter spacing and the tabular-figure fallback to a shaped run.
    static func styled(_ g: [PositionedGlyph], _ r: TextRun, _ scalars: ArraySlice<Unicode.Scalar>) -> [PositionedGlyph] {
        let spacing = r.style.spacing
        let tab = r.style.monospacedDigits ? r.font.tabularDigitFallback(pixelSize: r.pixelSize) : nil
        if spacing == 0 && tab == nil { return g }
        var out = g
        var shift = 0.0
        for i in out.indices {
            out[i].x += shift
            let c = scalars.startIndex + out[i].cluster
            if let tab, c < scalars.endIndex, (0x30...0x39).contains(scalars[c].value), out[i].advance != tab {
                // The digit sits centred in a cell of the tabular width.
                let d = tab - out[i].advance
                out[i].x += d / 2
                out[i].advance += d / 2
                shift += d
            }
            out[i].advance += spacing
            shift += spacing
        }
        return out
    }

    /// Glyphs of `range` of the concatenated runs, positioned from 0, clusters
    /// relative to the range start, each glyph tagged with its run.
    static func shapeParagraph(_ runs: [TextRun], starts: [Int], _ scalars: [Unicode.Scalar], _ range: Range<Int>) -> [PositionedGlyph] {
        if runs.count == 1 {
            let r = runs[0], s = scalars[range]
            return styled(line(s, font: r.font, pixelSize: r.pixelSize, features: r.style.shapingFeatures), r, s)
        }
        var out: [PositionedGlyph] = []
        var x = 0.0
        for (k, r) in runs.enumerated() {
            let lo = max(range.lowerBound, starts[k]), hi = min(range.upperBound, starts[k + 1])
            guard lo < hi else { continue }
            let s = scalars[lo..<hi]
            var g = styled(line(s, font: r.font, pixelSize: r.pixelSize, features: r.style.shapingFeatures), r, s)
            // The run's own width, measured before it is moved to `x` (measured after, every run
            // after the first started twice as far along as it should).
            let w = width(g)
            for i in g.indices { g[i].x += x; g[i].cluster += lo - range.lowerBound; g[i].run = UInt16(k) }
            x += w
            out += g
        }
        return out
    }

    /// The last allowed line cut at its head or middle: the ellipsis takes the
    /// place of what doesn't fit, the rest of the paragraph keeps its end.
    static func truncated(_ g: [PositionedGlyph], _ text: [Unicode.Scalar], from s: Int, maxWidth: Double?,
                          runs: [TextRun], mode: TextTruncationMode) -> TextLine {
        let first = g.indices.contains(s) ? Int(g[s].run) : 0
        let dots = ellipsis(runs[first], at: 0)
        let dotsWidth = width(dots)
        let avail = (maxWidth ?? .infinity) - dotsWidth + 1e-9
        func w(_ r: Range<Int>) -> Double { r.isEmpty ? 0 : g[r.upperBound - 1].x + g[r.upperBound - 1].advance - g[r.lowerBound].x }
        // Glyphs kept before (head) and after (tail) the ellipsis.
        var headEnd = s, tailStart = g.count
        if mode == .middle {
            while headEnd < g.count, w(s..<(headEnd + 1)) <= avail / 2 { headEnd += 1 }
        }
        let headWidth = w(s..<headEnd)
        while tailStart > headEnd, w((tailStart - 1)..<g.count) + headWidth <= avail { tailStart -= 1 }
        while headEnd > s, isSpace(text[g[headEnd - 1].cluster]) { headEnd -= 1 }
        while tailStart < g.count, isSpace(text[g[tailStart].cluster]) { tailStart += 1 }
        var head = slice(g, s..<headEnd)
        head.glyphs = VisualOrder.reorder(head.glyphs, text)
        var line = head.glyphs
        for var d in dots { d.x += head.width; d.run = UInt16(first); line.append(d) }
        var tail = slice(g, tailStart..<g.count)
        tail.glyphs = VisualOrder.reorder(tail.glyphs, text)
        let x0 = width(line)
        for var t in tail.glyphs { t.x += x0; line.append(t) }
        return TextLine(glyphs: line, width: width(line), truncated: true)
    }

    /// An ellipsis in the run's face, with its letter spacing.
    static func ellipsis(_ r: TextRun, at x: Double) -> [PositionedGlyph] {
        var e = ellipsis(font: r.font, pixelSize: r.pixelSize, at: x)
        let sp = r.style.spacing
        if sp != 0 { for i in e.indices { e[i].x += Double(i) * sp; e[i].advance += sp } }
        return e
    }
}
