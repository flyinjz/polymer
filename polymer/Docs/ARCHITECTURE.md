# Architecture

How Polymer works inside, module by module. Read only the section for the
code you are about to change; `Docs/HANDOFF.md` says where work stands.
When a session finishes a piece, its "how it works" notes go here, not in
the handoff.

Sections: What exists · View tree · Display list and damage · Skipping
unchanged views · Lazy stacks · Focus · Pointer states · Text vs CoreText ·
Images.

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
  - OS services (`Services.swift`): `AppPaths` (appData, cache, music,
    documents, temp: OS roots, apps add their own folder), `FileDialogs`
    (open files, open folder, save; callback on the main actor, empty/nil =
    cancelled), `MediaControls` (`MediaCommand` handler in, `NowPlaying`
    with artwork out), `SystemMenu` (a `SystemMenuDescription` of menu bar
    groups plus quick actions, and a `SystemMenuHandler` that runs ids and
    answers live enabled/checked state when a menu opens, so menus are never
    rebuilt per frame), `Notifications` (local only), `PowerAssertion`
    (idle *system* sleep only; the display may sleep). Each has a headless
    fake (`Headless…`, plus `InMemoryFileSystem`) installed by default;
    backends replace them in `<OS>Backend.install()` via
    `Platform.installServices(...)`; `Checks.run` puts the fakes back so
    checks never touch the OS. `WindowEvent.filesDropped` carries file drops;
    `AudioOutputBackend.setDeviceChangeHandler` reports `AudioDeviceEvent`s
    on the main actor (default: never fires).
  - PolymerApp wiring (`SystemServices.swift`): `WindowHost.run` calls
    `connectSystemServices()`: it sends `commands.systemMenuDescription`
    to `Platform.systemMenu` (again whenever `commands.revision` changed,
    checked once per event) and routes media keys through
    `mediaCommandHandler` then `CommandRegistry.handleMediaCommand`.
  - Mac (`MacServices.swift`): FileManager folders, NSOpenPanel/NSSavePanel
    (`runModal`), MPRemoteCommandCenter + MPNowPlayingInfoCenter (artwork
    decoded once per distinct cover), NSApp.mainMenu with an app menu
    (Hide, Quit closes windows so the app gets `.closed`), Dock menu via
    an app delegate, UNUserNotificationCenter (skipped without a bundle
    id, as under `swift run`), IOPMAssertion, CoreAudio property listeners.
    Drops: `MacPolymerView` registers `.fileURL`.
  - Windows (`WindowsServices.swift`, unverified): SHGetKnownFolderPath,
    IFileOpenDialog/IFileSaveDialog, one hidden popup window that owns
    RegisterHotKey(VK_MEDIA_*), the Shell_NotifyIconW tray icon (quick
    actions menu, balloon notifications, now-playing tooltip), and
    SetThreadExecutionState. Drops: DragAcceptFiles + WM_DROPFILES.
  - Linux (`Linux.swift`): XDG folders (`user-dirs.dirs` parsed);
    everything else stays headless.
