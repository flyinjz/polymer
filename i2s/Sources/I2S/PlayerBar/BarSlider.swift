import Polymer

/// The player's scrubber and volume: a thin rounded line that thickens by a point under the
/// pointer or while dragged, when a round knob shows at the value. Settings and Customize use
/// Polymer's `PolymerSlider`, which always shows its thumb.
/// Press or drag anywhere on it to set the value; Left and Right step it by a twentieth.
/// `editing` reports a drag's start and end; `commit` gets the value the drag ended on.
struct BarSlider: View, Equatable {
    let value: Double
    let range: ClosedRange<Double>
    let width: Double
    /// The played part's colour; nil draws it in white.
    var tint: Color? = nil
    var editing: (@MainActor (Bool) -> Void)? = nil
    let set: @MainActor (Double) -> Void
    var commit: (@MainActor (Double) -> Void)? = nil
    @State private var anchor = FrameAnchor()
    @State private var hovering = false
    @State private var dragging = false
    @State private var last = 0.0

    /// Compared without its actions (each slider's actions are fixed).
    nonisolated static func == (a: BarSlider, b: BarSlider) -> Bool { a.value == b.value && a.range == b.range && a.width == b.width && a.tint == b.tint }

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? min(max((value - range.lowerBound) / span, 0), 1) : 0
    }

    var body: some View {
        let active = hovering || dragging
        let thickness = active ? 4.0 : 3.0, x = width * fraction
        ZStack(alignment: .leading) {
            Capsule().foregroundStyle(Color(white: 1, opacity: 0.16)).frame(width: width, height: thickness)
            Capsule().foregroundStyle(tint ?? Color(white: 1, opacity: active ? 0.92 : 0.66)).frame(width: max(thickness, x), height: thickness)
            if active {
                Circle().foregroundStyle(Color(white: 1)).frame(width: 12, height: 12)
                    .shadow(color: Color(white: 0, opacity: 0.35), radius: 2, x: 0, y: 1)
                    .offset(x: min(max(x - 6, -2), width - 10))
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: active)
        .frame(width: width, height: 14, alignment: .leading)
        .background(Color(white: 0, opacity: 0.0001))
        .frameAnchor(anchor)
        .onHover { hovering = $0 }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                guard let f = anchor.frame, f.width > 0 else { return }
                if !dragging { dragging = true; editing?(true) }
                let t = min(max((drag.location.x - f.minX) / f.width, 0), 1)
                last = range.lowerBound + t * (range.upperBound - range.lowerBound)
                set(last)
            }
            .onEnded { _ in
                dragging = false
                commit?(last)
                editing?(false)
            })
        .focusable()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            let step = (range.upperBound - range.lowerBound) / 20
            set(min(max(value + (press.key == .rightArrow ? step : -step), range.lowerBound), range.upperBound))
            return .handled
        }
    }
}
