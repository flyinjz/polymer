// High-quality resizing: separable area-averaging or Lanczos-3 in exact integer
// arithmetic (14-bit weights, 6 extra bits between passes), so results are
// bit-identical on every OS. Works on premultiplied alpha; sRGB-encoded values are
// filtered as stored (like CoreGraphics and ImageIO thumbnails).
import PolymerBase

/// How `Bitmap.resized` samples.
public enum ResizeFilter: Hashable, Sendable {
    /// Each output pixel is the exact area-weighted mean of the source pixels it covers.
    /// Never rings; softer than Lanczos for small reductions.
    case area
    /// Lanczos with 3 lobes, widened by the reduction ratio when shrinking. Sharpest;
    /// may ring slightly at hard edges.
    case lanczos3
}

extension Bitmap {
    /// This image scaled to `width` x `height` pixels (both at least 1).
    public func resized(width w: Int, height h: Int, filter: ResizeFilter = .lanczos3) -> Bitmap {
        precondition(w > 0 && h > 0, "resized(width:height:) needs a size of at least 1x1")
        if w == width && h == height { return self }
        let opaque = isOpaque
        let src = opaque ? pixels : premultiplied()
        let tx = ResizeTaps(width, w, filter), ty = ResizeTaps(height, h, filter)
        // Horizontal pass: width x height -> w x height, values scaled by 64.
        var mid = [Int32](repeating: 0, count: w * height * 4)
        src.withUnsafeBufferPointer { sb in
            mid.withUnsafeMutableBufferPointer { mb in
                tx.weights.withUnsafeBufferPointer { wb in
                    tx.start.withUnsafeBufferPointer { stb in
                        let s = sb.baseAddress!, m = mb.baseAddress!, wt = wb.baseAddress!, st = stb.baseAddress!
                        let n = tx.taps
                        var y = 0
                        while y < height {
                            let row = s + y * width * 4, out = m + y * w * 4
                            var x = 0
                            while x < w {
                                var a0: Int32 = 0, a1: Int32 = 0, a2: Int32 = 0, a3: Int32 = 0
                                var p = row + st[x] * 4
                                let ww = wt + x * n
                                var k = 0
                                while k < n {
                                    let f = ww[k]
                                    a0 &+= f &* Int32(p[0]); a1 &+= f &* Int32(p[1]); a2 &+= f &* Int32(p[2]); a3 &+= f &* Int32(p[3])
                                    p += 4; k += 1
                                }
                                let o = out + x * 4
                                o[0] = (a0 &+ 128) >> 8; o[1] = (a1 &+ 128) >> 8; o[2] = (a2 &+ 128) >> 8; o[3] = (a3 &+ 128) >> 8
                                x += 1
                            }
                            y += 1
                        }
                    }
                }
            }
        }
        // Vertical pass: w x height -> w x h, then round, clamp and unpremultiply.
        var out = [UInt8](repeating: 0, count: w * h * 4)
        var acc = [Int32](repeating: 0, count: w * 4)
        mid.withUnsafeBufferPointer { mb in
            out.withUnsafeMutableBufferPointer { ob in
                acc.withUnsafeMutableBufferPointer { ab in
                    ty.weights.withUnsafeBufferPointer { wb in
                        let m = mb.baseAddress!, o = ob.baseAddress!, a = ab.baseAddress!, wt = wb.baseAddress!
                        let n = ty.taps, rowLen = w * 4
                        var y = 0
                        while y < h {
                            a.update(repeating: 0, count: rowLen)
                            var k = 0
                            while k < n {
                                let f = wt[y * n + k]
                                if f != 0 {
                                    let r = m + (ty.start[y] + k) * rowLen
                                    var i = 0
                                    while i < rowLen { a[i] &+= f &* r[i]; i += 1 }
                                }
                                k += 1
                            }
                            let line = o + y * rowLen
                            var i = 0
                            while i < rowLen {
                                let v = (a[i] &+ (1 << 19)) >> 20
                                line[i] = UInt8(truncatingIfNeeded: v < 0 ? 0 : (v > 255 ? 255 : v))
                                i += 1
                            }
                            if !opaque {
                                i = 0
                                while i < rowLen {
                                    let al = Int(line[i + 3])
                                    if al == 0 {
                                        line[i] = 0; line[i + 1] = 0; line[i + 2] = 0
                                    } else if al < 255 {
                                        var c = 0
                                        while c < 3 {
                                            let p = min(Int(line[i + c]), al)
                                            line[i + c] = UInt8(truncatingIfNeeded: (p * 255 + al / 2) / al)
                                            c += 1
                                        }
                                    }
                                    i += 4
                                }
                            }
                            y += 1
                        }
                    }
                }
            }
        }
        return Bitmap(width: w, height: h, pixels: out)
    }

