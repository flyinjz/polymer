// A live view tree: keeps the nodes of a root view, re-evaluates the views
// whose state changed, lays out, draws, and takes input. Windows and the
// headless tools both drive one of these.
import PolymerBase
import PolymerText
import PolymerRender
import Synchronization

@MainActor
public final class ViewTree {
    let state = TreeState()
    private let glyphCache = GlyphCache()
    var root: Node?
    private var resolveRoot: (Node?, ResolveContext) -> Node
    private var needsResolve = true
    private var needsLayout = true
    /// Where the pointer is (screen points), nil when outside.
    var pointer: Point?
    /// The button or tap handler the pointer went down on.
    private weak var pressedNode: Node?
    /// Modifier keys and click count of the last `pointerDown`, given to `.onClick` handlers.
    private var pressModifiers: EventModifiers = []
    private var pressCount = 1
    /// Modifier keys the host last reported held; used by `scroll(at:dx:dy:)`.
    public var modifierFlags: EventModifiers = []
    /// Active drag gesture session (candidate or in-progress).
    var activeDrag: ActiveDragSession?
    /// Active text control being pointer-dragged for caret/selection.
    private weak var activeTextNode: (any TextEditableNode)?
    /// Currently open context menu overlay, if any.
    var contextMenuRoot: Node?
    private var contextMenuAnchor: Point = .zero
    private weak var contextMenuSource: ContextMenuNode?
    /// Menus under the open one: a menu opened from inside a popover stacks on it.
    private var menuParents: [MenuLevel] = []
    private struct MenuLevel {
        let root: Node
        let anchor: Point
        weak var source: ContextMenuNode?
    }
    /// The last frame: what it drew, its pixels and background.
    private var lastList: DisplayList?
    private var spareList: DisplayList?
    /// The float strip frames are drawn in (`render`), and its kept blurs.
    private var strip: PolymerRender.Canvas?
    /// Where blurs taller than a strip are made; kept while they are being made frame after frame.
    private var blurStrip: PolymerRender.Canvas?
    /// The strip canvases of the other threads a frame is drawn on (`drawStrips`).
    private var stripLanes: [StripLane] = []
    /// The last frame as 8-bit pixels; only the parts that changed are drawn again.
    private var frameBitmap: Bitmap?
    private var frameBackground: Color?
    private var frameScale: Double?

    /// True while a context menu overlay is currently open.
    public var hasOpenContextMenu: Bool { contextMenuRoot != nil }

    /// Pixel rectangles the last `render()` drew: the whole image the first
    /// time (or after a size or background change), then only what changed
    /// since the frame before; empty when nothing did.
    public private(set) var damage: [PixelRect] = []
    /// In-place pixel copies the last `render()` used for scrolled viewports.
    public private(set) var scrollBlits: [ScrollBlit] = []
    /// What the last `render()` drew, in drawing order.
    public var displayList: DisplayList? { lastList }
    /// Leading items of the last frame drawn from a kept backdrop (`Canvas.backdropBackground`):
    /// always 0 now that frames are drawn in strips, which keep no whole-window backdrop.
    public var keptBackdropItemCount: Int { 0 }

    /// Environment of the root view. `displayScale` is the pixels per point images are drawn at.
    public var environment: EnvironmentValues { didSet { needsResolve = true } }
    /// Size offered to the root view; nil in a dimension uses the view's ideal size.
    public var proposedSize: ProposedViewSize = .unspecified { didSet { needsLayout = true } }
    /// Size the root view chose, in points. Valid after `update()`.
    public private(set) var size: Size = .zero

    public init<Root: View>(_ root: Root, environment: EnvironmentValues = EnvironmentValues()) {
        resolveRoot = { existing, c in reconcile(root, existing, c) }
        self.environment = environment
    }

    /// Replaces the root view. State is kept where the new view has the same structure.
    public func setRoot<Root: View>(_ root: Root) {
        resolveRoot = { existing, c in reconcile(root, existing, c) }
        needsResolve = true
    }

    /// True when `update()` has work to do.
    public var needsUpdate: Bool { needsResolve || needsLayout || state.layoutRequested || !state.queue.isEmpty }

    /// Called, possibly from another thread, when a view's state changed and
    /// the tree needs an `update()`. A window uses it to schedule a frame.
    public func onInvalidate(_ handler: (@Sendable () -> Void)?) { state.queue.onPush(handler) }

    /// Number of view bodies evaluated since the tree was made.
    public var bodyEvaluations: Int { state.bodyEvaluations }

    /// Set to `[]` to record the type of every view whose body is evaluated (for finding
    /// what a change re-evaluates); nil records nothing.
    public var bodyLog: [String]? {
        get { state.bodyLog }
        set { state.bodyLog = newValue }
    }

    /// Re-evaluates the views whose state changed and lays the tree out.
    /// Returns true when anything was evaluated.
    @discardableResult
    public func update() -> Bool {
        var changed = updateOnce()
        // Size-change actions queued by layout: run them and lay out what they changed.
        for _ in 0..<4 where !state.pendingCallbacks.isEmpty {
            if updateOnce() { changed = true }
        }
        // Views may have set a @FocusState, or the focused view may have left; settle focus, then evaluate what that changed.
        for _ in 0..<4 {
            if !state.syncFocus(root: root) { break }
            if updateOnce() { changed = true }
        }
        return changed
    }

