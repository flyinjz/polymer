import Polymer

// Ported from meimei macOS/Theme/AlbumTheme.swift (same sampling, hue bins and accent rule). The cover arrives as a Polymer `Bitmap`
// (straight-alpha sRGB) instead of an `NSImage`; CoreGraphics' 48 px redraw is an area-weighted
// resize, CoreImage's blur and colour controls are Polymer's clamped blur and the same matrix.
// meimei's `BackdropBlur` is `BackdropArtwork.render` here (Polymer has a `BackdropBlur` view), and
// Glass.swift's `BlurredArtwork` is `BackdropArtwork.blurredForWindow`.

/// The cover-derived accent (meimei's "From Cover" theme): the cover's most vivid color, lifted
/// until it reads clearly on dark glass. meimei built a whole glass skin around it; here the theme
/// (Theme.swift) keeps every other colour and takes only the accent.
/// The whole "From Cover" palette: the accent plus every surface, line and text tone derived from
/// the cover's main hue, so the window reads as one cohesive skin instead of black with a tint.
struct CoverPalette: Equatable, Sendable {
    var accent: Color
    var accentText: Color
    var background: Color
    var surface: Color
    var surfaceElevated: Color
    var glass: Color
    var line: Color
    var tick: Color
    var rowAlt: Color
    var hover: Color
    var textPrimary: Color
    var textSecondary: Color
    var textMuted: Color
    var textDisabled: Color
    /// The cover's most dominant hue, as 24-bit sRGB (the surfaces are built around it).
    var dominantHex: UInt32
}

enum AlbumColorExtractor {
    /// The accent for `image`; nil when the cover has no usable pixels.
    static func accent(from image: Bitmap) -> Color? { accentRGB(from: image)?.color() }

    /// The accent `accent(from:)` derives, as 24-bit sRGB.
    static func accentHex(from image: Bitmap) -> UInt32? { accent(from: image)?.toHex() }

    /// Text on the cover accent: whichever ink has more contrast, using WCAG relative luminance.
    /// Bright album covers produce light accents, so white ink would wash out; those get dark ink.
    static func textOnAccent(_ accent: Color) -> Color {
        let l = relativeLuminance(accent)
        let white = 1.05 / (l + 0.05)
        // Black at 85 % over the accent, as the canvas blends it.
        let dark = (l + 0.05) / (relativeLuminance(Color(red: accent.red * 0.15, green: accent.green * 0.15, blue: accent.blue * 0.15)) + 0.05)
        return dark >= white ? Color.black.opacity(0.85) : .white
    }

    /// WCAG relative luminance of a colour.
    static func relativeLuminance(_ c: Color) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow(base: (v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue)
    }

    private static func accentRGB(from image: Bitmap) -> RGB? {
        let samples = samplePixels(image, dimension: 48)
        guard !samples.isEmpty else { return nil }
        let dominant = dominantColor(samples)
        let vivid = vividColor(samples) ?? dominant
        let hsl = vivid.hsl
        return hsl.s < 0.12
            ? RGB(r: 0.93, g: 0.93, b: 0.95)                          // monochrome cover: white accent
            : RGB.hsl(h: hsl.h, s: max(0.45, min(0.72, hsl.s)), l: max(0.66, min(0.74, hsl.l)))
    }

