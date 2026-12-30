# Differences from SwiftUI

Polymer matches SwiftUI names and meaning wherever they match. Every
deliberate difference is listed here, with the reason.

## Base types

| SwiftUI / CoreGraphics | Polymer | Why |
|---|---|---|
| `CGPoint`, `CGSize`, `CGRect`, `CGAffineTransform` | `Point`, `Size`, `Rect`, `AffineTransform` (Double) | No CoreGraphics or Foundation; same fields and meaning (`origin`, `size`, `minX`, `maxY`, `intersection`, `union`, `insetBy` is `inset(by: EdgeInsets)`). |
| `EdgeInsets` | `EdgeInsets` | Same. |
| `Color` | `Color` (sRGB-encoded components plus opacity) | Same meaning; adds `Color(hex:)` and `.linear` for rendering. Apps use design tokens, not raw colours (enforced later by a check). |
| `Path` | `Path` (moves, lines, quad and cubic curves) | Same idea; built with `move(to:)`, `line(to:)`, `quad(to:control:)`, `cubic(to:control1:control2:)`, `close()`. |
| `Hasher` for identity | `StableID` | Swift's hasher is seeded per process; IDs must be identical across runs and OSes. |
| `JSONEncoder` / `JSONDecoder` | `JSON` value type with `parse` and `pretty` | No Foundation. Output is deterministic (sorted keys, shortest numbers). |

## Views and state

