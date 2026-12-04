// The CPU reference renderer: draws into an RGBA float buffer and produces
// identical pixels on every OS. Used for headless images and as the
// reference the GPU backends are compared against.
import PolymerBase
import PolymerText

public struct Canvas {
    /// Size in pixels.
    public let width: Int
    public let height: Int
    /// Pixels per point.
    public let scale: Double
    /// sRGB-encoded, premultiplied RGBA, row-major.
    public private(set) var pixels: [Float]
    /// Glyph masks kept between draws; nil rasterises every glyph afresh (same pixels either way).
    public var glyphCache: GlyphCache?
    /// Keep each backdrop blur's result between `draw(_:in:)` calls, so a region
    /// that covers only part of a blur whose backdrop did not change copies it
    /// instead of blurring again (`DisplayList.damage(since:)` says when that holds).
    public var keepsBlurs = false
    private var keptBlurs: [DisplayItem: [Float]] = [:]
    /// Drawing is limited to this pixel rectangle.
    public private(set) var clip: PixelRect
    /// Added to every position drawn, in points (a scroll view moves its content this way).
    public private(set) var origin: Point = .zero

    public init(width: Int, height: Int, scale: Double = 1, background: Color = .clear) {
        self.width = width; self.height = height; self.scale = scale
        clip = PixelRect(x: 0, y: 0, width: width, height: height)
        let a = Float(background.opacity)
        let px: [Float] = [Float(background.red) * a, Float(background.green) * a, Float(background.blue) * a, a]
        var p = [Float](repeating: 0, count: width * height * 4)
        if a > 0 { for i in stride(from: 0, to: p.count, by: 4) { p[i] = px[0]; p[i + 1] = px[1]; p[i + 2] = px[2]; p[i + 3] = px[3] } }
        pixels = p
    }

    /// Runs `body` with drawing limited to `rect` (points, rounded outward to
    /// whole pixels) inside the current clip.
    public mutating func clipped(to rect: Rect, _ body: (inout Canvas) -> Void) {
        let saved = clip
        let rect = rect.offsetBy(dx: origin.x, dy: origin.y)
        let x0 = max(clip.x, Int((rect.minX * scale).rounded(.down))), y0 = max(clip.y, Int((rect.minY * scale).rounded(.down)))
        let x1 = min(clip.x + clip.width, Int((rect.maxX * scale).rounded(.up)))
        let y1 = min(clip.y + clip.height, Int((rect.maxY * scale).rounded(.up)))
        clip = PixelRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
        body(&self)
        clip = saved
    }

    /// Runs `body` with everything it draws moved by `offset` (points).
    public mutating func translated(by offset: Point, _ body: (inout Canvas) -> Void) {
        let saved = origin
        origin = origin + offset
        body(&self)
        origin = saved
    }

    /// False when `rect` (points) lies entirely outside the clip, so drawing it would change nothing.
    public func isVisible(_ rect: Rect) -> Bool {
        let x0 = (rect.minX + origin.x) * scale, y0 = (rect.minY + origin.y) * scale
        let x1 = (rect.maxX + origin.x) * scale, y1 = (rect.maxY + origin.y) * scale
        return x1 > Double(clip.x) && x0 < Double(clip.x + clip.width) && y1 > Double(clip.y) && y0 < Double(clip.y + clip.height)
    }

    /// Source-over of a colour with per-pixel coverage, in sRGB-encoded values
    /// (as CoreGraphics and browsers blend).
    @inline(__always) mutating func blend(_ i: Int, _ c: Color, _ coverage: Float) {
        let a = Float(c.opacity) * coverage
        guard a > 0 else { return }
        let k = 1 - a
        pixels[i] = Float(c.red) * a + pixels[i] * k
        pixels[i + 1] = Float(c.green) * a + pixels[i + 1] * k
        pixels[i + 2] = Float(c.blue) * a + pixels[i + 2] * k
        pixels[i + 3] = a + pixels[i + 3] * k
    }

    /// Fills a rectangle given in points; partial pixels get partial coverage.
    public mutating func fill(_ rect: Rect, _ color: Color) {
        let rect = rect.offsetBy(dx: origin.x, dy: origin.y)
        let x0 = rect.minX * scale, y0 = rect.minY * scale, x1 = rect.maxX * scale, y1 = rect.maxY * scale
        let ix0 = max(clip.x, Int(x0.rounded(.down))), iy0 = max(clip.y, Int(y0.rounded(.down)))
        let ix1 = min(clip.x + clip.width, Int(x1.rounded(.up))), iy1 = min(clip.y + clip.height, Int(y1.rounded(.up)))
        guard ix0 < ix1, iy0 < iy1 else { return }
        // `blend` inlined over a pointer: the same arithmetic, without per-pixel
        // range and bounds checks (rect fills cover most pixels; debug builds crawl otherwise).
        let op = Float(color.opacity), cr = Float(color.red), cg = Float(color.green), cb = Float(color.blue)
        let w = width
        pixels.withUnsafeMutableBufferPointer { buf in
            guard let p = buf.baseAddress else { return }
            var y = iy0
            while y < iy1 {
                let top = Double(y), bottom = Double(y + 1)
                let cy = (y1 < bottom ? y1 : bottom) - (top < y0 ? y0 : top)
                var x = ix0, i = (y * w + ix0) * 4
                while x < ix1 {
                    let left = Double(x), right = Double(x + 1)
                    let cx = (x1 < right ? x1 : right) - (left < x0 ? x0 : left)
                    let a = op * Float(cx * cy)
                    if a > 0 {
                        let k = 1 - a
                        p[i] = cr * a + p[i] * k
                        p[i + 1] = cg * a + p[i + 1] * k
                        p[i + 2] = cb * a + p[i + 2] * k
                        p[i + 3] = a + p[i + 3] * k
                    }
                    x += 1; i += 4
                }
                y += 1
            }
        }
    }