    private func updateOnce() -> Bool {
        var changed = false
        if needsResolve {
            needsResolve = false
            let c = ResolveContext(environment: environment, stackAxis: nil, tree: state, host: nil)
            let new = resolveRoot(root, c)
            state.initialResolve = false
            if new !== root { root?.unmount(); root = new }
            changed = true
        }
        var rounds = 0
        while true {
            let pending = state.queue.drain()
            if pending.isEmpty {
                // Drain deferred callbacks (e.g. .onChange); if they mutate state, loop again.
                if state.pendingCallbacks.isEmpty { break }
                let callbacks = state.pendingCallbacks
                state.pendingCallbacks.removeAll(keepingCapacity: true)
                for cb in callbacks { cb() }
                continue
            }
            rounds += 1
            if rounds > 64 {
                Logger("PolymerUI").error("A view changes state every time its body runs, so the tree never settles. Change state in actions (button handlers, callbacks), not in body.")
                break
            }
            var hosts: [any ViewHost] = []
            for (inv, anim) in pending {
                if let h = inv.host {
                    if let anim { h.pendingAnimation = anim }
                    if !h.isDirty { h.isDirty = true; hosts.append(h) }
                }
            }
            // Outer views first: evaluating one brings the views inside it up to date too.
            hosts.sort { $0.depth < $1.depth }
            for h in hosts where h.isDirty { h.reevaluate(); changed = true }
            if !state.pendingCallbacks.isEmpty {
                let callbacks = state.pendingCallbacks
                state.pendingCallbacks.removeAll(keepingCapacity: true)
                for cb in callbacks { cb() }
            }
        }
        if changed || needsLayout || state.layoutRequested { layout() }
        return changed
    }

    private func layout() {
        needsLayout = false
        guard let root else { state.layoutRequested = false; return }
        let scale = environment.displayScale
        // A lazy stack asks for another pass when rows it built were not the
        // size it estimated; that settles after a pass or two.
        for _ in 0..<8 {
            state.layoutRequested = false
            var s = root.measure(proposedSize)
            s = Size(width: (s.width * scale).rounded(.up) / scale, height: (s.height * scale).rounded(.up) / scale)
            root.place(Rect(origin: .zero, size: s))
            size = s
            layoutContextMenu()
            if !state.layoutRequested { return }
        }
        state.layoutRequested = false
        Logger("PolymerUI").error("Layout did not settle after 8 passes: a row in a lazy stack changes size every time it is measured. Give rows a size that depends only on their content and the width offered.")
    }

    private func layoutContextMenu() {
        for m in menuParents { _ = place(m.root, at: m.anchor) }
        guard let menu = contextMenuRoot else { return }
        if let src = contextMenuSource, !src.isMounted {
            dismissContextMenu()
            return
        }
        // A menu that shows itself elsewhere (PolymerDesign's popup layer) leaves nothing here.
        if !place(menu, at: contextMenuAnchor) { dismissContextMenu() }
    }

    /// Places a menu at `anchor`, kept inside the window; false when it has no size.
    private func place(_ menu: Node, at anchor: Point) -> Bool {
        let scale = environment.displayScale
        var ms = menu.measure(.unspecified)
        if ms.width <= 0 || ms.height <= 0 { return false }
        ms = Size(width: (ms.width * scale).rounded(.up) / scale, height: (ms.height * scale).rounded(.up) / scale)
        let mx = max(0, min(anchor.x, max(0, size.width - ms.width)))
        let my = max(0, min(anchor.y, max(0, size.height - ms.height)))
        menu.place(Rect(origin: Point(x: mx, y: my), size: ms))
        return true
    }

    /// Records the current tree into a `DisplayList` without touching the CPU canvas.
    /// Used by GPU window presentation so no CPU framebuffer is allocated or rasterised.
    public func recordDisplayList() -> DisplayList {
        update()
        let list = record()
        spareList = lastList
        lastList = list
        return list
    }

    /// The tree as a display list; the caller makes it `lastList` when done.
    private func record() -> DisplayList {
        let scale = environment.displayScale
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        var list = spareList.flatMap { $0.width == w && $0.height == h && $0.scale == scale ? $0 : nil }
            ?? DisplayList(width: w, height: h, scale: scale)
        spareList = nil
        list.removeAll()
        state.floating.removeAll(keepingCapacity: true)
        root?.draw(&list)
        // An open menu covers the labels of what is under it.
        if contextMenuRoot != nil { state.floating.removeAll(keepingCapacity: true) }
        if !state.leaving.isEmpty || state.drag != nil { state.drawOverlays(&list) }
        for m in menuParents { m.root.draw(&list) }
        contextMenuRoot?.draw(&list)
        for f in state.floating { f.drawLabel(&list, window: size) }
        return list
    }

