import Polymer

/// A thin bar with no thumb: the filled part is the value. Press or drag anywhere on it to set
/// the value; Left and Right step it by a twentieth.
struct BarSlider: View, Equatable {
    let value: Double
    let range: ClosedRange<Double>
    let width: Double
    let set: @MainActor (Double) -> Void
    @State private var anchor = FrameAnchor()

    /// Compared without `set` (each slider's action is fixed).
    nonisolated static func == (a: BarSlider, b: BarSlider) -> Bool { a.value == b.value && a.range == b.range && a.width == b.width }

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? min(max((value - range.lowerBound) / span, 0), 1) : 0
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Color(white: 1, opacity: 0.13).frame(width: width, height: 3)
            Color(white: 1, opacity: 0.62).frame(width: width * fraction, height: 3)
        }
        .frame(width: width, height: 14, alignment: .leading)
        .background(Color(white: 0, opacity: 0.0001))
        .frameAnchor(anchor)
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            guard let f = anchor.frame, f.width > 0 else { return }
            let t = min(max((drag.location.x - f.minX) / f.width, 0), 1)
            set(range.lowerBound + t * (range.upperBound - range.lowerBound))
        })
        .focusable()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            let step = (range.upperBound - range.lowerBound) / 20
            set(min(max(value + (press.key == .rightArrow ? step : -step), range.lowerBound), range.upperBound))
            return .handled
        }
    }
}