- `PolymerText`:
  - OpenType parser (`FontFace`): table directory and collections, cmap
    4/12, hmtx, `glyf` (simple and composite), CFF with a Type 2
    charstring interpreter (subroutines, flex, CID fonts), and CFF2:
    32-bit INDEX counts, the VariationStore's regions, and the `blend` /
    `vsindex` operators. `FontFace.outline(_:coordinates:)` takes
    normalized axis coordinates (CFF2 varies; `glyf` + `gvar` is not wired
    into it yet).
  - Colour glyphs: COLR v0 layers and COLR v1 paint graphs
    (`ColorPaint.swift`: layers, solid, linear / radial / sweep gradients
    with pad / repeat / reflect, glyph clips, every transform format,
    nested colour glyphs, all 28 composite modes) rendered by
    `FontFace.renderColorGlyph` into a premultiplied `ColorGlyphImage` over
    the ClipBox (else the font bounds). Each PaintGlyph rasterises its
    outline with our analytic rasteriser and masks a layer filled by its
    child; gradients are evaluated per pixel centre in paint space and
    interpolated premultiplied in sRGB-encoded values. `PaintVar*` formats
    draw at their default values. Bitmap strikes: `sbix` (png, jpg, tiff,
    `dupe`) and `CBDT`/`CBLC` (index formats 1 to 5, image formats 17 to
    19) through `FontFace.bitmapGlyph(_:pixelSize:)`, which picks the
    smallest strike at least as large as the size, else the largest.
    `Canvas.drawColorGlyph` (PolymerRender) draws either kind; ordinary
    text drawing does not call it yet.
  - Kerning: GPOS pair kerning (formats 1 and 2, extension lookups) with
    legacy `kern` fallback.
  - Substitution (`Substitution.swift`): GSUB single, multiple, ligature,
    context and chaining-context lookups (formats 1 to 3), extension
    lookups; the default features `ccmp locl rlig liga clig calt rclt`,
    any of which `FontFeatures(off:)` turns off. Lookups can run in
    stages with per-glyph feature masks (`ShapedGlyph.mask`), for the
    complex shapers.
  - Complex scripts (`ComplexShaping.swift`): `FontFace.shape` splits text
    into script runs (marks and joiners stay with their run) and gives
    Arabic, Devanagari and Thai/Lao runs to their `ComplexShaper`; other
    runs keep the default path, unchanged and without extra allocation.
    Arabic: joining types, then `isol fina medi init` masked per glyph,
    then `rlig calt liga clig mset`. Devanagari ('dev2', else 'deva'):
    syllables, pre-base matra moved first, reph (`rphf`) moved after the
    base before post-base matras, `half` on pre-base consonants, `blwf`
    on virama + RA, each basic feature its own stage, then the
    presentation features. Thai/Lao: SARA AM split into NIKHAHIT + SARA
    AA, NIKHAHIT moved before preceding tone marks. `VisualOrder` then
    reverses right-to-left runs (digits inside stay left to right) in
    `TextLayout.line` and per line in `TextLayout.lines`: a left-to-right
    paragraph with embedded RTL runs, not UAX #9.
  - Rasteriser: analytic coverage (signed-area accumulation, curves
    flattened to 0.01 px), outline emboldening.
  - Layout: `TextLayout.line` (shaping, advances, kerning) and
    `TextLayout.lines` (wrapping at spaces and hyphens, explicit line
    breaks, long words broken between characters, `lineLimit` with an
    ellipsis).
  - `GlyphCache`: outlines and coverage masks kept between draws, keyed by
    the exact fractional pixel offset (same pixels cached or not).
- `PolymerRender`: `Bitmap`, PNG decode/encode (our own), JPEG and GIF
  decoders, `RenderImage.decodeImage`, `Bitmap.resized`/`thumbnail` (see
  "Images"), `Canvas` (CPU
  reference renderer: rects, paths, glyph runs, rectangular clipping),
  `DisplayList` with damage (session 4; see "Display list and damage").
- `PolymerGPU`: backend-agnostic protocols, `DisplayListCompiler`,
  `GlyphAtlas`, shader sources and `SoftwareGPURasterizer` (the reference
  the backends are checked against, itself checked against `Canvas`).
  - Backend choice: `GPUBackends.register(_:)` / `makeDevice()`. Platform
    installs register what they have (`PolymerBackends.installDefault()`
    calls `MetalBackend.register()` / `D3D12Backend.register()`); the
    renderer takes the best device that can be made, nil meaning the CPU
    `Canvas`. Apps never name an API.
  - `GPUQuadInstance` is 88 bytes of 4-byte fields; `kind` is stored as
    `kindRaw: UInt32` (a Swift enum field was 1 byte plus undefined
    padding). `validateLayouts()` checks offsets and the actual kind word.
  - Coverage is kept between frames (`BatchCompiler`): a path by its shape
    and sub-pixel origin, a clip by its paths and the window size. The
    path atlas starts over between frames when nearly full; masks too big
    for it get their own texture while drawn. Images not drawn for a few
    frames are dropped once image textures pass 128 MB.
  - Clip paths: per run of items with the same `clipPaths`, the compiler
    takes `Canvas.clipCoverageMask` (same analytic mask as the CPU),
    crops it to the target, packs it in the path atlas (or its own texture
    if too big) and flags the instances (`clipMaskFlag`, mask offset);
    every fragment multiplies by texture 1 at `position + offset`. Batches
    key on `maskTextureID`. Checked by `gpu.clip-paths`.
  - Backdrop blur: a blur batch becomes `GPUCommandEncoder.backdropBlur`:
    copy the box out, three H+V box passes (`Canvas.gaussBoxRadii`,
    clamped at the box edges) in float scratch, resolve into the target
    inside the write rect, mixed by the clip mask. Bound state is
    undefined afterwards; the compiler rebinds.