    /// Fills a path given in points (non-zero winding, anti-aliased).
    public mutating func fill(_ path: Path, _ color: Color) {
        let t = AffineTransform(a: scale, b: 0, c: 0, d: scale, tx: origin.x * scale, ty: origin.y * scale)
        let contours = path.applying(t).flattened(tolerance: 0.01)
        composite(Rasterizer.rasterize(contours), color)
    }

    /// Source-over of `color` through a coverage mask.
    public mutating func composite(_ m: CoverageMask, _ color: Color) {
        let y0 = max(m.top, clip.y), y1 = min(m.top + m.height, clip.y + clip.height)
        let x0 = max(m.left, clip.x), x1 = min(m.left + m.width, clip.x + clip.width)
        guard x0 < x1, y0 < y1 else { return }
        // `blend` inlined over pointers, as in `fill(_:_:)`.
        let op = Float(color.opacity), cr = Float(color.red), cg = Float(color.green), cb = Float(color.blue)
        let w = width
        m.coverage.withUnsafeBufferPointer { cov in
            pixels.withUnsafeMutableBufferPointer { buf in
                guard let p = buf.baseAddress, let mc = cov.baseAddress else { return }
                var y = y0
                while y < y1 {
                    let row = (y - m.top) * m.width - m.left
                    var x = x0, i = (y * w + x0) * 4
                    while x < x1 {
                        let c = mc[row + x]
                        if c > 0 {
                            let a = op * c
                            if a > 0 {
                                let k = 1 - a
                                p[i] = cr * a + p[i] * k
                                p[i + 1] = cg * a + p[i + 1] * k
                                p[i + 2] = cb * a + p[i + 2] * k
                                p[i + 3] = a + p[i + 3] * k
                            }
                        }
                        x += 1; i += 4
                    }
                    y += 1
                }
            }
        }
    }

    /// Draws laid-out glyphs with the line's baseline-left at `origin` (points).
    /// Glyph positions are in points, as laid out at `size` points per em.
    public mutating func drawGlyphs(_ glyphs: [PositionedGlyph], font: FontFace, size: Double, at origin: Point,
                                    color: Color, options: TextRenderingOptions = .standard) {
        let px = size * scale
        let ox = (origin.x + self.origin.x) * scale, oy = (origin.y + self.origin.y) * scale
        // Nothing to do for a line that is entirely outside the clip.
        let top = Int((oy - px * 2).rounded(.down)), bottom = Int((oy + px).rounded(.up))
        if bottom <= clip.y || top >= clip.y + clip.height { return }
        let lin = color.linear
        let luminance = 0.2126 * Double(lin.r) + 0.7152 * Double(lin.g) + 0.0722 * Double(lin.b)
        for g in glyphs {
            composite(GlyphRenderer.mask(font: font, glyph: g.glyph, pixelSize: px, x: ox + g.x * scale, y: oy,
                                         luminance: luminance, options: options, cache: glyphCache), color)
        }
    }

    /// Draws one line of text with its baseline-left at `origin` (points).
    /// `size` is in points. Returns the advance width in points.
    @discardableResult
    public mutating func drawText(_ text: String, font: FontFace, size: Double, at origin: Point, color: Color,
                                  options: TextRenderingOptions = .standard) -> Double {
        let glyphs = TextLayout.line(text, font: font, pixelSize: size)
        drawGlyphs(glyphs, font: font, size: size, at: origin, color: color, options: options)
        return TextLayout.width(glyphs)
    }

    /// Source-over of a premultiplied sRGB colour onto pixel `i`.
    @inline(__always) mutating func blendPremultiplied(_ i: Int, _ r: Float, _ g: Float, _ b: Float, _ a: Float) {
        guard a > 0 else { return }
        let k = 1 - a
        pixels[i] = r + pixels[i] * k
        pixels[i + 1] = g + pixels[i + 1] * k
        pixels[i + 2] = b + pixels[i + 2] * k
        pixels[i + 3] = a + pixels[i + 3] * k
    }