    /// Draws the tree into an image of the root's size at the display scale.
    ///
    /// The tree is recorded as a display list and compared with the last
    /// frame's; only the pixels that can differ (`damage`) are drawn again
    /// into the kept image. The result is identical to drawing everything.
    ///
    /// The damage is drawn `stripRows` rows at a time into a float strip and converted into the
    /// kept 8-bit image, so no whole-window float buffer exists (it was 16 bytes a pixel, plus a
    /// kept backdrop of the same size). A region drawn alone matches the whole image there, so the
    /// strips add up to the same pixels. A backdrop blur taller than a strip is made first, from the
    /// items under it drawn over its bounds (`Canvas.backdropBlur(of:at:blurs:background:)`).
    public func render(background: Color = .clear) -> Bitmap {
        update()
        let list = record()
        let w = list.width, h = list.height, scale = list.scale
        var canvas = strip ?? {
            var c = PolymerRender.Canvas(width: 0, height: 0, scale: scale)
            c.glyphCache = glyphCache
            c.keepsBlurs = true
            c.cachesMasks = true
            c.makesBlurs = false   // `prepareBlurs` makes every blur a frame needs
            return c
        }()
        strip = nil
        canvas.resize(width: w, height: h, scale: scale)
        var bitmap = frameBitmap ?? Bitmap(width: 0, height: 0)
        frameBitmap = nil   // the only reference once the caller let go of the last frame: drawing doesn't copy it
        var regions: [PixelRect]
        if bitmap.width == w, bitmap.height == h, frameScale == scale, frameBackground == background, let old = lastList {
            let plan = list.damagePlan(since: old)
            scrollBlits = plan.blits
            damage = plan.damage
            for b in plan.blits { bitmap.scroll(b.rect, dx: b.dx, dy: b.dy) }
            regions = plan.damage
        } else {
            bitmap.resize(width: w, height: h)
            scrollBlits = []
            damage = w > 0 && h > 0 ? [list.fullRect] : []
            regions = damage
        }
        canvas.ditherGlass(of: list)
        // Moved glass carries the noise of where it was: draw it again where it is now.
        if !scrollBlits.isEmpty {
            for g in canvas.ditherRects {
                for b in scrollBlits {
                    let moved = g.clamped(to: b.rect)
                    if !moved.isEmpty { regions.append(moved) }
                }
            }
        }
        if !regions.isEmpty {
            prepareBlurs(list, regions: regions, canvas: &canvas, background: background)
            var strips: [PixelRect] = []
            for r in regions {
                var y = r.y
                while y < r.y + r.height {
                    strips.append(PixelRect(x: r.x, y: y, width: r.width, height: min(Self.stripRows, r.y + r.height - y)))
                    y += Self.stripRows
                }
            }
            let lanes = min(Self.parallelWork.width, Self.maxLanes, strips.count)
            if lanes > 1, !Self.overlap(strips) {
                drawStrips(strips, lanes: lanes, list: list, canvas: &canvas, bitmap: &bitmap, background: background)
            } else {
                canvas.forgetMasks()
                for band in strips {
                    canvas.store(only: band, background: background)
                    canvas.draw(list, in: band)
                    canvas.copy(band, into: &bitmap)
                }
                canvas.forgetMasks()
            }
        }
        canvas.keepBlurs(of: list)
        strip = canvas
        frameBitmap = bitmap
        frameBackground = background
        frameScale = scale
        spareList = lastList
        lastList = list
        return bitmap
    }

    /// Rows of the float strip a frame is drawn in.
    static let stripRows = 32
    /// At most this many threads draw a frame. Each lane keeps a strip canvas (16 bytes a pixel by
    /// `stripRows` rows of the window) and a glyph cache of its own, about 3.3 MB at 2480 pixels wide,
    /// so one lane per logical processor would cost a 16-thread PC about 50 MB more than four.
    static let maxLanes = 4

    /// Where frames draw their strips at the same time; one after another until an app installs the
    /// OS's pool (`PolymerApplication.main` and the `polymer` command set `Platform.parallel`).
    nonisolated(unsafe) public static var parallelWork: any ParallelWork = SerialWork()

    /// True when two of `strips` share a pixel (then they are drawn one after another, since two
    /// threads would write the same bytes).
    private static func overlap(_ strips: [PixelRect]) -> Bool {
        for i in strips.indices {
            for j in strips.indices where j > i && !strips[i].clamped(to: strips[j]).isEmpty { return true }
        }
        return false
    }