- `PolymerGPUMetal`: Metal backend (`MetalGPUDevice` and its buffer,
  texture, pipeline, encoder). Compiles `GPUShaderSources.metalMSL` once per
  device. All textures are private: uploads are blits from a per-frame
  staging buffer in an upload command buffer queued ahead of the frame's,
  so they never race a frame on the GPU; up to 3 frames in flight
  (semaphore signalled on completion), staging reused only after its frame
  completed. Blur scratch textures are shared and grown (Metal hazard
  tracking orders reuse). `MetalOffscreen.render` / `readBitmap` are the
  headless path (`gpu.metal`: parity scene, blur, clip paths, 8 frames in
  flight each matching their own CPU frame). Window presentation not wired.
- `PolymerGPUD3D12` (UNVERIFIED, written without a Windows compiler):
  same protocols on Direct3D 12. HLSL entry points share the MSL names;
  compiled with `D3DCompile` (SM 5.1, in-box d3dcompiler_47). One root
  signature (b0 uniforms, t0 root SRV instances, t1-t3 tables, b1 blur
  constants, static sampler). 3 frame slots each with allocator, fence
  value and upload ring; uploads are copies recorded in the frame's list;
  resources dropped by Swift are released after their fence. SRVs live in
  a CPU heap and are copied into a per-frame shader-visible ring when
  bound. SV_InstanceID ignores the start instance, so the instance SRV
  address is offset instead. `D3D12SwapChain`: flip-discard, 3 buffers,
  frame-latency waitable object (latency 1) + Present(1) for refresh
  pacing. `D3D12Offscreen` + `gpu.d3d12` check it (skips off Windows).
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
- App headless tooling (G33). `PolymerApp/AppCommandLine.swift` parses an
  app's command line (`AppCommandLine.parse`, unknown `--` options are
  refused, single-dash OS arguments ignored) and runs headless ones
  in-process (`PolymerApplication.runHeadless`): it installs the headless
  service fakes with `Platform.paths` = `AppPaths.scratch(--data)` or
  `AppPaths.headless` *before* `init()`, calls `registerScreens(in:)`
  (a `ScreenRegistry`) and `selfTests`, builds a `WindowHost` around the
  named screen (or the window body) so commands and settings are in the
  environment, applies `HeadlessStep`s (`ViewTree.apply`, shared with
  `polymer tree/render`), then renders and/or prints; the previous
  services are put back after. `Polymer/Entry.swift` (`main()`) only
  prints the result and exits. `polymer diff` is `PolymerChecks/DiffCommand`
  (not PolymerTools, so checks run it) over `PolymerRender/ImageDiff`
  (per-channel mean/max, mask, key colours, region, heat map; headline
  number is the R,G,B mean, as in `text.coretext`). Checks: `app.tools.*`;
  `app.purity` scans every Swift file of each `Examples/*` package and of
  packages given with `polymer check app.purity --path <dir>`.
- Windows (G4/G5, `PolymerApp/Scene.swift`). `WindowManager` holds a factory per
  id (main from `makeBody`, the rest from `windows: [Window]`); `open(id)` builds
  a `WindowHost` with `openWindow`/`dismissWindow`/`windowControl` in its
  environment, applies the saved frame, and calls `WindowRunner.openWindow`
  (non-blocking); `run()` opens main and calls `runEventLoop()`. Host callbacks
  (`onFrameChanged`, `onFocusChanged`, `onClosed`) keep `focusedID` and the
  frames store. `HeadlessWindowServer` (PolymerPlatform) is the test backend:
  it logs open/focus/close/zoom/drag and renders each window on request.
  `--window <id>` opens one there. Checks: `app.windows.*`, `app.commandline.window`.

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
  each new view value to it (`Mirror` finds their byte offsets once per type; later values are
  linked through the offsets, unless they differ between values), and evaluates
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

