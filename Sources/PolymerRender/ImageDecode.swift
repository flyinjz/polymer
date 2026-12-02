// One entry for image files: sniffs PNG, JPEG or GIF (first frame) and decodes to a Bitmap.
import PolymerBase

/// Size limits every decoder checks before allocating, so a small hostile file can't ask
/// for gigabytes.
public enum ImageLimits {
    /// Largest width or height accepted.
    public static let maxDimension = 32768
    /// Largest pixel count accepted (64 Mpx = 256 MB of RGBA).
    public static let maxPixels = 1 << 26

    static func check(width: Int, height: Int, _ format: String) throws(ImageError) {
        guard width <= maxDimension, height <= maxDimension, width * height <= maxPixels else {
            throw ImageError("\(format): image is \(width)x\(height), larger than the limit (\(maxDimension) per side, \(maxPixels) pixels)")
        }
    }
}

extension RenderImage {
    /// Decodes a PNG, JPEG or GIF file (GIF: first frame) to straight-alpha RGBA.
    /// JPEG EXIF orientation is applied. Errors say which format and what failed.
    public static func decodeImage(_ bytes: [UInt8]) throws(ImageError) -> Bitmap {
        if bytes.count >= 8 && Array(bytes[0..<8]) == PNG.signature {
            if bytes.count >= 24 {
                try ImageLimits.check(width: Int(bytes.u32(at: 16)), height: Int(bytes.u32(at: 20)), "PNG")
            }
            return try PNG.decode(bytes)
        }
        if JPEG.sniff(bytes) { return try JPEG.decode(bytes) }
        if GIF.sniff(bytes) { return try GIF.decodeFirstFrame(bytes) }
        if bytes.count >= 12 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46
            && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 {
            throw ImageError("WebP is not supported (PNG, JPEG and GIF are)")
        }
        throw ImageError("unknown image format (PNG, JPEG and GIF are supported)")
    }
}

extension Bitmap {
    /// The image turned upright for an EXIF orientation value (1 = as stored, 2...8 as in
    /// the TIFF spec: mirrors and quarter turns).
    func oriented(exif o: Int) -> Bitmap {
        let w = width, h = height
        let ow = o >= 5 ? h : w, oh = o >= 5 ? w : h
        var out = [UInt8](repeating: 0, count: w * h * 4)
        pixels.withUnsafeBytes { sb in
            out.withUnsafeMutableBytes { ob in
                let s = sb.baseAddress!.assumingMemoryBound(to: UInt32.self)
                let d = ob.baseAddress!.assumingMemoryBound(to: UInt32.self)
                var y = 0
                while y < oh {
                    var x = 0
                    while x < ow {
                        let sx: Int, sy: Int
                        switch o {
                        case 2: sx = w - 1 - x; sy = y
                        case 3: sx = w - 1 - x; sy = h - 1 - y
                        case 4: sx = x; sy = h - 1 - y
                        case 5: sx = y; sy = x
                        case 6: sx = y; sy = h - 1 - x
                        case 7: sx = w - 1 - y; sy = h - 1 - x
                        case 8: sx = w - 1 - y; sy = x
                        default: sx = x; sy = y
                        }
                        d[y * ow + x] = s[sy * w + sx]
                        x += 1
                    }
                    y += 1
                }
            }
        }
        return Bitmap(width: ow, height: oh, pixels: out)
    }
}

/// GIF, first frame only, composited on a transparent canvas the size of the logical screen.
public enum GIF {
    public static func sniff(_ d: [UInt8]) -> Bool {
        d.count >= 6 && d[0] == 0x47 && d[1] == 0x49 && d[2] == 0x46 && d[3] == 0x38 && (d[4] == 0x37 || d[4] == 0x39) && d[5] == 0x61
    }

