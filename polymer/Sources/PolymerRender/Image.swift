// Bitmaps and PNG, our own codec.
import PolymerBase
import Synchronization

/// Sampling mode when drawing an image at a size other than its own pixels.
public enum ImageFilter: Hashable, Sendable {
    case nearest
    case bilinear
}

/// An immutable image ready for display lists and views. Equality and hashing
/// are O(1) by identity token so display-list diffing never scans pixels.
public final class RenderImage: Hashable, Sendable {
    private static let nextToken = Atomic<UInt64>(1)
    private let token: UInt64
    public let bitmap: Bitmap

    public var width: Int { bitmap.width }
    public var height: Int { bitmap.height }
    public var size: Size { Size(width: Double(bitmap.width), height: Double(bitmap.height)) }

    public init(_ bitmap: Bitmap) {
        self.token = Self.nextToken.add(1, ordering: .relaxed).oldValue
        self.bitmap = bitmap
    }

    public static func png(_ data: [UInt8]) throws(ImageError) -> RenderImage {
        RenderImage(try PNG.decode(data))
    }

    public static func == (a: RenderImage, b: RenderImage) -> Bool { a.token == b.token }
    public func hash(into h: inout Hasher) { h.combine(token) }
}

/// 8-bit RGBA, sRGB-encoded, straight alpha, rows top to bottom.
public struct Bitmap: Hashable, Sendable {
    public private(set) var width: Int
    public private(set) var height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, fill: (UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 0)) {
        self.width = width; self.height = height
        var p = [UInt8](repeating: 0, count: width * height * 4)
        if fill != (0, 0, 0, 0) {
            for i in stride(from: 0, to: p.count, by: 4) { p[i] = fill.0; p[i + 1] = fill.1; p[i + 2] = fill.2; p[i + 3] = fill.3 }
        }
        pixels = p
    }

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height * 4, "Bitmap needs width * height * 4 bytes")
        self.width = width; self.height = height; self.pixels = pixels
    }

    /// Resizes the bitmap in place, keeping its backing buffer when it already fits
    /// (avoids reallocating and page-faulting a window-sized buffer on every live resize frame).
    /// Caller overwrites the pixels before reading.
    public mutating func resize(width: Int, height: Int) {
        self.width = width; self.height = height
        let needed = max(0, width * height * 4)
        if needed < pixels.count {
            pixels.removeLast(pixels.count - needed)
        } else if needed > pixels.count {
            // Room to grow only once it has grown: a window that is never made larger keeps no slack
            // (an eighth of its frame), and one being resized larger doesn't move its pixels every step.
            if needed > pixels.capacity { pixels.reserveCapacity(pixels.isEmpty ? needed : needed + needed / 8) }
            pixels.append(contentsOf: repeatElement(0, count: needed - pixels.count))
        }
    }

    @inlinable public subscript(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let i = (y * width + x) * 4
        return (pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3])
    }

    /// Moves the pixels inside `rect` by (`dx`, `dy`), as `Canvas.scroll` does;
    /// pixels moved out of `rect` are dropped, the strip left behind keeps its old pixels.
    public mutating func scroll(_ rect: PixelRect, dx: Int, dy: Int) {
        let r = rect.clamped(to: PixelRect(x: 0, y: 0, width: width, height: height))
        guard !r.isEmpty, dx != 0 || dy != 0, abs(dx) < r.width, abs(dy) < r.height else { return }
        let w = width, rowBytes = (r.width - abs(dx)) * 4, rows = r.height - abs(dy)
        let dstX = dx >= 0 ? r.x + dx : r.x, srcX = dx >= 0 ? r.x : r.x - dx
        let dstY = dy >= 0 ? r.y + dy : r.y, srcY = dy >= 0 ? r.y : r.y - dy
        pixels.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress else { return }
            // Bottom-up when moving down so no source row is overwritten before it is read; memmove handles dx.
            for k in 0..<rows {
                let row = dy > 0 ? rows - 1 - k : k
                (base + ((dstY + row) * w + dstX) * 4).copyMemory(from: base + ((srcY + row) * w + srcX) * 4, byteCount: rowBytes)
            }
        }
    }

    /// Luma of each pixel as 0...1 sRGB-encoded grey (for grey images: the grey value).
    public var grey: [Double] {
        var out = [Double](repeating: 0, count: width * height)
        let n = out.count
        pixels.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                guard let p = src.baseAddress, let o = dst.baseAddress else { return }
                var k = 0
                while k < n {
                    let i = k * 4
                    o[k] = (0.2126 * Double(p[i]) + 0.7152 * Double(p[i + 1]) + 0.0722 * Double(p[i + 2])) / 255
                    k += 1
                }
            }
        }
        return out
    }
}

public struct ImageError: Error, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ m: String) { message = m }
    public var description: String { "image: \(message)" }
}

public enum PNG {
    static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    /// Size limits for decoding, so a hostile header cannot ask for gigabytes.
    public static let maxSide = 1 << 15
    public static let maxPixels = 1 << 26

