// Text styling: letter spacing, tabular figures, truncation mode, text
// shadow, and styled runs joined with `Text + Text`.
import PolymerBase
import PolymerText
import PolymerRender

/// Truncation mode type under SwiftUI's name (`Text.TruncationMode`).
extension Text {
    public typealias TruncationMode = TextTruncationMode
}

/// A shadow drawn under text (`.shadow(color:radius:x:y:)`). A radius of 0
/// gives a hard copy of the glyphs; a larger radius spreads nine copies over
/// a square of that size, so the edge softens without a blur pass.
public struct TextShadow: Hashable, Sendable {
    public var color: Color
    public var radius: Double
    public var x: Double
    public var y: Double
    public init(color: Color = Color(white: 0, opacity: 0.33), radius: Double, x: Double = 0, y: Double = 0) {
        self.color = color; self.radius = radius; self.x = x; self.y = y
    }
}

/// Text settings that flow down the environment.
struct TextAttributes: Equatable {
    var kerning = 0.0
    var tracking = 0.0
    var monospacedDigit = false
    var truncationMode: TextTruncationMode = .tail
    var shadow: TextShadow?

    var style: TextStyle {
        TextStyle(kerning: kerning, tracking: tracking, monospacedDigits: monospacedDigit)
    }
}

private enum TextAttributesKey: EnvironmentKey { static var defaultValue: TextAttributes { TextAttributes() } }

extension EnvironmentValues {
    var textAttributes: TextAttributes {
        get { self[TextAttributesKey.self] }
        set { self[TextAttributesKey.self] = newValue }
    }
}

extension View {
    /// Space in points added after every character of text inside; ligatures turn off (SwiftUI `tracking`).
    public func tracking(_ tracking: Double) -> some View {
        EnvironmentModifier(content: self) { $0.textAttributes.tracking = tracking }
    }
    /// Space in points added after every character of text inside; ligatures stay (SwiftUI `kerning`).
    public func kerning(_ kerning: Double) -> some View {
        EnvironmentModifier(content: self) { $0.textAttributes.kerning = kerning }
    }
    /// Digits of text inside all take the same width, so changing numbers don't jitter.
    public func monospacedDigit() -> some View {
        EnvironmentModifier(content: self) { $0.textAttributes.monospacedDigit = true }
    }
    /// Where text that doesn't fit is cut: `.head`, `.middle` or `.tail` (the default).
    public func truncationMode(_ mode: Text.TruncationMode) -> some View {
        EnvironmentModifier(content: self) { $0.textAttributes.truncationMode = mode }
    }
    /// Draws a shadow under the text and text fields inside (only text casts it; see Docs/DIFFERENCES.md).
    public func shadow(color: Color = Color(white: 0, opacity: 0.33), radius: Double, x: Double = 0, y: Double = 0) -> some View {
        EnvironmentModifier(content: self) { $0.textAttributes.shadow = TextShadow(color: color, radius: radius, x: x, y: y) }
    }
}

// MARK: Styled runs

/// Settings of one run of a `Text`; nil takes the environment's.
struct TextRunAttributes: Equatable {
    var font: Font?
    var color: Color?
    var kerning: Double?
    var tracking: Double?
    var monospacedDigit: Bool?

    /// Fills what this run left unset from `outer` (an inner setting wins, as in SwiftUI).
    func over(_ outer: TextRunAttributes) -> TextRunAttributes {
        TextRunAttributes(font: font ?? outer.font, color: color ?? outer.color, kerning: kerning ?? outer.kerning,
                          tracking: tracking ?? outer.tracking, monospacedDigit: monospacedDigit ?? outer.monospacedDigit)
    }
}

/// A run with its settings worked out against the environment.
struct ResolvedTextRun: Equatable {
    var string: String
    var font: Font?
    var color: Color
    var style: TextStyle
}

extension Text {
    /// Joins two texts into one that wraps as a single paragraph; each part keeps its own font, colour and spacing.
    public static func + (lhs: Text, rhs: Text) -> Text {
        var t = lhs
        t.rest.append(Run(string: rhs.string, attributes: rhs.attributes))
        t.rest += rhs.rest
        return t
    }

    private func setting(_ change: (inout TextRunAttributes) -> Void) -> Text {
        var t = self
        var a = TextRunAttributes()
        change(&a)
        t.attributes = t.attributes.over(a)
        for i in t.rest.indices { t.rest[i].attributes = t.rest[i].attributes.over(a) }
        return t
    }

    /// This text's font (parts that set their own keep it).
    public func font(_ font: Font) -> Text { setting { $0.font = font } }
    /// This text's colour (parts that set their own keep it).
    public func foregroundStyle(_ color: Color) -> Text { setting { $0.color = color } }
    /// Space in points after every character; ligatures turn off.
    public func tracking(_ tracking: Double) -> Text { setting { $0.tracking = tracking } }
    /// Space in points after every character; ligatures stay.
    public func kerning(_ kerning: Double) -> Text { setting { $0.kerning = kerning } }
    /// Digits all take the same width.
    public func monospacedDigit() -> Text { setting { $0.monospacedDigit = true } }

    func resolved(_ s: String, _ a: TextRunAttributes, _ e: EnvironmentValues) -> ResolvedTextRun {
        let t = e.textAttributes
        return ResolvedTextRun(string: s, font: a.font ?? e.font, color: a.color ?? e.foregroundColor,
                               style: TextStyle(kerning: a.kerning ?? t.kerning, tracking: a.tracking ?? t.tracking,
                                                monospacedDigits: a.monospacedDigit ?? t.monospacedDigit))
    }
}

extension DisplayList {
    /// Glyphs with the text shadow under them, if there is one.
    mutating func drawText(_ glyphs: [PositionedGlyph], font: FontFace, size: Double, at p: Point, color: Color,
                           options: TextRenderingOptions, shadow: TextShadow?) {
        if let s = shadow, s.color.opacity > 0, !glyphs.isEmpty {
            if s.radius <= 0 {
                drawGlyphs(glyphs, font: font, size: size, at: Point(x: p.x + s.x, y: p.y + s.y), color: s.color, options: options)
            } else {
                // Nine copies whose combined coverage, where all overlap, equals the shadow's opacity.
                let a = 1 - pow(base: 1 - s.color.opacity * color.opacity, 1.0 / 9)
                let c = s.color.opacity(a / max(s.color.opacity, 1e-9))
                let h = s.radius / 2
                for dy in [-h, 0, h] {
                    for dx in [-h, 0, h] {
                        drawGlyphs(glyphs, font: font, size: size, at: Point(x: p.x + s.x + dx, y: p.y + s.y + dy),
                                   color: c, options: options)
                    }
                }
            }
        }
        drawGlyphs(glyphs, font: font, size: size, at: p, color: color, options: options)
    }
}

