// State and observation. A view with a body gets a host node that keeps
// its `@State` between updates and re-evaluates the body when something it
// read changes: `@State` values, or properties of `@Observable` objects
// (Swift's Observation library). Only the views that read a value are
// evaluated again.
import PolymerBase
import Synchronization

// MARK: Property wrappers

/// A property of a view that Polymer connects to the tree before `body` runs
/// (`@State`, `@Binding`, `@Environment`).
public protocol DynamicProperty {}

/// Implemented by the wrappers that need connecting.
protocol LinkedProperty {
    func link(_ linker: inout PropertyLinker)
}

/// Hands each `@State` of a view its storage, in declaration order.
struct PropertyLinker {
    var storages: [AnyObject]
    var index = 0
    let environment: EnvironmentValues
}

/// One thing that can change, tracked by Observation. It has a single key path, made once: a key path
/// written in a generic class is looked up again at every read.
class Signal: Observable {
    private let registrar = ObservationRegistrar()
    private nonisolated(unsafe) static let key: KeyPath<Signal, Int> = \.tracked
    private var tracked: Int { 0 }
    final func touch() { registrar.access(self, keyPath: Signal.key) }
    final func change(_ body: () -> Void) { registrar.withMutation(of: self, keyPath: Signal.key, body) }
}

/// Where a `@State` value lives. Observable, so reads and writes are tracked like any other.
final class StateStorage<Value>: Signal {
    fileprivate(set) var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get {
            touch()
            return stored
        }
        set {
            change { stored = newValue }
        }
    }
}

final class StateBox<Value> {
    var storage: StateStorage<Value>
    init(_ storage: StateStorage<Value>) { self.storage = storage }
}

/// A value owned by a view, kept for as long as the view stays in the tree.
/// Changing it re-evaluates the views that read it.
@propertyWrapper
public struct State<Value>: DynamicProperty, LinkedProperty {
    let box: StateBox<Value>

    public init(wrappedValue: Value) { box = StateBox(StateStorage(wrappedValue)) }
    public init(initialValue: Value) { self.init(wrappedValue: initialValue) }

    public var wrappedValue: Value {
        get { box.storage.value }
        nonmutating set { box.storage.value = newValue }
    }

    public var projectedValue: Binding<Value> {
        let storage = box.storage
        return Binding(get: { storage.value }, set: { storage.value = $0 })
    }

    func link(_ l: inout PropertyLinker) {
        if l.index < l.storages.count, let kept = l.storages[l.index] as? StateStorage<Value> {
            box.storage = kept
        } else if l.index < l.storages.count {
            l.storages[l.index] = box.storage
        } else {
            l.storages.append(box.storage)
        }
        l.index += 1
    }
}

/// A reference to a value owned elsewhere.
@propertyWrapper @dynamicMemberLookup
public struct Binding<Value>: DynamicProperty {
    let getValue: () -> Value
    let setValue: (Value) -> Void

    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) { getValue = get; setValue = set }

    /// A binding that always reads `value` and ignores writes.
    public static func constant(_ value: Value) -> Binding<Value> { Binding(get: { value }, set: { _ in }) }

    public var wrappedValue: Value {
        get { getValue() }
        nonmutating set { setValue(newValue) }
    }

    public var projectedValue: Binding<Value> { self }

    public subscript<T>(dynamicMember keyPath: WritableKeyPath<Value, T>) -> Binding<T> {
        Binding<T>(get: { getValue()[keyPath: keyPath] },
                   set: { var v = getValue(); v[keyPath: keyPath] = $0; setValue(v) })
    }
}

/// Bindings to the properties of an `@Observable` object: `$model.title`.
@propertyWrapper @dynamicMemberLookup
public struct Bindable<Value: AnyObject & Observable> {
    public var wrappedValue: Value
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
    public init(_ value: Value) { wrappedValue = value }
    public var projectedValue: Bindable<Value> { self }

    public subscript<T>(dynamicMember keyPath: ReferenceWritableKeyPath<Value, T>) -> Binding<T> {
        let object = wrappedValue
        return Binding<T>(get: { object[keyPath: keyPath] }, set: { object[keyPath: keyPath] = $0 })
    }
}