    public static func decode(_ data: [UInt8]) throws(ImageError) -> Bitmap {
        guard data.count > 8, Array(data[0..<8]) == signature else { throw ImageError("not a PNG file") }
        var pos = 8
        var width = 0, height = 0, depth = 0, colorType = 0, interlace = 0
        var idat: [UInt8] = []
        var palette: [UInt8] = []
        var trns: [UInt8] = []
        while pos + 8 <= data.count {
            let len = Int(data.u32(at: pos))
            let type = String(decoding: data[pos + 4..<pos + 8], as: UTF8.self)
            let body = pos + 8
            guard body + len + 4 <= data.count else { throw ImageError("chunk \(type) runs past the end") }
            switch type {
            case "IHDR":
                guard len >= 13 else { throw ImageError("IHDR chunk is \(len) bytes; it must be 13") }
                width = Int(data.u32(at: body)); height = Int(data.u32(at: body + 4))
                depth = Int(data[body + 8]); colorType = Int(data[body + 9]); interlace = Int(data[body + 12])
            case "PLTE": palette = Array(data[body..<body + len])
            case "tRNS": trns = Array(data[body..<body + len])
            case "IDAT": idat.append(contentsOf: data[body..<body + len])
            case "IEND": pos = data.count; continue
            default: break
            }
            pos = body + len + 4
        }
        guard width > 0, height > 0 else { throw ImageError("missing IHDR") }
        guard interlace == 0 else { throw ImageError("interlaced PNG is not supported; save without interlacing") }
        let channels: Int
        switch colorType {
        case 0: channels = 1
        case 2: channels = 3
        case 3: channels = 1
        case 4: channels = 2
        case 6: channels = 4
        default: throw ImageError("unknown colour type \(colorType)")
        }
        let lowDepth = depth == 1 || depth == 2 || depth == 4
        guard (depth == 8) || (depth == 16 && colorType != 3) || (lowDepth && (colorType == 0 || colorType == 3)) else {
            throw ImageError("bit depth \(depth) with colour type \(colorType) is not supported")
        }
        guard width <= maxSide, height <= maxSide, width * height <= maxPixels else {
            throw ImageError("image is \(width)x\(height); the largest supported is \(maxSide) a side and \(maxPixels) pixels")
        }
        let bitsPerPixel = channels * depth
        let stride = (width * bitsPerPixel + 7) / 8
        let bpp = max(1, bitsPerPixel / 8)
        let raw: [UInt8]
        do { raw = try Zlib.decompress(idat, limit: (stride + 1) * height) } catch { throw ImageError(error.description) }
        guard raw.count >= (stride + 1) * height else { throw ImageError("image data too short") }
        var rows = [UInt8](repeating: 0, count: stride * height)
        try unfilter(raw, into: &rows, stride: stride, height: height, bpp: bpp)

        var out = [UInt8](repeating: 255, count: width * height * 4)
        var badPalette = false
        rows.withUnsafeBufferPointer { rowBuf in
            out.withUnsafeMutableBufferPointer { outBuf in
                let rp = rowBuf.baseAddress!, op = outBuf.baseAddress!
                var y = 0
                while y < height {
                    let row = rp + y * stride
                    var x = 0
                    while x < width {
                        func sample(_ c: Int) -> UInt8 {
                            switch depth {
                            case 16: return row[(x * channels + c) * 2]
                            case 8: return row[x * channels + c]
                            default:
                                let bit = x * depth
                                let v = (row[bit / 8] >> UInt8(8 - depth - bit % 8)) & UInt8((1 << depth) - 1)
                                return colorType == 3 ? v : UInt8(Int(v) * 255 / ((1 << depth) - 1))
                            }
                        }
                        let o = op + (y * width + x) * 4
                        switch colorType {
                        case 0:
                            let g = sample(0); o[0] = g; o[1] = g; o[2] = g
                        case 2:
                            o[0] = sample(0); o[1] = sample(1); o[2] = sample(2)
                        case 3:
                            let i = Int(sample(0))
                            guard i * 3 + 2 < palette.count else { badPalette = true; return }
                            o[0] = palette[i * 3]; o[1] = palette[i * 3 + 1]; o[2] = palette[i * 3 + 2]
                            o[3] = i < trns.count ? trns[i] : 255
                        case 4:
                            let g = sample(0); o[0] = g; o[1] = g; o[2] = g; o[3] = sample(1)
                        default:
                            o[0] = sample(0); o[1] = sample(1); o[2] = sample(2); o[3] = sample(3)
                        }
                        x += 1
                    }
                    y += 1
                }
            }
        }
        if badPalette { throw ImageError("palette index out of range") }
        return Bitmap(width: width, height: height, pixels: out)
    }