| SwiftUI | Polymer | Why |
|---|---|---|
| `Font.system(...)`, `.body`, ... | `Font(face, size:)` with a loaded `FontFace` | No system fonts: apps use the bundled faces. Named styles come with PolymerDesign tokens. |
| `Text` with attributed and localised strings | `Text(String)` | Plain strings for now. |
| `Text + Text` with per-part `.font`, `.foregroundStyle`, `.tracking`, `.kerning`, `.monospacedDigit()` | Same | No `.bold()`/`.italic()` (pick the bundled face with `.font`). Parts wrap as one paragraph; no kerning across a part boundary. |
| `.tracking`, `.kerning` | Same, also on any view (environment) | Both add the amount after every glyph, the last included; tracking turns `liga`/`clig` off, kerning keeps them; tracking wins when both are set. |
| `.monospacedDigit()` | Same | The font's `tnum`; a face without it gets every digit in a cell of the widest digit, centred. |
| `.truncationMode(.head/.middle/.tail)` | Same | Head and middle cut only the last allowed line (the rest of that paragraph); spaces next to the ellipsis are dropped. |
| `.shadow(color:radius:x:y:)` | Same signature, text only | Only `Text` and `TextField` cast it (no layer blur). Radius 0 is a hard copy; a larger radius spreads nine copies over a square of that size instead of a Gaussian. |
| `SecureField` | Same | The element tree shows bullets; Cut and Copy never run. |
| `TextField(value:format:)` | `TextField(_:value: Binding<Double>, format: NumberFieldFormat, in: range, step:)` | Doubles only; `.number` or `.number(precision:)`. Writes on Return or focus loss, clamped; Up/Down step. Unparseable text keeps the value. |
| `.textInputSuggestions` | `TextField.textInputCompletion { text in fullSuggestion }` | One inline completion shown dimmed after the caret; Tab or Right Arrow at the end accepts. |
| (none) | `.selectsAllOnFocus()`, `.focusShortcut("f")` | Select-all when focus comes from Tab or a shortcut (a click still places the caret); a key that focuses a text field from anywhere in the window. |
| Text field context menu, Edit menu | Built in: right-click on a `TextField` lists Cut, Copy, Paste, Select All; `ViewTree.performTextEdit(_:)`; `Application` registers `edit.cut/copy/paste/selectAll` | Clipboard is `EnvironmentValues.textClipboard` (in memory unless `Application` sets the system one). |
| `Button` with a default style | `Button` draws only its label (`PlainButtonStyle`) | The house style comes with PolymerDesign. |
| `ButtonStyle`, `ButtonStyleConfiguration` with `role` | Same, without `role` | `@Environment` and `@State` work inside a style. |
| Pointer events from the system | `ViewTree.pointerMoved(to:)`, `pointerDown(at:)`, `pointerUp(at:)`, `pointerExited()`, `point(ofText:)` | Windows and headless tools drive the same entry points. `.onHover` uses the view's frame. |
| `NSHostingView`, `UIHostingController` | `ViewTree` | The live tree of a root view: `update()`, `render()`, `elementTree`, `click(at:)`, `click(text:)`. Windows and the headless tools drive the same type. `render()` redraws only what changed; `damage` and `displayList` show what it drew. |
| `ImageRenderer` | `ImageRenderer` | Same idea; adds `elementTree`, `proposedSize` as a `ProposedViewSize`, `background`. Gives a `Bitmap`. |
| `@State`, `@Binding`, `@Bindable`, `@Environment`, `@Observable` | Same | Same meaning. `@Observable` is Swift's own macro. |
| Bodies skipped for unchanged views (`Equatable` ones by `==`, others compared field by field) | Only `Equatable` views are skipped; others run whenever their parent runs | No reflection on every update. A change still reaches only the views that read it (observation). Skipped views still get environment changes; their body runs again only if they read `@Environment`. No `EquatableView` or `.equatable()`: conforming is the one way. |
| `ObservableObject`, `@StateObject`, `@ObservedObject`, `@EnvironmentObject` | Not provided | One way to do each thing: `@Observable` classes. |
| `.environment(\.key, value)` | Same | `EnvironmentKey` and `EnvironmentValues` as in SwiftUI. |
| `.accessibilityIdentifier` for UI tests | `.accessibilityIdentifier(_:)` | Shown as `#id` in the element tree; drives `ViewTree.click(id:)`, `point(ofID:)`, `stablePath(ofID:)`, and `--click-id`. Customize builds on the same stable paths. |
| `.opacity(_:)` group compositing | Multiplies opacity of drawn leaves via `DisplayList.withOpacity` | Zero offscreen allocation and zero view re-evaluations while animating. Overlapping siblings inside one `.opacity` blend individually rather than as a flattened group (group layers come later if needed). |
| `Animation` driven by wall-clock frames | `Animation` + `withAnimation` + `.animation(_:value:)` stepped by `ViewTree.tick(_:)` | Deterministic across runs and OSes for headless checks; windows feed display-paced `dt` while `hasActiveAnimations` is true. |
| `Image("name")` from asset catalogs | `Image(RenderImage)` / `Image(Bitmap)` | No asset catalogs or Foundation; images are decoded via `PNG.decode` / `RenderImage.png`. Supports `.resizable()`, `.interpolation(_:)`, `.aspectRatio(_:contentMode:)`. |
| `.border(_:width:)`, always square | `.border(_:width:cornerRadius:)` | A rounded outline without an overlay of a stroked shape; 0 (the default) is square. |
| `.background(.ultraThinMaterial)` | `BackdropBlur(radius:)` composed with a tinted `Color` | Explicit dark glass building block; design-system glass tokens come with PolymerDesign. |
| Lines break by full ICU Unicode rules | Pure-Swift UAX #14 `UnicodeLineBreak` (NBSP/WJ glue, hyphen vs `-42`, punctuation, CJK/ideographic breaks, ZWSP) | Stdlib-only and identical across OSes; full complex-script shaping (Arabic/Indic) awaits optional HarfBuzz adapter. |
| `.truncationMode(.head / .middle / .tail)` | Text is always cut at the end | Cut by `lineLimit` or by a height too short for its lines (at least one line is shown, as in SwiftUI). Other modes come when a screen needs them. |
| Buttons focusable only with full keyboard access (macOS) | Buttons always take focus from Tab, never from a click | One behaviour on every OS. Space and Return press a focused button. |
| `.onKeyPress(characters:)`, `.focusSection()`, `.defaultFocus`, `.focusedValue` | Not yet | `.focusable()`, `@FocusState`, `.focused(...)` and `.onKeyPress(_:)`, `(keys:)`, `(phases:)` exist. |
| Focus ring drawn by the system | Drawn via `PolymerDesign` `.focusRing(isFocused:)` using `Theme.focusRing` | Themeable across presets (`Theme.pgr`, `.dark`, `.light`). |
| `NSEvent.addLocalMonitorForEvents` to see keys before a focused field | `.interceptKeyPress(keys:phases:action:)` | Asked before the focused view inside it, outermost first (a palette's ↑↓ and Return over its search field); without focus inside it acts as `.onKeyPress`. |
| Keys sent by the system | `ViewTree.key(_:)` with a `KeyPress` or text ("shift+tab") | Windows and headless tools drive the same entry point. |
| `LazyVStack`, `LazyHStack`, `LazyVGrid`, `LazyHGrid` with `pinnedViews` | Same (`GridItem` fixed/flexible/adaptive), without `pinnedViews` | Only a `ForEach` directly inside (through groups and views with a body) is lazy; anything else is built at once. Elements never built count as the average size of those that were, so content length is an estimate until every item has been seen. Pinned headers come later. |
| `TextField` / `TextEditor` backed by `NSTextView` | `TextField` / `TextEditor` backed by `PolymerText.TextBuffer` / `TextEditorState` | Pure-Swift grapheme cursor, directional selection, coalescing undo/redo, IME `MarkedText` composition span, identical across OSes. |
| `DragGesture` via `Gesture` protocol hierarchy | `DragGesture(minimumDistance:)` with `.onChanged` / `.onEnded` via `.gesture(_:)` | Covers scrubbing (`minimumDistance: 0`) and dragging with deterministic pointer routing in `ViewTree`. |
| `.clipShape(_:)` vector mask | Analytical anti-aliased `DisplayList.clipped(to: Path)` pixel mask + shape hit-testing | `Rectangle` uses fast rect clip; `Circle`, `Capsule`, `RoundedRectangle`, and `Path` mask pixels analytically with bit-exact partial damage redraws. |
| `.contextMenu` native OS menu | `.contextMenu { ... }` opens an overlay via `ViewTree.rightClick` / `secondaryClick` (and `--right-click`) | Deterministic headless inspection and theme-styled `PolymerContextMenu` backed by `PolymerApp.CommandRegistry`. |
| `Commands` / `@AppStorage` | `PolymerApp.CommandRegistry` and deterministic JSON `SettingsStore` | One command registry drives menus, shortcuts, context menus, and `polymer describe`; settings avoid Foundation `UserDefaults`. |
| System themes / dark mode | `PolymerDesign.Theme` (`Theme.pgr`, `.dark`, `.light`, `.with(...)`) + `CustomizeState` | Style-agnostic core with swappable themes, opt-in `DesignLint`, and per-element Customize keyed by `#id` / `Node.stablePath`. |
| Platform accessibility bridge | `ViewTree.accessibilityTree() -> AccessibilityNode` (`toJSON()`, `describeTree()`, `polymer tree --a11y`) | Headless, deterministic accessibility export ready for OS screen-reader bridges. |
| `.dropDestination(for: URL.self) { urls, location in }` | `.dropDestination { paths, location in }` | Paths are `[String]` with '/' separators (no Foundation `URL`). Returning false passes the drop to the enclosing destination. Windows deliver it as `WindowEvent.filesDropped`; `ViewTree.dropFiles(_:at:)` drives it headlessly. |
| `.commands { CommandMenu(...) }`, `MPRemoteCommandCenter`, Dock menu | `CommandRegistry` groups become the system menu (`CommandRegistry.systemMenuDescription`); the `CommandGroup.quickActionsID` group is the Dock/tray menu; media keys run `CommandID.mediaPlayPause`, `.mediaNext`, ... | One declaration per action feeds the menu bar, tray, context menus, shortcuts and media keys. `WindowHost.run` connects it; seeking goes to `WindowHost.mediaCommandHandler`. |
| `var body: some Scene { WindowGroup {…}; Window("EQ", id: "equalizer") {…} }` | Main window from `windowConfig` + `makeBody()`; others in `var windows: [Window]` (`Window("EQ", id: "equalizer", defaultSize:, floating:, titleBarHidden:, windowButtonsHidden:) {…}`) | No scene builder: one list. `WindowManager` opens them, each with its own `WindowHost`; frames restore from `<appData>/<title>/windows.json`. `--window <id>` renders one headless. |
| `@Environment(\.openWindow)`, `@Environment(\.dismissWindow)` | Same names: `openWindow(id:)` (focuses when open), `dismissWindow()` / `dismissWindow(id:)` | |
| `NSWindow` minimise/zoom/full screen, `isMovableByWindowBackground` | `@Environment(\.windowControl)`: `minimize()`, `zoom()`, `toggleFullScreen()`, `close()`, `beginDrag()`; `WindowDragArea { … }` | No SwiftUI equivalent; for app-drawn window buttons and title bands. |
| Mouse side buttons (AppKit `otherMouseDown` 3/4) | `WindowMouseButton.back` / `.forward` run commands `CommandID.goBack` / `.goForward` | Bind ⌘[ / ⌘] to the same commands. |
| `NSEvent.modifierFlags`, `.onTapGesture(count: 2)` | `.onClick { click in }` gives `click.modifiers` and `click.count`; hosts pass them to `ViewTree.pointerDown(at:modifiers:clickCount:)` | One handler for ⇧/⌘ selection and double-click, testable headlessly (`click(text:modifiers:count:)`). |
| `NSEvent` scroll monitors | `.onScrollWheel { wheel in Bool }` (before enclosing scroll views; `ViewTree.modifierFlags` gives held keys) | Customize scroll-to-scale and the table's own scrolling. |
| `.allowsHitTesting(false)` | Same, but environment-based: an inner `.allowsHitTesting(true)` turns clicks back on, and nothing inside takes focus | Customize mode and sheets make content inert while nested Customize targets stay selectable. |
| `onGeometryChange(for:of:action:)` | `.onSizeChange { size in }` | Size after layout without `GeometryProxy`; runs before the frame is drawn. |
| `Menu("Title") { … }` | `PolymerMenu("Title", entries: [MenuEntry])`; `.popupMenu { }` (PolymerUI) opens any content below a view on click | Menus are data (`MenuEntry.action/.submenu/.divider/.header/.command`), so keyboard navigation and type-select are built in. |
| `.contextMenu { Button… }` in the pgr look | `.polymerContextMenu { [MenuEntry] }` | Same menu panel as `PolymerMenu`; `drawsMenuSurface = false` drops PolymerUI's plain menu frame. |
| `.sheet(isPresented:) { }`, `.alert` | `.polymerSheet(isPresented:title:buttons:) { }` with `SheetButton` roles; `@Environment(\.dismiss)` closes sheets and menus | Title, content and button row in one call; Escape = cancel, Return = primary. |
| `Table(rows, selection:, sortOrder:) { TableColumn… }` | `PolymerTable(rowCount:row:id:columns:selection:sort:…)` over indices, `TableColumn(title, width: .fixed/.flexible) { text }` | Virtualised in fixed reused slots for 100k rows; the app sorts its index array when `sort` changes; `contentVersion` re-reads visible rows. |
| `.help(_:)` | Same name, PolymerDesign: delayed (`Tooltip.delay`) label on the menus' surface, over everything in the window | |
| `Canvas(opaque:colorMode:rendersAsynchronously:renderer:)`, `GraphicsContext` | `Canvas { context, size in }`; `fill(_:with: .color)`, `stroke(_:with:lineWidth:)` (butt ends, round joins), `draw(Text, at:anchor:)` (one line, the environment's font and colour), `translateBy`, `opacity` | The renderer runs when the view is evaluated again or resized, not each frame; its commands are kept and replayed, so only changed items damage. A `Path(rect:)` fill is recorded as a rectangle. No clip, transforms beyond translation, images or symbols yet. `PolymerRender.Canvas` (the CPU renderer) keeps its name; qualify it when both are imported. |
| `TimelineView(.animation)`, `.periodic(from:by:)`, `context.date` | `TimelineView(.animation)`, `.animation(minimumInterval:paused:)`, `.periodic(by:)`, `.everyMinute`; `context.time` (seconds since it appeared) and `context.frame` | No Foundation `Date`; time comes from `ViewTree.tick`, so checks are deterministic. Only the timeline's content is rebuilt; at the same size nothing else lays out. It stops asking for frames while scrolled or clipped out of view. |
| `GeometryReader`, `GeometryProxy.frame(in: .named)` | Same; `frame(in: .local / .global)`; `size` | Content is rebuilt only when the offered size changes, during layout. No named spaces, anchors or safe-area insets. |
| Safe area (`.safeAreaInset`, automatic padding, `.ignoresSafeArea`) | `@Environment(\.safeAreaInsets)` | Views are not padded for you: screens that care read the insets and pad themselves; everything else draws to the window's edges. Touches (`WindowEvent.touch`) become taps, scrolls, flings, drags and long presses (context menus) in `TouchTracker`; one finger, no pinch yet. |
| `.transition(_:)`, `AnyTransition` | Same: `.opacity`, `.move(edge:)`, `.offset(x:y:)`, `.slide`, `.identity`, `.asymmetric`, `.combined(with:)`, `.animation(_:)` | A removed view is drawn over the tree, clipped as it was, until it leaves (not at its old depth). With `accessibilityReduceMotion` (environment, set from the OS) moves become fades. No `.scale` yet. |
| `.matchedGeometryEffect(id:in:properties:anchor:isSource:)`, `@Namespace` | `.matchedGeometryEffect(id:in:)`, `@Namespace` | Frame only (position and size), always both views as source. The view also glides when an animated change moves it. |
| `ScrollViewReader`, `ScrollViewProxy.scrollTo(_:anchor:)` | Same | Finds `.id(_:)` views and `ForEach` ids, also lazy rows never built (from estimated positions). Glides with the `withAnimation` it is called in. |
| `.onScrollGeometryChange(for:of:action:)`, `ScrollGeometry` | Same (`contentOffset`, `contentSize`, `containerSize`, `visibleRect`) | Checked as frames are drawn; the action may change state for the next frame. |
| `.draggable(_:)`, `.draggable(_:preview:)`, `.dropDestination(for:action:isTargeted:)` with `Transferable` | Same names, any payload type: a destination for `T` takes a `T` or `[T]` payload, in the app | No `Transferable` or pasteboard: drags stay in the app. The drop point is in the destination's own coordinates. Files from the OS use `.dropDestination(action:)` with paths. |

## Coordinates

y grows downward, origin top-left, as in SwiftUI. Font outlines are y-up
internally and flipped when drawn.