    /// Draws an image into `rect` (points), resampled with `filter` and blended
    /// with `opacity` (0...1). Partial edge pixels get partial coverage.
    public mutating func drawImage(_ image: RenderImage, in rect: Rect, opacity: Double = 1, filter: ImageFilter = .bilinear) {
        let sw = image.width, sh = image.height
        guard sw > 0, sh > 0, opacity > 0, !rect.isEmpty else { return }
        let rect = rect.offsetBy(dx: origin.x, dy: origin.y)
        let x0 = rect.minX * scale, y0 = rect.minY * scale, x1 = rect.maxX * scale, y1 = rect.maxY * scale
        let dw = x1 - x0, dh = y1 - y0
        guard dw > 0, dh > 0 else { return }
        let ix0 = max(clip.x, Int(x0.rounded(.down))), iy0 = max(clip.y, Int(y0.rounded(.down)))
        let ix1 = min(clip.x + clip.width, Int(x1.rounded(.up))), iy1 = min(clip.y + clip.height, Int(y1.rounded(.up)))
        guard ix0 < ix1, iy0 < iy1 else { return }
        let src = image.bitmap.pixels
        let inv255: Float = 1 / 255
        let op = Float(min(max(opacity, 0), 1))

        @inline(__always) func premulSample(_ sx: Int, _ sy: Int) -> (Float, Float, Float, Float) {
            let o = (sy * sw + sx) * 4
            let a = Float(src[o + 3]) * inv255
            return (Float(src[o]) * inv255 * a, Float(src[o + 1]) * inv255 * a, Float(src[o + 2]) * inv255 * a, a)
        }

        for y in iy0..<iy1 {
            let cy = min(Double(y + 1), y1) - max(Double(y), y0)
            let v = (Double(y) + 0.5 - y0) / dh * Double(sh)
            for x in ix0..<ix1 {
                let cx = min(Double(x + 1), x1) - max(Double(x), x0)
                let cov = Float(cx * cy) * op
                guard cov > 0 else { continue }
                let u = (Double(x) + 0.5 - x0) / dw * Double(sw)
                let r, g, b, a: Float
                switch filter {
                case .nearest:
                    let sx = min(max(Int(u.rounded(.down)), 0), sw - 1)
                    let sy = min(max(Int(v.rounded(.down)), 0), sh - 1)
                    (r, g, b, a) = premulSample(sx, sy)
                case .bilinear:
                    let fx = u - 0.5, fy = v - 0.5
                    let xA = Int(fx.rounded(.down)), yA = Int(fy.rounded(.down))
                    let tx = Float(fx - Double(xA)), ty = Float(fy - Double(yA))
                    let sx0 = min(max(xA, 0), sw - 1), sx1 = min(max(xA + 1, 0), sw - 1)
                    let sy0 = min(max(yA, 0), sh - 1), sy1 = min(max(yA + 1, 0), sh - 1)
                    let p00 = premulSample(sx0, sy0), p10 = premulSample(sx1, sy0)
                    let p01 = premulSample(sx0, sy1), p11 = premulSample(sx1, sy1)
                    let w00 = (1 - tx) * (1 - ty), w10 = tx * (1 - ty), w01 = (1 - tx) * ty, w11 = tx * ty
                    r = p00.0 * w00 + p10.0 * w10 + p01.0 * w01 + p11.0 * w11
                    g = p00.1 * w00 + p10.1 * w10 + p01.1 * w01 + p11.1 * w11
                    b = p00.2 * w00 + p10.2 * w10 + p01.2 * w01 + p11.2 * w11
                    a = p00.3 * w00 + p10.3 * w10 + p01.3 * w01 + p11.3 * w11
                }
                blendPremultiplied((y * width + x) * 4, r * cov, g * cov, b * cov, a * cov)
            }
        }
    }

    /// Blurs the canvas pixels already drawn inside `rect` (points, clamped to
    /// the current clip) using a 3-pass separable box approximation to a
    /// Gaussian of standard deviation `radius` points (dark glass backdrop).
    public mutating func backdropBlur(_ rect: Rect, radius: Double) {
        guard radius > 0, !rect.isEmpty else { return }
        let box = PixelRect.covering(rect, origin: origin, scale: scale).clamped(to: clip)
        guard !box.isEmpty, let buf = blurred(box, radius: radius) else { return }
        write(buf, of: box, in: box)
    }

    /// The pixels of `box` blurred, as a `box`-sized buffer; nil when the radius rounds to nothing.
    private func blurred(_ box: PixelRect, radius: Double) -> [Float]? {
        let radii = Self.gaussBoxRadii(sigma: radius * scale)
        guard radii.0 > 0 || radii.1 > 0 || radii.2 > 0 else { return nil }
        let bw = box.width, bh = box.height
        var bufA = [Float](repeating: 0, count: bw * bh * 4)
        var bufB = [Float](repeating: 0, count: bw * bh * 4)
        let w = width
        pixels.withUnsafeBufferPointer { src in
            bufA.withUnsafeMutableBufferPointer { dst in
                guard let s = src.baseAddress, let d = dst.baseAddress else { return }
                for y in 0..<bh { (d + y * bw * 4).update(from: s + ((box.y + y) * w + box.x) * 4, count: bw * 4) }
            }
        }
        for r in [radii.0, radii.1, radii.2] where r > 0 {
            Self.boxBlurH(src: bufA, dst: &bufB, w: bw, h: bh, r: r)
            Self.boxBlurV(src: bufB, dst: &bufA, w: bw, h: bh, r: r)
        }
        return bufA
    }

