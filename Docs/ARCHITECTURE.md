# Architecture

How Polymer works inside, module by module. Read only the section for the
code you are about to change; `Docs/HANDOFF.md` says where work stands.
When a session finishes a piece, its "how it works" notes go here, not in
the handoff.

Sections: What exists · View tree · Display list and damage · Skipping
unchanged views · Lazy stacks · Focus · Pointer states · Text vs CoreText.

## What exists

- `Package.swift`: modules `PolymerBase`, `PolymerPlatform` (+ `…Windows`,
  `…Mac` backends), `PolymerText`, `PolymerRender`, `PolymerUI`, `Polymer`
  (umbrella), `PolymerChecks`, and the `polymer` command (`PolymerTools`).
  Modules are added as they get real code. macOS floor is 15 (see
  "For the owner's review").
- `PolymerBase`: geometry (`Point`, `Size`, `Rect`, `EdgeInsets`,
  `PixelRect`, `AffineTransform`), `Path` with flattening, `Color` with
  exact sRGB transfer and pure-Swift `Math.log/exp` (identical on every
  OS), `StableID`/`StableHasher` (FNV-1a + splitmix, pinned value in a
  check), `Logger`, `ByteReader`, `JSON` (strict parser with line/column
  errors, deterministic output), zlib inflate/deflate, CRC-32, Adler-32.
- `PolymerPlatform`: `FileSystem` and `Process` interfaces, installed by the
  entry point; Windows backend (Win32, UTF-16 paths) and Mac backend
  (POSIX; written but **not yet compiled on a Mac**).
- `PolymerText`:
  - OpenType parser (`FontFace`): table directory and collections, cmap
    4/12, hmtx, `glyf` (simple and composite), CFF with a Type 2
    charstring interpreter (subroutines, flex, CID fonts).
  - Kerning: GPOS pair kerning (formats 1 and 2, extension lookups) with
    legacy `kern` fallback.
  - Substitution (`Substitution.swift`): GSUB single, multiple, ligature,
    context and chaining-context lookups (formats 1 to 3), extension
    lookups; the default features `ccmp locl rlig liga clig calt rclt`.
  - Rasteriser: analytic coverage (signed-area accumulation, curves
    flattened to 0.01 px), outline emboldening.
  - Layout: `TextLayout.line` (shaping, advances, kerning) and
    `TextLayout.lines` (wrapping at spaces and hyphens, explicit line
    breaks, long words broken between characters, `lineLimit` with an
    ellipsis).
  - `GlyphCache`: outlines and coverage masks kept between draws, keyed by
    the exact fractional pixel offset (same pixels cached or not).
- `PolymerRender`: `Bitmap`, PNG decode/encode (our own), `Canvas` (CPU
  reference renderer: rects, paths, glyph runs, rectangular clipping),
  `DisplayList` with damage (session 4; see "Display list and damage").
- `PolymerGPUMetal`: the Metal backend for the `PolymerGPU` protocols
  (`MetalGPUDevice` and its buffer, texture, pipeline, encoder). It compiles
  `GPUShaderSources.metalMSL` once per device and sets the uniforms (from the
  pass viewport) and a linear clamp sampler on every encoder. Uploadable
  textures are shared (managed on Intel); render targets are private and
  read back by blit (`readPixels`). A pass must name a render-target
  texture (`targetTextureID`). Window presentation is not wired yet. The
  module builds on every OS: off macOS it holds only `MetalOffscreen`,
  which returns nil, so shared code imports it without `#if`.
  `MetalOffscreen.render(list, background:)` is the headless path, checked
  by `gpu.metal` against `Canvas` (passes with a note when there is no Metal
  device). Not done yet: backdrop blur (its shader needs a copy of the
  backdrop), and reuse of instance buffers between frames. Frames are not
  fenced, so an atlas upload can race a frame still on the GPU.