## Views that change on their own (Canvas, TimelineView, transitions)

- **Canvas** (`Canvas.swift`): the renderer writes `GraphicsContext` commands
  (rect, path, glyphs, canvas-local) into the node's array; `draw` replays them
  translated and clipped to the frame. It runs again only after a resolve or a
  resize. Strokes become filled quads plus joint octagons, wound alike.
- **TimelineView** (`Timeline.swift`): an `AnimatableTicking` node keeping its
  resolve context; `tick` rebuilds its child and re-places it in its own frame
  when the size is unchanged (else invalidates upward and requests layout).
  `isOnScreen` walks ancestors' clips; `draw` re-registers it.
- **GeometryReader** rebuilds its child in `placeChildren` when the size changes.
- **Transitions** (`Transition.swift`): `TransitionNode` animates one amount per
  part (1 to 0 in, 0 to 1 out). Removal keeps it in `TreeState.leaving`, drawn
  by `ViewTree.render` after the root (`drawOverlays`, with the drag preview).
  `MatchedGeometryNode` re-places its child at an interpolated frame each tick;
  `@Namespace` storage keeps each id's last screen frame.
- **Scroll reader** (`ScrollReader.swift`): `scrollTo` walks the reader's
  subtree for `IDNode`/`ForEachNode` ids or a `LazyForEachNode` id
  (`LazyStackNode.itemRect`), then `ScrollNode.scroll(to:animation:)` (a glide
  stepped by `tick`). Drag and drop: `DragDrop.swift`, on `DragGesture`.
- A node whose own `draw` must run cannot be a `PassthroughNode`: stacks draw
  the flattened leaves of passthroughs directly.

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
  turn, so no allocation once warm), compares it with the last, and draws
  only the damage, 32 rows at a time, into a float strip (`Canvas.store(only:)`:
  the canvas keeps its size and coordinates but stores one strip), converting
  each strip into the kept 8-bit `Bitmap`; scroll blits move that bitmap. No
  whole-window float canvas or kept backdrop exists. Path and clip masks are
  kept across the strips of a frame (`cachesMasks`). A blur taller than a strip
  is made first from the items under it drawn over its bounds
  (`Canvas.backdropBlur(of:at:blurs:background:)`). A size, scale or background
  change redraws everything. Exposes `damage` and `displayList`.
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

Extra reference cases (2026-12, Mac), 56 images beside the 128 base ones,
all made by `Tools/Reference/coretext_reference.swift` (base images
unchanged byte for byte): mid-grey text on dark and light (mean 0.75,
worst 1.09), coloured text (compared on all three channels; mean 0.91,
worst 1.29), `liga`/`calt` on and off for Inter and JetBrains Mono (mean
1.07, worst 1.53), and paragraphs wrapped by CTFramesetter at 190 pt
(line breaks identical to ours; mean 1.42 against 1.36 for the same fonts
and settings as single lines: all 13 pt, the hardest size). Over all 184:
mean 1.066, worst 2.12. A parameter sweep with the new cases still lands
on the current stem-darkening slopes, so the mid-grey cases confirm the
luminance rule.

Found while making them: when a baseline lands on a whole pixel (within
about 1/256), CoreText at small sizes draws glyphs grid-fitted vertically
(Inter 13 px "H": top edge snapped from 9.46 to 9.0 px, crossbar in one
row, ~8 % less ink, no upward growth). CTFramesetter puts lines on whole
points, so the wrapped references start the frame at 3.7 pt to keep
baselines fractional like every other case. Polymer does not grid-fit;
matching this is the "vertical-only alignment at small sizes" of DESIGN §4
and would need the font's hints (CFF hstems / blue zones, TrueType
instructions) or an autohinter.

Next tuning ideas: the remaining difference is mostly inside curves and
counters; try growing by a Minkowski sum with a rectangle instead of the
mitred offset.