    /// The cover's full palette: the accent, tinted surfaces, hairlines and text tones (all in the
    /// cover's dominant hue), for a window that looks derived from the art. `light`: pale surfaces
    /// with dark ink, and the accent deep enough to read on them.
    static func palette(from image: Bitmap, light: Bool = false) -> CoverPalette? {
        let samples = samplePixels(image, dimension: 48)
        guard !samples.isEmpty else { return nil }
        let dominant = dominantColor(samples)
        let vivid = vividColor(samples) ?? dominant
        let vhsl = vivid.hsl, dhsl = dominant.hsl
        let accentRGB: RGB = vhsl.s < 0.12
            ? RGB(r: 0.93, g: 0.93, b: 0.95)
            : RGB.hsl(h: vhsl.h, s: max(0.45, min(0.72, vhsl.s)), l: max(0.66, min(0.74, vhsl.l)))
        // The main hue drives the surfaces; a grey/monochrome cover gets near-neutral tones.
        let monochrome = dhsl.s < 0.10 && vhsl.s < 0.12
        let hue = monochrome ? 0.0 : (dhsl.s >= 0.10 ? dhsl.h : vhsl.h)
        let sat = monochrome ? 0.03 : max(0.18, dhsl.s, vhsl.s * 0.75)
        func tone(_ s: Double, _ l: Double, alpha: Double = 1) -> Color {
            RGB.hsl(h: hue, s: min(1, max(0, s)), l: min(1, max(0, l))).color(alpha: alpha)
        }
        if light {
            let accent = lightAccent(vhsl.s < 0.12 ? RGB(r: 0.16, g: 0.16, b: 0.18)
                                                   : RGB.hsl(h: vhsl.h, s: max(0.45, min(0.75, vhsl.s)), l: 0.46))
            return CoverPalette(
                accent: accent,
                accentText: textOnAccent(accent),
                background: tone(sat * 0.42, 0.935),
                surface: tone(sat * 0.38, 0.972),
                surfaceElevated: tone(sat * 0.36, 0.905),
                glass: tone(sat * 0.42, 0.962),
                line: tone(sat * 0.40, 0.18, alpha: 0.13),
                tick: tone(sat * 0.30, 0.45, alpha: 0.85),
                rowAlt: tone(sat * 0.35, 0.18, alpha: 0.03),
                hover: tone(sat * 0.35, 0.18, alpha: 0.06),
                textPrimary: tone(0.14, 0.11),
                textSecondary: tone(0.12, 0.34),
                textMuted: tone(0.09, 0.46),
                textDisabled: tone(0.08, 0.56),
                dominantHex: RGB(r: dominant.r, g: dominant.g, b: dominant.b).hex
            )
        }
        let accent = accentRGB.color()
        return CoverPalette(
            accent: accent,
            accentText: textOnAccent(accent),
            background: tone(sat * 0.55, 0.075),
            surface: tone(sat * 0.48, 0.115),
            surfaceElevated: tone(sat * 0.44, 0.155),
            glass: tone(sat * 0.55, 0.085),
            line: tone(sat * 0.35, 0.78, alpha: 0.11),
            tick: tone(sat * 0.30, 0.62, alpha: 0.85),
            rowAlt: tone(sat * 0.35, 0.88, alpha: 0.03),
            hover: tone(sat * 0.35, 0.88, alpha: 0.07),
            textPrimary: tone(0.06, 0.94),
            textSecondary: tone(0.10, 0.68),
            textMuted: tone(0.09, 0.50),
            textDisabled: tone(0.08, 0.44),
            dominantHex: RGB(r: dominant.r, g: dominant.g, b: dominant.b).hex
        )
    }

    /// `c` darkened until it stands out from a pale surface (contrast 4 against white): yellow needs
    /// far more of it than blue.
    private static func lightAccent(_ c: RGB) -> Color {
        var hsl = c.hsl, out = c
        while 1.05 / (relativeLuminance(out.color()) + 0.05) < 4.6, hsl.l > 0.08 {
            hsl.l -= 0.02
            out = RGB.hsl(h: hsl.h, s: hsl.s, l: hsl.l)
        }
        return out.color()
    }

    /// The most saturated well-populated hue: the color a person would call
    /// the cover's color, even when it covers less area than a dull one.
    private static func vividColor(_ samples: [RGB]) -> RGB? {
        let chromatic = samples.filter { $0.isChromatic && $0.saturation > 0.3 }
        guard chromatic.count >= max(6, samples.count / 40) else { return nil }
        let binCount = 24
        var weight = Array(repeating: 0.0, count: binCount)
        for p in chromatic {
            weight[min(binCount - 1, Int(p.hsl.h * Double(binCount)))] += p.saturation * (0.5 + p.luma)
        }
        guard let peak = weight.indices.max(by: { weight[$0] < weight[$1] }) else { return nil }
        let peakHue = (Double(peak) + 0.5) / Double(binCount)
        let cluster = chromatic.filter { hueDistance($0.hsl.h, peakHue) <= 1.5 / Double(binCount) }
        return cluster.isEmpty ? nil : averageColor(cluster)
    }

