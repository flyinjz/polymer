// Radix-2 fast Fourier transform for spectrum displays and analysis, 64-bit float.
import PolymerBase

/// In-place iterative radix-2 FFT of a fixed power-of-two size. Twiddles, the bit-reversal
/// table, the Hann window and scratch are built once in `init`; `forward` and
/// `magnitudes(of:into:)` allocate nothing, so they may run on any thread that owns the value.
public final class FFT {
    /// Points per transform (a power of two, at least 2).
    public let size: Int
    private let cosTable: [Double]
    private let sinTable: [Double]
    private let reversed: [Int]
    /// Hann window, `size` points, normalised so a full-scale sine reads 1 (0 dB) at its bin.
    public let window: [Double]
    private var re: [Double]
    private var im: [Double]

    public init(size: Int) {
        precondition(size >= 2 && size & (size - 1) == 0, "FFT size must be a power of two (got \(size))")
        self.size = size
        var c = [Double](repeating: 0, count: size / 2), s = c
        for k in 0..<size / 2 {
            let a = -2.0 * Double.pi * Double(k) / Double(size)
            c[k] = Math.cos(a); s[k] = Math.sin(a)
        }
        cosTable = c; sinTable = s
        var bits = 0
        while 1 << bits < size { bits += 1 }
        reversed = (0..<size).map { i in
            var r = 0, v = i
            for _ in 0..<bits { r = (r << 1) | (v & 1); v >>= 1 }
            return r
        }
        var w = (0..<size).map { 0.5 - 0.5 * Math.cos(2.0 * Double.pi * Double($0) / Double(size)) }
        let sum = w.reduce(0, +)
        for i in w.indices { w[i] *= 2.0 / sum }
        window = w
        re = [Double](repeating: 0, count: size)
        im = re
    }

    /// Transforms `real` and `imag` (each `size` long) in place: X[k] = sum x[n] e^(-2 pi i k n / N).
    public func forward(real: UnsafeMutableBufferPointer<Double>, imag: UnsafeMutableBufferPointer<Double>) {
        precondition(real.count >= size && imag.count >= size)
        for i in 0..<size {
            let j = reversed[i]
            if j > i { real.swapAt(i, j); imag.swapAt(i, j) }
        }
        var half = 1
        while half < size {
            let step = size / (half * 2)
            var start = 0
            while start < size {
                for k in 0..<half {
                    let wr = cosTable[k * step], wi = sinTable[k * step]
                    let a = start + k, b = a + half
                    let tr = wr * real[b] - wi * imag[b]
                    let ti = wr * imag[b] + wi * real[b]
                    real[b] = real[a] - tr; imag[b] = imag[a] - ti
                    real[a] += tr; imag[a] += ti
                }
                start += half * 2
            }
            half *= 2
        }
    }

    /// Windowed magnitude spectrum of the last `size` samples of `samples` (zero-padded at the
    /// front when shorter): `out[k]` for bins 0..<size/2 (bin k is k * rate / size Hz), linear,
    /// 1 for a full-scale sine centred on a bin.
    public func magnitudes(of samples: UnsafeBufferPointer<Double>, into out: UnsafeMutableBufferPointer<Double>) {
        let n = min(samples.count, size), pad = size - n
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { i in
                for k in 0..<size {
                    r[k] = k < pad ? 0 : samples[samples.count - size + k] * window[k]
                    i[k] = 0
                }
                forward(real: r, imag: i)
                for k in 0..<min(out.count, size / 2) {
                    out[k] = (r[k] * r[k] + i[k] * i[k]).squareRoot()
                }
            }
        }
    }
}