    /// Copies the part `rect` of `buf` (a `box`-sized buffer) into the pixels.
    private mutating func write(_ buf: [Float], of box: PixelRect, in rect: PixelRect) {
        let w = width
        buf.withUnsafeBufferPointer { src in
            pixels.withUnsafeMutableBufferPointer { dst in
                guard let s = src.baseAddress, let d = dst.baseAddress else { return }
                for y in rect.y..<(rect.y + rect.height) {
                    (d + (y * w + rect.x) * 4).update(from: s + ((y - box.y) * box.width + (rect.x - box.x)) * 4, count: rect.width * 4)
                }
            }
        }
    }

    /// The blurred backdrop of `item` over its whole bounds: blurred now when `region`
    /// covers them (and kept), else the kept result, else nil.
    private mutating func keptBlur(_ item: DisplayItem, radius: Double, region: PixelRect) -> [Float]? {
        guard keepsBlurs else { return nil }
        let box = item.bounds.clamped(to: PixelRect(x: 0, y: 0, width: width, height: height))
        if region.contains(box) {
            let buf = blurred(box, radius: radius)
            keptBlurs[item] = buf
            return buf
        }
        return keptBlurs[item]
    }

    /// Forgets kept blurs that `list` no longer draws.
    public mutating func keepBlurs(of list: DisplayList) {
        guard !keptBlurs.isEmpty else { return }
        let live = Set(list.items.lazy.filter { if case .backdropBlur = $0.operation { return true }; return false })
        keptBlurs = keptBlurs.filter { live.contains($0.key) }
    }

    /// Three box radii approximating a Gaussian of standard deviation `sigma` pixels.
    /// GPU backends use the same radii so their backdrop blur matches this one.
    public static func gaussBoxRadii(sigma: Double) -> (Int, Int, Int) {
        guard sigma > 0 else { return (0, 0, 0) }
        let wIdeal = ((12 * sigma * sigma / 3) + 1).squareRoot()
        var wl = Int(wIdeal.rounded(.down))
        if wl % 2 == 0 { wl = max(1, wl - 1) }
        let wu = wl + 2
        let mIdeal = (12 * sigma * sigma - 3 * Double(wl * wl) - 12 * Double(wl) - 9) / (-4 * Double(wl) - 4)
        let m = Int(mIdeal.rounded())
        let rl = max(0, (wl - 1) / 2), ru = max(0, (wu - 1) / 2)
        return (0 < m ? rl : ru, 1 < m ? rl : ru, 2 < m ? rl : ru)
    }

    // Box blurs over pointers. Each output value is summed in the same order as a
    // plain per-pixel loop, so the result is identical; the vertical pass walks
    // rows with one running sum per column, so memory is read in order.
    private static func boxBlurH(src: [Float], dst: inout [Float], w: Int, h: Int, r: Int) {
        let inv = Float(1) / Float(2 * r + 1)
        src.withUnsafeBufferPointer { sb in
            dst.withUnsafeMutableBufferPointer { db in
                guard let s = sb.baseAddress, let d = db.baseAddress else { return }
                var y = 0
                while y < h {
                    let row = y * w * 4
                    let f0 = s[row], f1 = s[row + 1], f2 = s[row + 2], f3 = s[row + 3]
                    let lOff = row + (w - 1) * 4
                    let l0 = s[lOff], l1 = s[lOff + 1], l2 = s[lOff + 2], l3 = s[lOff + 3]
                    var a0 = Float(r + 1) * f0, a1 = Float(r + 1) * f1, a2 = Float(r + 1) * f2, a3 = Float(r + 1) * f3
                    var j = 0
                    while j < r {
                        let o = row + (j < w - 1 ? j : w - 1) * 4
                        a0 += s[o]; a1 += s[o + 1]; a2 += s[o + 2]; a3 += s[o + 3]
                        j += 1
                    }
                    var x = 0
                    while x < w {
                        let addIdx = x + r, remIdx = x - r - 1
                        if addIdx < w {
                            let o = row + addIdx * 4
                            a0 += s[o]; a1 += s[o + 1]; a2 += s[o + 2]; a3 += s[o + 3]
                        } else {
                            a0 += l0; a1 += l1; a2 += l2; a3 += l3
                        }
                        if remIdx >= 0 {
                            let o = row + remIdx * 4
                            a0 -= s[o]; a1 -= s[o + 1]; a2 -= s[o + 2]; a3 -= s[o + 3]
                        } else {
                            a0 -= f0; a1 -= f1; a2 -= f2; a3 -= f3
                        }
                        let o = row + x * 4
                        d[o] = a0 * inv; d[o + 1] = a1 * inv; d[o + 2] = a2 * inv; d[o + 3] = a3 * inv
                        x += 1
                    }
                    y += 1
                }
            }
        }
    }