    /// Draws `strips` on `lanes` threads, each with a strip canvas of its own (lane 0 uses the tree's),
    /// taking the next strip as it finishes one. Every blur is made already (`prepareBlurs`), so the
    /// lanes only read the kept ones; each has its own glyph and mask caches; each writes only its
    /// strips' rows of the frame. Same pixels as drawing them one after another.
    private func drawStrips(_ strips: [PixelRect], lanes: Int, list: DisplayList, canvas: inout PolymerRender.Canvas,
                            bitmap: inout Bitmap, background: Color) {
        while stripLanes.count < lanes - 1 {
            var c = PolymerRender.Canvas(width: 0, height: 0, scale: list.scale)
            c.glyphCache = GlyphCache()
            stripLanes.append(StripLane(canvas: c))
        }
        let first = StripLane(canvas: canvas)
        canvas = PolymerRender.Canvas(width: 0, height: 0, scale: list.scale)   // the lane holds the only copy
        let workers = [first] + stripLanes.prefix(lanes - 1)
        for (k, lane) in workers.enumerated() {
            lane.canvas.resize(width: list.width, height: list.height, scale: list.scale)
            lane.canvas.keepsBlurs = true
            lane.canvas.cachesMasks = true
            lane.canvas.makesBlurs = false
            if k > 0 { lane.canvas.adoptBlurs(from: first.canvas) }
            lane.canvas.ditherGlass(of: list)
            lane.canvas.forgetMasks()
        }
        bitmap.pixels.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            let job = StripJob(list: list, strips: strips, lanes: workers, background: background, base: base)
            Self.parallelWork.run(lanes) { lane in job.draw(lane: lane) }
        }
        for (k, lane) in workers.enumerated() {
            lane.canvas.forgetMasks()
            if k > 0 { lane.canvas.dropBlurs() }
        }
        canvas = first.canvas
        first.canvas = PolymerRender.Canvas(width: 0, height: 0, scale: list.scale)
    }

    /// Makes every blur `regions` need before any strip is drawn: a blur whose bounds a region covers
    /// (what is under it changed), or one with no kept result yet. Strips then only use kept blurs.
    private func prepareBlurs(_ list: DisplayList, regions: [PixelRect], canvas: inout PolymerRender.Canvas, background: Color) {
        let full = list.fullRect
        var made = false
        for k in list.items.indices {
            let item = list.items[k]
            guard case .backdropBlur = item.operation else { continue }
            let box = item.bounds.clamped(to: full)
            guard !box.isEmpty else { continue }
            // Made again when a region covers it (what is under it changed), else when none is kept.
            var needed = false
            for r in regions where !r.clamped(to: box).isEmpty {
                if r.clamped(to: box) == box || !canvas.keepsBlur(of: item) { needed = true }
            }
            guard needed else { continue }
            var scratch = blurStrip ?? {
                var c = PolymerRender.Canvas(width: 0, height: 0, scale: list.scale)
                c.glyphCache = glyphCache
                return c
            }()
            blurStrip = nil
            if let buf = scratch.backdropBlur(of: list, at: k, blurs: canvas, background: background) {
                canvas.keep(buf, asBlurOf: item)
            }
            blurStrip = scratch
            made = true
        }
        // Glass that keeps its backdrop needs no scratch: let its pixels go.
        if !made { blurStrip = nil }
    }

    /// The element tree as text: role, frame in points, and details, one element per line.
    public var elementTree: String {
        update()
        var out = ""
        root?.dump(into: &out, depth: 0, focused: state.focused)
        for m in menuParents { m.root.dump(into: &out, depth: 0, focused: state.focused) }
        contextMenuRoot?.dump(into: &out, depth: 0, focused: state.focused)
        return out
    }

    // MARK: Input

    /// Clicks at a point (points from the top-left): the pointer moves there,
    /// goes down and comes up. Returns true when a button or tap handler ran
    /// or focus moved.
    @discardableResult
    public func click(at point: Point, modifiers: EventModifiers = [], count: Int = 1) -> Bool {
        pointerMoved(to: point)
        let focusMoved = pointerDown(at: point, modifiers: modifiers, clickCount: count)
        return pointerUp(at: point) || focusMoved
    }

    /// The pointer moved to `point` (points from the top-left). Updates
    /// hover handlers, drag gestures, text drag selection, and whether a held button shows as pressed.
    public func pointerMoved(to point: Point) {
        update()
        pointer = point
        if var drag = activeDrag {
            if let node = drag.node, node.isMounted, node.isEnabled {
                let dx = point.x - drag.startLocation.x
                let dy = point.y - drag.startLocation.y
                let distance = (dx * dx + dy * dy).squareRoot()
                if !drag.isActive, distance >= node.gesture.minimumDistance {
                    drag.isActive = true
                    if node.priority != .simultaneous {
                        if let b = pressedNode as? TapNode, b.isButton { setPressed(b, false) }
                        pressedNode = nil
                    }
                }
                if drag.isActive {
                    let pred = Point(
                        x: point.x + (point.x - drag.lastLocation.x) * 2,
                        y: point.y + (point.y - drag.lastLocation.y) * 2
                    )
                    let value = DragGesture.Value(
                        startLocation: drag.startLocation,
                        location: point,
                        predictedEndLocation: pred,
                        modifiers: modifierFlags
                    )
                    drag.lastLocation = point
                    activeDrag = drag
                    node.gesture.onChangedAction?(value)
                } else {
                    activeDrag = drag
                }
            } else {
                activeDrag = nil
            }
        }
        if let textNode = activeTextNode, textNode.isMounted, textNode.isTextEditableEnabled {
            textNode.textPointerDragged(to: point)
        }
        if let b = pressedNode as? TapNode, b.isButton { setPressed(b, b.isUnderPointer(point)) }
        state.updateHover(point)
    }

    /// The pointer left the window: hover handlers are told it is gone and active drags end.
    public func pointerExited() {
        if let drag = activeDrag {
            activeDrag = nil
            if drag.isActive, let node = drag.node, node.isMounted, node.isEnabled {
                let value = DragGesture.Value(startLocation: drag.startLocation, location: drag.lastLocation)
                node.gesture.onEndedAction?(value)
            }
        }
        activeTextNode = nil
        pointer = nil
        state.updateHover(nil)
    }

    /// The pointer went down at `point`. A focusable view under it takes
    /// focus (buttons do not, as on macOS); a button under it shows as
    /// pressed. Returns true when focus moved or an open context menu was dismissed.
    @discardableResult
    public func pointerDown(at point: Point, modifiers: EventModifiers = [], clickCount: Int = 1) -> Bool {
        if pointer != point { pointerMoved(to: point) }
        for f in state.floating { f.dismissed = true }
        pressModifiers = modifiers
        pressCount = max(1, clickCount)
        activeDrag = nil
        activeTextNode = nil

        // A press outside the open menu closes it, and the menus it was opened from that the press
        // is outside of too; a press on one of those goes on to it.
        while contextMenuRoot != nil, contextMenuRoot?.hitTest(point) == nil, !menuParents.isEmpty,
              menuParents.contains(where: { $0.root.hitTest(point) != nil }) {
            dismissContextMenu()
        }
        var popoverHit: Node? = nil
        if let menu = contextMenuRoot {
            guard let hit = menu.hitTest(point) else {
                dismissAllContextMenus()
                return true
            }
            // A popover's controls work as in the window: fields focus, sliders drag, menu
            // buttons open on top of it.
            if (menu as? ContextMenuContainerNode)?.closesOnTap == false { popoverHit = hit }
        }
        if let menu = contextMenuRoot, popoverHit == nil, let hit = menu.hitTest(point) {
            var n: Node? = hit
            pressedNode = nil
            while let node = n {
                if let t = node as? TapNode, t.isButton, !t.isEnabled, !t.isInert { break }
                if node.tapAction != nil { pressedNode = node; break }
                n = node.parent
            }
            if let b = pressedNode as? TapNode, b.isButton { setPressed(b, true) }
            return false
        }

        let hit = popoverHit ?? root?.hitTest(point)
        // A `.popupMenu` around the press (with no tap handler nearer) opens below its view.
        var m = hit
        while let node = m {
            if node.tapAction != nil { break }
            if let cm = node as? ContextMenuNode, cm.opensOnPrimaryClick, cm.isEnabled {
                // A passthrough node inside a stack is not placed itself; what it contains is.
                let f = cm.flattened.reduce(Rect.zero) { $0.isEmpty ? $1.screenFrame : $0.union($1.screenFrame) }
                openMenu(cm, location: point, anchor: Point(x: f.minX, y: f.maxY))
                pressedNode = nil
                return true
            }
            m = node.parent
        }
        var focusMoved = false
        var n = hit
        while let node = n {
            if node.focusesOnClick {
                if state.focused !== node { state.setFocus(node); focusMoved = true }
                break
            }
            n = node.parent
        }

        // Caret placement / drag selection in TextField or TextEditor.
        n = hit
        while let node = n {
            if let textNode = node as? any TextEditableNode {
                if textNode.isTextEditableEnabled {
                    activeTextNode = textNode
                    textNode.textPointerDown(at: point)
                }
                break
            }
            n = node.parent
        }

        // Candidate drag gesture along the ancestor chain (highPriorityGesture wins over normal).
        // As in SwiftUI, a button or tap handler nearer the press wins over an ordinary drag
        // that would take the press at once (minimum distance 0): a title band's buttons inside a
        // `WindowDragArea` are clicked. Drags that wait for movement still start from a button.
        var chosenDrag: DragGestureNode? = nil
        var nearerTap = false
        n = hit
        while let node = n {
            if let dg = node as? DragGestureNode, dg.isEnabled,
               !nearerTap || dg.priority != .normal || dg.gesture.minimumDistance > 0 {
                if chosenDrag == nil || dg.priority == .high {
                    chosenDrag = dg
                }
            }
            if node.tapAction != nil || (node as? TapNode)?.isButton == true { nearerTap = true }
            n = node.parent
        }

        var dragConsumedPress = false
        if let dg = chosenDrag {
            if dg.gesture.minimumDistance <= 0 {
                activeDrag = ActiveDragSession(node: dg, startLocation: point, lastLocation: point, isActive: true)
                let value = DragGesture.Value(startLocation: point, location: point)
                dg.gesture.onChangedAction?(value)
                dragConsumedPress = dg.priority != .simultaneous
            } else {
                activeDrag = ActiveDragSession(node: dg, startLocation: point, lastLocation: point, isActive: false)
            }
        }

        pressedNode = nil
        if !dragConsumedPress {
            n = hit
            while let node = n {
                // A disabled button swallows the press rather than passing it outward.
                if let t = node as? TapNode, t.isButton, !t.isEnabled, !t.isInert { break }
                if node.tapAction != nil { pressedNode = node; break }
                n = node.parent
            }
            if let b = pressedNode as? TapNode, b.isButton { setPressed(b, true) }
        }
        return focusMoved
    }

    /// The pointer came up at `point`. The button or tap handler it went
    /// down on runs if the pointer is still over it. Returns true when one ran.
    @discardableResult
    public func pointerUp(at point: Point) -> Bool {
        if pointer != point { pointerMoved(to: point) }
        if let textNode = activeTextNode {
            activeTextNode = nil
            if textNode.isMounted, textNode.isTextEditableEnabled {
                textNode.textPointerUp(at: point)
            }
        }
        if let drag = activeDrag {
            activeDrag = nil
            if drag.isActive, let node = drag.node, node.isMounted, node.isEnabled {
                let pred = Point(
                    x: point.x + (point.x - drag.lastLocation.x) * 2,
                    y: point.y + (point.y - drag.lastLocation.y) * 2
                )
                let value = DragGesture.Value(
                    startLocation: drag.startLocation,
                    location: point,
                    predictedEndLocation: pred,
                        modifiers: modifierFlags
                )
                node.gesture.onEndedAction?(value)
                if node.priority != .simultaneous {
                    if let b = pressedNode as? TapNode, b.isButton { setPressed(b, false) }
                    pressedNode = nil
                    return true
                }
            }
        }
        guard let node = pressedNode else { return false }
        pressedNode = nil
        let b = node as? TapNode
        if let b, b.isButton { setPressed(b, false) }
        let inMenu = contextMenuRoot.map { isDescendant(node, of: $0) } ?? false
        let closes = (contextMenuRoot as? ContextMenuContainerNode)?.closesOnTap ?? true
        let hitRoot = inMenu ? contextMenuRoot : root
        // A button counts its whole label area; a tap handler only what it draws.
        let over: Bool
        if let b, b.isButton { over = b.isUnderPointer(point) } else {
            var h = hitRoot?.hitTest(point)
            while let x = h, x !== node { h = x.parent }
            over = h != nil
        }
        guard over, node.isMounted, let action = node.tapAction else { return false }
        if let ca = b?.clickAction {
            ca(PointerClick(location: point, modifiers: pressModifiers, count: pressCount))
        } else {
            action()
        }
        if inMenu && closes { dismissContextMenu() }
        return true
    }

    /// A drag gesture took the press now under way (one is under it; it starts once the
    /// pointer moves its minimum distance, or at once when that is 0). A touch that a drag
    /// takes moves it rather than scrolling.
    public var pressHasDrag: Bool { activeDrag?.node != nil }
    /// The direction the drag under the press wants (`DragGesture.touchAxis`), nil for any.
    public var pressDragAxis: Axis? { activeDrag?.node?.gesture.touchAxis }

    /// Ends the press under way without running anything: the button under it stops showing
    /// as pressed, and a drag that had started ends. A touch calls it when it turns into a
    /// scroll or a long press.
    public func cancelPress() {
        if let drag = activeDrag {
            activeDrag = nil
            if drag.isActive, let node = drag.node, node.isMounted, node.isEnabled {
                node.gesture.onEndedAction?(DragGesture.Value(startLocation: drag.startLocation, location: drag.lastLocation))
            }
        }
        if let b = pressedNode as? TapNode, b.isButton { setPressed(b, false) }
        pressedNode = nil
        activeTextNode = nil
    }

    private func isDescendant(_ node: Node, of ancestor: Node) -> Bool {
        var cur: Node? = node
        while let n = cur {
            if n === ancestor { return true }
            cur = n.parent
        }
        return false
    }

    // MARK: Secondary click / Context menu

    /// Opens the context menu attached to the view under `point`, if any.
    @discardableResult
    public func secondaryClick(at point: Point) -> Bool {
        update()
        dismissAllContextMenus()
        let hit = root?.hitTest(point)
        var n = hit
        while let node = n {
            if let field = node as? TextFieldNode, field.isEnabled {
                openTextEditMenu(field, at: point)
                return true
            }
            if let cm = node as? ContextMenuNode, cm.isEnabled, !cm.opensOnPrimaryClick, cm.makeMenu != nil {
                openMenu(cm, location: point, anchor: point)
                return true
            }
            n = node.parent
        }
        return false
    }

    private var menuGeneration = 0

    /// Opens a text field's edit menu (Cut, Copy, Paste, Select All).
    private func openTextEditMenu(_ field: TextFieldNode, at point: Point) {
        var env = field.menuEnvironment
        env.contextMenuLocation = point
        menuGeneration += 1
        env.dismiss = DismissAction(id: menuGeneration) { [weak self] in self?.dismissContextMenu() }
        let ctx = ResolveContext(environment: env, stackAxis: nil, tree: state, host: nil)
        contextMenuRoot = reconcile(ContextMenuSurface(menuContent: TextEditMenu(target: field)), nil, ctx)
        contextMenuAnchor = point
        contextMenuSource = nil
        layoutContextMenu()
    }

    /// Runs a standard edit action on the focused text field or editor.
    /// Returns false when nothing editable has focus or the action can't run now.
    @discardableResult
    public func performTextEdit(_ action: TextEditAction) -> Bool {
        update()
        guard let t = state.focused as? any TextEditableNode, t.perform(action) else { return false }
        return true
    }

    /// True when the focused text field or editor can run `action` now (menus dim the rest).
    public func canPerformTextEdit(_ action: TextEditAction) -> Bool {
        (state.focused as? any TextEditableNode)?.canPerform(action) ?? false
    }

    private func openMenu(_ cm: ContextMenuNode, location: Point, anchor: Point) {
        guard let makeMenu = cm.makeMenu else { return }
        if let open = contextMenuRoot, isDescendant(cm, of: open) {
            menuParents.append(MenuLevel(root: open, anchor: contextMenuAnchor, source: contextMenuSource))
            contextMenuRoot = nil
            contextMenuSource = nil
        } else {
            dismissAllContextMenus()
        }
        var env = cm.capturedEnvironment
        env.contextMenuLocation = location
        menuGeneration += 1
        env.dismiss = DismissAction(id: menuGeneration) { [weak self] in self?.dismissContextMenu() }
        let ctx = ResolveContext(environment: env, stackAxis: nil, tree: state, host: nil)
        contextMenuRoot = makeMenu(nil, ctx)
        contextMenuAnchor = anchor
        contextMenuSource = cm
        layoutContextMenu()
    }

    /// Alias for `secondaryClick(at:)`.
    @discardableResult
    public func rightClick(at point: Point) -> Bool {
        secondaryClick(at: point)
    }

    /// Right-clicks the middle of the first text that reads exactly `text`.
    @discardableResult
    public func rightClick(text: String) -> Bool {
        guard let p = point(ofText: text) else { return false }
        return secondaryClick(at: p)
    }

    /// Right-clicks the middle of the first element with `.accessibilityIdentifier(id)`.
    @discardableResult
    public func rightClick(id: String) -> Bool {
        guard let p = point(ofID: id) else { return false }
        return secondaryClick(at: p)
    }

    /// Closes the open context menu or popover; one it was opened from shows again.
    public func dismissContextMenu() {
        contextMenuRoot?.unmount()
        contextMenuRoot = nil
        contextMenuSource = nil
        if let parent = menuParents.popLast() {
            contextMenuRoot = parent.root
            contextMenuAnchor = parent.anchor
            contextMenuSource = parent.source
        }
    }

    /// Closes every open menu and popover.
    public func dismissAllContextMenus() {
        while contextMenuRoot != nil { dismissContextMenu() }
    }

    private func setPressed(_ b: TapNode, _ down: Bool) {
        if b.pressed.peek != down { b.pressed.value = down }
    }

    // MARK: Keyboard

    /// Sends a key press to the focused view, then to each view around it,
    /// until one handles it. Tab and Shift-Tab that nothing handled move
    /// focus to the next or previous focusable view, in drawing order.
    /// Returns true when the press was handled or moved focus.
    @discardableResult
    public func key(_ press: KeyPress) -> Bool {
        update()
        if let menu = contextMenuRoot, let k = menu.first(where: { $0 is KeyPressNode }), k.handle(press) == .handled {
            return true
        }
        if contextMenuRoot != nil, press.key == .escape, press.phase == .down {
            dismissContextMenu()
            return true
        }
        // Interceptors around the focused view first, outermost first; then the focused view outward.
        var interceptors: [KeyPressNode] = []
        var a = state.focused?.parent
        while let node = a {
            if let k = node as? KeyPressNode, k.intercepts { interceptors.append(k) }
            a = node.parent
        }
        for k in interceptors.reversed() where k.handle(press) == .handled { return true }
        var n = state.focused
        while let node = n {
            if !((node as? KeyPressNode).map { $0.intercepts && interceptors.contains { $0 === node } } ?? false),
               node.handle(press) == .handled { return true }
            n = node.parent
        }
        if press.phase == .down, !press.modifiers.isEmpty, let field = root?.first(where: {
            ($0 as? TextFieldNode).map { $0.acceptsFocus && $0.focusShortcut?.matches(press) == true } ?? false
        }) {
            state.setFocus(field)
            return true
        }
        guard press.key == .tab, press.phase == .down, press.modifiers.subtracting(.shift).isEmpty else { return false }
        return moveFocus(backward: press.modifiers.contains(.shift))
    }

    /// Sends a key press written as text: "tab", "shift+tab", "down", "space", "cmd+a", "x".
    /// Returns false when nothing handled it; stops with an error when the text names no key.
    @discardableResult
    public func key(_ text: String) -> Bool {
        guard let press = KeyPress(text) else {
            Logger("PolymerUI").error("\"\(text)\" is not a key. Use a character, or one of: \(KeyEquivalent.names.map(\.0).joined(separator: ", ")); add modifiers as shift+, ctrl+, alt+, cmd+.")
            return false
        }
        return key(press)
    }

    /// True while a text field or editor has focus: where a touch platform shows its keyboard.
    public var isEditingText: Bool { state.focused is any TextEditableNode }

    /// The focused element's line from the element tree, followed by the
    /// first text inside it (`Button (0, 25, 24x17) focused "Add"`), or nil
    /// when nothing has focus.
    public var focusedElement: String? {
        update()
        guard let f = state.focused else { return nil }
        var out = ""
        f.dump(into: &out, depth: 0, focused: f)
        guard var line = out.split(separator: "\n").first.map(String.init) else { return nil }
        if !line.contains("\""), let text = f.first(where: { $0 is TextNode }) as? TextNode { line += " \"\(text.string)\"" }
        return line
    }

    /// Moves focus to the next (or previous) focusable view, wrapping around.
    private func moveFocus(backward: Bool) -> Bool {
        var all: [Node] = []
        func collect(_ n: Node) { if n.acceptsFocus { all.append(n) }; for c in n.children { collect(c) } }
        if let root { collect(root) }
        guard !all.isEmpty else { return false }
        let i = all.firstIndex { $0 === state.focused }
        let next: Int = switch (i, backward) {
        case (nil, false): 0
        case (nil, true): all.count - 1
        case (let i?, false): (i + 1) % all.count
        case (let i?, true): (i + all.count - 1) % all.count
        }
        state.setFocus(all[next])
        return true
    }

    /// True while any animation or scroll fling is in progress (a window uses
    /// this to keep requesting display-paced frames and sleep when idle).
    public var hasActiveAnimations: Bool {
        state.animatables.contains { $0.node.map { $0.isMounted && $0.isAnimating } ?? false }
    }

    /// Advances active animations and inertial scroll flings by `dt` seconds.
    /// Returns true while any animation or fling remains active.
    @discardableResult
    public func tick(_ dt: Double) -> Bool {
        update()
        guard dt > 0 else { return hasActiveAnimations }
        state.animatables.removeAll { $0.node.map { !$0.isMounted || !$0.isAnimating } ?? true }
        var anyActive = false
        var hoverNeedsRefresh = false
        for w in state.animatables {
            guard let a = w.node, a.isMounted else { continue }
            if a.tick(dt) { anyActive = true }
            if let s = a as? ScrollNode {
                notifyLazyGrids(in: s)
                hoverNeedsRefresh = true
            }
        }
        state.animatables.removeAll { $0.node.map { !$0.isMounted || !$0.isAnimating } ?? true }
        if hoverNeedsRefresh, pointer != nil, !state.hoverNodes.isEmpty {
            update()
            state.updateHover(pointer)
        }
        return anyActive || hasActiveAnimations
    }

    /// Starts inertial scrolling on the scroll view under `point` with initial
    /// velocity `(vx, vy)` points/second. Step with `tick(_:)`.
    @discardableResult
    public func fling(at point: Point, vx: Double = 0, vy: Double, physics: ScrollPhysics = .standard) -> Bool {
        update()
        var n = root?.hitTest(point)
        while let node = n {
            if let s = node as? ScrollNode {
                s.startFling(vx: vx, vy: vy, physics: physics)
                if s.isAnimating {
                    state.registerAnimatable(s)
                    return true
                }
            }
            n = node.parent
        }
        return false
    }

    /// Clicks the middle of the first element with `.accessibilityIdentifier(id)`.
    @discardableResult
    public func click(id: String, modifiers: EventModifiers = [], count: Int = 1) -> Bool {
        guard let p = point(ofID: id) else { return false }
        return click(at: p, modifiers: modifiers, count: count)
    }

    /// The middle of the first element with `.accessibilityIdentifier(id)`, in screen points.
    public func point(ofID id: String) -> Point? {
        frame(ofID: id).map { f in Point(x: f.midX, y: f.midY) }
    }

    /// The window frame of the first element with `.accessibilityIdentifier(id)` (open menus first).
    public func frame(ofID id: String) -> Rect? {
        update()
        let node = contextMenuRoot?.first(where: { $0.accessibilityID == id })
            ?? menuParents.reversed().lazy.compactMap { $0.root.first(where: { $0.accessibilityID == id }) }.first
            ?? root?.first(where: { $0.accessibilityID == id })
        return node?.screenFrame
    }

    /// The deterministic structural path of the first element with `.accessibilityIdentifier(id)`.
    public func stablePath(ofID id: String) -> String? {
        update()
        return root?.first(where: { $0.accessibilityID == id })?.stablePath
    }

    /// Clicks the middle of the first text that reads exactly `text`.
    /// Returns false when there is no such text or nothing handles the click.
    @discardableResult
    public func click(text: String, modifiers: EventModifiers = [], count: Int = 1) -> Bool {
        guard let p = point(ofText: text) else { return false }
        return click(at: p, modifiers: modifiers, count: count)
    }

    /// The middle of the first text that reads exactly `text`, in screen points; nil when there is none.
    public func point(ofText text: String) -> Point? {
        update()
        let node = contextMenuRoot?.first(where: { ($0 as? TextNode)?.string == text })
            ?? menuParents.reversed().lazy.compactMap { $0.root.first(where: { ($0 as? TextNode)?.string == text }) }.first
            ?? root?.first(where: { ($0 as? TextNode)?.string == text })
        guard let node else { return nil }
        let f = node.screenFrame
        return Point(x: f.midX, y: f.midY)
    }

    /// Scrolls the scroll view under `point` by (dx, dy) points: positive dy
    /// moves down the content. A scroll view at its limit passes the scroll
    /// to the one around it. Returns true when something moved; the tree
    /// then needs drawing again. It needs `update()` (which `render` runs)
    /// only when a lazy stack inside has other rows in view.
    @discardableResult
    public func scroll(at point: Point, dx: Double = 0, dy: Double) -> Bool {
        update()
        var n = contextMenuRoot?.hitTest(point) ?? root?.hitTest(point)
        while let node = n {
            if let w = node as? ScrollWheelNode, w.isEnabled, let action = w.action,
               action(ScrollWheel(location: point, dx: dx, dy: dy, modifiers: modifierFlags)) {
                return true
            }
            if let s = node as? ScrollNode {
                s.stopFling()
                if s.scroll(dx: dx, dy: dy) {
                    notifyLazyGrids(in: s)
                    // Content moved under the pointer.
                    if pointer != nil, !state.hoverNodes.isEmpty { update(); state.updateHover(pointer) }
                    return true
                }
            }
            n = node.parent
        }
        return false
    }

    private func notifyLazyGrids(in scrollNode: ScrollNode) {
        func visit(_ node: Node) {
            for child in node.children {
                if child is ScrollNode { continue }
                if let grid = child as? LazyGridNode { grid.viewportMoved() }
                visit(child)
            }
        }
        visit(scrollNode)
    }
}

