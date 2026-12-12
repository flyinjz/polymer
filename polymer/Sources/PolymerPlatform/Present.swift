// What a window's present path must copy each frame, and how a backend reports what a
// present cost, so `polymer check platform.present*` can measure it without a window.
import PolymerBase

/// The pixels each of a window's present buffers still lacks. A window that presents
/// from a ring of buffers (so it never writes one the compositor is reading) brings the
/// buffer it is about to show up to date by copying only what changed since that buffer
/// was last written: the frame's damage plus the damage of the frames it missed.
/// Keeps its arrays between frames: no allocation once warm.
public struct PresentDamage: Sendable {
    /// Per buffer, rectangles (pixels) it must copy before it shows the latest frame.
    public private(set) var missing: [[PixelRect]]
    /// More rectangles than this per buffer collapse to their bounding box.
    public static let maxRects = 8

    public init(buffers: Int) {
        missing = Array(repeating: [], count: buffers)
        for i in missing.indices { missing[i].reserveCapacity(Self.maxRects) }
    }

    /// Every buffer must copy all of `bounds` (new size, new buffers).
    public mutating func invalidateAll(_ bounds: PixelRect) {
        for i in missing.indices {
            missing[i].removeAll(keepingCapacity: true)
            if !bounds.isEmpty { missing[i].append(bounds) }
        }
    }

    /// Records a frame's changed pixels (`nil`: all of `bounds`) for every buffer.
    public mutating func add(_ damage: [PixelRect]?, bounds: PixelRect) {
        guard let damage else { invalidateAll(bounds); return }
        for r in damage {
            let r = r.inside(bounds)
            guard !r.isEmpty else { continue }
            for i in missing.indices { Self.insert(r, into: &missing[i]) }
        }
    }

    /// Hands buffer `i`'s rectangles to `body` and forgets them (the buffer is now current).
    public mutating func take(_ i: Int, _ body: ([PixelRect]) -> Void) {
        body(missing[i])
        missing[i].removeAll(keepingCapacity: true)
    }

    private static func insert(_ r: PixelRect, into list: inout [PixelRect]) {
        for (k, e) in list.enumerated() {
            if e.covers(r) { return }
            if r.covers(e) { list[k] = r; return }
        }
        if list.count < maxRects { list.append(r); return }
        // Full: join `r` to the rectangle that grows least by it.
        var best = 0, bestGrowth = Int.max
        for (k, e) in list.enumerated() {
            let growth = e.joined(r).area - e.area
            if growth < bestGrowth { best = k; bestGrowth = growth }
        }
        list[best] = list[best].joined(r)
    }
}

extension PixelRect {
    fileprivate func inside(_ r: PixelRect) -> PixelRect {
        let x0 = max(r.x, x), y0 = max(r.y, y)
        let x1 = min(r.x + r.width, x + width), y1 = min(r.y + r.height, y + height)
        return PixelRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }
    fileprivate func covers(_ r: PixelRect) -> Bool {
        x <= r.x && y <= r.y && x + width >= r.x + r.width && y + height >= r.y + r.height
    }
    fileprivate var area: Int { width * height }
    fileprivate func joined(_ r: PixelRect) -> PixelRect {
        let x0 = min(x, r.x), y0 = min(y, r.y)
        return PixelRect(x: x0, y: y0, width: max(x + width, r.x + r.width) - x0, height: max(y + height, r.y + r.height) - y0)
    }
}

/// What presenting a series of frames cost, from `WindowRunner.presentProbe`.
public struct PresentProbeReport: Sendable {
    /// Per frame: bytes written into present buffers (0 when the frame changed nothing).
    public var bytesCopied: [Int] = []
    /// Per frame: heap blocks allocated by the copy (after the first frame of a size).
    public var copyAllocations: [Int] = []
    /// Per frame: the presented picture read back (straight-alpha RGBA, top row first),
    /// or empty when the backend cannot read it back.
    public var readback: [[UInt8]] = []
    /// Per frame: nanoseconds spent copying into the present buffer.
    public var copyNanoseconds: [Int] = []
    /// Present buffers created over the whole run (a resize within capacity creates none).
    public var buffersCreated = 0
    /// Free-form facts for the check's notes.
    public var notes: [String] = []
    public init() {}
}

extension WindowRunner {
    /// Presents `frames` through this backend's real present path into an offscreen target
    /// (no window opens) and reports the cost; `flippedHost` hosts the present layer in a
    /// y-down parent, as a flipped view does. Nil when the backend has no such path.
    @MainActor
    public func presentProbe(_ frames: [FrameBuffer], flippedHost: Bool) -> PresentProbeReport? { nil }
}