    private static func boxBlurV(src: [Float], dst: inout [Float], w: Int, h: Int, r: Int) {
        let inv = Float(1) / Float(2 * r + 1)
        let stride = w * 4
        var acc = [Float](repeating: 0, count: stride)
        src.withUnsafeBufferPointer { sb in
            dst.withUnsafeMutableBufferPointer { db in
                acc.withUnsafeMutableBufferPointer { ab in
                    guard let s = sb.baseAddress, let d = db.baseAddress, let a = ab.baseAddress else { return }
                    let first = s, last = s + (h - 1) * stride
                    var i = 0
                    while i < stride { a[i] = Float(r + 1) * first[i]; i += 1 }
                    var j = 0
                    while j < r {
                        let row = s + (j < h - 1 ? j : h - 1) * stride
                        i = 0
                        while i < stride { a[i] += row[i]; i += 1 }
                        j += 1
                    }
                    var y = 0
                    while y < h {
                        let addIdx = y + r, remIdx = y - r - 1
                        let add = addIdx < h ? s + addIdx * stride : last
                        let rem = remIdx >= 0 ? s + remIdx * stride : first
                        let out = d + y * stride
                        i = 0
                        while i < stride {
                            let v = a[i] + add[i] - rem[i]
                            a[i] = v
                            out[i] = v * inv
                            i += 1
                        }
                        y += 1
                    }
                }
            }
        }
    }

    /// Shifts pixels inside `rect` in-place by `(dx, dy)` pixels (zero
    /// allocation). Pixels moved into the newly exposed strip are untouched
    /// and meant to be redrawn as damage.
    public mutating func scroll(_ rect: PixelRect, dx: Int, dy: Int) {
        let r = rect.clamped(to: PixelRect(x: 0, y: 0, width: width, height: height))
        guard !r.isEmpty, dx != 0 || dy != 0, abs(dx) < r.width, abs(dy) < r.height else { return }
        let copyW = r.width - abs(dx), copyH = r.height - abs(dy)
        let dstX0 = dx >= 0 ? r.x + dx : r.x
        let dstY0 = dy >= 0 ? r.y + dy : r.y
        let srcX0 = dx >= 0 ? r.x : r.x - dx
        let srcY0 = dy >= 0 ? r.y : r.y - dy
        let yOrder: StrideThrough<Int> = dy > 0 ? stride(from: copyH - 1, through: 0, by: -1) : stride(from: 0, through: copyH - 1, by: 1)
        for row in yOrder {
            let sy = srcY0 + row, dyRow = dstY0 + row
            if dx > 0 {
                for col in stride(from: copyW - 1, through: 0, by: -1) {
                    let s = (sy * width + srcX0 + col) * 4, d = (dyRow * width + dstX0 + col) * 4
                    pixels[d] = pixels[s]; pixels[d + 1] = pixels[s + 1]; pixels[d + 2] = pixels[s + 2]; pixels[d + 3] = pixels[s + 3]
                }
            } else {
                for col in 0..<copyW {
                    let s = (sy * width + srcX0 + col) * 4, d = (dyRow * width + dstX0 + col) * 4
                    pixels[d] = pixels[s]; pixels[d + 1] = pixels[s + 1]; pixels[d + 2] = pixels[s + 2]; pixels[d + 3] = pixels[s + 3]
                }
            }
        }
    }

    /// Draws the items of `list` that touch `region` (pixels; nil for the
    /// whole canvas), changing no pixel outside it. Pixels inside come out
    /// exactly as if the whole list were drawn.
    public mutating func draw(_ list: DisplayList, in region: PixelRect? = nil) {
        let canvasRect = PixelRect(x: 0, y: 0, width: width, height: height)
        let region = (region ?? canvasRect).clamped(to: canvasRect)
        guard !region.isEmpty else { return }
        let savedClip = clip, savedOrigin = origin
        var cachedClipPaths: [Path] = []
        var cachedClipMask = CoverageMask.empty
        // A kept blur covering the whole region overwrites everything drawn before it: start there.
        var first = 0
        if keepsBlurs, !keptBlurs.isEmpty {
            for k in list.items.indices.reversed() {
                let item = list.items[k]
                guard case .backdropBlur = item.operation, item.clipPaths.isEmpty else { continue }
                let box = item.bounds.clamped(to: canvasRect)
                if box.contains(region), !region.contains(box), keptBlurs[item] != nil { first = k; break }
            }
        }
        for item in list.items[first...] where item.bounds.intersects(region) {
            clip = item.clip.clamped(to: region)
            origin = item.origin
            if item.clipPaths.isEmpty {
                switch item.operation {
                case .rect(let r, let c): fill(r, c)
                case .path(let p, let c): fill(p, c)
                case .glyphs(let g): drawGlyphs(g.glyphs, font: g.font, size: g.size, at: g.position, color: g.color, options: g.options)
                case .image(let img, let r, let op, let f): drawImage(img, in: r, opacity: op, filter: f)
                case .backdropBlur(let r, let radius):
                    if let buf = keptBlur(item, radius: radius, region: region) {
                        let box = item.bounds.clamped(to: canvasRect)
                        let w = box.clamped(to: clip)
                        if !w.isEmpty { write(buf, of: box, in: w) }
                    } else {
                        backdropBlur(r, radius: radius)
                    }
                }
            } else {
                if item.clipPaths != cachedClipPaths {
                    cachedClipPaths = item.clipPaths
                    cachedClipMask = clipCoverageMask(for: item.clipPaths)
                }
                drawClipped(item, activeClip: clip, clipMask: cachedClipMask, region: region)
            }
        }
        clip = savedClip; origin = savedOrigin
    }