// Headless output: render a view to an image, or print its element tree.

/// Renders a view offscreen once (SwiftUI's `ImageRenderer`). Identical
/// pixels on every OS. For a view that changes over time, keep a `ViewTree`.
@MainActor
public struct ImageRenderer<Content: View> {
    public var content: Content
    /// Pixels per point.
    public var scale: Double = 1
    /// Size offered to the view; nil uses the view's ideal size.
    public var proposedSize: ProposedViewSize = .unspecified
    public var environment = EnvironmentValues()
    /// Fill behind the view.
    public var background: Color = .clear

    public init(content: Content) { self.content = content }

    func tree() -> ViewTree {
        var e = environment
        e.displayScale = scale
        let t = ViewTree(content, environment: e)
        t.proposedSize = proposedSize
        return t
    }

    public var bitmap: Bitmap { tree().render(background: background) }

    /// The element tree as text: role, frame in points, and details, one element per line.
    public var elementTree: String { tree().elementTree }
}

/// One thread's strip canvas, in a class so each thread mutates only its own.
private final class StripLane: @unchecked Sendable {
    var canvas: PolymerRender.Canvas
    init(canvas: PolymerRender.Canvas) { self.canvas = canvas }
}

/// What the threads drawing a frame's strips share: read only, but for the next strip's number.
private final class StripJob: @unchecked Sendable {
    let list: DisplayList
    let strips: [PixelRect]
    let lanes: [StripLane]
    let background: Color
    let base: UnsafeMutableRawPointer
    let next = Atomic<Int>(0)

    init(list: DisplayList, strips: [PixelRect], lanes: [StripLane], background: Color, base: UnsafeMutableRawPointer) {
        self.list = list; self.strips = strips; self.lanes = lanes; self.background = background; self.base = base
    }

    func draw(lane: Int) {
        let worker = lanes[lane]
        while true {
            let k = next.add(1, ordering: .relaxed).oldValue
            guard k < strips.count else { return }
            let band = strips[k]
            worker.canvas.store(only: band, background: background)
            worker.canvas.draw(list, in: band)
            worker.canvas.copy(band, into: base)
        }
    }
}