    // Pointer loops: these run over every byte of every decoded image, and unspecialised
    // `for in` over ranges and array subscripts cost ~20x more in debug builds.
    static func unfilter(_ raw: [UInt8], into rows: inout [UInt8], stride: Int, height: Int, bpp: Int) throws(ImageError) {
        var badFilter: UInt8? = nil
        raw.withUnsafeBufferPointer { rawBuf in
            rows.withUnsafeMutableBufferPointer { rowBuf in
                let r = rawBuf.baseAddress!, out = rowBuf.baseAddress!
                var y = 0
                while y < height {
                    let f = r[y * (stride + 1)]
                    let src = r + y * (stride + 1) + 1
                    let dst = out + y * stride
                    let up = dst - stride
                    var i = 0
                    while i < stride {
                        let a = i >= bpp ? Int(dst[i - bpp]) : 0
                        let b = y > 0 ? Int(up[i]) : 0
                        let c = (i >= bpp && y > 0) ? Int(up[i - bpp]) : 0
                        let v: Int
                        switch f {
                        case 0: v = 0
                        case 1: v = a
                        case 2: v = b
                        case 3: v = (a + b) / 2
                        case 4:
                            let p = a + b - c
                            let pa = abs(p - a), pb = abs(p - b), pc = abs(p - c)
                            v = pa <= pb && pa <= pc ? a : (pb <= pc ? b : c)
                        default: badFilter = f; return
                        }
                        dst[i] = src[i] &+ UInt8(truncatingIfNeeded: v)
                        i += 1
                    }
                    y += 1
                }
            }
        }
        if let f = badFilter { throw ImageError("unknown row filter \(f)") }
    }

    static func isOpaqueGrey(_ image: Bitmap) -> Bool {
        image.pixels.withUnsafeBufferPointer { p in
            var i = 0
            while i + 3 < p.count {
                if p[i] != p[i + 1] || p[i] != p[i + 2] || p[i + 3] != 255 { return false }
                i += 4
            }
            return true
        }
    }

    /// Encodes as 8-bit RGBA (or grey when every pixel is opaque grey).
    public static func encode(_ image: Bitmap) -> [UInt8] {
        // Pointer loops: every byte runs through five filters; ranges and array subscripts are
        // ~20x slower in debug builds.
        let channels = PNG.isOpaqueGrey(image) ? 1 : 4
        let isGrey = channels == 1
        let stride = image.width * channels
        var raw = [UInt8](repeating: 0, count: (stride + 1) * image.height)
        var scratch = [UInt8](repeating: 0, count: stride * 4)
        image.pixels.withUnsafeBufferPointer { pixBuf in
            raw.withUnsafeMutableBufferPointer { rawBuf in
                scratch.withUnsafeMutableBufferPointer { scratchBuf in
                    let px = pixBuf.baseAddress!, out = rawBuf.baseAddress!
                    var prev = scratchBuf.baseAddress!, cur = prev + stride
                    let trial = cur + stride, best = trial + stride
                    var y = 0
                    while y < image.height {
                        let src = px + y * image.width * 4
                        if isGrey {
                            var x = 0
                            while x < image.width { cur[x] = src[x * 4]; x += 1 }
                        } else {
                            cur.update(from: src, count: stride)
                        }
                        // Pick the filter with the smallest sum of absolute values.
                        var bestFilter: UInt8 = 0, bestScore = Int.max, f = 0
                        while f < 5 {
                            var score = 0, i = 0
                            while i < stride {
                                let a = i >= channels ? Int(cur[i - channels]) : 0
                                let b = Int(prev[i])
                                let c = i >= channels ? Int(prev[i - channels]) : 0
                                let pred: Int
                                switch f {
                                case 0: pred = 0
                                case 1: pred = a
                                case 2: pred = b
                                case 3: pred = (a + b) / 2
                                default:
                                    let p = a + b - c
                                    let pa = abs(p - a), pb = abs(p - b), pc = abs(p - c)
                                    pred = pa <= pb && pa <= pc ? a : (pb <= pc ? b : c)
                                }
                                let v = cur[i] &- UInt8(truncatingIfNeeded: pred)
                                trial[i] = v
                                score += v < 128 ? Int(v) : 256 - Int(v)
                                i += 1
                            }
                            if score < bestScore {
                                bestScore = score; bestFilter = UInt8(f)
                                best.update(from: trial, count: stride)
                            }
                            f += 1
                        }
                        let row = out + y * (stride + 1)
                        row[0] = bestFilter
                        (row + 1).update(from: best, count: stride)
                        swap(&prev, &cur)
                        y += 1
                    }
                }
            }
        }
        var out = signature
        func chunk(_ type: String, _ body: [UInt8]) {
            out.append(u32: UInt32(body.count))
            let t = Array(type.utf8)
            out.append(contentsOf: t)
            out.append(contentsOf: body)
            out.append(u32: Checksum.crc32(body, continuing: Checksum.crc32(t)))
        }
        var ihdr: [UInt8] = []
        ihdr.append(u32: UInt32(image.width)); ihdr.append(u32: UInt32(image.height))
        ihdr.append(contentsOf: [8, isGrey ? 0 : 6, 0, 0, 0])
        chunk("IHDR", ihdr)
        // sRGB, perceptual intent.
        chunk("sRGB", [0])
        chunk("IDAT", Zlib.compress(raw))
        chunk("IEND", [])
        return out
    }
}