    private func clipCoverageMask(for clipPaths: [Path]) -> CoverageMask {
        Self.clipCoverageMask(for: clipPaths, width: width, height: height)
    }

    /// The combined anti-aliased coverage of `clipPaths` (pixels, intersected) on a
    /// `width` x `height` target. GPU backends upload this same mask, so clipping matches.
    public static func clipCoverageMask(for clipPaths: [Path], width: Int, height: Int) -> CoverageMask {
        guard let first = clipPaths.first else { return .empty }
        var firstMask = Rasterizer.rasterize(first.flattened(tolerance: 0.01))
        guard firstMask.width > 0, firstMask.height > 0 else { return .empty }

        // Eliminate Float32 scanline accumulation residuals (~1e-7) so pixels
        // strictly outside or strictly inside a clip path have exact 0 or 1 coverage.
        let eps: Float = 1e-5
        if clipPaths.count == 1 {
            for i in firstMask.coverage.indices {
                let v = firstMask.coverage[i]
                if v <= eps { firstMask.coverage[i] = 0 }
                else if v >= 1 - eps { firstMask.coverage[i] = 1 }
            }
            return firstMask
        }

        let canvasRect = PixelRect(x: 0, y: 0, width: width, height: height)
        var masks: [CoverageMask] = [firstMask]
        masks.reserveCapacity(clipPaths.count)
        var rect = PixelRect(x: firstMask.left, y: firstMask.top, width: firstMask.width, height: firstMask.height)
            .clamped(to: canvasRect)
        guard !rect.isEmpty else { return .empty }

        for i in 1..<clipPaths.count {
            let m = Rasterizer.rasterize(clipPaths[i].flattened(tolerance: 0.01))
            guard m.width > 0, m.height > 0 else { return .empty }
            rect = rect.clamped(to: PixelRect(x: m.left, y: m.top, width: m.width, height: m.height))
            guard !rect.isEmpty else { return .empty }
            masks.append(m)
        }

        let rw = rect.width, rh = rect.height
        var combined = [Float](repeating: 1, count: rw * rh)
        for m in masks {
            for y in 0..<rh {
                let py = rect.y + y
                let srcRow = (py - m.top) * m.width + (rect.x - m.left)
                let dstRow = y * rw
                for x in 0..<rw {
                    var v = m.coverage[srcRow + x]
                    if v <= eps { v = 0 }
                    else if v >= 1 - eps { v = 1 }
                    combined[dstRow + x] *= v
                }
            }
        }
        return CoverageMask(left: rect.x, top: rect.y, width: rw, height: rh, coverage: combined)
    }

    private mutating func drawClipped(_ item: DisplayItem, activeClip: PixelRect, clipMask: CoverageMask, region: PixelRect) {
        guard clipMask.width > 0, clipMask.height > 0 else { return }
        let maskRect = PixelRect(x: clipMask.left, y: clipMask.top, width: clipMask.width, height: clipMask.height)
        let effectiveClip = activeClip.clamped(to: maskRect)
        guard !effectiveClip.isEmpty else { return }

        switch item.operation {
        case .rect(let r, let c):
            fillClipped(r, c, clipMask: clipMask, clip: effectiveClip)
        case .path(let p, let c):
            let t = AffineTransform(a: scale, b: 0, c: 0, d: scale, tx: origin.x * scale, ty: origin.y * scale)
            let contours = p.applying(t).flattened(tolerance: 0.01)
            compositeClipped(Rasterizer.rasterize(contours), c, clipMask: clipMask, clip: effectiveClip)
        case .glyphs(let g):
            drawGlyphsClipped(g, clipMask: clipMask, clip: effectiveClip)
        case .image(let img, let r, let op, let f):
            drawImageClipped(img, in: r, opacity: op, filter: f, clipMask: clipMask, clip: effectiveClip)
        case .backdropBlur(let r, let radius):
            let kept = keptBlur(item, radius: radius, region: region)
            backdropBlurClipped(r, radius: radius, blurBounds: item.bounds, clipMask: clipMask, writeClip: effectiveClip, kept: kept)
        }
    }

    private mutating func fillClipped(_ rect: Rect, _ color: Color, clipMask: CoverageMask, clip: PixelRect) {
        let rect = rect.offsetBy(dx: origin.x, dy: origin.y)
        let x0 = rect.minX * scale, y0 = rect.minY * scale, x1 = rect.maxX * scale, y1 = rect.maxY * scale
        let ix0 = max(clip.x, Int(x0.rounded(.down))), iy0 = max(clip.y, Int(y0.rounded(.down)))
        let ix1 = min(clip.x + clip.width, Int(x1.rounded(.up))), iy1 = min(clip.y + clip.height, Int(y1.rounded(.up)))
        guard ix0 < ix1, iy0 < iy1 else { return }
        for y in iy0..<iy1 {
            let cy = min(Double(y + 1), y1) - max(Double(y), y0)
            let maskRow = (y - clipMask.top) * clipMask.width - clipMask.left
            for x in ix0..<ix1 {
                let clipCov = clipMask.coverage[maskRow + x]
                guard clipCov > 0 else { continue }
                let cx = min(Double(x + 1), x1) - max(Double(x), x0)
                blend((y * width + x) * 4, color, Float(cx * cy) * clipCov)
            }
        }
    }

