// The CPU reference renderer: draws into an RGBA float buffer and produces
// identical pixels on every OS. Used for headless images and as the
// reference the GPU backends are compared against.
import PolymerBase
import PolymerText

public struct Canvas {
    /// Size in pixels.
    public private(set) var width: Int
    public private(set) var height: Int
    /// Pixels per point.
    public private(set) var scale: Double
    /// sRGB-encoded, premultiplied RGBA, row-major: the pixels of `stored`, the whole canvas
    /// unless `store(only:background:)` narrowed it to a strip or a box (positions stay the canvas's).
    public private(set) var pixels: [Float]
    /// The part of the canvas `pixels` holds. Drawing never reaches outside it (the clip stays inside).
    public private(set) var stored: PixelRect { didSet { clipMasks.removeAll(keepingCapacity: true) } }
    /// Glyph masks kept between draws; nil rasterises every glyph afresh (same pixels either way).
    public var glyphCache: GlyphCache?
    /// Keep each backdrop blur's result between `draw(_:in:)` calls, so a region
    /// that covers only part of a blur whose backdrop did not change copies it
    /// instead of blurring again (`DisplayList.damage(since:)` says when that holds).
    public var keepsBlurs = false
    /// False: a blur is never made while drawing, only its kept result used (a frame drawn in strips
    /// on several threads makes every blur it needs first). True by default.
    public var makesBlurs = true
    private var keptBlurs: [DisplayItem: [Float]] = [:]
    /// Keep the composite of a list's leading whole-canvas items (a window's backdrop: the
    /// background, a cover image, a dim) and copy it into damaged regions instead of drawing
    /// those items again, while they stay the same (a scroll over the cover redraws only what
    /// is on it). Every region must be cleared to this colour before `draw(_:in:)`, as
    /// `ViewTree` does; nil (the default) keeps nothing.
    public var backdropBackground: Color? {
        didSet { if backdropBackground != oldValue { backdropItems = []; backdropPixels = [] } }
    }
    private var backdropItems: [DisplayItem] = []
    private var backdropPixels: [Float] = []
    /// The leading whole-canvas items of the last frame, kept once a second frame has the same.
    private var backdropSeen: [DisplayItem] = []
    private var blurScratch = BlurScratch()
    private var imageColumns = ImageColumns()
    /// Keep flattened paths and clip paths between `draw(_:in:)` calls until `forgetMasks()`, by item
    /// index and by clip paths, so a frame drawn a strip at a time flattens each shape once and
    /// rasterises only the strip's rows of it. Clip coverage is kept while `stored` stays.
    /// Only for drawing one list (its item indices name the shapes); the same pixels either way.
    public var cachesMasks = false
    private var pathContours: [Int: [[Point]]] = [:]
    private var clipContours: [[Path]: [[[Point]]]] = [:]
    private var clipMasks: [[Path]: CoverageMask] = [:]
    /// Where `copy` adds fine noise (the frame's glass, set by `ditherGlass(of:)`; none by default).
    public private(set) var ditherRects: [PixelRect] = []
    /// Drawing is limited to this pixel rectangle.
    public private(set) var clip: PixelRect
    /// Added to every position drawn, in points (a scroll view moves its content this way).
    public private(set) var origin: Point = .zero

    public init(width: Int, height: Int, scale: Double = 1, background: Color = .clear) {
        self.width = width; self.height = height; self.scale = scale
        clip = PixelRect(x: 0, y: 0, width: width, height: height)
        stored = clip
        let a = Float(background.opacity)
        let px = SIMD4<Float>(Float(background.red) * a, Float(background.green) * a, Float(background.blue) * a, a)
        let count = width * height
        // Written once, four lanes per pixel (a window-sized canvas is made on every resize).
        pixels = [Float](unsafeUninitializedCapacity: count * 4) { buf, initialized in
            let raw = UnsafeMutableRawPointer(buf.baseAddress!)
            var i = 0
            while i < count { raw.storeBytes(of: px, toByteOffset: i &* 16, as: SIMD4<Float>.self); i &+= 1 }
            initialized = count * 4
        }
    }