    /// The cover's main color: the largest same-hue region, edges ignored.
    /// A mean of every pixel turns complementary art into gray; counting by
    /// hue keeps a blue cover blue and a red cover red.
    private static func dominantColor(_ samples: [RGB]) -> RGB {
        let chromatic = samples.filter(\.isChromatic)
        guard chromatic.count >= 12 else {
            let mid = samples.filter { $0.luma > 0.06 && $0.luma < 0.94 }
            return averageColor(mid.isEmpty ? samples : mid)
        }

        let binCount = 24
        var counts = Array(repeating: 0, count: binCount)
        for pixel in chromatic {
            let i = min(binCount - 1, Int(pixel.hsl.h * Double(binCount)))
            counts[i] += 1
        }
        // Neighbor smoothing so a red that straddles the 0/360 wrap still
        // beats a smaller second color.
        var smoothed = counts
        for i in 0..<binCount {
            let prev = (i + binCount - 1) % binCount
            let next = (i + 1) % binCount
            smoothed[i] = counts[i] + counts[prev] + counts[next]
        }
        let peak = smoothed.enumerated().max { $0.element < $1.element }?.offset ?? 0
        let peakHue = (Double(peak) + 0.5) / Double(binCount)
        let cluster = chromatic.filter { hueDistance($0.hsl.h, peakHue) <= (2.0 / Double(binCount)) }
        let chosen = cluster.count >= 8 ? cluster : chromatic
        return averageColor(chosen)
    }

    private static func hueDistance(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b)
        return min(d, 1 - d)
    }

    /// The cover redrawn at `dimension` x `dimension` (stretched, as CoreGraphics draws it), then
    /// its pixels without the outer ring.
    private static func samplePixels(_ image: Bitmap, dimension: Int) -> [RGB] {
        guard image.width > 0, image.height > 0 else { return [] }
        let small = image.resized(width: dimension, height: dimension, filter: .area)
        return pixels(from: small.pixels, width: dimension, height: dimension)
    }

    /// Drops the outer ring so a black frame or white border can't outvote the cover.
    private static func pixels(from data: [UInt8], width: Int, height: Int) -> [RGB] {
        let margin = 3
        var result: [RGB] = []
        guard width > margin * 2, height > margin * 2 else { return result }
        result.reserveCapacity((width - margin * 2) * (height - margin * 2))
        for y in margin..<(height - margin) {
            for x in margin..<(width - margin) {
                let o = (y * width + x) * 4
                let a = Double(data[o + 3]) / 255.0
                guard a > 0.2 else { continue }
                result.append(RGB(
                    r: (Double(data[o]) / 255.0).clamped01(),
                    g: (Double(data[o + 1]) / 255.0).clamped01(),
                    b: (Double(data[o + 2]) / 255.0).clamped01()
                ))
            }
        }
        return result
    }

    private static func averageColor(_ pixels: [RGB]) -> RGB {
        var r = 0.0, g = 0.0, b = 0.0
        for p in pixels { r += p.r; g += p.g; b += p.b }
        let n = Double(pixels.count)
        return RGB(r: r / n, g: g / n, b: b / n)
    }
}

private struct RGB {
    var r: Double
    var g: Double
    var b: Double

    var luma: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    var saturation: Double {
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        guard maxC > 0.001 else { return 0 }
        return (maxC - minC) / maxC
    }

    /// A real color, including dark navy and deep red. Near-black noise and
    /// blown highlights stay out so they can't become the "main" color.
    var isChromatic: Bool {
        if luma < 0.025 || luma > 0.97 { return false }
        if luma < 0.08 { return saturation > 0.28 }
        return saturation > 0.12
    }