final class EnvironmentBox {
    var values: EnvironmentValues?
}

/// Reads a value from the environment at the view's place in the tree.
@propertyWrapper
public struct Environment<Value>: DynamicProperty, LinkedProperty, EnvironmentReading {
    let keyPath: KeyPath<EnvironmentValues, Value>
    let box = EnvironmentBox()

    public init(_ keyPath: KeyPath<EnvironmentValues, Value>) { self.keyPath = keyPath }

    public var wrappedValue: Value {
        if let v = box.values { return v[keyPath: keyPath] }
        Logger("PolymerUI").warning("@Environment was read before its view was in the tree (for example in init); the default value is returned. Read it in body instead.")
        return EnvironmentValues()[keyPath: keyPath]
    }

    func link(_ l: inout PropertyLinker) { box.values = l.environment }
}

// MARK: Invalidation

/// Views waiting to be evaluated again. Changes can be reported from any thread.
final class InvalidationQueue: Sendable {
    private let pending = Mutex<[(Invalidator, Int, Animation?)]>([])
    private let wake = Mutex<(@Sendable () -> Void)?>(nil)

    func push(_ invalidator: Invalidator, _ generation: Int, animation: Animation? = AnimationTransaction.current) {
        pending.withLock { $0.append((invalidator, generation, animation)) }
        let w = wake.withLock { $0 }
        w?()
    }

    /// Takes everything queued; entries made stale by a later evaluation are dropped.
    func drain() -> [(Invalidator, Animation?)] {
        let taken = pending.withLock { p -> [(Invalidator, Int, Animation?)] in
            let t = p
            p.removeAll(keepingCapacity: true)
            return t
        }
        return taken.compactMap { $0.1 == $0.0.generation ? ($0.0, $0.2) : nil }
    }

    var isEmpty: Bool { pending.withLock { $0.isEmpty } }

    func onPush(_ w: (@Sendable () -> Void)?) { wake.withLock { $0 = w } }

    /// Tells the host a frame is wanted (layout or drawing changed outside state).
    func requestFrame() { wake.withLock { $0 }?() }
}

/// One per view with a body: the link from "something it read changed" back to the view.
final class Invalidator: Sendable {
    let queue: InvalidationQueue
    private let current = Atomic<Int>(0)
    @MainActor weak var host: (any ViewHost)?

    init(queue: InvalidationQueue) { self.queue = queue }

    /// Starts a new evaluation; changes reported for earlier ones are ignored.
    func begin() -> Int { current.add(1, ordering: .relaxed).newValue }

    var generation: Int { current.load(ordering: .relaxed) }

    func invalidate(_ generation: Int) {
        guard generation == current.load(ordering: .relaxed) else { return }
        queue.push(self, generation)
    }
}

/// Every tracking of a host also reads its epoch. Changing the epoch fires
/// those trackings, which removes them from every object they were watching,
/// so a view never leaves old registrations behind.
final class Epoch: Signal {
    func bump() { change {} }
}

/// State shared by every node of one tree.
@MainActor
final class TreeState {
    let queue = InvalidationQueue()
    /// Number of `body` evaluations so far, for checks and measurements.
    var bodyEvaluations = 0
    /// Type names of evaluated bodies while non-nil (a tracing aid for perf checks).
    var bodyLog: [String]? = nil
    /// Set when a lazy stack needs another layout pass: its rows' real sizes
    /// replaced estimates, or scrolling brought other rows into view.
    var layoutRequested = false
    /// The node with keyboard focus.
    weak var focused: Node?
    /// Views with `.focused(...)`, in the order they first appeared.
    var focusBindings: [WeakFocusBinding] = []
    /// Views with `.onHover`.
    var hoverNodes: [WeakHoverNode] = []
    /// Active animated nodes and scroll flings stepped by `ViewTree.tick(_:)`.
    var animatables: [WeakAnimatable] = []
    /// Deferred callbacks (such as `.onChange`) drained after each resolve pass.
    var pendingCallbacks: [@MainActor () -> Void] = []
    /// The animation of the view being resolved, for views removed while it resolves (`.transition`).
    var passAnimation: Animation?
    /// True while the very first tree is being resolved: views present from the start appear
    /// settled, so an initial `.transition` does not start hidden or off-screen.
    var initialResolve = true
    /// Views leaving with a transition, drawn until it ends.
    var leaving: [TransitionNode] = []
    /// The in-app drag in progress (`.draggable`).
    var drag: DragSession?
    /// Labels to draw over everything, gathered while a frame draws (`floatingLabel`).
    var floating: [FloatingLabelNode] = []