    /// Resizes and clears the canvas in place, reusing `pixels` capacity when it already fits
    /// (avoids 60+ MB kernel page faults on every live-resize frame). When `list` is drawn next
    /// and starts with an opaque rectangle over every pixel, the clear is skipped: nothing of it would show.
    public mutating func reset(width: Int, height: Int, scale: Double = 1, background: Color = .clear, for list: DisplayList? = nil) {
        self.width = width; self.height = height; self.scale = scale
        clip = PixelRect(x: 0, y: 0, width: width, height: height)
        stored = clip
        origin = .zero
        keptBlurs.removeAll(keepingCapacity: true)
        backdropItems.removeAll(keepingCapacity: true)
        backdropPixels.removeAll(keepingCapacity: true)
        backdropSeen.removeAll(keepingCapacity: true)
        let count = max(0, width * height)
        let needed = count * 4
        if needed < pixels.count {
            pixels.removeLast(pixels.count - needed)
        } else if needed > pixels.count {
            // The old pixels are drawn over, so let them go first rather than copy them into the
            // larger buffer (two full canvases alive at once).
            if needed > pixels.capacity { pixels = []; pixels.reserveCapacity(needed + needed / 8) }
            pixels.append(contentsOf: repeatElement(0, count: needed - pixels.count))
        }
        if let list, startsOpaque(list) { return }
        let a = Float(background.opacity)
        let px = SIMD4<Float>(Float(background.red) * a, Float(background.green) * a, Float(background.blue) * a, a)
        pixels.withUnsafeMutableBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            let raw = UnsafeMutableRawPointer(base)
            var i = 0
            while i < count { raw.storeBytes(of: px, toByteOffset: i &* 16, as: SIMD4<Float>.self); i &+= 1 }
        }
    }

    /// Keeps only the pixels of `rect` (clamped to the canvas), cleared to `background`, and limits
    /// drawing to it; the canvas keeps its size, scale and coordinates. Drawing a frame a strip of
    /// rows at a time this way needs no whole-window float buffer, and since a region drawn alone
    /// matches the whole image there, the strips together are the image. Kept blurs stay.
    public mutating func store(only rect: PixelRect, background: Color) {
        let r = rect.clamped(to: PixelRect(x: 0, y: 0, width: width, height: height))
        stored = r
        clip = r
        origin = .zero
        let needed = max(0, r.width * r.height) * 4
        if needed < pixels.count {
            pixels.removeLast(pixels.count - needed)
        } else if needed > pixels.count {
            if needed > pixels.capacity { pixels = []; pixels.reserveCapacity(needed) }
            pixels.append(contentsOf: repeatElement(0, count: needed - pixels.count))
        }
        clear(r, to: background)
    }

    /// Gives the canvas a new size and scale without storing any pixels (`store(only:background:)`
    /// picks what to store). Kept blurs go when the size or scale changes.
    public mutating func resize(width: Int, height: Int, scale: Double) {
        if width != self.width || height != self.height || scale != self.scale {
            keptBlurs.removeAll()
            ditherRects.removeAll()
        }
        self.width = width; self.height = height; self.scale = scale
        stored = PixelRect(x: 0, y: 0, width: 0, height: 0)
        clip = stored
        pixels.removeAll(keepingCapacity: true)
    }

    /// Whether a blur result is kept for `item`.
    public func keepsBlur(of item: DisplayItem) -> Bool { keptBlurs[item] != nil }

    /// Keeps `buffer` (from `backdropBlur(of:at:blurs:background:)`) as `item`'s blur.
    public mutating func keep(_ buffer: [Float], asBlurOf item: DisplayItem) { keptBlurs[item] = buffer }

    /// Uses `other`'s kept blurs (shared, not copied) until `dropBlurs()`.
    public mutating func adoptBlurs(from other: Canvas) { keptBlurs = other.keptBlurs }

    /// Forgets every kept blur.
    public mutating func dropBlurs() { keptBlurs = [:] }

    /// The blurred backdrop of item `index` of `list` (a backdrop blur) over its whole bounds, as
    /// `draw` would make and keep it: the items before it drawn alone over its bounds into this
    /// canvas (which then stores just those), then blurred. A strip-drawn frame needs this for a
    /// blur taller than its strip. `blurs` lends the kept blurs of earlier blurs; nil if none.
    public mutating func backdropBlur(of list: DisplayList, at index: Int, blurs: Canvas, background: Color) -> [Float]? {
        let item = list.items[index]
        guard case .backdropBlur(_, let radius) = item.operation else { return nil }
        resize(width: list.width, height: list.height, scale: list.scale)
        let canvasRect = PixelRect(x: 0, y: 0, width: width, height: height)
        let box = item.bounds.clamped(to: canvasRect)
        guard !box.isEmpty else { return nil }
        store(only: box, background: background)
        keepsBlurs = true
        keptBlurs = blurs.keptBlurs
        defer { keptBlurs = [:] }
        drawItems(list.items[..<index], region: box, canvasRect: canvasRect)
        clip = box; origin = .zero
        var buf: [Float] = []
        guard blurred(box, radius: radius, into: &buf) else { return nil }
        return buf
    }

    /// Drops the masks `cachesMasks` kept (call when the list drawn changes, and to free them).
    public mutating func forgetMasks() {
        pathContours.removeAll()
        clipContours.removeAll()
        clipMasks.removeAll()
    }

    /// The coverage of `path` drawn at the current origin and scale (item `index` of the list), in the clip's rows.
    private mutating func coverage(of path: Path, item index: Int) -> CoverageMask {
        let rows = clip.y..<(clip.y + max(0, clip.height))
        if cachesMasks, let c = pathContours[index] { return Rasterizer.rasterize(c, rows: rows) }
        let t = AffineTransform(a: scale, b: 0, c: 0, d: scale, tx: origin.x * scale, ty: origin.y * scale)
        let contours = path.applying(t).flattened(tolerance: 0.01)
        if cachesMasks { pathContours[index] = contours }
        return Rasterizer.rasterize(contours, rows: rows)
    }

    /// True when `pixels` holds the whole canvas.
    private var storesAll: Bool { stored.x == 0 && stored.y == 0 && stored.width == width && stored.height == height }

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
        let w = stored.width, sx = stored.x, sy = stored.y
        // Where a run of whole pixels ends: the first pixel whose right edge passes x1
        // (as stepping one pixel at a time while `x + 1 <= x1` would find), at most ix1.
        let fx1 = x1.rounded(.down)
        let runLimit = fx1 >= Double(ix1) ? ix1 : Int(fx1)
        pixels.withUnsafeMutableBufferPointer { buf in
            guard let p = buf.baseAddress else { return }
            var y = iy0
            while y < iy1 {
                let top = Double(y), bottom = Double(y + 1)
                let cy = (y1 < bottom ? y1 : bottom) - (top < y0 ? y0 : top)
                var x = ix0, i = ((y - sy) * w + ix0 - sx) * 4
                while x < ix1 {
                    let left = Double(x), right = Double(x + 1)
                    if left >= x0, right <= x1 {
                        // Whole pixels across: cx is exactly 1, so every pixel of the run
                        // gets the row's coverage; the same arithmetic, four lanes at a time.
                        let run = max(x + 1, runLimit)
                        let a = op * Float(1 * cy)
                        if a > 0 {
                            let raw = UnsafeMutableRawPointer(p + i)
                            let end = (run - x) * 16
                            let c = SIMD4<Float>(cr, cg, cb, 1) * a
                            if a == 1 {
                                var b = 0
                                while b < end { raw.storeBytes(of: c, toByteOffset: b, as: SIMD4<Float>.self); b += 16 }
                            } else {
                                let k = SIMD4<Float>(repeating: 1 - a)
                                var b = 0
                                // Four pixels at a time, then the rest.
                                let c4 = SIMD16<Float>(lowHalf: SIMD8(lowHalf: c, highHalf: c), highHalf: SIMD8(lowHalf: c, highHalf: c))
                                let k4 = SIMD16<Float>(repeating: 1 - a)
                                while b + 64 <= end {
                                    let d = raw.loadUnaligned(fromByteOffset: b, as: SIMD16<Float>.self)
                                    raw.storeBytes(of: c4 + d * k4, toByteOffset: b, as: SIMD16<Float>.self)
                                    b += 64
                                }
                                while b < end {
                                    let d = raw.loadUnaligned(fromByteOffset: b, as: SIMD4<Float>.self)
                                    raw.storeBytes(of: c + d * k, toByteOffset: b, as: SIMD4<Float>.self)
                                    b += 16
                                }
                            }
                        }
                        i += (run - x) * 4; x = run
                        continue
                    }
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
        let op = Float(color.opacity)
        let ink = SIMD4<Float>(Float(color.red), Float(color.green), Float(color.blue), 1)
        let w = stored.width, sx = stored.x, sy = stored.y
        m.coverage.withUnsafeBufferPointer { cov in
            pixels.withUnsafeMutableBufferPointer { buf in
                guard let base = buf.baseAddress, let mc = cov.baseAddress else { return }
                let p = UnsafeMutableRawPointer(base)
                var y = y0
                while y < y1 {
                    let row = (y - m.top) * m.width - m.left
                    var x = x0, i = ((y - sy) * w + x0 - sx) * 16
                    while x < x1 {
                        let a = op * mc[row + x]
                        if a > 0 {
                            let under = p.loadUnaligned(fromByteOffset: i, as: SIMD4<Float>.self)
                            p.storeBytes(of: ink * a + under * (1 - a), toByteOffset: i, as: SIMD4<Float>.self)
                        }
                        x += 1; i += 16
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
        let op = Float(min(max(opacity, 0), 1))
        let bilinear = filter == .bilinear
        // What depends only on the column (coverage, source columns, weight) is worked out
        // once per draw instead of once per pixel; the arithmetic per pixel is unchanged.
        var cols = ImageColumns()
        swap(&cols, &imageColumns)
        cols.cx.removeAll(keepingCapacity: true); cols.tx.removeAll(keepingCapacity: true)
        cols.sx0.removeAll(keepingCapacity: true); cols.sx1.removeAll(keepingCapacity: true)
        for x in ix0..<ix1 {
            cols.cx.append(min(Double(x + 1), x1) - max(Double(x), x0))
            let u = (Double(x) + 0.5 - x0) / dw * Double(sw)
            if bilinear {
                let fx = u - 0.5
                let xA = Int(fx.rounded(.down))
                cols.tx.append(Float(fx - Double(xA)))
                cols.sx0.append(min(max(xA, 0), sw - 1)); cols.sx1.append(min(max(xA + 1, 0), sw - 1))
            } else {
                cols.tx.append(0)
                let sx = min(max(Int(u.rounded(.down)), 0), sw - 1)
                cols.sx0.append(sx); cols.sx1.append(sx)
            }
        }
        let w = stored.width, stX = stored.x, stY = stored.y
        // A small image drawn over many pixels (a blurred backdrop scaled to the window):
        // convert its texels to premultiplied floats once and work on four lanes at a time.
        if bilinear, sw * sh * 4 <= (ix1 - ix0) * (iy1 - iy0) {
            let lut = Self.unitBytes
            cols.texels.removeAll(keepingCapacity: true)
            let px = image.bitmap.pixels
            for o in stride(from: 0, to: sw * sh * 4, by: 4) {
                cols.texels.append(SIMD4(lut[Int(px[o])], lut[Int(px[o + 1])], lut[Int(px[o + 2])], 1) * lut[Int(px[o + 3])])
            }
            pixels.withUnsafeMutableBytes { dstBuf in
            cols.texels.withUnsafeBufferPointer { texBuf in
            cols.cx.withUnsafeBufferPointer { cxs in
            cols.tx.withUnsafeBufferPointer { txs in
            cols.sx0.withUnsafeBufferPointer { sx0s in
            cols.sx1.withUnsafeBufferPointer { sx1s in
                let dst = dstBuf.baseAddress!, tex = texBuf.baseAddress!
                for y in iy0..<iy1 {
                    let cy = min(Double(y + 1), y1) - max(Double(y), y0)
                    let v = (Double(y) + 0.5 - y0) / dh * Double(sh)
                    let fy = v - 0.5
                    let yA = Int(fy.rounded(.down))
                    let ty = Float(fy - Double(yA))
                    let row0 = tex + min(max(yA, 0), sh - 1) * sw, row1 = tex + min(max(yA + 1, 0), sh - 1) * sw
                    var i = ((y - stY) * w + ix0 - stX) * 16
                    // Neighbouring pixels share their four texels: loaded again only when the column moves on.
                    var at0 = -1, at1 = -1
                    var t00 = SIMD4<Float>.zero, t10 = t00, t01 = t00, t11 = t00
                    for c in 0..<(ix1 - ix0) {
                        defer { i &+= 16 }
                        let cov = Float(cxs[c] * cy) * op
                        guard cov > 0 else { continue }
                        let tx = txs[c], sx0 = sx0s[c], sx1 = sx1s[c]
                        if sx0 != at0 || sx1 != at1 {
                            at0 = sx0; at1 = sx1
                            t00 = row0[sx0]; t10 = row0[sx1]; t01 = row1[sx0]; t11 = row1[sx1]
                        }
                        let w00 = (1 - tx) * (1 - ty), w10 = tx * (1 - ty), w01 = (1 - tx) * ty, w11 = tx * ty
                        let s = t00 * w00 + t10 * w10 + t01 * w01 + t11 * w11
                        // Whole pixels blend without looking at the alpha: interpolated weights add up
                        // to 1 or just under it at random, so a branch on that is mispredicted. An alpha
                        // of 1 gives s + d * 0 and an alpha of 0 gives 0 + d * 1, both exact.
                        if cov == 1 {
                            let d = dst.loadUnaligned(fromByteOffset: i, as: SIMD4<Float>.self)
                            dst.storeBytes(of: s + d * (1 - s[3]), toByteOffset: i, as: SIMD4<Float>.self)
                            continue
                        }
                        let pa = s[3] * cov
                        guard pa > 0 else { continue }
                        let d = dst.loadUnaligned(fromByteOffset: i, as: SIMD4<Float>.self)
                        dst.storeBytes(of: s * cov + d * (1 - pa), toByteOffset: i, as: SIMD4<Float>.self)
                    }
                }
            } } } } } }
            swap(&cols, &imageColumns)
            return
        }
        image.bitmap.pixels.withUnsafeBufferPointer { srcBuf in
        pixels.withUnsafeMutableBufferPointer { dstBuf in
        cols.cx.withUnsafeBufferPointer { cxs in
        cols.tx.withUnsafeBufferPointer { txs in
        cols.sx0.withUnsafeBufferPointer { sx0s in
        cols.sx1.withUnsafeBufferPointer { sx1s in
            let src = srcBuf.baseAddress!, dst = dstBuf.baseAddress!
            let lut = Self.unitBytes
            @inline(__always) func premulSample(_ o: Int) -> (Float, Float, Float, Float) {
                let a = lut[Int(src[o + 3])]
                return (lut[Int(src[o])] * a, lut[Int(src[o + 1])] * a, lut[Int(src[o + 2])] * a, a)
            }
            for y in iy0..<iy1 {
                let cy = min(Double(y + 1), y1) - max(Double(y), y0)
                let v = (Double(y) + 0.5 - y0) / dh * Double(sh)
                let ty: Float, row0: Int, row1: Int
                if bilinear {
                    let fy = v - 0.5
                    let yA = Int(fy.rounded(.down))
                    ty = Float(fy - Double(yA))
                    row0 = min(max(yA, 0), sh - 1) * sw; row1 = min(max(yA + 1, 0), sh - 1) * sw
                } else {
                    ty = 0
                    row0 = min(max(Int(v.rounded(.down)), 0), sh - 1) * sw; row1 = row0
                }
                var i = ((y - stY) * w + ix0 - stX) * 4
                for c in 0..<(ix1 - ix0) {
                    defer { i &+= 4 }
                    let cov = Float(cxs[c] * cy) * op
                    guard cov > 0 else { continue }
                    let r, g, b, a: Float
                    if bilinear {
                        let tx = txs[c], sx0 = sx0s[c], sx1 = sx1s[c]
                        let p00 = premulSample((row0 + sx0) * 4), p10 = premulSample((row0 + sx1) * 4)
                        let p01 = premulSample((row1 + sx0) * 4), p11 = premulSample((row1 + sx1) * 4)
                        let w00 = (1 - tx) * (1 - ty), w10 = tx * (1 - ty), w01 = (1 - tx) * ty, w11 = tx * ty
                        r = p00.0 * w00 + p10.0 * w10 + p01.0 * w01 + p11.0 * w11
                        g = p00.1 * w00 + p10.1 * w10 + p01.1 * w01 + p11.1 * w11
                        b = p00.2 * w00 + p10.2 * w10 + p01.2 * w01 + p11.2 * w11
                        a = p00.3 * w00 + p10.3 * w10 + p01.3 * w01 + p11.3 * w11
                    } else {
                        (r, g, b, a) = premulSample((row0 + sx0s[c]) * 4)
                    }
                    // `blendPremultiplied`, over the pointer.
                    let pa = a * cov
                    guard pa > 0 else { continue }
                    let k = 1 - pa
                    dst[i] = r * cov + dst[i] * k
                    dst[i + 1] = g * cov + dst[i + 1] * k
                    dst[i + 2] = b * cov + dst[i + 2] * k
                    dst[i + 3] = pa + dst[i + 3] * k
                }
            }
        } } } } } }
        swap(&cols, &imageColumns)
    }

    /// `Float(v) * (1 / 255)` for every byte: the same values the image paths compute.
    static let unitBytes: [Float] = { let inv255: Float = 1 / 255; return (0..<256).map { Float($0) * inv255 } }()

    /// Blurs the canvas pixels already drawn inside `rect` (points, clamped to
    /// the current clip) using a 3-pass separable box approximation to a
    /// Gaussian of standard deviation `radius` points (dark glass backdrop).
    /// Large radii are blurred at reduced resolution (`blurDownscale(sigma:)`).
    public mutating func backdropBlur(_ rect: Rect, radius: Double) {
        guard radius > 0, !rect.isEmpty else { return }
        let box = PixelRect.covering(rect, origin: origin, scale: scale).clamped(to: clip)
        guard !box.isEmpty else { return }
        var out: [Float] = []
        swap(&out, &blurScratch.out)
        if blurred(box, radius: radius, into: &out) { write(out, of: box, in: box) }
        swap(&out, &blurScratch.out)
    }

    /// Blurs the pixels of `box` into `out` (resized to `box` only when its size
    /// changes); false when the radius rounds to nothing. Allocation-free once
    /// the buffers have their size.
    private mutating func blurred(_ box: PixelRect, radius: Double, into out: inout [Float]) -> Bool {
        let sigma = radius * scale
        let f = Self.blurDownscale(sigma: sigma, width: box.width, height: box.height)
        var s = BlurScratch()
        swap(&s, &blurScratch)
        let w = stored.width
        let done = pixels.withUnsafeBufferPointer { p in
            Self.blur(p.baseAddress! + ((box.y - stored.y) * w + box.x - stored.x) * 4, rowStride: w * 4, width: box.width, height: box.height,
                      sigma: sigma, downscale: f, scratch: &s, into: &out)
        }
        swap(&s, &blurScratch)
        return done
    }

    /// The factor a blur of standard deviation `sigma` pixels over a `width` x `height`
    /// box is computed at: 1 (full resolution) below 16 pixels, else about
    /// `sigma / 8`, so the reduced blur keeps a deviation of 8 or more pixels and
    /// matches the full-resolution one to rounding (`render.blur-downscale`
    /// measures it). The box keeps at least 8 pixels across at the reduced size.
    public static func blurDownscale(sigma: Double, width: Int, height: Int) -> Int {
        let f = Int(sigma / blurLowSigma)
        return max(1, min(f, min(width, height) / 8))
    }
    static let blurLowSigma = 8.0

    /// `pixels` (premultiplied RGBA, `width` x `height`) blurred as `backdropBlur`
    /// does, at the given reduced resolution (1 = full). For checks and tools
    /// comparing factors; the canvas picks one with `blurDownscale`.
    public static func blurred(_ pixels: [Float], width: Int, height: Int, sigma: Double, downscale: Int) -> [Float] {
        var s = BlurScratch(), out: [Float] = []
        let done = pixels.withUnsafeBufferPointer { p in
            blur(p.baseAddress!, rowStride: width * 4, width: width, height: height, sigma: sigma,
                 downscale: downscale, scratch: &s, into: &out)
        }
        return done ? out : pixels
    }

    /// Blurs `bw` x `bh` pixels read from `src` (rows `rowStride` floats apart) into `out`.
    /// At `downscale` f > 1 the same passes run on f x f cell averages (`reducedBlur`).
    private static func blur(_ src: UnsafePointer<Float>, rowStride: Int, width bw: Int, height bh: Int, sigma: Double,
                             downscale f: Int, scratch s: inout BlurScratch, into out: inout [Float]) -> Bool {
        let n = bw * bh * 4
        let radii = gaussBoxRadii(sigma: sigma)
        guard radii.0 > 0 || radii.1 > 0 || radii.2 > 0 else { return false }
        if out.count != n { out = [Float](repeating: 0, count: n) }
        if f > 1 {
            reducedBlur(src, rowStride: rowStride, width: bw, height: bh, radii: radii, f: f, scratch: &s, into: &out)
            return true
        }
        if s.b.count < n { s.b = [Float](repeating: 0, count: n) }
        out.withUnsafeMutableBufferPointer { d in
            for y in 0..<bh { (d.baseAddress! + y * bw * 4).update(from: src + y * rowStride, count: bw * 4) }
        }
        boxBlur3(&out, w: bw, h: bh, radii: radii, scratch: &s)
        return true
    }

    /// The three clamped box passes at 1/f resolution. Per axis (the passes are separable and
    /// commute): f-pixel cell averages; each pass a box of fractional width in cells with the
    /// variance of its full-resolution box (the last less the averaging's, so the result holds
    /// values at cell centres); one cell past each end holding what that pass's clamp repeats,
    /// the full-resolution edge value, summed exactly from the edge pixels (`edgeWeights`);
    /// then linear interpolation between cell centres, the end cells included.
    private static func reducedBlur(_ src: UnsafePointer<Float>, rowStride: Int, width bw: Int, height bh: Int,
                                    radii: (Int, Int, Int), f: Int, scratch s: inout BlurScratch, into out: inout [Float]) {
        let lw = (bw + f - 1) / f, lh = (bh + f - 1) / f
        let cw = lw + 2, ch = lh + 2, rowF = bw * 4, lrow = cw * 4
        let rows = lh + 6, lanes = rows * 4   // cell rows, then the six edge rows
        let lenX = min(bw, radii.0 + radii.1 + 1), lenY = min(bh, radii.0 + radii.1 + 1)
        let ff = Double(f * f)
        func pass(_ r: Int, less: Double = 0) -> CellBox {
            cellBox(variance: max(0, (Double((2 * r + 1) * (2 * r + 1)) - 1) / 12 - less) / ff)
        }
        let boxes = (pass(radii.0), pass(radii.1), pass(radii.2, less: (ff - 1) / 12))
        // Work buffer: edge weights; 4 edge rows + lh rows of row sums at full width (later the
        // rows interpolated across); cells column-major for the horizontal passes (two) and their
        // edge values; cells row-major (ch rows + 6 edge rows) and ch rows for the vertical passes.
        let oWY = 2 * lenX + 1, oZ = oWY + 2 * lenY + 1, oT = oZ + (4 + lh) * rowF, oE = oT + 2 * cw * lanes
        let oLow = oE + 6 * lanes, oV = oLow + (ch + 6) * lrow, oAcc = oV + ch * lrow
        let oTX = oAcc + max(lanes, lrow), total = oTX + bw
        if s.work.count < total { s.work = [Float](repeating: 0, count: total) }
        if s.ix.count < bw { s.ix = [Int](repeating: 0, count: bw) }
        s.work.withUnsafeMutableBufferPointer { wb in
            s.ix.withUnsafeMutableBufferPointer { ib in
                out.withUnsafeMutableBufferPointer { ob in
                    let w = wb.baseAddress!, ix = ib.baseAddress!, o = ob.baseAddress!
                    let wx = w, wy = w + oWY, z = w + oZ, e = w + oE, low = w + oLow, acc = w + oAcc, tx = w + oTX
                    edgeWeights(n: bw, radii: radii, len: lenX, into: wx)
                    edgeWeights(n: bh, radii: radii, len: lenY, into: wy)
                    // Rows summed per cell (the last cell repeats the last row), and z rows 0-3: the
                    // rows the second and third vertical passes repeat past the top and the bottom.
                    z.update(repeating: 0, count: 4 * rowF)
                    var y = 0
                    while y < lh * f {
                        let r = src + min(y, bh - 1) * rowStride, zr = z + (4 + y / f) * rowF
                        if y % f == 0 { zr.update(from: r, count: rowF) } else { add(r, to: zr, rowF) }
                        if y < bh, y < lenY { weigh(r, wy[y], wy[lenY + y], z, z + rowF, rowF) }
                        if y < bh, bh - 1 - y < lenY { weigh(r, wy[bh - 1 - y], wy[lenY + bh - 1 - y], z + 2 * rowF, z + 3 * rowF, rowF) }
                        y += 1
                    }
                    // Each row's cells, column-major (cell c of row i at (c * rows + i) * 4), and its
                    // edge values: e holds left values of the three passes, then right ones.
                    var cur = w + oT, other = cur + cw * lanes
                    for i in 0..<rows {
                        let row: UnsafePointer<Float>, scale: Float
                        switch i - lh {
                        case 0: row = src; scale = 1
                        case 1, 2: row = UnsafePointer(z + (i - lh - 1) * rowF); scale = 1
                        case 3: row = src + (bh - 1) * rowStride; scale = 1
                        case 4, 5: row = UnsafePointer(z + (i - lh - 2) * rowF); scale = 1
                        default: row = UnsafePointer(z + (4 + i) * rowF); scale = 1 / Float(f)
                        }
                        let cellScale = scale / Float(f), end = row + rowF
                        var c = 1, p = row
                        while c <= lw {
                            var c0: Float = 0, c1: Float = 0, c2: Float = 0, c3: Float = 0
                            var k = 0
                            while k < f {
                                c0 += p[0]; c1 += p[1]; c2 += p[2]; c3 += p[3]
                                if p + 4 < end { p += 4 }
                                k += 1
                            }
                            let q = cur + (c * rows + i) * 4
                            q[0] = c0 * cellScale; q[1] = c1 * cellScale; q[2] = c2 * cellScale; q[3] = c3 * cellScale
                            c += 1
                        }
                        for side in 0..<2 {
                            let first = side == 0 ? row : end - 4, step = side == 0 ? 4 : -4
                            for k in 0..<3 {
                                let q = e + (side * 3 + k) * lanes + i * 4
                                if k == 0 {
                                    q[0] = first[0] * scale; q[1] = first[1] * scale; q[2] = first[2] * scale; q[3] = first[3] * scale
                                    continue
                                }
                                let wt = wx + (k - 1) * lenX
                                var c0: Float = 0, c1: Float = 0, c2: Float = 0, c3: Float = 0
                                var t = 0, v = first
                                while t < lenX {
                                    let a = wt[t]
                                    c0 += v[0] * a; c1 += v[1] * a; c2 += v[2] * a; c3 += v[3] * a
                                    v += step; t += 1
                                }
                                q[0] = c0 * scale; q[1] = c1 * scale; q[2] = c2 * scale; q[3] = c3 * scale
                            }
                        }
                    }
                    // Horizontal passes, all rows at once, the end cells set to each pass's edge values.
                    for k in 0..<3 {
                        cur.update(from: e + k * lanes, count: lanes)
                        (cur + (cw - 1) * lanes).update(from: e + (3 + k) * lanes, count: lanes)
                        boxCells(cur, other, cells: cw, lanes: lanes, k == 0 ? boxes.0 : k == 1 ? boxes.1 : boxes.2, acc: acc)
                        swap(&cur, &other)
                    }
                    // Back to row-major: cell rows 1...lh, then the edge rows.
                    for c in 0..<cw {
                        for i in 0..<rows {
                            let q = cur + (c * rows + i) * 4, d = low + (i < lh ? i + 1 : ch + i - lh) * lrow + c * 4
                            d[0] = q[0]; d[1] = q[1]; d[2] = q[2]; d[3] = q[3]
                        }
                    }
                    // Vertical passes, the end rows set to each pass's edge rows.
                    let edges = low + ch * lrow
                    cur = low; other = w + oV
                    for k in 0..<3 {
                        cur.update(from: edges + k * lrow, count: lrow)
                        (cur + (ch - 1) * lrow).update(from: edges + (3 + k) * lrow, count: lrow)
                        boxCells(cur, other, cells: ch, lanes: lrow, k == 0 ? boxes.0 : k == 1 ? boxes.1 : boxes.2, acc: acc)
                        swap(&cur, &other)
                    }
                    // Linear interpolation: pixel x lies at cell (x + 0.5) / f - 0.5, plus the end cell.
                    // Every row of cells across first (into z), then each output row between two.
                    let invF = 1 / Double(f)
                    for x in 0..<bw {
                        let u = (Double(x) + 0.5) * invF + 0.5, i0 = Int(u)
                        ix[x] = i0 * 4; tx[x] = Float(u - Double(i0))
                    }
                    for j in 0..<ch {
                        let r = cur + j * lrow
                        var d = z + j * rowF, x = 0
                        while x < bw {
                            let p = r + ix[x], t = tx[x]
                            d[0] = p[0] + (p[4] - p[0]) * t; d[1] = p[1] + (p[5] - p[1]) * t
                            d[2] = p[2] + (p[6] - p[2]) * t; d[3] = p[3] + (p[7] - p[3]) * t
                            d += 4; x += 1
                        }
                    }
                    y = 0
                    while y < bh {
                        let v = (Double(y) + 0.5) * invF + 0.5, j0 = Int(v), b = Float(v - Double(j0)), a = 1 - b
                        let r0 = z + j0 * rowF, r1 = r0 + rowF, d = o + y * rowF
                        var k = 0
                        while k < rowF {
                            d[k] = r0[k] * a + r1[k] * b; d[k + 1] = r0[k + 1] * a + r1[k + 1] * b
                            d[k + 2] = r0[k + 2] * a + r1[k + 2] * b; d[k + 3] = r0[k + 3] * a + r1[k + 3] * b
                            k += 4
                        }
                        y += 1
                    }
                }
            }
        }
    }

    /// Adds `count` floats of `row` to `d`.
    private static func add(_ row: UnsafePointer<Float>, to d: UnsafeMutablePointer<Float>, _ count: Int) {
        var k = 0
        while k < count { d[k] += row[k]; d[k + 1] += row[k + 1]; d[k + 2] += row[k + 2]; d[k + 3] += row[k + 3]; k += 4 }
    }

    /// Adds `row` (`count` floats) times `a` to `da` and times `b` to `db`.
    private static func weigh(_ row: UnsafePointer<Float>, _ a: Float, _ b: Float,
                              _ da: UnsafeMutablePointer<Float>, _ db: UnsafeMutablePointer<Float>, _ count: Int) {
        var k = 0
        while k < count { let v = row[k]; da[k] += v * a; db[k] += v * b; k += 1 }
    }

    /// Weights over the first `len` pixels of a line of `n` (into `w`: `len` for the second pass,
    /// `len` for the third, one spare) whose sums are the values the second and third clamped
    /// passes repeat past its start: the first and second passes' outputs at pixel 0.
    private static func edgeWeights(n: Int, radii r: (Int, Int, Int), len: Int, into w: UnsafeMutablePointer<Float>) {
        w.update(repeating: 0, count: 2 * len + 1)
        let inv0 = 1 / Float(2 * r.0 + 1), inv1 = 1 / Float(2 * r.1 + 1)
        for d in -r.0...r.0 { w[min(max(d, 0), n - 1)] += inv0 }
        // The third: inv1 times the first pass's outputs at pixels -r.1...r.1 clamped, each a box
        // of r.0 around it clamped; added as a difference array, then summed.
        let d3 = w + len
        for j in -r.1...r.1 {
            let i = min(max(j, 0), n - 1), lo = i - r.0, hi = i + r.0
            if lo < 0 { d3[0] += Float(-lo); d3[1] -= Float(-lo) }
            if hi > n - 1 { d3[n - 1] += Float(hi - n + 1); d3[n] -= Float(hi - n + 1) }
            d3[max(lo, 0)] += 1; d3[min(hi, n - 1) + 1] -= 1
        }
        var run: Float = 0
        for t in 0..<len { run += d3[t]; d3[t] = run * inv0 * inv1 }
    }

    /// A box of fractional width over cells: weight 1 within `m` cells, `beta` at m + 1, times `inv`.
    private struct CellBox { var m: Int, beta: Float, inv: Float }

    /// The fractional box whose variance is `v` (cells squared).
    private static func cellBox(variance v: Double) -> CellBox {
        var m = 0
        while Double((m + 1) * (m + 2)) / 3 <= v { m += 1 }
        let mm = Double(m)
        let b = (v * (2 * mm + 1) - mm * (mm + 1) * (2 * mm + 1) / 3) / (2 * (mm + 1) * (mm + 1) - 2 * v)
        return CellBox(m: m, beta: Float(b), inv: Float(1 / (2 * mm + 1 + 2 * b)))
    }

    /// One box pass from `s` to `d` over `cells` cells of `lanes` floats each, reads clamped
    /// to the first and last cell.
    private static func boxCells(_ s: UnsafePointer<Float>, _ d: UnsafeMutablePointer<Float>, cells: Int, lanes: Int,
                                 _ p: CellBox, acc: UnsafeMutablePointer<Float>) {
        let last = cells - 1, beta = p.beta, inv = p.inv
        func cell(_ j: Int) -> UnsafePointer<Float> { s + min(max(j, 0), last) * lanes }
        acc.update(repeating: 0, count: lanes)
        for j in -p.m...p.m {
            let c = cell(j)
            var i = 0
            while i < lanes { acc[i] += c[i]; i += 1 }
        }
        for j in 0..<cells {
            let lo = cell(j - p.m - 1), hi = cell(j + p.m + 1), drop = cell(j - p.m), o = d + j * lanes
            var i = 0
            while i < lanes {
                o[i] = (acc[i] + beta * (lo[i] + hi[i])) * inv
                acc[i] += hi[i] - drop[i]
                i += 1
            }
        }
    }

    /// The three box passes (horizontal then vertical each) over `buf`, using `scratch` as the other buffer.
    private static func boxBlur3(_ buf: inout [Float], w: Int, h: Int, radii: (Int, Int, Int), scratch s: inout BlurScratch) {
        var b: [Float] = [], acc: [Float] = []
        swap(&b, &s.b); swap(&acc, &s.acc)
        boxBlur3(&buf, w: w, h: h, radii: radii, scratch: &b, acc: &acc)
        swap(&b, &s.b); swap(&acc, &s.acc)
    }

    private static func boxBlur3(_ buf: inout [Float], w: Int, h: Int, radii: (Int, Int, Int), scratch b: inout [Float], acc: inout [Float]) {
        if acc.count < w * 4 { acc = [Float](repeating: 0, count: w * 4) }
        for k in 0..<3 {
            let r = k == 0 ? radii.0 : k == 1 ? radii.1 : radii.2
            guard r > 0 else { continue }
            boxBlurH(src: buf, dst: &b, w: w, h: h, r: r)
            boxBlurV(src: b, dst: &buf, w: w, h: h, r: r, acc: &acc)
        }
    }

    /// Copies the part `rect` of `buf` (a `box`-sized buffer) into the pixels.
    private mutating func write(_ buf: [Float], of box: PixelRect, in rect: PixelRect) {
        let w = stored.width, stX = stored.x, stY = stored.y
        buf.withUnsafeBufferPointer { src in
            pixels.withUnsafeMutableBufferPointer { dst in
                guard let s = src.baseAddress, let d = dst.baseAddress else { return }
                for y in rect.y..<(rect.y + rect.height) {
                    (d + ((y - stY) * w + rect.x - stX) * 4).update(from: s + ((y - box.y) * box.width + (rect.x - box.x)) * 4, count: rect.width * 4)
                }
            }
        }
    }

    /// The blurred backdrop of `item` over its whole bounds: blurred now when `region`
    /// covers them (and kept), else the kept result, else nil.
    private mutating func keptBlur(_ item: DisplayItem, radius: Double, region: PixelRect) -> [Float]? {
        guard keepsBlurs else { return nil }
        let box = item.bounds.clamped(to: PixelRect(x: 0, y: 0, width: width, height: height))
        if makesBlurs, region.contains(box) {
            var buf = keptBlurs.removeValue(forKey: item) ?? []
            guard blurred(box, radius: radius, into: &buf) else { return nil }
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

    private static func boxBlurV(src: [Float], dst: inout [Float], w: Int, h: Int, r: Int, acc: inout [Float]) {
        let inv = Float(1) / Float(2 * r + 1)
        let stride = w * 4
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
        guard storesAll, !r.isEmpty, dx != 0 || dy != 0, abs(dx) < r.width, abs(dy) < r.height else { return }
        let w = width, rowBytes = (r.width - abs(dx)) * 16, rows = r.height - abs(dy)
        let dstX = dx >= 0 ? r.x + dx : r.x, srcX = dx >= 0 ? r.x : r.x - dx
        let dstY = dy >= 0 ? r.y + dy : r.y, srcY = dy >= 0 ? r.y : r.y - dy
        assert(max(dstY, srcY) + rows <= height && max(dstX, srcX) * 16 + rowBytes <= w * 16, "scroll outside the canvas")
        // One memmove per row, as `Bitmap.scroll` (it was a bounds-checked copy of every float):
        // bottom-up when moving down so no source row is overwritten before it is read, and
        // `copyMemory` allows the overlap within a row when moving sideways.
        pixels.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress else { return }
            for k in 0..<rows {
                let row = dy > 0 ? rows - 1 - k : k
                (base + ((dstY + row) * w + dstX) * 16).copyMemory(from: base + ((srcY + row) * w + srcX) * 16, byteCount: rowBytes)
            }
        }
    }

    /// Draws the items of `list` that touch `region` (pixels; nil for the
    /// whole canvas), changing no pixel outside it. Pixels inside come out
    /// exactly as if the whole list were drawn.
    public mutating func draw(_ list: DisplayList, in region: PixelRect? = nil) {
        let canvasRect = PixelRect(x: 0, y: 0, width: width, height: height)
        let region = (region ?? canvasRect).clamped(to: canvasRect).clamped(to: stored)
        guard !region.isEmpty else { return }
        let savedClip = clip, savedOrigin = origin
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
        let kept = keptBackdropCount(list)
        if kept > 0 {
            copyBackdrop(into: region)
            first = max(first, kept)
        }
        // Whole-canvas layers (background, cover, veil) one band of rows at a time: each layer
        // finds the pixels of the one below still in the cache instead of in main memory.
        if first == 0, region.height > Self.backdropBand {
            let layers = bandedPrefix(list)
            if layers > 1 {
                var y = region.y
                while y < region.y + region.height {
                    let band = PixelRect(x: region.x, y: y, width: region.width, height: min(Self.backdropBand, region.y + region.height - y))
                    drawItems(list.items[..<layers], region: band, canvasRect: canvasRect)
                    y += Self.backdropBand
                }
                first = layers
            }
        }
        drawItems(list.items[first...], region: region, canvasRect: canvasRect)
        clip = savedClip; origin = savedOrigin
    }

    private mutating func drawItems(_ items: ArraySlice<DisplayItem>, region: PixelRect, canvasRect: PixelRect) {
        var cachedClipPaths: [Path] = []
        var cachedClipMask = CoverageMask.empty
        for k in items.indices {
            let item = items[k]
            guard item.bounds.intersects(region) else { continue }
            clip = item.clip.clamped(to: region)
            origin = item.origin
            if item.clipPaths.isEmpty {
                switch item.operation {
                case .rect(let r, let c): fill(r, c)
                case .path(let p, let c): composite(coverage(of: p, item: k), c)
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
                    if cachesMasks, let m = clipMasks[item.clipPaths] {
                        cachedClipMask = m
                    } else {
                        cachedClipMask = clipCoverageMask(for: item.clipPaths)
                        if cachesMasks { clipMasks[item.clipPaths] = cachedClipMask }
                    }
                }
                drawClipped(item, index: k, activeClip: clip, clipMask: cachedClipMask, region: region)
            }
        }
    }

    /// How many leading items of `list` cover the whole canvas plainly (no clip path, no blur).
    private func backdropPrefix(_ list: DisplayList) -> Int {
        let canvasRect = PixelRect(x: 0, y: 0, width: width, height: height)
        var n = 0
        for item in list.items {
            guard item.clipPaths.isEmpty, item.bounds.contains(canvasRect), item.clip.contains(canvasRect) else { break }
            if case .backdropBlur = item.operation { break }
            n += 1
        }
        return n
    }

    private static let backdropBand = 64

    /// How many of the leading whole-canvas items cost nothing extra when drawn band by band:
    /// rectangles, and images small enough that preparing their texels for each band is cheap.
    private func bandedPrefix(_ list: DisplayList) -> Int {
        var n = 0
        for item in list.items.prefix(backdropPrefix(list)) {
            switch item.operation {
            case .rect: n += 1
            case .image(let image, _, _, _) where image.width * image.height <= 128 * 128: n += 1
            default: return n
            }
        }
        return n
    }

    /// True when the first item of `list` sets every pixel of the canvas, whatever was there.
    private func startsOpaque(_ list: DisplayList) -> Bool {
        guard let item = list.items.first, case .rect(let r, let c) = item.operation, c.opacity == 1, item.clipPaths.isEmpty,
              item.clip.contains(PixelRect(x: 0, y: 0, width: width, height: height)) else { return false }
        let r0 = r.offsetBy(dx: item.origin.x, dy: item.origin.y)
        return r0.minX * scale <= 0 && r0.minY * scale <= 0 && r0.maxX * scale >= Double(width) && r0.maxY * scale >= Double(height)
    }

    /// The number of leading items of `list` the kept backdrop stands for (0: none kept for it).
    public func keptBackdropCount(_ list: DisplayList) -> Int {
        guard storesAll, backdropBackground != nil, !backdropItems.isEmpty, backdropPixels.count == pixels.count,
              list.items.count >= backdropItems.count,
              list.items[0..<backdropItems.count].elementsEqual(backdropItems),
              backdropPrefix(list) == backdropItems.count else { return 0 }
        return backdropItems.count
    }

    private mutating func copyBackdrop(into region: PixelRect) {
        let w = width
        backdropPixels.withUnsafeBufferPointer { src in
            pixels.withUnsafeMutableBufferPointer { dst in
                for y in region.y..<(region.y + region.height) {
                    let o = (y * w + region.x) * 4
                    (dst.baseAddress! + o).update(from: src.baseAddress! + o, count: region.width * 4)
                }
            }
        }
    }

    /// Call once per frame after drawing `list`: keeps its backdrop (see `backdropBackground`)
    /// when the frame before had the same one, so a backdrop that changes every frame
    /// (a resize, a crossfade) never pays for keeping it.
    public mutating func keepBackdrop(of list: DisplayList) {
        guard storesAll, let background = backdropBackground else { return }
        let n = backdropPrefix(list)
        let prefix = list.items[0..<n]
        guard n > 0, prefix.elementsEqual(backdropSeen) else {
            if !prefix.elementsEqual(backdropSeen) { backdropSeen = Array(prefix) }
            return
        }
        guard keptBackdropCount(list) != n else { return }
        // Draw the backdrop alone over the whole canvas, into its own buffer.
        let canvasRect = PixelRect(x: 0, y: 0, width: width, height: height)
        let savedClip = clip, savedOrigin = origin
        var frame: [Float] = []
        swap(&frame, &pixels)
        if backdropPixels.count != frame.count {
            // Reuse the buffer, or free it before making the new one, never both alive at once.
            backdropPixels.removeAll(keepingCapacity: backdropPixels.capacity >= frame.count)
            backdropPixels.append(contentsOf: repeatElement(0, count: frame.count))
        }
        swap(&pixels, &backdropPixels)
        clear(canvasRect, to: background)
        drawItems(prefix, region: canvasRect, canvasRect: canvasRect)
        swap(&pixels, &backdropPixels)
        swap(&frame, &pixels)
        clip = savedClip; origin = savedOrigin
        backdropItems = Array(prefix)
    }

    /// The combined coverage of `clipPaths` in the stored rows.
    private mutating func clipCoverageMask(for clipPaths: [Path]) -> CoverageMask {
        let contours = clipContours[clipPaths] ?? clipPaths.map { $0.flattened(tolerance: 0.01) }
        if cachesMasks { clipContours[clipPaths] = contours }
        return Self.clipCoverageMask(contours: contours, width: width, height: height, rows: stored.y..<(stored.y + stored.height))
    }

    /// The combined anti-aliased coverage of `clipPaths` (pixels, intersected) on a
    /// `width` x `height` target. GPU backends upload this same mask, so clipping matches.
    public static func clipCoverageMask(for clipPaths: [Path], width: Int, height: Int) -> CoverageMask {
        clipCoverageMask(contours: clipPaths.map { $0.flattened(tolerance: 0.01) }, width: width, height: height, rows: nil)
    }

    private static func clipCoverageMask(contours: [[[Point]]], width: Int, height: Int, rows: Range<Int>?) -> CoverageMask {
        guard let first = contours.first else { return .empty }
        var firstMask = Rasterizer.rasterize(first, rows: rows)
        guard firstMask.width > 0, firstMask.height > 0 else { return .empty }

        // Eliminate Float32 scanline accumulation residuals (~1e-7) so pixels
        // strictly outside or strictly inside a clip path have exact 0 or 1 coverage.
        let eps: Float = 1e-5
        if contours.count == 1 {
            for i in firstMask.coverage.indices {
                let v = firstMask.coverage[i]
                if v <= eps { firstMask.coverage[i] = 0 }
                else if v >= 1 - eps { firstMask.coverage[i] = 1 }
            }
            return firstMask
        }

        let canvasRect = PixelRect(x: 0, y: 0, width: width, height: height)
        var masks: [CoverageMask] = [firstMask]
        masks.reserveCapacity(contours.count)
        var rect = PixelRect(x: firstMask.left, y: firstMask.top, width: firstMask.width, height: firstMask.height)
            .clamped(to: canvasRect)
        guard !rect.isEmpty else { return .empty }

        for i in 1..<contours.count {
            let m = Rasterizer.rasterize(contours[i], rows: rows)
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

    private mutating func drawClipped(_ item: DisplayItem, index: Int, activeClip: PixelRect, clipMask: CoverageMask, region: PixelRect) {
        guard clipMask.width > 0, clipMask.height > 0 else { return }
        let maskRect = PixelRect(x: clipMask.left, y: clipMask.top, width: clipMask.width, height: clipMask.height)
        let effectiveClip = activeClip.clamped(to: maskRect)
        guard !effectiveClip.isEmpty else { return }

        switch item.operation {
        case .rect(let r, let c):
            fillClipped(r, c, clipMask: clipMask, clip: effectiveClip)
        case .path(let p, let c):
            compositeClipped(coverage(of: p, item: index), c, clipMask: clipMask, clip: effectiveClip)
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
        // `blend` inlined over pointers, as in `fill(_:_:)`: the same arithmetic without
        // per-pixel bounds and uniqueness checks (rounded panes draw through here).
        let op = Float(color.opacity), cr = Float(color.red), cg = Float(color.green), cb = Float(color.blue)
        let w = stored.width, stX = stored.x, stY = stored.y
        // Debug builds check the pointer loop's bounds: inside the canvas and the clip mask.
        assert(ix0 >= stX && iy0 >= stY && ix1 <= stX + w && iy1 <= stY + stored.height && ix0 >= clipMask.left && iy0 >= clipMask.top
               && ix1 <= clipMask.left + clipMask.width && iy1 <= clipMask.top + clipMask.height, "clipped fill outside its mask")
        clipMask.coverage.withUnsafeBufferPointer { cc in
            pixels.withUnsafeMutableBufferPointer { buf in
                guard let p = buf.baseAddress, let clipCoverage = cc.baseAddress else { return }
                for y in iy0..<iy1 {
                    let cy = min(Double(y + 1), y1) - max(Double(y), y0)
                    let maskRow = (y - clipMask.top) * clipMask.width - clipMask.left
                    for x in ix0..<ix1 {
                        let clipCov = clipCoverage[maskRow + x]
                        guard clipCov > 0 else { continue }
                        let cx = min(Double(x + 1), x1) - max(Double(x), x0)
                        let a = op * (Float(cx * cy) * clipCov)
                        guard a > 0 else { continue }
                        let k = 1 - a, q = p + ((y - stY) * w + x - stX) * 4
                        q[0] = cr * a + q[0] * k
                        q[1] = cg * a + q[1] * k
                        q[2] = cb * a + q[2] * k
                        q[3] = a + q[3] * k
                    }
                }
            }
        }
    }

    private mutating func compositeClipped(_ m: CoverageMask, _ color: Color, clipMask: CoverageMask, clip: PixelRect) {
        let y0 = max(m.top, clip.y), y1 = min(m.top + m.height, clip.y + clip.height)
        let x0 = max(m.left, clip.x), x1 = min(m.left + m.width, clip.x + clip.width)
        guard x0 < x1, y0 < y1 else { return }
        // `blend` inlined over pointers, as in `composite(_:_:)` (glyphs and paths inside rounded panes).
        let op = Float(color.opacity), cr = Float(color.red), cg = Float(color.green), cb = Float(color.blue)
        let w = stored.width, stX = stored.x, stY = stored.y
        assert(x0 >= stX && y0 >= stY && x1 <= stX + w && y1 <= stY + stored.height && x0 >= clipMask.left && y0 >= clipMask.top
               && x1 <= clipMask.left + clipMask.width && y1 <= clipMask.top + clipMask.height, "clipped mask outside its clip mask")
        m.coverage.withUnsafeBufferPointer { mc in
            clipMask.coverage.withUnsafeBufferPointer { cc in
                pixels.withUnsafeMutableBufferPointer { buf in
                    guard let p = buf.baseAddress, let shape = mc.baseAddress, let clipCoverage = cc.baseAddress else { return }
                    for y in y0..<y1 {
                        let row = (y - m.top) * m.width - m.left
                        let maskRow = (y - clipMask.top) * clipMask.width - clipMask.left
                        for x in x0..<x1 {
                            let c = shape[row + x] * clipCoverage[maskRow + x]
                            guard c > 0 else { continue }
                            let a = op * c
                            guard a > 0 else { continue }
                            let k = 1 - a, q = p + ((y - stY) * w + x - stX) * 4
                            q[0] = cr * a + q[0] * k
                            q[1] = cg * a + q[1] * k
                            q[2] = cb * a + q[2] * k
                            q[3] = a + q[3] * k
                        }
                    }
                }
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
        let inv255: Float = 1 / 255
        let op = Float(min(max(opacity, 0), 1))
        let w = stored.width, stX = stored.x, stY = stored.y
        assert(ix0 >= stX && iy0 >= stY && ix1 <= stX + w && iy1 <= stY + stored.height && ix0 >= clipMask.left && iy0 >= clipMask.top
               && ix1 <= clipMask.left + clipMask.width && iy1 <= clipMask.top + clipMask.height, "clipped image outside its mask")
        // Pointers and `blendPremultiplied` inlined, the same arithmetic (covers in rounded panes).
        image.bitmap.pixels.withUnsafeBufferPointer { sb in
            clipMask.coverage.withUnsafeBufferPointer { cc in
                pixels.withUnsafeMutableBufferPointer { buf in
                    guard let p = buf.baseAddress, let src = sb.baseAddress, let clipCoverage = cc.baseAddress else { return }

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
                            let clipCov = clipCoverage[maskRow + x]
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
                            let pa = a * cov
                            guard pa > 0 else { continue }
                            let k = 1 - pa, q = p + ((y - stY) * w + x - stX) * 4
                            q[0] = r * cov + q[0] * k
                            q[1] = g * cov + q[1] * k
                            q[2] = b * cov + q[2] * k
                            q[3] = pa + q[3] * k
                        }
                    }
                }
            }
        }
    }

    private mutating func backdropBlurClipped(_ rect: Rect, radius: Double, blurBounds: PixelRect,
                                              clipMask: CoverageMask, writeClip: PixelRect, kept: [Float]?) {
        guard radius > 0, !rect.isEmpty else { return }
        let canvasRect = PixelRect(x: 0, y: 0, width: width, height: height)
        // Blurred now (nothing kept), only what the canvas stores can be read.
        let blurBox = kept == nil ? blurBounds.clamped(to: canvasRect).clamped(to: stored) : blurBounds.clamped(to: canvasRect)
        guard !blurBox.isEmpty else { return }
        let writeBox = blurBox.clamped(to: writeClip)
        guard !writeBox.isEmpty else { return }
        var bufA: [Float] = []
        if let kept { bufA = kept } else { swap(&bufA, &blurScratch.out) }
        defer { if kept == nil { swap(&bufA, &blurScratch.out) } }
        guard kept != nil || blurred(blurBox, radius: radius, into: &bufA) else { return }
        let bw = blurBox.width, w = stored.width, stX = stored.x, stY = stored.y
        assert(writeBox.x >= blurBox.x && writeBox.y >= blurBox.y && writeBox.x + writeBox.width <= blurBox.x + bw
               && writeBox.y + writeBox.height <= blurBox.y + blurBox.height && bufA.count >= bw * blurBox.height * 4
               && writeBox.x >= clipMask.left && writeBox.y >= clipMask.top && writeBox.x + writeBox.width <= clipMask.left + clipMask.width
               && writeBox.y + writeBox.height <= clipMask.top + clipMask.height
               && stored.clamped(to: writeBox) == writeBox, "clipped blur outside its boxes")
        // Pointers, the same arithmetic: glass panes with rounded corners write every pixel here.
        bufA.withUnsafeBufferPointer { blurBuf in
            clipMask.coverage.withUnsafeBufferPointer { cc in
                pixels.withUnsafeMutableBufferPointer { buf in
                    guard let p = buf.baseAddress, let blurPixels = blurBuf.baseAddress, let clipCoverage = cc.baseAddress else { return }
                    for y in writeBox.y..<(writeBox.y + writeBox.height) {
                        let maskRow = (y - clipMask.top) * clipMask.width - clipMask.left
                        let blurRow = (y - blurBox.y) * bw
                        for x in writeBox.x..<(writeBox.x + writeBox.width) {
                            let clipCov = clipCoverage[maskRow + x]
                            guard clipCov > 0 else { continue }
                            let q = p + ((y - stY) * w + x - stX) * 4
                            let s = blurPixels + (blurRow + (x - blurBox.x)) * 4
                            if clipCov >= 1 {
                                q[0] = s[0]; q[1] = s[1]; q[2] = s[2]; q[3] = s[3]
                            } else {
                                let k = 1 - clipCov
                                q[0] = q[0] * k + s[0] * clipCov
                                q[1] = q[1] * k + s[1] * clipCov
                                q[2] = q[2] * k + s[2] * clipCov
                                q[3] = q[3] * k + s[3] * clipCov
                            }
                        }
                    }
                }
            }
        }
    }

    /// Sets every pixel of `region` to `color`, as a new canvas with that background.
    public mutating func clear(_ region: PixelRect, to color: Color) {
        let r = region.clamped(to: PixelRect(x: 0, y: 0, width: width, height: height)).clamped(to: stored)
        guard !r.isEmpty else { return }
        let a = Float(color.opacity)
        let px = a > 0 ? SIMD4<Float>(Float(color.red) * a, Float(color.green) * a, Float(color.blue) * a, a) : .zero
        let w = stored.width, stX = stored.x, stY = stored.y
        pixels.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress else { return }
            for y in r.y..<(r.y + r.height) {
                var i = ((y - stY) * w + r.x - stX) * 16
                let end = i + r.width * 16
                while i < end { (base + i).storeBytes(of: px, as: SIMD4<Float>.self); i += 16 }
            }
        }
    }

    /// Marks the pixels of `list`'s backdrop blurs (glass) for fine noise in `copy`. A blur's soft
    /// slopes span few 8-bit levels, so they show as bands; noise under half a level spreads each
    /// step into a fine grain instead. A pixel already on an 8-bit level is never changed, and the
    /// noise depends only on the pixel's place, so a region converted alone matches a whole frame.
    public mutating func ditherGlass(of list: DisplayList) {
        ditherRects.removeAll(keepingCapacity: true)
        let canvasRect = PixelRect(x: 0, y: 0, width: width, height: height)
        for item in list.items {
            guard case .backdropBlur = item.operation else { continue }
            let r = item.bounds.clamped(to: item.clip).clamped(to: canvasRect)
            if !r.isEmpty { ditherRects.append(r) }
        }
    }

    /// Interleaved gradient noise (Jimenez, 2014) at pixel (x, y), in levels: -0.48 ..< 0.48.
    /// Neighbouring values differ a lot (close to blue noise), it costs a few multiplies, and it is
    /// the same on every OS.
    @inline(__always) static func ditherNoise(_ x: Int, _ y: Int) -> Float {
        let f = 0.06711056 * Float(x) + 0.00583715 * Float(y)
        let g = 52.9829189 * (f - f.rounded(.down))
        return (g - g.rounded(.down) - 0.5) * 0.96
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
        guard out.width == width, out.height == height else { return }
        out.pixels.withUnsafeMutableBytes { dst in
            guard let base = dst.baseAddress else { return }
            copy(region, into: base)
        }
    }

    /// `copy(_:into:)` into the pixels of an RGBA8 image of the canvas's size at `base`. Each call
    /// writes only the rows and columns of `region`, so calls for regions that do not overlap can
    /// run at the same time (a frame's strips on several threads).
    public func copy(_ region: PixelRect, into base: UnsafeMutableRawPointer) {
        let r = region.clamped(to: stored)
        guard !r.isEmpty else { return }
        let w = stored.width, stX = stored.x, stY = stored.y, ow = width
        let o = base.assumingMemoryBound(to: UInt8.self)
        // Pointer loop: runs over every pixel; ranges and array subscripts are slow in debug builds.
        pixels.withUnsafeBufferPointer { src in
            do {
                guard let p = src.baseAddress else { return }
                for y in r.y..<(r.y + r.height) {
                    let n = r.width * 4
                    let src = p + ((y - stY) * w + r.x - stX) * 4, dst = o + (y * ow + r.x) * 4
                    // Opaque pixels (alpha exactly 1) need no division, and their alpha lane gives
                    // 1 * 255 + 0.5 -> 255: one flat loop over every value converts them (and vectorises).
                    var j = 0
                    while j < n { dst[j] = byte(src[j] * 255 + 0.5); j &+= 1 }
                    // Then the few pixels that are not opaque, with straight alpha; most rows have none.
                    let one = Float(1).bitPattern
                    var differs: UInt32 = 0, q = 3
                    while q < n { differs |= src[q].bitPattern ^ one; q &+= 4 }
                    if differs == 0 { continue }
                    var k = 3
                    while k < n {
                        let a = src[k]
                        if a != 1 {
                            let inv: Float = a > 0 ? 1 / a : 0
                            dst[k - 3] = byte(src[k - 3] * inv * 255 + 0.5)
                            dst[k - 2] = byte(src[k - 2] * inv * 255 + 0.5)
                            dst[k - 1] = byte(src[k - 1] * inv * 255 + 0.5)
                            dst[k] = byte(a * 255 + 0.5)
                        }
                        k &+= 4
                    }
                }
                // Glass again, with noise added to each colour before it is rounded (alpha as is).
                for g in ditherRects {
                    let d = g.clamped(to: r)
                    if d.isEmpty { continue }
                    for y in d.y..<(d.y + d.height) {
                        var i = ((y - stY) * w + d.x - stX) * 4, j = (y * ow + d.x) * 4
                        for x in d.x..<(d.x + d.width) {
                            let a = p[i + 3]
                            if a > 0 {
                                let n = Self.ditherNoise(x, y) + 0.5
                                let inv: Float = a == 1 ? 255 : 255 / a
                                o[j] = byte(p[i] * inv + n)
                                o[j + 1] = byte(p[i + 1] * inv + n)
                                o[j + 2] = byte(p[i + 2] * inv + n)
                            }
                            i &+= 4; j &+= 4
                        }
                    }
                }
            }
        }
    }

    /// `UInt8(min(max(v, 0), 255))` without the conversion's range check: adding 2^23 rounds to a
    /// whole number in the low mantissa bits, less one where that rounded up (same bytes, and it vectorises).
    @inline(__always) private func byte(_ v: Float) -> UInt8 {
        let c = min(max(v, 0), 255), t = c + 8_388_608
        return UInt8(truncatingIfNeeded: t.bitPattern &- (t - 8_388_608 > c ? 1 : 0))
    }
}

/// Per-column values an image draw reuses between calls (no allocation once sized).
struct ImageColumns {
    var cx: [Double] = [], tx: [Float] = [], sx0: [Int] = [], sx1: [Int] = []
    var texels: [SIMD4<Float>] = []
}

/// Buffers a blur reuses between calls, so blurring allocates only when a size changes.
struct BlurScratch {
    var out: [Float] = [], b: [Float] = [], acc: [Float] = [], work: [Float] = []
    var ix: [Int] = []
}

// Colour glyphs on the canvas: COLR paint graphs (rendered by PolymerText)
// and bitmap strikes (`sbix`, `CBDT`), whose PNGs are decoded here.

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
                    blendPremultiplied(((y - stored.y) * stored.width + x - stored.x) * 4, src[s], src[s + 1], src[s + 2], src[s + 3])
                    x += 1
                }
                y += 1
            }
        }
    }
}