    /// This image shrunk (never enlarged) so its longer side is at most `maxPixel`, aspect
    /// kept (the shorter side rounds to the nearest pixel), with the Lanczos-3 filter.
    public func thumbnail(maxPixel: Int) -> Bitmap {
        precondition(maxPixel > 0, "thumbnail(maxPixel:) needs maxPixel of at least 1")
        guard max(width, height) > maxPixel else { return self }
        if width >= height {
            return resized(width: maxPixel, height: max(1, (height * maxPixel + width / 2) / width))
        }
        return resized(width: max(1, (width * maxPixel + height / 2) / height), height: maxPixel)
    }

    /// True when every pixel has alpha 255.
    var isOpaque: Bool {
        pixels.withUnsafeBufferPointer { p in
            let b = p.baseAddress!, n = p.count
            var i = 3
            while i < n { if b[i] != 255 { return false }; i += 4 }
            return true
        }
    }

    /// RGBA with colour multiplied by alpha (rounded), for filtering.
    func premultiplied() -> [UInt8] {
        var out = pixels
        out.withUnsafeMutableBufferPointer { p in
            let b = p.baseAddress!, n = p.count
            var i = 0
            while i < n {
                let a = Int(b[i + 3])
                if a != 255 {
                    b[i] = UInt8(truncatingIfNeeded: (Int(b[i]) * a + 127) / 255)
                    b[i + 1] = UInt8(truncatingIfNeeded: (Int(b[i + 1]) * a + 127) / 255)
                    b[i + 2] = UInt8(truncatingIfNeeded: (Int(b[i + 2]) * a + 127) / 255)
                }
                i += 4
            }
        }
        return out
    }
}

/// Fixed-point filter taps for one axis: output i reads `taps` source pixels from
/// `start[i]`, weighted by `weights[i * taps ...]` (each row sums to exactly 1 << 14).
struct ResizeTaps {
    static let one = 1 << 14
    var start: [Int]
    var weights: [Int32]
    var taps: Int

    init(_ n: Int, _ m: Int, _ filter: ResizeFilter) {
        var rows: [(Int, [Double])] = []
        rows.reserveCapacity(m)
        switch filter {
        case .area:
            // In units of 1/(n*m): output i covers [i*n, (i+1)*n), source j covers [j*m, (j+1)*m).
            for i in 0..<m {
                let lo = i * n, hi = (i + 1) * n
                let j0 = lo / m, j1 = (hi - 1) / m
                rows.append((j0, (j0...j1).map { j in Double(min(hi, (j + 1) * m) - max(lo, j * m)) }))
            }
        case .lanczos3:
            let fs = max(1.0, Double(n) / Double(m)), support = 3 * fs
            for i in 0..<m {
                let center = (Double(i) + 0.5) * Double(n) / Double(m) - 0.5
                let lo = Int((center - support).rounded(.up)), hi = Int((center + support).rounded(.down))
                let c0 = max(0, min(lo, n - 1)), c1 = max(0, min(hi, n - 1))
                var w = [Double](repeating: 0, count: c1 - c0 + 1)
                for j in lo...hi { w[max(0, min(j, n - 1)) - c0] += Self.lanczos3((Double(j) - center) / fs) }
                rows.append((c0, w))
            }
        }
        taps = rows.map { $0.1.count }.max() ?? 1
        start = [Int](repeating: 0, count: m)
        weights = [Int32](repeating: 0, count: m * taps)
        for (i, (s, w)) in rows.enumerated() {
            // Shift windows that would run past the end so every row has `taps` entries.
            let first = min(s, n - taps < 0 ? 0 : n - taps)
            start[i] = max(0, first)
            let total = w.reduce(0, +)
            var fixed = w.map { Int(($0 / total * Double(Self.one)).rounded()) }
            let diff = Self.one - fixed.reduce(0, +)
            if diff != 0, let big = fixed.indices.max(by: { fixed[$0] < fixed[$1] }) { fixed[big] += diff }
            for (k, f) in fixed.enumerated() { weights[i * taps + (s - start[i]) + k] = Int32(f) }
        }
    }

    static func lanczos3(_ x: Double) -> Double {
        if x == 0 { return 1 }
        if abs(x) >= 3 { return 0 }
        let px = Double.pi * x
        return 3 * Math.sin(px) * Math.sin(px / 3) / (px * px)
    }
}