    func registerAnimatable(_ node: any AnimatableTicking) {
        if !animatables.contains(where: { $0.node === node }) {
            animatables.append(WeakAnimatable(node: node))
        }
    }
}

// MARK: Hosts

@MainActor
protocol ViewHost: AnyObject {
    var depth: Int { get }
    var isDirty: Bool { get set }
    var pendingAnimation: Animation? { get set }
    /// Runs `body`, reporting what it reads as dependencies of this view.
    func track<T>(_ body: () -> T) -> T
    /// Evaluates the body again and updates the nodes below.
    func reevaluate()
}

/// Views that hold another value whose `@State` and `@Environment` are
/// linked too (a button style, inside the view that draws it).
@MainActor protocol LinksNestedProperties { var nestedProperties: Any { get } }

/// The properties of `view` to link: its own, then those of the value it nests.
@MainActor func linkedProperties(_ view: Any) -> [LinkedProperty] {
    var out = Mirror(reflecting: view).children.compactMap { $0.value as? LinkedProperty }
    if let n = view as? LinksNestedProperties {
        out += Mirror(reflecting: n.nestedProperties).children.compactMap { $0.value as? LinkedProperty }
    }
    return out
}

/// Implemented by `@Environment`, so views that read the environment are known.
protocol EnvironmentReading {}

/// Where a property to link sits inside every value of a view type.
struct LinkSlot {
    let offset: Int
    let type: LinkedProperty.Type
}

/// What the framework needs to know about a view type, worked out once per type.
struct ViewTypeInfo {
    /// Has `@State`, `@Environment` or similar properties to link before `body` runs.
    var linked: Bool
    /// Where those properties are, so linking doesn't search the view each time. Nil when
    /// the places aren't the same in every value (an enum, a class, an optional property).
    var slots: [LinkSlot]?
    /// Has `@Environment` properties (or nests a value that may have them).
    var readsEnvironment: Bool
    /// Conforms to `Equatable`: its body is skipped when a new value equals the old one.
    var equatable: Bool
}

@MainActor private var viewTypes: [ObjectIdentifier: ViewTypeInfo] = [:]

@MainActor func viewTypeInfo<V: View>(_ view: V) -> ViewTypeInfo {
    let type = ObjectIdentifier(V.self)
    if let known = viewTypes[type] { return known }
    let props = linkedProperties(view)
    let info = ViewTypeInfo(linked: !props.isEmpty, slots: linkSlots(view),
                            readsEnvironment: view is LinksNestedProperties || props.contains { $0 is EnvironmentReading },
                            equatable: view is any Equatable)
    viewTypes[type] = info
    return info
}

/// Finds each property to link among the bytes of `view`. Every such property holds a box made
/// for it alone, so its bytes are found in one place; anything else gives nil.
@MainActor private func linkSlots<V: View>(_ view: V) -> [LinkSlot]? {
    var mirrors = [Mirror(reflecting: view)]
    if let n = view as? LinksNestedProperties { mirrors.append(Mirror(reflecting: n.nestedProperties)) }
    var slots: [LinkSlot] = []
    for m in mirrors {
        guard m.displayStyle == .struct else { return nil }
        for child in m.children {
            guard let p = child.value as? LinkedProperty else { continue }
            guard let type = Swift.type(of: child.value) as? LinkedProperty.Type,
                  let offset = withUnsafeBytes(of: view, { p.offset(in: $0) }) else { return nil }
            slots.append(LinkSlot(offset: offset, type: type))
        }
    }
    return slots
}