## Images: decoding and resizing (PolymerRender)

- **Entry.** `RenderImage.decodeImage(bytes)` sniffs the signature: PNG
  (`PNG.decode`), JPEG (`JPEG.decode`), GIF (`GIF.decodeFirstFrame`);
  WebP and anything else get an error naming the supported formats. Every
  decoder checks `ImageLimits` (32768 per side, 2^26 pixels) before it
  allocates; for PNG `decodeImage` reads IHDR first. Output is straight
  alpha RGBA, sRGB assumed (ICC profiles are ignored).
- **JPEG** (`JPEG.swift`): SOF0/1/2 (baseline, extended sequential,
  progressive), Huffman only, 8-bit, 1/3/4 components, any sampling
  factors that divide the largest (4:4:4, 4:2:2, 4:2:0, 4:4:0, 4:1:1 ...),
  restart intervals, EXIF orientation (APP1 tag 0x0112, applied by
  `Bitmap.oriented(exif:)`). Lossless, hierarchical, arithmetic, 12-bit and
  DNL are refused with a message. Sequential scans IDCT each block straight
  into the component plane (no coefficient buffer); progressive keeps
  Int16 coefficients for the whole image and IDCTs at the end.
  - Bit reader: 64-bit buffer, refilled a byte at a time, never reads past
    a marker; past one it feeds zeros and counts them (`padBits`). Using a
    padded bit means the data ended early, so the error says truncated (a
    valid stream never needs them). Checked after every MCU, so a cut file
    fails fast. Huffman: 9-bit lookup, canonical maxcode for 10-16 bits.
  - Arithmetic, all integer (bit-identical everywhere): libjpeg's
    `jidctint` "islow" IDCT (13-bit constants, 2 bits kept between passes,
    64-bit wrapping arithmetic so corrupt coefficients can't trap);
    libjpeg's 16-bit fixed-point YCbCr->RGB tables; chroma upsampling is
    linear interpolation between sample centres, edges clamped, exact
    integer weights (2x: 3/4 + 1/4, like libjpeg "fancy" upsampling but
    with plain round-half-up instead of its alternating bias).
  - Colour: 3 components are YCbCr unless an Adobe marker says transform
    0 (or ids are 'R','G','B' with no JFIF/Adobe marker). 4 components are
    Adobe inverted CMYK (R = C*K/255 on the stored values) or YCCK
    (transform 2: YCbCr->RGB, then R = (255-R)*K/255). No colour management.
  - Ends: a missing EOI is accepted only when every component is complete
    (sequential: scanned; progressive: every coefficient refined to bit 0).
- **GIF**: first frame only, LZW (clear/EOI/KwKwK, 12-bit cap), global or
  local palette, transparency from the graphic control extension,
  interlaced rows; composited on a transparent canvas the size of the
  logical screen.
- **Resize** (`Resize.swift`): `Bitmap.resized(width:height:filter:)`
  with `.area` (exact box overlap, weights from integer interval overlaps)
  or `.lanczos3` (window 3 x max(1, ratio), centres at
  (i + 0.5) x ratio - 0.5, edge pixels repeated); `thumbnail(maxPixel:)`
  shrinks (never enlarges) with Lanczos-3. Weights are 14-bit fixed point
  normalised to exactly 1 << 14 (rounding remainder on the largest tap);
  horizontal pass keeps 6 extra bits in Int32, vertical pass accumulates a
  whole row (vectorises) and rounds once. Flat images stay exactly flat.
  Non-opaque images are premultiplied first and unpremultiplied after
  (colour clamped to alpha), so transparent pixels never bleed; opaque
  images skip both. Filtering is on sRGB-encoded values, as CoreGraphics
  does.
- Checks (`render.image`): fixtures in `Tests/Fixtures/Images`: JPEGs
  written by Pillow and a small encoder (4:4:0, 4:1:1, YCCK), and reference
  PNGs from another decoder (ImageIO, or WIC for the files the check names).
  Our decode must be within mean 0.6/255 and max 6/255 of the reference;
  4:1:1 is pinned by hash only, since we interpolate its chroma and WIC
  repeats it; decode and resize outputs are pinned by hash (same
  bits on every OS); corrupt and truncated inputs must throw or decode,
  never crash.


## Bit-perfect playback (PolymerAudio, PolymerPlatform)

Decoders give integer PCM as n / 2^(bits-1) in doubles (exact). With `trackRates` set, the engine never resamples a track
whose rate the device has: `nextStep` stops the producer at such a track (`rateBreak`), the consumer drains the ring and
then plays silence, `outputRateNeeded` reports the rate, and `setOutputRate` (stream stopped) prepares the graph again and
restarts from the break with a new generation. `AudioGraph.render` skips bypassed and transparent nodes (`skipped` flags,
reset on reactivation). `AudioEndpointRenderer` encodes integer device formats straight from doubles
(`AudioRenderBridge.render(doubles:)`). Each `AudioOutputStream` reports an `AudioOutputPath`; `PlaybackSignal` reports the
engine's side. Checked by `audio.bit-perfect` (graph, engine rate breaks, encodings) and i2s `play-bit-perfect` (rate
choice, status wording).