    private mutating func compositeClipped(_ m: CoverageMask, _ color: Color, clipMask: CoverageMask, clip: PixelRect) {
        let y0 = max(m.top, clip.y), y1 = min(m.top + m.height, clip.y + clip.height)
        let x0 = max(m.left, clip.x), x1 = min(m.left + m.width, clip.x + clip.width)
        guard x0 < x1, y0 < y1 else { return }
        for y in y0..<y1 {
            let row = (y - m.top) * m.width - m.left
            let maskRow = (y - clipMask.top) * clipMask.width - clipMask.left
            for x in x0..<x1 {
                let c = m.coverage[row + x] * clipMask.coverage[maskRow + x]
                if c > 0 { blend((y * width + x) * 4, color, c) }
            }
        }
    }

    private mutating func drawGlyphsClipped(_ run: GlyphRun, clipMask: CoverageMask, clip: PixelRect) {
        let px = run.size * scale
        let ox = (run.position.x + origin.x) * scale, oy = (run.position.y + origin.y) * scale
        let top = Int((oy - px * 2).rounded(.down)), bottom = Int((oy + px).rounded(.up))
        if bottom <= clip.y || top >= clip.y + clip.height { return }
        let lin = run.color.linear
        let luminance = 0.2126 * Double(lin.r) + 0.7152 * Double(lin.g) + 0.0722 * Double(lin.b)
        for g in run.glyphs {
            let mask = GlyphRenderer.mask(font: run.font, glyph: g.glyph, pixelSize: px, x: ox + g.x * scale, y: oy,
                                          luminance: luminance, options: run.options, cache: glyphCache)
            compositeClipped(mask, run.color, clipMask: clipMask, clip: clip)
        }
    }

    private mutating func drawImageClipped(_ image: RenderImage, in rect: Rect, opacity: Double, filter: ImageFilter,
                                           clipMask: CoverageMask, clip: PixelRect) {
        let sw = image.width, sh = image.height
        guard sw > 0, sh > 0, opacity > 0, !rect.isEmpty else { return }
        let rect = rect.offsetBy(dx: origin.x, dy: origin.y)
        let x0 = rect.minX * scale, y0 = rect.minY * scale, x1 = rect.maxX * scale, y1 = rect.maxY * scale
        let dw = x1 - x0, dh = y1 - y0
        guard dw > 0, dh > 0 else { return }
        let ix0 = max(clip.x, Int(x0.rounded(.down))), iy0 = max(clip.y, Int(y0.rounded(.down)))
        let ix1 = min(clip.x + clip.width, Int(x1.rounded(.up))), iy1 = min(clip.y + clip.height, Int(y1.rounded(.up)))
        guard ix0 < ix1, iy0 < iy1 else { return }
        let src = image.bitmap.pixels
        let inv255: Float = 1 / 255
        let op = Float(min(max(opacity, 0), 1))

        @inline(__always) func premulSample(_ sx: Int, _ sy: Int) -> (Float, Float, Float, Float) {
            let o = (sy * sw + sx) * 4
            let a = Float(src[o + 3]) * inv255
            return (Float(src[o]) * inv255 * a, Float(src[o + 1]) * inv255 * a, Float(src[o + 2]) * inv255 * a, a)
        }

        for y in iy0..<iy1 {
            let cy = min(Double(y + 1), y1) - max(Double(y), y0)
            let v = (Double(y) + 0.5 - y0) / dh * Double(sh)
            let maskRow = (y - clipMask.top) * clipMask.width - clipMask.left
            for x in ix0..<ix1 {
                let clipCov = clipMask.coverage[maskRow + x]
                guard clipCov > 0 else { continue }
                let cx = min(Double(x + 1), x1) - max(Double(x), x0)
                let cov = Float(cx * cy) * op * clipCov
                guard cov > 0 else { continue }
                let u = (Double(x) + 0.5 - x0) / dw * Double(sw)
                let r, g, b, a: Float
                switch filter {
                case .nearest:
                    let sx = min(max(Int(u.rounded(.down)), 0), sw - 1)
                    let sy = min(max(Int(v.rounded(.down)), 0), sh - 1)
                    (r, g, b, a) = premulSample(sx, sy)
                case .bilinear:
                    let fx = u - 0.5, fy = v - 0.5
                    let xA = Int(fx.rounded(.down)), yA = Int(fy.rounded(.down))
                    let tx = Float(fx - Double(xA)), ty = Float(fy - Double(yA))
                    let sx0 = min(max(xA, 0), sw - 1), sx1 = min(max(xA + 1, 0), sw - 1)
                    let sy0 = min(max(yA, 0), sh - 1), sy1 = min(max(yA + 1, 0), sh - 1)
                    let p00 = premulSample(sx0, sy0), p10 = premulSample(sx1, sy0)
                    let p01 = premulSample(sx0, sy1), p11 = premulSample(sx1, sy1)
                    let w00 = (1 - tx) * (1 - ty), w10 = tx * (1 - ty), w01 = (1 - tx) * ty, w11 = tx * ty
                    r = p00.0 * w00 + p10.0 * w10 + p01.0 * w01 + p11.0 * w11
                    g = p00.1 * w00 + p10.1 * w10 + p01.1 * w01 + p11.1 * w11
                    b = p00.2 * w00 + p10.2 * w10 + p01.2 * w01 + p11.2 * w11
                    a = p00.3 * w00 + p10.3 * w10 + p01.3 * w01 + p11.3 * w11
                }
                blendPremultiplied((y * width + x) * 4, r * cov, g * cov, b * cov, a * cov)
            }
        }
    }

