import Polymer

/// The app's horizontal slider (meimei `MinimalSlider`, line style): a thin line that thickens
/// by a point under the pointer or while dragged, when a small square knob shows at the value.
/// Press or drag anywhere on it to set the value; Left and Right step it by a twentieth.
/// `editing` reports a drag's start and end; `commit` gets the value the drag ended on.
struct BarSlider: View, Equatable {
    let value: Double
    let range: ClosedRange<Double>
    let width: Double
    var editing: (@MainActor (Bool) -> Void)? = nil
    let set: @MainActor (Double) -> Void
    var commit: (@MainActor (Double) -> Void)? = nil
    @State private var anchor = FrameAnchor()
    @State private var hovering = false
    @State private var dragging = false
    @State private var last = 0.0

    /// Compared without its actions (each slider's actions are fixed).
    nonisolated static func == (a: BarSlider, b: BarSlider) -> Bool { a.value == b.value && a.range == b.range && a.width == b.width }

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? min(max((value - range.lowerBound) / span, 0), 1) : 0
    }

    var body: some View {
        let active = hovering || dragging
        let thickness = active ? 4.0 : 3.0, x = width * fraction
        ZStack(alignment: .leading) {
            Color(white: 1, opacity: 0.14).frame(width: width, height: thickness)
            Color(white: 1, opacity: active ? 0.9 : 0.62).frame(width: max(thickness, x), height: thickness)
            if active {
                Color(white: 1).frame(width: 11, height: 11)
                    .shadow(color: Color(white: 0, opacity: 0.3), radius: 1.5, x: 0, y: 0.5)
                    .offset(x: x - 5.5)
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
