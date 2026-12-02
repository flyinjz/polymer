// Colour glyphs on the canvas: COLR paint graphs (rendered by PolymerText)
// and bitmap strikes (`sbix`, `CBDT`), whose PNGs are decoded here.
import PolymerBase
import PolymerText

extension Canvas {
    /// Draws glyph `glyph` in colour with its origin (baseline-left) at `origin` (points), at
    /// `size` points per em: a COLR paint graph or layers, else a bitmap strike. Returns false
    /// when the glyph has no colour form (draw it with `drawGlyphs` instead).
    @discardableResult
    public mutating func drawColorGlyph(_ glyph: GlyphID, font: FontFace, size: Double, at origin: Point,
                                        palette: Int = 0, foreground: Color = .white) -> Bool {
        let px = size * scale
        let ox = (origin.x + self.origin.x) * scale, oy = (origin.y + self.origin.y) * scale
        if let image = font.renderColorGlyph(glyph, pixelSize: px, x: ox, y: oy, palette: palette, foreground: foreground) {
            composite(image)
            return true
        }
        guard let b = font.bitmapGlyph(glyph, pixelSize: px), b.format == .png, b.ppem > 0,
              let bitmap = try? PNG.decode(b.data) else { return false }
        let k = size / Double(b.ppem)
        drawImage(RenderImage(bitmap),
                  in: Rect(x: origin.x + Double(b.left) * k, y: origin.y - Double(b.top) * k,
                           width: Double(bitmap.width) * k, height: Double(bitmap.height) * k))
        return true
    }

    /// Source-over of a premultiplied colour glyph image, inside the clip.
    mutating func composite(_ m: ColorGlyphImage) {
        let x0 = max(clip.x, m.left), x1 = min(clip.x + clip.width, m.left + m.width)
        let y0 = max(clip.y, m.top), y1 = min(clip.y + clip.height, m.top + m.height)
        guard x0 < x1, y0 < y1 else { return }
        m.pixels.withUnsafeBufferPointer { src in
            var y = y0
            while y < y1 {
                var x = x0
                while x < x1 {
                    let s = ((y - m.top) * m.width + (x - m.left)) * 4
                    blendPremultiplied((y * width + x) * 4, src[s], src[s + 1], src[s + 2], src[s + 3])
                    x += 1
                }
                y += 1
            }
        }
    }
}