- `PolymerUI`:
  - `View` (@MainActor, like SwiftUI), `ViewBuilder` (parameter packs,
    if/else, optionals), `Group`, `ForEach` (by `id:` key path,
    `Identifiable`, or an index range), `.id(_:)`.
  - Views: `Text` (wrapping, `lineLimit`, `multilineTextAlignment`, cut
    to the height it is offered with an ellipsis on the last line that fits),
    `Color`, `Rectangle`, `Spacer`, `Divider`, `HStack`, `VStack`,
    `ZStack`, `Button`, `ScrollView` (vertical, horizontal or both).
  - `LazyVStack` and `LazyHStack` (session 3): a `ForEach` inside builds,
    lays out and draws only the elements in view; see "How lazy stacks
    work" below.
  - Keyboard and focus (session 3): `.focusable()`, `@FocusState` with
    `.focused($b)` and `.focused($v, equals:)`, `.onKeyPress(...)`,
    `KeyEquivalent`, `EventModifiers`, `KeyPress`; `ViewTree.key(_:)`,
    `focusedElement`; see "How focus works" below.
  - Pointer (session 3): `ViewTree.pointerMoved/Down/Up/Exited`; buttons
    run on release over them; `ButtonStyle` with `isPressed` and
    `.buttonStyle(_:)` (`PlainButtonStyle` is the default); `.onHover`.
  - `.disabled(_:)` and `.isEnabled` (session 3): disabled buttons and tap
    handlers do nothing and swallow the press, leave the Tab order, give up
    focus, and show "disabled" in the element tree. Button styles can use
    `@Environment` and `@State` (`LinksNestedProperties`).
  - Modifiers: `padding`, `frame` (fixed and flexible), `background`,
    `overlay`, `border`, `clipped`, `font`, `foregroundStyle`,
    `lineLimit`, `multilineTextAlignment`, `environment(_:_:)`,
    `onTapGesture`.
  - State: `@State`, `@Binding`, `@Bindable`, `@Environment`,
    `EnvironmentKey`, and Swift's `@Observable` classes. A change
    re-evaluates only the views that read the value.
  - `ViewTree`: a live tree of a root view. `update()` re-evaluates
    invalidated views and lays out; `render()` gives a `Bitmap`;
    `elementTree` gives the tree as text; `click(at:)`, `click(text:)`
    and `scroll(at:dx:dy:)` drive input; `onInvalidate` is the hook a
    window uses to schedule a frame; `bodyEvaluations` counts work for
    checks.
  - `ImageRenderer` (SwiftUI's name) for one-shot images and trees.
  - Not yet: scroll bars, animation, element names, pressed looks for
    tap gestures, a focus ring (a PolymerDesign look), scrolling the focused view
    into view.
- `polymer` command: `check [filter] [--list] [--verbose]`,
  `render <screen> <out.png> [--scale N] [--click "text"] [--scroll N]...`,
  `tree <screen> [--click "text"] [--scroll N] [--key K]...` (steps are applied in
  the order given), `zoom <in> <out> x y w h factor`.
  Screens: `albums` (static), `counter` (state and buttons), `list` (a
  scroll view of forty rows), `library` (a lazy stack of 20,000 rows). They live in
  `PolymerChecks/UIChecks.swift`; a real screen registry comes with
  PolymerApp.

## How the view tree works (session 2)

Read this before changing `PolymerUI`.

- **Nodes persist.** Each view resolves to a `Node` (`Node.swift`). When a
  body runs again, `reconcile(view, existing, context)` updates the node
  already in that place if it is the same kind of view, otherwise makes a
  new one and unmounts the old. Built-in views implement
  `PrimitiveView.resolve(existing, context)`; containers call
  `node.setChild(index, view, context)` and `removeChildren(from:)`.
- **Views with a body** get a `HostNode<V>` (`State.swift`). It keeps the
  view's `@State` storage, links `@State`/`@Environment` properties of
  each new view value to it (found with `Mirror`, only for view types that
  have such properties; the answer is cached per type), and evaluates
  `body` inside `withObservationTracking`.
- **Invalidation.** When something a body read changes, its host is put
  on the tree's queue (safe from any thread). `ViewTree.update()` drains
  the queue, evaluates outer hosts first (which brings inner ones up to
  date), then lays out. Several changes before an update are one
  evaluation.
- **No stale registrations.** Swift's Observation has no public way to
  cancel a tracking. Every tracking of a host therefore also reads the
  host's `Epoch`; before each evaluation (and on unmount) the epoch is
  changed, which fires the old trackings and removes them from every
  object they watched. A generation number makes those firings no-ops.
- **Deferred closures.** `ForEach` runs its content closure during
  reconciliation, not inside the enclosing body, so it tracks its reads
  through `context.host?.track`.
- **Identity.** Structural by default. `ForEach` matches children by id
  (duplicate ids log an error that says how to fix it). `if`/`else`
  branches and `.id(_:)` changes start with fresh state.
- **Layout.** `Node.measure(proposal)` remembers answers; `place` skips a
  subtree whose frame is the same and has no changes below. A changed
  host invalidates itself and its ancestors only. Stacks lay out the
  flattened list of their content, so groups, `ForEach` and views with a
  body contribute their children directly.
- **Scrolling.** A `ScrollView`'s content keeps the frames it would have
  unscrolled. The offset (whole pixels) is applied when drawing
  (`DisplayList.translated`, inside `.clipped`) and when hit-testing, so
  a scroll step evaluates and lays out nothing. Stacks, text and fills
  skip drawing what is outside the clip. Every row is still built and
  laid out once; lazy stacks are the next step for long lists. The
  element tree and `click(text:)` use on-screen positions
  (`Node.screenFrame`).
- **Element tree.** Views with a body appear by type name
  (`SampleAlbumsView`), built-in elements by role; padding, frames and
  groups are left out. Order is drawing order, back to front.
- **Input.** `hitTest` finds the front-most drawn node; the click goes to
  the nearest enclosing `Button` or tap handler. A `Button` is clickable
  across its whole label area, a tap handler only where something is
  drawn.

## Display list and damage (session 4)

Read this before changing drawing in `PolymerUI` or `PolymerRender`.

- **Nodes record, renderers draw.** `Node.draw(_ list: inout DisplayList)`
  records operations with the calls `Canvas` has (`fill` for rects and
  paths, `drawGlyphs`, `clipped`, `translated`, `isVisible`). Each
  `DisplayItem` keeps its operation in local points plus the origin and
  pixel clip in force, and `bounds`: the pixels it may change (rects and
  paths rounded outward; glyph runs from the font's `head` glyph box plus
  2 pixels for darkening). Items that would draw nothing are left out.
  `Canvas.draw(list, in: region)` replays the items touching a region
  with the very same arithmetic, so a region drawn alone matches the
  whole image there. The GPU renderer will consume the same list.
- **Damage.** `DisplayList.damage(since:)` trims the common start and end,
  then matches the middle items by value in order (greedy, through a
  dictionary); unmatched items damage their bounds, old and new. A pixel
  outside the damage is covered by the same items in the same order in
  both frames, so it can't differ. Rectangles that touch are joined;
  past eight, the pair whose union adds least area is joined.
- **ViewTree.render** records a list each frame (two lists are reused in
  turn, so no allocation once warm), compares it with the last, clears and
  redraws only the damage in the kept canvas, and exposes `damage` and
  `displayList`. A size, scale or background change redraws everything.
  `render()` still converts the whole canvas to a `Bitmap` (headless
  output); a window will present only the damage.
- Known limits: scrolling damages the whole viewport (moving the
  pixels that stay visible comes later); a changed text run damages the
  whole run; the kept CPU canvas is 16 bytes per pixel.
- Checks: `render.display-list` (recording, damage cases, partial equals
  whole), `ui.damage` (an Add click redraws about 4% of the counter image;
  every frame while scrolling the plain and lazy lists equals a whole
  draw; every drawn pixel lies in some item's bounds).

## Skipping unchanged views (session 4)

- A view type that conforms to `Equatable` is compared with its last value
  when its parent runs again (`HostNode.update`). Equal, not invalidated
  by its own reads (`isDirty`), same environment: its body is not run and
  nothing below it is touched (`reconcile` returns the node without
  invalidating its layout).
- **Environment.** `EnvironmentValues.isSame(as:)` compares every value;
  custom values count as the same when `Equatable` and equal or the same
  class instance, button styles also when of one type with no stored
  properties. Anything else counts as changed (safe: the work is done). When
  only the environment changed, the host hands its last body down again
  with the new values, so text inside picks up a new font, without running
  the body; the body runs only if the view has `@Environment` properties
  (or nests a value that may, `LinksNestedProperties`).
- The last body is kept only for `Equatable` views. Per-type facts
  (properties to link, reads the environment, `Equatable`) are worked out
  once per type (`ViewTypeInfo`).
- With Swift 6 a hand-written `==` on a view must be `nonisolated` (views
  are `@MainActor`), as with SwiftUI.
- Non-`Equatable` views run whenever their parent does (SwiftUI also
  compares those field by field; see DIFFERENCES.md).
- Check: `ui.equatable` (counts with `bodyEvaluations`; after a font and
  line-limit change the tree and pixels equal a tree built anew).

## How lazy stacks work (session 3)

Read this before changing `LazyStacks.swift`.

- **Which ForEach is lazy.** `ResolveContext.lazyItems` is set by a lazy
  stack and passed on only by nodes a stack sees through (groups, views
  with a body, `if`/`else`, `.id`, tap handlers: `childrenAreLazy`); any
  other node clears it in `setChild`. A `ForEach` that sees the flag
  resolves to a `LazyForEachNode` instead of a `ForEachNode`.
- **LazyForEachNode** keeps every element's id, a closure that builds an
  element from the latest view values, and every element built so far.
  Its `children` are only the elements in view, so drawing, hit-testing,
  the element tree and `click(text:)` see only those. Built elements out
  of view are kept (not unmounted), so their state survives scrolling, as
  in SwiftUI; they are updated with new view values when they come back
  into view (a version number says which are current). Memory therefore
  grows with how much has been scrolled through; a recycling `List` can
  come later if that matters.
- **Sizes.** Items get their ideal size along the axis; across it the
  stack fills what it is offered (SwiftUI's lazy stacks do the same), so
  only built elements are measured. An element never measured counts as
  the average of those that were (one is built up front if none was).
  `starts` holds every item's position; it is worked out again (O(items),
  about 20k additions for the library) only when a measured size differs
  from the one used.
- **Placement.** The visible part is the nearest `ScrollNode.viewport`
  (or the whole tree without one), found by walking up. Items in it are
  found by binary search on `starts`, then built and measured; if real
  sizes moved things, that repeats (up to four rounds). When the total
  length differs from what the parent was told, the stack invalidates
  upward and sets `TreeState.layoutRequested`; `ViewTree.layout` then runs
  another pass (up to eight, with an error that says how to fix rows whose
  size never settles).
- **Scrolling.** Lazy stacks register with their scroll view while
  placed. After a scroll the scroll view calls `viewportMoved()`; only
  when other items come into view does the stack ask for placement
  (`setNeedsPlacementUpward`, which keeps every remembered size), so most
  scroll steps still evaluate and lay out nothing. The scroll view now
  clamps its offset before placing its content, because lazy stacks read
  it then.
- Known limits: rows above the view that were estimated move the content
  when they are first measured (no anchoring yet); only the nearest scroll
  view limits what is built; no `pinnedViews`. Check: `ui.lazy` (draws
  pixel-identical to a plain stack, builds about ten rows per ten scrolled,
  jumps to row 20,000 building only the rows there, keeps state, follows
  identity).

## How focus works (session 3)

- **Who can hold focus.** Nodes answer `acceptsFocus`: buttons (`TapNode`
  for `Button`) and `.focusable()` (`FocusableNode`). `TreeState.focused`
  is the focused node (weak). Tab and Shift-Tab, when nothing handled
  them, move through focusable nodes in drawing order (a depth-first walk
  of `children`, so a lazy stack offers only its rows in view), wrapping.
- **Clicks.** `click(at:)` focuses the nearest `focusesOnClick` node:
  `.focusable()` views yes, buttons no (macOS behaviour).
- **Keys.** `ViewTree.key(_:)` calls `handle(_:)` on the focused node and
  then each parent until one returns `.handled`. A focused button handles
  Space and Return. `.onKeyPress` is a `KeyPressNode` (passthrough).
  With nothing focused, only Tab does anything (as in SwiftUI, keys need
  focus).
- **@FocusState** wraps a `@State` (same storage linking). `.focused(...)`
  makes a `FocusBindingNode` that registers with the tree and holds two
  closures: "is the binding set to me" and "set or clear it". Moving focus
  (`TreeState.setFocus`) clears the bindings not around the focused node,
  then sets those around it, so an optional shared by several fields ends
  on the new one. After every evaluation `ViewTree.update` runs
  `syncFocus`: a binding set to its view by code focuses the first
  focusable node inside it; a cleared binding around the focused node
  drops focus; a focused node that left the tree drops focus. Writes made
  there re-evaluate the views that read them (up to four rounds). A
  `FocusBindingNode` that leaves the tree clears its binding on unmount,
  because the node can be freed before the tree looks again.
- Every node now has `isMounted` (false after `unmount`).
- Check: `ui.focus`.

## How pointer states work (session 3)

- `click(at:)` is `pointerMoved` + `pointerDown` + `pointerUp`. Down
  focuses a `focusesOnClick` view and remembers the nearest node with a
  tap action (`pressedNode`). Up runs it only if the pointer is still
  over it: a button's whole label area (`isUnderPointer`, which also
  respects enclosing scroll views and `.clipped()` via `clipsContent`),
  a tap handler only where something is drawn.
- **Button styles.** `TapNode.pressed` is a `StateStorage<Bool>`. With the
  default `PlainButtonStyle` the label is the button's child directly
  (no extra node). Any other style puts a `StyledButtonBody<S>` (a view
  with a body, hidden from the element tree) between them; it reads
  `pressed`, so pressing re-evaluates only that body. The label reaches
  the style as `ButtonStyleConfiguration.Label`, a primitive view that
  reconciles the original label.
- **Hover.** `.onHover` makes a `HoverNode` registered with the tree.
  `TreeState.updateHover` runs on every pointer move, on `pointerExited`,
  and after a scroll moves content under the pointer: exits first, then
  enters. Its area is the view's frame (padding included).
- A style's `@Environment` and `@State` are linked through the body that
  draws it (`StyledButtonBody` conforms to `LinksNestedProperties`).
- Known limit: hover is not recomputed when layout alone moves views.
- Check: `ui.pointer`.

## Text: how close to CoreText

`polymer check text.coretext` renders all 128 reference cases and writes
stacked comparison images (CoreText, ours, 4x difference) and
`report.json` to `out/checks/text/`.

Mean absolute error went 11.6 → 1.22 (session 1) → 1.12 (session 2, with
substitutions); worst image 1.93. The regression bound in the check is
1.2. What was measured (CoreGraphics with font smoothing, macOS):
- Line widths match CoreText exactly once GPOS kern lookups are counted
  once (Inter lists them twice).
- Stem darkening is an outline growth of `ppem * slope` pixels, capped at
  0.6 px, where `slope = 0.0118 + 0.0191 * L` and L is the linear
  luminance of the text colour (light text grows about twice as much as
  dark text). No ppem cut-off up to 72 ppem.
- Growth is the same horizontally and vertically, but vertical growth
  goes upward only: the bottom edge stays put. (Fitted per image: offset
  = half the growth, in every case.)
- Coverage is blended as plain source-over in sRGB-encoded values, as CG
  does.
- CoreText applies contextual alternates by default (Inter raises the
  colon in "3:42"); so do we now.

Next tuning ideas: the remaining difference is mostly inside curves and
counters; try growing by a Minkowski sum with a rectangle instead of the
mitred offset; check against mid-grey text (needs new references, see Mac
side) to confirm the luminance rule between the two measured colours.