    static func hsl(h: Double, s: Double, l: Double) -> RGB {
        let s = s.clamped01()
        let l = l.clamped01()
        var h = h.truncatingRemainder(dividingBy: 1)
        if h < 0 { h += 1 }
        if s < 0.001 { return RGB(r: l, g: l, b: l) }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func channel(_ t: Double) -> Double {
            var t = t
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        return RGB(r: channel(h + 1.0 / 3), g: channel(h), b: channel(h - 1.0 / 3))
    }

    var hsl: (h: Double, s: Double, l: Double) {
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        let l = (maxC + minC) / 2
        let d = maxC - minC
        guard d > 0.001 else { return (0, 0, l) }
        let s = l > 0.5 ? d / (2 - maxC - minC) : d / (maxC + minC)
        var h: Double
        if maxC == r {
            h = (g - b) / d + (g < b ? 6 : 0)
        } else if maxC == g {
            h = (b - r) / d + 2
        } else {
            h = (r - g) / d + 4
        }
        return ((h / 6).clamped01(), s.clamped01(), l.clamped01())
    }

    func mixed(with other: RGB, amount: Double) -> RGB {
        let t = amount.clamped01()
        return RGB(
            r: r + (other.r - r) * t,
            g: g + (other.g - g) * t,
            b: b + (other.b - b) * t
        )
    }

    func color(alpha: Double = 1) -> Color {
        Color(red: r, green: g, blue: b, opacity: alpha)
    }

    var hex: UInt32 {
        func ch(_ v: Double) -> UInt32 { UInt32(min(255, max(0, (v * 255).rounded()))) }
        return ch(r) << 16 | ch(g) << 8 | ch(b)
    }
}

extension Color {
    /// The same hue at the opposite lightness (black for white, a pale tint for a deep one).
    func turnedOver() -> Color {
        let hsl = RGB(r: red, g: green, b: blue).hsl
        return RGB.hsl(h: hsl.h, s: hsl.s, l: 1 - hsl.l).color(alpha: opacity)
    }
}

private extension Double {
    func clamped01() -> Double { min(1, max(0, self)) }
}

/// Pre-blurs a cover for the window backdrop. Blurring a small copy once
/// costs far less than a live full-window blur filter and looks the same
/// once scaled up.
enum BackdropArtwork {
    /// meimei's `BackdropBlur.render`: 160 px across, blur 9, saturation 1.45, brightness -0.04.
    static func render(_ image: Bitmap) -> Bitmap? {
        guard image.width > 0, image.height > 0 else { return nil }
        return process(image, side: 160, sigma: 9, saturation: 1.45, brightness: -0.04)
    }

    /// meimei's `BlurredArtwork.image(for:)`: 72 px across; a ~6 px blur here reads like ~70 pt at
    /// window size. Saturation 0.9.
    static func blurredForWindow(_ image: Bitmap, sigma: Double = 6, saturation: Double = 0.9) -> Bitmap {
        process(image, side: 72, sigma: sigma, saturation: saturation, brightness: 0)
    }

    /// A bright cover darkened so its mean brightness is at most `cap`: a near-white backdrop
    /// would wash the glass out to flat grey (darker covers are left alone).
    static func dimmed(_ image: Bitmap, cap: Double = 0.55) -> Bitmap {
        let count = image.width * image.height
        guard count > 0 else { return image }
        let mean = meanBrightness(image)
        guard mean > cap else { return image }
        let k = cap / mean
        var out = image
        for i in 0..<count {
            for c in 0..<3 { out.pixels[i * 4 + c] = UInt8((Double(image.pixels[i * 4 + c]) * k).rounded()) }
        }
        return out
    }

    /// The cover washed toward white for a light window: its mean brightness at least `floor`, and
    /// its darkest parts light enough for dark text over the glass.
    static func lifted(_ image: Bitmap, floor: Double = 0.84) -> Bitmap {
        let count = image.width * image.height
        guard count > 0 else { return image }
        let mean = meanBrightness(image)
        let k = min(0.5, mean < 1 ? (1 - floor) / (1 - mean) : 0.5)
        var out = image
        for i in 0..<count {
            for c in 0..<3 { out.pixels[i * 4 + c] = UInt8((255 - (255 - Double(image.pixels[i * 4 + c])) * k).rounded()) }
        }
        return out
    }

    private static func meanBrightness(_ image: Bitmap) -> Double {
        let count = image.width * image.height
        var sum = 0.0
        for i in 0..<count {
            let o = i * 4
            sum += 0.2126 * Double(image.pixels[o]) + 0.7152 * Double(image.pixels[o + 1]) + 0.0722 * Double(image.pixels[o + 2])
        }
        return sum / Double(count) / 255
    }

