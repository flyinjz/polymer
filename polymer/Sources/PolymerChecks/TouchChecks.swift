// Touch input through `WindowHost`: taps, scrolls that follow the finger, flings,
// long presses that open the context menu, drags, and the safe area.
import PolymerApp
import PolymerBase
import PolymerPlatform
import PolymerText
import PolymerUI

@MainActor
final class TouchProbe {
    var taps: [Int] = []
    var drags: [Size] = []
}

@MainActor let touchChecks: [Check] = [
    Check("ui.touch") { c in
        let probe = TouchProbe()
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        // Rows 40 pt tall in a 200 pt list; a drag strip at the bottom, outside the list.
        let host = WindowHost(windowConfig: WindowConfig(initialSize: Size(width: 200, height: 260))) {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(0..<40) { i in
                            Button { probe.taps.append(i) } label: { Rectangle().frame(width: 200, height: 40) }
                                .contextMenu { Button("Play Next") {} }
                        }
                    }
                }
                .frame(width: 200, height: 200)
                Rectangle()
                    .frame(width: 200, height: 60)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { probe.drags.append($0.translation) })
            }
            .font(font)
        }
        host.handle(.resized(size: Size(width: 200, height: 260), scale: 2))
        @MainActor func touch(_ phase: TouchPhase, _ y: Double, _ t: Double, x: Double = 50) { host.handle(.touch(phase, Point(x: x, y: y), time: t)) }
        @MainActor func tap(_ y: Double, _ t: Double) { touch(.began, y, t); touch(.ended, y, t + 0.05) }

        // 1. A tap runs the button under it.
        tap(20, 0)
        c.expectEqual(probe.taps, [0], "a tap runs the row under the finger")

        // 2. A move within the slop does not scroll; past it the content follows the finger exactly.
        touch(.began, 150, 1.0)
        touch(.moved, 145, 1.01)
        c.expectEqual(host.touch.mode, .pressed, "a move inside the slop is still a press")
        touch(.moved, 50, 1.05)
        c.expectEqual(host.touch.mode, .scrolling, "past the slop it scrolls")
        touch(.ended, 50, 1.5)
        c.expectEqual(probe.taps, [0], "a scroll runs no row")
        c.expect(!host.needsAnimation, "a finger that rested before lifting does not fling")
        tap(20, 2.0)
        c.expectEqual(probe.taps.last, 3, "the list moved by the finger's 100 pt")

        // 3. A quick swipe flings on: the list keeps moving after the finger lifts.
        touch(.began, 180, 3.0)
        touch(.moved, 150, 3.02)
        touch(.moved, 110, 3.04)
        touch(.moved, 70, 3.06)
        touch(.ended, 70, 3.07)
        c.expect(host.needsAnimation, "a swipe flings")
        for _ in 0..<120 { host.handle(.tick(dt: 1.0 / 60)) }
        tap(20, 6.0)
        c.expect((probe.taps.last ?? 0) > 6, "the fling carried the list past where the finger left it (row \(probe.taps.last ?? -1))")

        // 4. A long press opens the context menu and runs nothing when lifted.
        let before = probe.taps.count
        touch(.began, 100, 7.0)
        c.expect(host.needsAnimation, "a resting finger keeps ticks coming for the long press")
        host.handle(.tick(dt: 0.3))
        c.expect(!host.tree.hasOpenContextMenu, "no menu before the long press time")
        host.handle(.tick(dt: 0.3))
        c.expect(host.tree.hasOpenContextMenu, "a long press opens the context menu")
        touch(.ended, 100, 7.7)
        c.expectEqual(probe.taps.count, before, "lifting after a long press runs nothing")
        c.expect(host.tree.hasOpenContextMenu, "and the menu stays open")
        tap(250, 8.0)
        c.expect(!host.tree.hasOpenContextMenu, "a tap outside closes the menu")

        // 5. A drag gesture under the finger takes it, from the first move.
        touch(.began, 230, 9.0)
        c.expectEqual(host.touch.mode, .dragging, "a drag gesture takes the touch")
        touch(.moved, 230, 9.02, x: 120)
        touch(.ended, 230, 9.04, x: 120)
        c.expectEqual(probe.drags.last, Size(width: 70, height: 0), "the drag follows the finger")

        // 6. A cancelled touch runs nothing.
        let n = probe.taps.count
        touch(.began, 20, 10.0)
        touch(.cancelled, 20, 10.01)
        c.expectEqual(probe.taps.count, n, "a cancelled touch runs nothing")

        // 7. The safe area reaches the views.
        host.handle(.safeAreaChanged(EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)))
        c.expectEqual(host.tree.environment.safeAreaInsets, EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0), "safe area insets reach the environment")
    },
    Check("ui.touch-axis") { c in
        // Rows that swipe sideways in a list that scrolls up and down.
        let probe = TouchProbe()
        let host = WindowHost(windowConfig: WindowConfig(initialSize: Size(width: 200, height: 200))) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(0..<40) { i in
                        Rectangle().frame(width: 200, height: 40)
                            .gesture(DragGesture(minimumDistance: 10).touchAxis(.horizontal).onChanged { probe.drags.append($0.translation) })
                            .onTapGesture { probe.taps.append(i) }
                    }
                }
            }
            .frame(width: 200, height: 200)
        }
        host.handle(.resized(size: Size(width: 200, height: 200), scale: 2))
        @MainActor func touch(_ phase: TouchPhase, _ x: Double, _ y: Double, _ t: Double) { host.handle(.touch(phase, Point(x: x, y: y), time: t)) }
        // Up and down: the list scrolls and no row is dragged.
        touch(.began, 100, 150, 0)
        c.expectEqual(host.touch.mode, .pressed, "a sideways-only drag waits to see the finger's way")
        touch(.moved, 102, 120, 0.02); touch(.moved, 102, 70, 0.05)
        c.expectEqual(host.touch.mode, .scrolling, "a vertical finger scrolls the list")
        touch(.ended, 102, 70, 0.3)
        c.expect(probe.drags.isEmpty, "no row was dragged: \(probe.drags)")
        // Sideways: the row under the finger is dragged.
        touch(.began, 150, 20, 1.0)
        touch(.moved, 120, 22, 1.02); touch(.moved, 80, 23, 1.05)
        c.expectEqual(host.touch.mode, .dragging, "a sideways finger drags the row")
        touch(.ended, 80, 23, 1.07)
        c.expectEqual(probe.drags.last, Size(width: -70, height: 3), "the drag follows the finger from where it went down")
        // A tap still taps.
        let before = probe.taps.count
        touch(.began, 100, 100, 2.0); touch(.ended, 100, 100, 2.05)
        c.expectEqual(probe.taps.count, before + 1, "a tap on a swipeable row runs it")
    },
]