extension LinkedProperty {
    /// The only place in `view` holding this value's bytes.
    func offset(in view: UnsafeRawBufferPointer) -> Int? {
        withUnsafeBytes(of: self) { own in
            guard own.count > 0, view.count >= own.count else { return nil }
            var found: Int?
            for o in stride(from: 0, through: view.count - own.count, by: MemoryLayout<Self>.alignment)
            where own.elementsEqual(view[o..<o + own.count]) {
                if found != nil { return nil }
                found = o
            }
            return found
        }
    }

    static func link(at place: UnsafeRawPointer, _ linker: inout PropertyLinker) {
        place.assumingMemoryBound(to: Self.self).pointee.link(&linker)
    }
}

/// The node of a view with a body. Keeps the view's state and its
/// dependencies, and holds the node of its body as its only child.
final class HostNode<V: View>: PassthroughNode, ViewHost {
    private var view: V
    private var context: ResolveContext
    private var storages: [AnyObject] = []
    private let invalidator: Invalidator
    private let epoch = Epoch()
    private let info: ViewTypeInfo
    /// The last body of an `Equatable` view, handed down again when only the environment changed.
    private var body: V.Body?
    private var mounted = true
    var isDirty = false
    var pendingAnimation: Animation? = nil
    var depth: Int { context.depth }

    init(_ view: V, _ c: ResolveContext) {
        self.view = view
        context = c
        invalidator = Invalidator(queue: c.tree.queue)
        info = viewTypeInfo(view)
        super.init()
        invalidator.host = self
    }

    /// The type's name without generic arguments.
    override var role: String { String(String(describing: V.self).prefix { $0 != "<" }) }
    override var isElement: Bool { !(V.self is HiddenFromElementTree.Type) }

    /// Called when the parent hands down a new value of the view. Returns
    /// false when nothing below changed.
    ///
    /// An `Equatable` view equal to the last one, and not invalidated by its
    /// own dependencies, keeps its body (as SwiftUI does). If the environment
    /// changed, its last body is handed down again so the views inside see
    /// the new values; its own body runs again only if it reads `@Environment`.
    func update(_ view: V, _ c: ResolveContext) -> Bool {
        if let body, !isDirty, c.lazyItems == context.lazyItems, c.stackAxis == context.stackAxis,
           let old = self.view as? any Equatable, old.isEqual(to: view) {
            if c.environment.isSame(as: context.environment) {
                context = c
                return false
            }
            if !info.readsEnvironment {
                context = c
                setChild(0, body, innerContext)
                return true
            }
        }
        self.view = view
        context = c
        evaluate()
        return true
    }

    private var innerContext: ResolveContext {
        var inner = context
        inner.host = self
        inner.depth += 1
        if let pendingAnimation { inner.animation = pendingAnimation }
        return inner
    }

    func reevaluate() {
        guard mounted else { return }
        evaluate()
        invalidateLayoutKeepingSize()
    }

    private func evaluate() {
        isDirty = false
        let anim = pendingAnimation
        pendingAnimation = nil
        let generation = invalidator.begin()
        epoch.bump()
        if info.linked {
            var linker = PropertyLinker(storages: storages, environment: context.environment)
            if let slots = info.slots {
                withUnsafePointer(to: &view) { v in
                    for s in slots { s.type.link(at: UnsafeRawPointer(v) + s.offset, &linker) }
                }
            } else {
                for p in linkedProperties(view) { p.link(&linker) }
            }
            storages = linker.storages
        }
        context.tree.bodyEvaluations += 1
        if context.tree.bodyLog != nil { context.tree.bodyLog!.append(String(describing: type(of: view))) }
        let body = track(generation) { view.body }
        if info.equatable { self.body = body }
        var inner = innerContext
        if let anim { inner.animation = anim }
        setChild(0, body, inner)
    }

    func track<T>(_ body: () -> T) -> T { track(invalidator.generation, body) }

    private func track<T>(_ generation: Int, _ body: () -> T) -> T {
        withObservationTracking {
            epoch.touch()
            return body()
        } onChange: { [invalidator] in
            invalidator.invalidate(generation)
        }
    }

    override func unmount() {
        mounted = false
        _ = invalidator.begin()
        epoch.bump()
        invalidator.host = nil
        super.unmount()
    }
}