## Accounts and streaming (PolymerPlatform, i2s Services/)

`Platform.secrets` (Keychain), `Platform.webSignIn` (the OS's sign-in window, ending on a custom scheme) and
`Platform.systemMusic` (the Music app: library, covers, commands, state) are interfaces in `Accounts.swift` with headless
stand-ins that record; `MacAccounts.swift` implements them. `HTTPClient.send` does methods other than GET.

In i2s, `ServiceHub` connects, reads and switches services and keeps `<data>/services.json`. A service's songs are a
`MusicLibrary` with `service` set (folder `<data>/Services/<kind>`), whose editing calls do nothing. `Player.use` and
`Browser.use` swap libraries whole; `SessionKeeper` keeps the files' queue from before and brings it back. While a service shows,
`Player.remote` is a `RemoteTransport`: it sends wishes to a `RemotePlayer` one at a time, dropping those a newer one replaces.
The player gives a window of songs (`lookahead`) and moves the position by the clock from the last known place (`anchor`),
follows the service from song to song inside the window, and starts the next song itself once Up Next changed (`handedStale`).
`heard` takes the service's word on place, volume and pause, except within 3 s of a song's end. Covers come through
`MusicLibrary.coverSource` when first shown. Checked by `services-*`; those hold the main actor, so tasks on it are not run there.

## iOS (PolymerPlatformIOS, TouchTracker)

`IOSWindowRunner.openWindow` keeps each window as an `IOSWindowSession` (UIKit is not running yet);
`runEventLoop` calls `UIApplicationMain`, and the scene delegate shows the first session in a full-screen
`IOSPolymerView` (a `CAMetalLayer`). The view sends `.resized`, `.safeAreaChanged`, `.focusChanged` (scene active)
and one finger's `.touch` (coalesced samples, the OS timestamp). Its display link runs only while something changed or
`needsAnimation`: the GPU surface first, else the CPU frame through `IOSFramePresenter` (three shared BGRA textures,
damage from `PresentDamage`, a blit to the drawable). `WindowHost` hands touches to `TouchTracker`, which drives the
tree's existing pointer, scroll, fling and secondary-click entry points, plus `ViewTree.pressHasDrag` and `cancelPress()`.
A drag with `DragGesture.touchAxis` (`ViewTree.pressDragAxis`) waits for the first move past the slop: along its axis the
finger drags it, across it the list under it scrolls (a row that swipes sideways in a vertical list).
Audio: `IOSAudioOutputStream` is the Mac stream's RemoteIO twin; route changes and the end of an interruption reach the
player as `.devicesChanged` and `.streamLost`. Files, process and `MetalGPUDevice` are the Mac's, built for iOS too.
Keyboard: after every event `WindowHost` asks `ViewTree.isEditingText` and, when it changes, calls
`WindowSession.setTextInputActive` (a no-op on desktops). The iOS view then becomes first responder (`UIKeyInput`):
typed characters arrive as the same `.key` presses a hardware keyboard sends, and the keyboard's height joins the
bottom safe-area inset so the dock rises above it.