    private static func process(_ image: Bitmap, side: Double, sigma: Double, saturation: Double, brightness: Double) -> Bitmap {
        let scale = side / Double(max(image.width, image.height))
        let w = max(1, Int((Double(image.width) * scale).rounded())), h = max(1, Int((Double(image.height) * scale).rounded()))
        let small = image.resized(width: w, height: h, filter: .area)
        var floats = [Float](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            let a = Float(small.pixels[i * 4 + 3]) / 255
            for c in 0..<3 { floats[i * 4 + c] = Float(small.pixels[i * 4 + c]) / 255 * a }
            floats[i * 4 + 3] = a
        }
        let blurred = Canvas.blurred(floats, width: w, height: h, sigma: sigma,
                                     downscale: Canvas.blurDownscale(sigma: sigma, width: w, height: h))
        var out = Bitmap(width: w, height: h)
        // CIColorControls: brightness adds, saturation mixes with the Rec. 709 luma.
        for i in 0..<(w * h) {
            let a = Double(blurred[i * 4 + 3])
            guard a > 0 else { continue }
            let r = Double(blurred[i * 4]) / a, g = Double(blurred[i * 4 + 1]) / a, b = Double(blurred[i * 4 + 2]) / a
            let luma = 0.2125 * r + 0.7154 * g + 0.0721 * b
            func ch(_ v: Double) -> UInt8 { UInt8(((luma + (v - luma) * saturation + brightness).clamped01() * 255).rounded()) }
            out.pixels[i * 4] = ch(r); out.pixels[i * 4 + 1] = ch(g); out.pixels[i * 4 + 2] = ch(b)
            out.pixels[i * 4 + 3] = UInt8((a.clamped01() * 255).rounded())
        }
        return out
    }

    /// A near-white cover with a grey line drawing and two small pink and green stickers (bright
    /// covers are where glass, stripes and muted text are easiest to get wrong), drawn at 256 px.
    @Sendable static func brightFixtureCover() -> Bitmap {
        let n = 256
        var bitmap = Bitmap(width: n, height: n, fill: (0xF4, 0xF4, 0xF2, 0xFF))
        func disc(_ cx: Double, _ cy: Double, _ r: Double, _ rgb: (UInt8, UInt8, UInt8), ring: Double? = nil) {
            for y in 0..<n {
                for x in 0..<n {
                    let dx = Double(x) - cx, dy = Double(y) - cy, d = (dx * dx + dy * dy).squareRoot()
                    guard d <= r, ring.map({ d >= r - $0 }) ?? true else { continue }
                    let o = (y * n + x) * 4
                    bitmap.pixels[o] = rgb.0; bitmap.pixels[o + 1] = rgb.1; bitmap.pixels[o + 2] = rgb.2
                }
            }
        }
        disc(128, 140, 70, (0x9A, 0x9A, 0x9E), ring: 5)
        disc(128, 140, 40, (0xB8, 0xB8, 0xBC), ring: 4)
        disc(200, 60, 16, (0xEE, 0x6A, 0xB4))
        disc(52, 96, 10, (0x4C, 0xB0, 0x5A))
        return bitmap
    }

    /// The generated fixture cover for "rec:n" keys (`CoverArt`: a dark purple square and a green
    /// disc 0.4 across), drawn at 256 px. The corner label is left out: it is text at 42 % white.
    @Sendable static func fixtureCover(_ key: String) -> Bitmap? {
        guard key.hasPrefix("rec:") else { return nil }
        let n = 256
        var bitmap = Bitmap(width: n, height: n, fill: (0x2C, 0x17, 0x37, 0xFF))
        let cx = Double(n) * 0.505, cy = Double(n) * 0.511, radius = Double(n) * 0.2
        for y in 0..<n {
            for x in 0..<n {
                // 4x4 supersampled coverage, so the disc edge is antialiased like the view.
                var hits = 0
                for sy in 0..<4 {
                    for sx in 0..<4 {
                        let dx = Double(x) + (Double(sx) + 0.5) / 4 - cx, dy = Double(y) + (Double(sy) + 0.5) / 4 - cy
                        if dx * dx + dy * dy <= radius * radius { hits += 1 }
                    }
                }
                guard hits > 0 else { continue }
                let t = Double(hits) / 16, o = (y * n + x) * 4
                func mix(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Double(a) + (Double(b) - Double(a)) * t).rounded()) }
                bitmap.pixels[o] = mix(0x2C, 0x56); bitmap.pixels[o + 1] = mix(0x17, 0x67); bitmap.pixels[o + 2] = mix(0x37, 0x39)
            }
        }
        return bitmap
    }
}