    private mutating func backdropBlurClipped(_ rect: Rect, radius: Double, blurBounds: PixelRect,
                                              clipMask: CoverageMask, writeClip: PixelRect, kept: [Float]?) {
        guard radius > 0, !rect.isEmpty else { return }
        let canvasRect = PixelRect(x: 0, y: 0, width: width, height: height)
        let blurBox = blurBounds.clamped(to: canvasRect)
        guard !blurBox.isEmpty else { return }
        let writeBox = blurBox.clamped(to: writeClip)
        guard !writeBox.isEmpty, let bufA = kept ?? blurred(blurBox, radius: radius) else { return }
        let bw = blurBox.width
        for y in writeBox.y..<(writeBox.y + writeBox.height) {
            let maskRow = (y - clipMask.top) * clipMask.width - clipMask.left
            let blurRow = (y - blurBox.y) * bw
            for x in writeBox.x..<(writeBox.x + writeBox.width) {
                let clipCov = clipMask.coverage[maskRow + x]
                guard clipCov > 0 else { continue }
                let dst = (y * width + x) * 4
                let src = (blurRow + (x - blurBox.x)) * 4
                if clipCov >= 1 {
                    pixels[dst] = bufA[src]
                    pixels[dst + 1] = bufA[src + 1]
                    pixels[dst + 2] = bufA[src + 2]
                    pixels[dst + 3] = bufA[src + 3]
                } else {
                    let k = 1 - clipCov
                    pixels[dst] = pixels[dst] * k + bufA[src] * clipCov
                    pixels[dst + 1] = pixels[dst + 1] * k + bufA[src + 1] * clipCov
                    pixels[dst + 2] = pixels[dst + 2] * k + bufA[src + 2] * clipCov
                    pixels[dst + 3] = pixels[dst + 3] * k + bufA[src + 3] * clipCov
                }
            }
        }
    }

    /// Sets every pixel of `region` to `color`, as a new canvas with that background.
    public mutating func clear(_ region: PixelRect, to color: Color) {
        let r = region.clamped(to: PixelRect(x: 0, y: 0, width: width, height: height))
        guard !r.isEmpty else { return }
        let a = Float(color.opacity)
        let px = a > 0 ? SIMD4<Float>(Float(color.red) * a, Float(color.green) * a, Float(color.blue) * a, a) : .zero
        let w = width
        pixels.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress else { return }
            for y in r.y..<(r.y + r.height) {
                var i = (y * w + r.x) * 16
                let end = i + r.width * 16
                while i < end { (base + i).storeBytes(of: px, as: SIMD4<Float>.self); i += 16 }
            }
        }
    }

    /// 8-bit sRGB, straight alpha.
    public var bitmap: Bitmap {
        var out = Bitmap(width: width, height: height)
        copy(PixelRect(x: 0, y: 0, width: width, height: height), into: &out)
        return out
    }

    /// Converts the pixels of `region` into `out` (same size as the canvas) as
    /// 8-bit straight alpha, leaving the rest of `out` as it was. A window
    /// keeps one `Bitmap` and converts only what changed each frame.
    public func copy(_ region: PixelRect, into out: inout Bitmap) {
        let r = region.clamped(to: PixelRect(x: 0, y: 0, width: width, height: height))
        guard !r.isEmpty, out.width == width, out.height == height else { return }
        let w = width
        // Pointer loop: runs over every pixel; ranges and array subscripts are slow in debug builds.
        pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                guard let p = src.baseAddress, let o = dst.baseAddress else { return }
                for y in r.y..<(r.y + r.height) {
                    var i = (y * w + r.x) * 4
                    let end = i + r.width * 4
                    while i < end {
                        let a = p[i + 3]
                        if a == 1 {   // opaque, the usual case: no division (x * 1 is exact, so the same bytes)
                            o[i] = UInt8(min(max(p[i] * 255 + 0.5, 0), 255))
                            o[i + 1] = UInt8(min(max(p[i + 1] * 255 + 0.5, 0), 255))
                            o[i + 2] = UInt8(min(max(p[i + 2] * 255 + 0.5, 0), 255))
                            o[i + 3] = 255
                            i += 4
                            continue
                        }
                        let inv: Float = a > 0 ? 1 / a : 0
                        o[i] = UInt8(min(max(p[i] * inv * 255 + 0.5, 0), 255))
                        o[i + 1] = UInt8(min(max(p[i + 1] * inv * 255 + 0.5, 0), 255))
                        o[i + 2] = UInt8(min(max(p[i + 2] * inv * 255 + 0.5, 0), 255))
                        o[i + 3] = UInt8(min(max(a * 255 + 0.5, 0), 255))
                        i += 4
                    }
                }
            }
        }
    }
}