    public static func decodeFirstFrame(_ d: [UInt8]) throws(ImageError) -> Bitmap {
        func fail(_ s: String) -> ImageError { ImageError("GIF: " + s) }
        guard sniff(d), d.count >= 13 else { throw fail("not a GIF file") }
        func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
        let sw = u16(6), sh = u16(8), flags = Int(d[10])
        guard sw > 0, sh > 0 else { throw fail("logical screen is \(sw)x\(sh)") }
        try ImageLimits.check(width: sw, height: sh, "GIF")
        var pos = 13
        var global: [UInt8] = []
        if flags & 0x80 != 0 {
            let n = 3 << ((flags & 7) + 1)
            guard pos + n <= d.count else { throw fail("file ends inside the global colour table (truncated)") }
            global = Array(d[pos..<pos + n]); pos += n
        }
        var transparent = -1
        func skipSubBlocks() throws(ImageError) {
            while true {
                guard pos < d.count else { throw fail("file ends inside an extension (truncated)") }
                let n = Int(d[pos]); pos += 1
                if n == 0 { return }
                pos += n
            }
        }
        while pos < d.count {
            let tag = d[pos]; pos += 1
            switch tag {
            case 0x21:
                guard pos < d.count else { throw fail("file ends inside an extension (truncated)") }
                let label = d[pos]; pos += 1
                if label == 0xF9 && pos + 5 < d.count && d[pos] == 4 {
                    transparent = d[pos + 1] & 1 != 0 ? Int(d[pos + 4]) : -1
                }
                try skipSubBlocks()
            case 0x2C:
                guard pos + 9 <= d.count else { throw fail("file ends inside an image descriptor (truncated)") }
                let left = u16(pos), top = u16(pos + 2), fw = u16(pos + 4), fh = u16(pos + 6), ff = Int(d[pos + 8])
                pos += 9
                try ImageLimits.check(width: fw, height: fh, "GIF")
                var palette = global
                if ff & 0x80 != 0 {
                    let n = 3 << ((ff & 7) + 1)
                    guard pos + n <= d.count else { throw fail("file ends inside a local colour table (truncated)") }
                    palette = Array(d[pos..<pos + n]); pos += n
                }
                guard pos < d.count else { throw fail("file ends before the image data (truncated)") }
                let minCode = Int(d[pos]); pos += 1
                guard minCode >= 2 && minCode <= 8 else { throw fail("LZW code size \(minCode) is invalid (2 to 8)") }
                var lzw: [UInt8] = []
                while true {
                    guard pos < d.count else { throw fail("file ends inside the image data (truncated)") }
                    let n = Int(d[pos]); pos += 1
                    if n == 0 { break }
                    guard pos + n <= d.count else { throw fail("file ends inside the image data (truncated)") }
                    lzw.append(contentsOf: d[pos..<pos + n]); pos += n
                }
                let indices = try decodeLZW(lzw, minCode: minCode, count: fw * fh)
                return compose(indices, palette: palette, transparent: transparent, screen: (sw, sh),
                               frame: (left, top, fw, fh), interlaced: ff & 0x40 != 0)
            case 0x3B: throw fail("no image before the trailer")
            default: throw fail("unknown block 0x\(String(tag, radix: 16)) (corrupt data)")
            }
        }
        throw fail("file ends before any image (truncated)")
    }

    static func decodeLZW(_ data: [UInt8], minCode: Int, count: Int) throws(ImageError) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: count)
        var bad = false
        data.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                let prefix = UnsafeMutablePointer<Int>.allocate(capacity: 4096)
                let suffix = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
                let stack = UnsafeMutablePointer<UInt8>.allocate(capacity: 4097)
                defer { prefix.deallocate(); suffix.deallocate(); stack.deallocate() }
                let clear = 1 << minCode, eoi = clear + 1
                var size = minCode + 1, next = clear + 2, prev = -1, first = 0
                var acc = 0, nbits = 0, i = 0, n = 0
                let o = dst.baseAddress!
                while n < count {
                    while nbits < size && i < src.count { acc |= Int(src[i]) << nbits; nbits += 8; i += 1 }
                    if nbits < size { break }
                    var code = acc & ((1 << size) - 1)
                    acc >>= size; nbits -= size
                    if code == clear { size = minCode + 1; next = clear + 2; prev = -1; continue }
                    if code == eoi { break }
                    if prev < 0 {
                        guard code < clear else { bad = true; return }
                        o[n] = UInt8(truncatingIfNeeded: code); n += 1
                        prev = code; first = code
                        continue
                    }
                    let inCode = code
                    var sp = 0
                    if code >= next {
                        guard code == next else { bad = true; return }
                        stack[sp] = UInt8(truncatingIfNeeded: first); sp += 1
                        code = prev
                    }
                    while code >= clear {
                        guard sp < 4096, code != eoi && code != clear else { bad = true; return }
                        stack[sp] = suffix[code]; sp += 1
                        code = prefix[code]
                    }
                    first = code
                    stack[sp] = UInt8(truncatingIfNeeded: code); sp += 1
                    if next < 4096 {
                        prefix[next] = prev; suffix[next] = UInt8(truncatingIfNeeded: first); next += 1
                        if next == 1 << size && size < 12 { size += 1 }
                    }
                    prev = inCode
                    while sp > 0 && n < count { sp -= 1; o[n] = stack[sp]; n += 1 }
                }
                if n < count { bad = true }
            }
        }
        if bad { throw ImageError("GIF: image data is corrupt or ends early") }
        return out
    }

    static func compose(_ idx: [UInt8], palette: [UInt8], transparent: Int, screen: (Int, Int),
                        frame: (Int, Int, Int, Int), interlaced: Bool) -> Bitmap {
        let (sw, sh) = screen, (left, top, fw, fh) = frame
        var px = [UInt8](repeating: 0, count: sw * sh * 4)
        var row = 0
        for pass in 0..<(interlaced ? 4 : 1) {
            let (start, step) = interlaced ? [(0, 8), (4, 8), (2, 4), (1, 2)][pass] : (0, 1)
            var y = start
            while y < fh {
                let sy = top + y
                if sy < sh {
                    var x = 0
                    while x < fw && left + x < sw {
                        let i = Int(idx[row * fw + x])
                        if i != transparent {
                            let o = (sy * sw + left + x) * 4
                            if i * 3 + 2 < palette.count {
                                px[o] = palette[i * 3]; px[o + 1] = palette[i * 3 + 1]; px[o + 2] = palette[i * 3 + 2]
                            }
                            px[o + 3] = 255
                        }
                        x += 1
                    }
                }
                row += 1; y += step
            }
        }
        return Bitmap(width: sw, height: sh, pixels: px)
    }
}
