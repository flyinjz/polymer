# Decisions

Append-only log of decisions and why, newest last. Read when a choice you
face may already have been made; add one line-pair per new decision.


- 2026-11-13: name Polymer; public repo without encryption; no number
  targets; no milestones; own text rasteriser instead of FreeType; no
  Foundation; MP3 decoder our own.
- 2026-11-13 (Windows 1): modules enter `Package.swift` only once they have
  code. Platform backends are picked once, in the entry point
  (`Platform.install`); the only `#if os` outside backends is there.
  Checks are our own runner (`polymer check`), not XCTest (which needs
  Foundation). Geometry types are named `Point`/`Size`/`Rect` (listed in
  DIFFERENCES.md). The font face type is `FontFace`, leaving `Font` free
  for the SwiftUI-style font description in PolymerUI. Canvas blends in
  sRGB-encoded values (as CoreGraphics and browsers do), so colours and
  glass match the Mac look; text uses the measured CoreText rule above.
- 2026-11-13 (Windows 1): `View` and `ViewBuilder` are `@MainActor`, as in
  SwiftUI; checks run on the main actor. Shapes take 10x10 points when
  offered no size, Spacer's minimum length and stack spacing default to
  8 points (SwiftUI's values).
- 2026-11-13 (Windows 2): observable state is Swift's own Observation
  library (`@Observable`, `withObservationTracking`), so models are
  written exactly as for SwiftUI. Observation and Synchronization ship
  with the Swift toolchain like the standard library; they are not
  Foundation. `import Polymer` re-exports Observation.
- 2026-11-13 (Windows 2): `@State` and `@Environment` are found with
  `Mirror`, as the only use of reflection: once per view type to learn
  whether it has such properties, then per evaluation only for the types
  that do. DESIGN §5 says "no reflection" about start-up; this is noted
  here because it touches that sentence. The alternative (linking state on
  first read) loses state that a body never reads.
- 2026-11-13 (Windows 2): no body is skipped when its view value is
  unchanged; a parent's evaluation evaluates the views inside it. Fine
  grain comes from observation (a change reaches only the readers).
  (Session 4: `Equatable` views are now skipped; see "Skipping unchanged
  views".)
- 2026-11-13 (Windows 2): text lines are spaced by the line height
  rounded up to whole pixels, each baseline on a pixel row, so wrapped
  lines are evenly spaced at any scale.
- 2026-11-14 (Windows 3): lazy stacks keep built elements (state survives
  scrolling, as in SwiftUI) rather than recycling them; they estimate
  unbuilt rows by the average measured size; they fill the space offered
  across their axis. Laziness is decided while resolving (a context flag)
  rather than by deferring every `ForEach`, so plain stacks behave exactly
  as before.
- 2026-11-14 (Windows 4): views record a display list instead of drawing
  into a canvas; the CPU canvas replays it. One drawing path for the CPU
  reference, damage and the coming GPU renderer. Damage matching is
  greedy rather than a full longest-common-subsequence (linear, and wrong
  only towards drawing more).
- 2026-11-14 (Windows 4): text offered too little height keeps the whole
  lines that fit (never fewer than one) and ends the last in an ellipsis,
  measured against its line height rounded to pixels; `lineLimit` and the
  height together give the smaller count.
- 2026-11-13 (Windows 2): the glyph cache keys on exact fractional
  positions rather than quantised ones, so nothing changes in the
  CoreText comparison. It empties itself when it reaches its limit (no
  LRU yet).


## Session 2 review: what was changed and why

- **Text on a transparent canvas came out dark at the edges.** `drawText`
  blended against the un-premultiplied background, which is black where
  nothing is drawn. Text now goes through the same source-over as
  everything else (identical on opaque backgrounds). Check:
  `render.transparent`.
- **Glyph pixels depended on the distance from the origin.** Positions
  were narrowed to Float before subtracting the mask origin. Glyphs are
  now rasterised at the fractional part of their position and the mask
  moved by the whole part. Check: `text.cache`.
- **Every glyph was parsed, flattened and rasterised on every draw.**
  Added `GlyphCache`.
- **Layout measured children over and over** (each stack level asked each
  child three times, so cost grew exponentially with nesting). Sizes are
  now remembered per node.
- **The node tree was rebuilt from scratch for every image**, with no
  place to keep state. Replaced by the retained tree described above.
- `TextRenderingOptions.blend` and `darkening(x:y:)` removed: blending
  was measured to be plain source-over and growth is one number
  (`growth(ppem:luminance:)`). One way to do each thing.
- `ForEach(data, content:)` without ids replaced by SwiftUI's three
  forms. `.environment { }` (a closure) replaced by SwiftUI's
  `.environment(\.keyPath, value)`.
- The element tree lists a background before its content instead of as
  the content's last child.
- Checks run on the main actor (`Check.run` is `@MainActor`).
- `polymer` arguments are parsed properly (options with values).
- **Audio output streams** are part of `AudioOutputBackend`:
  `openStream(device:format:render:)` takes an `AudioRenderCallback`
  (64-bit interleaved, real-time safe; `GaplessPlaybackEngine.outputRenderer`
  is one). The shared `AudioRenderBridge` (PolymerPlatform) owns the scratch
  buffer, chunks to `maxFrames` and converts to float32, so OS backends only
  hand it their device buffer. The Mac uses an AUHAL unit with a float32
  interleaved client format (CoreAudio converts rate and layout). Headless
  backends return `HeadlessAudioOutputStream`, whose `pull` is the fake sink
  `platform.audio-output` checks against; checks never open a device.
  Backends without streams throw an error saying so (Windows for now).
- **Pixel loops use pointers and `while`.** In debug builds `for i in 0..<n`
  and array subscripts go through unspecialised generic code (~20x slower),
  which made debug `polymer check text` take minutes of CPU. PNG
  decode/encode, inflate, `Canvas.bitmap`, `Bitmap.grey` and the text
  comparison now use `withUnsafe(Mutable)BufferPointer` loops; outputs are
  byte-identical.
- 2026-11-30: apps are 100% Polymer. i2s and every pgr app have one
  `Package.swift` identical on every OS, depend only on the `Polymer`
  product, import only `Polymer`, and contain no `#if os` or platform
  conditions. Why: the same source on Mac and Windows, nothing per OS for
  an agent to remember or get wrong. How: `PolymerBackends` (the only
  aggregator allowed `#if os`, like a backend) calls each OS's
  `<OS>Backend.install()`; `Polymer` depends on it, and
  `PolymerApplication` gained an `init()` requirement plus a `main()` that
  installs backends and runs the window (`--headless-render`, `--tree` for
  headless runs), so `@main struct App: PolymerApplication` is the whole
  entry point. `polymer` uses `PolymerBackends.installDefault()` too.
  `Examples/MiniApp` proves it; `app.purity` scans `Examples/*` and
  `check.sh` builds MiniApp. This replaces the 2026-11-13 rule that the
  entry point holds the one `#if os`, and DESIGN §9's hybrid move (Polymer
  inside a SwiftUI view, Qt replaced page by page): i2s is a ground-up
  Polymer app in its own repo, `Core/` becomes shared Swift inside it.
- 2026-11-30 (Mac, WASAPI): the WASAPI stream is split in two. Everything
  that is not a COM call (sample encodings and float-to-int conversion,
  WAVEFORMATEXTENSIBLE bytes and mix-format parsing, REFERENCE_TIME period
  math, the per-event padding/GetBuffer/ReleaseBuffer fill and underrun
  count) is `PolymerPlatform/AudioEndpoint.swift`, checked headlessly by
  `platform.wasapi-logic` against a fake device with WASAPI's buffer
  contract. `WASAPIOutput.swift` keeps only the COM calls, render thread
  and notifications. Shared mode always feeds float32 at the requested
  rate and lets the engine convert (AUTOCONVERTPCM) when it differs from
  the mix format, like the Mac's AUHAL. Exclusive mode (`mode: .exclusive`,
  for bit-perfect output) tries float32, int32, int24-in-32, packed int24,
  int16 in that order and never falls back to shared by itself: it throws
  saying why (in use, not allowed, rate not taken) and the caller opens a
  shared stream; a silent fallback would break the bit-perfect promise.
  Integer output goes through the bridge's float32, exact for sources up
  to 24 bits. Underruns: an empty buffer at a shared-mode event, or a wait
  longer than four buffers (min 100 ms). Device changes come from
  IMMNotificationClient and are delivered with `Task { @MainActor }`;
  default role is eMultimedia. Streams never move themselves to a new
  device: a lost device stops the stream and reports `.streamLost`.
  GUIDs and HRESULTs are literals and avrt.dll is loaded at run time, so
  nothing depends on uuid.lib or on Package.swift linker settings.
- 2026-11-30 (OS services): apps get every OS service through
  `Platform` (`paths`, `fileDialogs`, `mediaControls`, `systemMenu`,
  `notifications`, `power`), so i2s needs no `#if os` or OS import. Each
  service is a protocol with a deterministic headless fake installed by
  default, like the clipboard; `Checks.run` reinstalls the fakes because
  `polymer` installs the real backends first. Callbacks run on the main
  actor; dialogs answer through a completion (no async), and the Mac and
  Windows dialogs are modal (`runModal`, `IFileDialog.Show`), so the
  window does not animate while one is open. The system menu is described
  by shared value types built from `CommandRegistry` (PolymerPlatform
  cannot see PolymerApp); live enabled/checked state is pulled when a
  menu opens instead of rebuilding menus on every change. Media keys map
  to fixed command ids (`media.playPause`, ...) so one command serves the
  button, the shortcut, the menu and the key; play/pause fall back to
  play/pause; seek (which carries a value) goes to
  `WindowHost.mediaCommandHandler`. Windows: no SMTC yet (needs WinRT);
  media keys come from RegisterHotKey, which fails per key if another
  player holds it, and now-playing shows only in the tray tooltip.
  Notifications on Windows are tray balloons (shown as toasts), not
  WinRT toasts. Jump lists are not done. Linux keeps the fakes except
  for XDG folders (portals need D-Bus). File drops are a `WindowEvent`
  and a `.dropDestination` modifier with string paths.
- 2026-11-30 (GPU backends): the platform registers GPU backends and
  `GPUBackends.makeDevice()` picks one; nil is the CPU `Canvas` path, so
  apps never see an API. Clip paths are a coverage mask, not a stencil:
  the mask is the exact `Canvas.clipCoverageMask` (8-bit in the atlas), so
  GPU and CPU agree to within 1/255 at edges and stencil could not give
  anti-aliased edges anyway. Backdrop blur is an encoder operation rather
  than a quad shader because it must read the target; it reuses Canvas's
  box radii and edge clamping so results match (max 1/255 on Metal).
  Metal uploads moved from `replace(region:)` on shared textures to
  staged blits ahead of the frame: the old path let a CPU write land
  while an earlier frame still sampled the path atlas. HLSL uses
  `D3DCompile` (ships with Windows) instead of DXC, which would be a
  dependency. `Canvas.gaussBoxRadii`, `Canvas.clipCoverageMask(for:width:height:)`
  and `PixelRect.clamped(to:)` became public so the GPU code shares them.
- 2026-12 (Mac, PolymerText): **complex-script shaping is our own, no
  HarfBuzz** (this replaces DESIGN D5's HarfBuzz plan). HarfBuzz would be
  a C++ dependency with its own build on every OS for scripts i2s rarely
  shows; principle 1 allows outside code only where writing ours is
  unreasonable, and the core of Arabic joining, Devanagari reordering and
  Thai SARA AM is a few hundred lines on top of the GSUB engine we
  already have. The `ComplexShaper` protocol (internal) is the seam if a
  script ever needs more. Covered: Arabic joining forms through GSUB
  (`isol fina medi init`, then `rlig calt liga clig mset`), lam-alef;
  Devanagari syllables with pre-base matra, reph, half forms and rakaar
  (`dev2` model, also used for `deva`-only fonts); Thai/Lao SARA AM;
  visual reversal of RTL runs. Not covered: GPOS mark attachment
  (mark-to-base, mark-to-mark, cursive), so marks sit where their advance
  puts them; the full bidi algorithm (UAX #9: no RTL paragraphs, no
  mirroring, editing carets for RTL text still assume logical order);
  other Indic scripts (Bengali, Tamil, …), Khmer, Myanmar, Hebrew marks,
  Syriac/N'Ko joining; `deva` old-spec halant reordering; Arabic `stch`
  and justification; AAT `morx` fonts (Geeza Pro, Thonburi). On this Mac,
  SF Arabic, SF India (CFF2) and Tahoma give CoreText's glyphs for
  lam-alef, seen-lam-alef-meem, half forms, reph, rakaar and Thai, but
  SF Arabic's beh family differs: CoreText splits the dots into separate
  glyphs there and we do not (cause not found).
- 2026-12 (Mac, PolymerText): COLR v1 is a library capability with
  gradients drawn per spec; the pgr look still bans gradients in UI.
  Colour stops interpolate premultiplied in sRGB-encoded values (as the
  canvas blends). Variable paints draw at their defaults until the item
  variation store is applied. Bitmap glyph images stay encoded in
  PolymerText (no image codec there); PolymerRender decodes PNG to draw.
- 2026-12 (Mac, references): the wrapped CoreText references start the
  frame at a fractional point so baselines don't land on whole pixels,
  where CoreText grid-fits glyphs (ARCHITECTURE "Text: how close to
  CoreText"). `text.coretext` keeps its 1.2 bound over all 184 cases and
  on its own for the grey, coloured and feature groups; the wrapped group
  (all 13 pt) must be within 0.1 of the same cases drawn as single lines.
- 2026-12 (Mac, P-tools/G33): app headless tooling. Screens and
  self-tests are `PolymerApplication` requirements with empty defaults
  (`registerScreens(in:)`, `selfTests`) rather than an opt-in protocol:
  one way, discoverable from the protocol. `--data <dir>` reuses
  `Platform.installServices(paths:)` with `AppPaths.scratch(dir)` (app
  data = `dir`, so the app's folder is `dir/<app name>`); every headless
  run installs the headless fakes and, without `--data`, the fixed
  `/headless` paths, so a headless run can never reach the real support
  folder. No new hook in Platform was needed. `--data` also works for a
  window run. The command line and the diff live in libraries
  (PolymerApp, PolymerChecks/PolymerRender) so checks call them
  in-process; executables can't be imported. `polymer diff`'s headline
  is the R,G,B mean (alpha listed apart), matching the CoreText figure;
  `--ignore-color` matches exact RGB in either image. `app.purity` now
  scans the whole package (not only `Sources/`) and refuses a
  `.package(` other than Polymer in a manifest (stricter, never looser).
- 2026-12-04: frames cost only what changed. Measured headless on the
  i2s playing window (1240x780 @2x, release; i2s `--self-test perf`):
  every frame converted the whole float canvas to 8-bit (19 ms, any
  change); a window-wide `BackdropBlur` made every change under or over it
  redraw and re-blur the whole window (130 ms). Now `ViewTree` keeps the
  8-bit frame and converts/scrolls only damage; `damage(since:)` expands a
  blur only when something drawn *before* it changed under it, and a
  canvas with `keepsBlurs` copies the kept blur result for partial
  redraws (memory: one float buffer per blur, traded for 100+ ms a
  frame); a kept blur covering the region skips everything under it; box
  blurs run row-wise over pointers (identical sums). Over 32 damage
  pieces merge into one box (pairwise merging was cubic). `FrameBuffer`
  carries `damage`; the Mac view renders once per run-loop pass after
  events and invalidates only damaged rects (nothing for no-op pointer
  moves), drawing only those pixels. `WindowRunner.runWindow(…onOpen:)`
  hands the host its session so state changed off-event (a playback
  timer) requests a redraw; runners without it keep the old behaviour.
- 2026-12-04: reduced-resolution blur for large radii tried and not landed
  (patch kept outside the repo). Area-average by f = sigma/8, 3-box blur
  small, bilinear upscale: 120 pt @2x window blur 95 ms -> 7-9 ms release,
  but against the full-resolution blur on hard-edged blocks it differs by
  max 3.3-9.8, mean 0.11-2.2 (of 255), worst at corners: the full blur
  clamps edges on each of its 3 passes, which the small image only
  approximates (padding once is worse: max ~40). Not shipped until it
  matches to rounding; next try per-pass edge-cell correction or f = sigma/16.
- 2026-12-07: reduced-resolution blur landed (f = sigma/8, sigma >= 16 px). Per axis the 3
  clamped passes run on f-pixel cells as fractional boxes of matching variance, with one end
  cell per pass holding that pass's exact full-resolution edge value (summed from the edge
  pixels), then linear interpolation. Error vs full resolution: max 0.17, mean <= 0.03 (/255;
  `render.blur-downscale`). 120 pt @2x window: release 31 -> 5.7 ms, debug 569 -> 77 ms.

## PlaybackEngine fixes from the i2s app (2026-12-07)
- `snapshot().framePosition`/`totalFrames` are always in the current track's file frames (the unit `seek(toFrame:)` takes), monotonic across seeks; they used to mix file and output frames when resampling. Why: apps derive time from them without knowing the output rate.
- `pumpReadAhead()` default `maxFrames: .max` no longer overflows when resampling.
- `enqueue` after read-ahead passed the queue end continues gaplessly into the new track; if playback had ended it pauses at the new track's start so `play()` continues from it (our decision).

## Windows window: per-batch render and the main queue (2026-12-07)
- Written on the Mac, UNVERIFIED. The Win32 loop drains every queued message with `PeekMessageW`, renders once if anything asked, then sleeps in `MsgWaitForMultipleObjectsEx` on the message queue and libdispatch's main-queue event. Why: rendering per message made each mouse move a frame; and main-actor jobs (`Task { @MainActor }`, `SystemClock` timers, the redraw request `PolymerApplication` sends from `onInvalidate`) run on the dispatch main queue, which a plain `GetMessageW` loop never drains, so off-event state never reached the screen. libdispatch exposes the hooks CoreFoundation's run loop uses (`_dispatch_get_main_queue_handle_4CF`, `_dispatch_main_queue_callback_4CF`); declared with `@_silgen_name` rather than importing Foundation for its run loop. Fallback when the handle is nil: `WaitMessage` (tasks then stall, visibly).
- `WM_TIMER` renders at once (it only arrives when the queue is empty, and it keeps animating inside modal loops: live resize, menus). Resize and first paint drop the kept frame and repaint all; otherwise only damage is converted to BGRA and invalidated, and GDI clips the full-frame `StretchDIBits` to the invalid region.
- Main-queue work does not run during modal loops (live resize, tray menu); accepted for now.

## Several windows per app (2026-12-08)
- `WindowRunner` gained `openWindow(options:handlers:)` (non-blocking) and `runEventLoop()` (until the last window closes); `runWindow` is now open + loop on Mac and Win32, so one-window callers are unchanged. `PolymerApplication.main()` runs through `WindowManager`. Why: several windows share one OS loop; each keeps its own `WindowHost` (tree, damage, frame), so state is shared only through the app's `@Observable` models.
- Window list is `var windows: [Window]` beside the main `makeBody()`, not a SwiftUI scene builder: one plain list, no result builder for scenes to maintain.
- Frames: points from the top-left of the main display (y down), content area only, saved per id in `<appData>/<main title>/windows.json` on each user move/resize end (`WindowEvent.frameChanged`) and on close; restored only if a display shows it; fixed-size windows restore position only.
- Modifiers reach the host as `WindowEvent.modifiersChanged` (sent only on change) rather than on every pointer case, and click count rides on `.pointerDown(…, clickCount:)` with a default, so existing event literals still compile. Side buttons are commands (`go.back`/`go.forward`) so ⌘[ and the mouse share one action.
- `beginDrag` hands the press to the OS move loop (`performDrag` / `WM_NCLBUTTONDOWN HTCAPTION`), which swallows the button-up; the window sends the pointer-up itself after. Win32 hidden title bar keeps caption styles and answers `WM_NCCALCSIZE`/`WM_NCHITTEST` (6 pt resize edges). Not done: Windows 11 snap-layout flyout (needs `HTMAXBUTTON` over the app's own zoom square), double-click-to-zoom in `WindowDragArea`.

## Customize engine, Table, Menu, Sheet, Tooltip (2026-12-08)
- Customize keeps one `CustomizeDocument` value (built-in overrides, app style payload as JSON per key, section order per page, named layouts); undo steps and workspaces are snapshots of it. Why: one value makes undo, workspaces, export and import the same code; JSON payload lets i2s keep its `customize.v2` style shape without Polymer knowing it. Import is lenient (unknown ids with `knownIDs`, malformed entries skipped and reported); the first bare-map format still reads.
- Every Polymer control applies `polymerCustomizable("polymer.<kind>")`: styling or hiding a kind reaches every control of it; no work and no element id when no `CustomizeState` is installed. Apps add per-instance ids with `.customizable(id)`.
- Customize mode makes content inert with an environment-based `.allowsHitTesting(false)` and gives each element an ancestor click handler, so the innermost customizable wins without frame bookkeeping. Content shape for passthrough nodes uses `contentFrame` (they are not placed inside stacks).
- Pointer modifiers and click count enter through `ViewTree.pointerDown(at:modifiers:clickCount:)` and `.onClick`; the window hosts still call the old signature (defaults), so ⇧/⌘ and double-click work headlessly first. Wiring `WindowEvent.modifiersChanged`/`clickCount` into `Application.handle` is left to the window work.
- `PolymerTable` scrolls itself (`.onScrollWheel`, `.onSizeChange`) and builds a fixed set of row slots instead of using `LazyVStack`, which keeps every row it ever built (state survives in lazy stacks): scrolling 100k rows must not grow memory. Rows are `Equatable` on index and flags, so a scroll within a row runs no row bodies.
- Menus ride the tree's context-menu layer (outside click, Escape, close after action) via `.popupMenu` for buttons; key presses go to the first `.onKeyPress` inside an open menu. Popup windows that leave the main window (G2 per-OS part) are not done.

## Canvas, TimelineView, GeometryReader, transitions, scroll reader, drag and drop (2026-12-08)
- `Canvas` (PolymerUI) shares its name with the CPU renderer `PolymerRender.Canvas`. Kept SwiftUI's name for apps (`import Polymer` resolves `Canvas { }` to the view, checked); PolymerUI's own `ViewTree` qualifies the renderer. The renderer's commands are kept on the node and replayed each frame; it runs only when the view is re-evaluated or resized, so an unchanged canvas allocates nothing and damages nothing.
- `TimelineView` rebuilds only its content on `ViewTree.tick`; when the content keeps its size it is placed in the old frame without invalidating ancestors (no tree layout, no bodies). Checked: a 60-bar spectrum under a timeline damages only its own pixels each frame and runs no body (`ui.canvas.timeline.perf`). Time is the sum of tick `dt`s, not a wall clock, for determinism. It drops out of `hasActiveAnimations` while clipped out of view and re-registers when drawn in view again.
- Removal transitions: a removed `TransitionNode` stays mounted, is held by `TreeState.leaving`, and is drawn after the root with the shift and clip of its old ancestors. Why: stacks draw flattened leaves, so a ghost kept in its old parent would not be drawn; the cost is that a leaving view draws over its siblings for the transition's length. The animation of a removal is the one of the resolve pass that removed it (`TreeState.passAnimation`, set per `reconcile`). A view counts as removed itself when every removed node above it has one child (its own modifiers, or a body).
- Nodes that must see their own `draw` (scroll geometry readers) are plain nodes, not passthroughs, for the same reason.
- `.draggable` rides `DragGesture(minimumDistance: 4)`; the drag session and preview live in `TreeState.drag` and draw over the tree. Payloads are any type, matched to `.dropDestination(for: T.self)` by `as? T` or `as? [T]`: no `Transferable` (no pasteboard, in-app only).
- Not done in this package: wheel-notch glide (needs the platform to tell wheel notches from trackpad deltas), scroll indicators (ScrollView draws none, so "hidden" is the only state), Escape to cancel a drag, `.scale` transitions, matched geometry beyond the frame. The window hosts should set `EnvironmentValues.accessibilityReduceMotion` from `Platform` workspace settings (G31).
- Text features (G20): letter spacing and tabular figures are a `TextStyle` per run in PolymerText, applied after shaping (`TextLayout.styled`), so plain text takes the unchanged path and the CoreText comparisons keep their exact bounds. `Text + Text` lays all parts out as one glyph array tagged with a `run` index (UInt16 in `PositionedGlyph`'s padding, no size growth); the node splits lines into per-run draws once and caches them. Text shadows are drawn as extra glyph copies (nine for a soft one) rather than a layer blur: the glyph cache serves them and no render-module change was needed.
- Text field extras (G8): the edit menu is built into `TextField` (`ViewTree.secondaryClick` opens it before any outer `.contextMenu`, as on macOS) because PolymerUI cannot see the command system; the app's `edit.*` commands and the menu both go through `ViewTree.performTextEdit`. Focus changes reach nodes through `Node.focusChanged` (select-all on focus, number commit on blur).

## Re-evaluated views keep their ancestors' layout when their size holds (2026-12-09)
- `HostNode.reevaluate` now calls `Node.invalidateLayoutKeepingSize()`: the view re-measures every proposal it had answered; if every answer is unchanged it is placed again in its old frame and no ancestor is invalidated, otherwise the old upward invalidation runs. Why: i2s's position tick (two small bodies) re-measured the whole window up to the root, and Customize's wrappers made that path deeper (update 0.51 ms → 0.23 ms in debug). Exact, not a heuristic: ancestors' cached sizes depend only on the child's answers, which are proven equal (Polymer has no baseline alignment to leak a change otherwise).
- `ViewTree.bodyLog` (nil by default) records the type of each evaluated body, to find what a change re-evaluates.
- `PolymerTable`: `TableColumn` gained `monospacedDigits` and `secondary` (text colour); the table gained `headerHeight`, `headerFont` and `dragsRows` (a row drags the selection, or itself, as `[ID]` to `.dropDestination(for: ID.self)`); header cells are `column-<id>` and rows `row-<index>` in the element tree. Group headings are still not done (i2s groups by ordering rows by album).

## i2s wave 3, player: bar split, lyrics, Up Next (2026-12-09)
- PlayerBar reads nothing from the player; transport, now playing (title, cover), timeline and side buttons each observe only what they show (double-click play 43 → 39 bodies, limit 40 kept). `NowPlayingPanel` folds the format line into a function (one body less per track).
- Lyrics: `LyricsStore` is owned by `Player`, which moves `current` on its position updates and seeks; a tick on the same line costs no view. Local only (`.lrc` beside the file, then FLAC `LYRICS`/`UNSYNCEDLYRICS`, ID3 `USLT`, MP4 `©lyr`: Polymer's parser now keeps the last two as `extraTags["LYRICS"]`, checked in `audio.metadata`). Follow is `ScrollViewReader.scrollTo` at 38 % with meimei's springs; Polymer has no `scaleEffect` or masks, so non-current lines fade by opacity only and there is no edge fade (no gradients in the pgr look anyway). Search for Lyrics is shown disabled (no networking).
- Up Next: queue editing lives in `Player` (play order edits requeue the engine from the current position, except a plain append with repeat off). The sheet uses `.polymerSheet` with its own rows, not `PolymerTable`: the table has no drop-between reordering yet. The host must apply `.upNextSheet(player:)` at the window root.
- Playback commands keep meimei's shortcuts (⌘←/→, ⌘., ⌘↑/↓, ⌥⌘S, ⌥⌘R) and take the media keys. Space is not registered: shortcuts run before views, so it would take the key from text fields.
- Equalizer stays a ten-band graphic EQ (the previous agent's choice); meimei's parametric editor (band types, A/B, solo, inspector, import/export, output meter) is not ported. Reviewed: toolbar helps, "[10 bands]", built-in / yours groups, Invert / Halve Gains, Reset to Flat, player-bar button lit while on with the preset in its tooltip. One `SpectrumAnalyzer` on `Player` feeds the EQ graph and the bar's spectrum (`refresh()` runs at most once a frame).

## i2s wave 2 (library UI, 2026-12-10)

- `LibrarySection` is meimei's `LibrarySource` plus `.album(key)` (meimei kept `albumKey` beside it); keys round-trip (`key` / `init?(key:)`). `Browser.open`, `goBack`, `goForward` (100 places, deleted playlists and albums skipped) are the pages' navigation hooks.
- Column sort follows meimei's NSTableView: a click sorts, the next reverses (no third "section order" state); a new section clears the sort and the selection. The filter is kept across sections (meimei).
- Starter smart playlists (Hi-Res, Recently Added, Unplayed) are added once: `library.json` gains `startersAdded`; an older file gets them on load, a deleted starter stays deleted. Smart contents are cached per playlist keyed by tracks (or, for rules that follow plays and likes, the listening revision), the playlist revision and the minute.
- Genres are counted with albums and artists when the tracks change (never on plays or likes). Sidebar genres fold under a chevron (not persisted yet).
- Group headings: Polymer `PolymerTable(headings:heading:)` draws taller unselectable rows at given indices; geometry by binary search over the heading list, so a 20k table stays O(visible). Stripes restart after each heading.
- Sheets: Polymer's sheet gained a subtitle, a status line and disabled buttons, so meimei's PlaylistEditorSheet (title, subtitle, "N tracks match", Cancel / Create) is one `polymerSheet` (one modifier whatever shows, so opening a sheet never rebuilds the window).
- Not ported: Refresh from File (the scanner skips unchanged files by size and mtime; forcing a re-read would need a scanner option), the artist avatar in the header (pages wave), ⌘F focus for the filter, the status bar's stop-after / sleep / EQ chips (no such state yet), meimei's JPEG normalising of stored covers (original bytes are kept).

## Feel pass: perf, motion, parity with meimei (2026-12-12)

- Canvas hot paths keep their exact arithmetic and only change how they run: rect fills blend runs of whole pixels four lanes at a time; images work out per-column values once per draw and, for a small image over many pixels (the blurred cover backdrop), blend from premultiplied texels four lanes at a time; the float-to-byte conversion drops range checks (2^23 mantissa trick) and is one flat loop for opaque rows. `render.fill-runs` and `render.image-upscale` compare each fast path with the per-pixel one bit for bit. Generic SIMD conversions (`SIMD4<Int32>(_:rounding:)`, `clamped`) are not specialised across modules and were 4x slower: avoid them in hot loops.
- Colours animate as in SwiftUI (fills, shapes, borders, the first text run): `AnimatedColor` lerps sRGB components and opacity on tick, no body evaluations; a view that just appeared starts at its colour. Needed to port meimei's 0.08-0.12 s hover and highlight fades.
- Table rows keep their own hover state (only the two rows re-evaluate). `PolymerTable(headerLines:quietHeader:)` gives meimei's header (muted labels, no column lines).
- Menus fade in and drop 3 pt over 0.13 s (meimei AppMenu); `.scale` (0.97) is left out: the display list has no scale transform.
- i2s: the now-playing card follows meimei's `WeightedStack`: natural height up to 60% of the column (calibrated: 375 pt in a 780 pt window); back/forward use meimei's `NavigationSlide` (44 pt spring + fade, old page leaves at once) instead of a two-page slide.
- Not done: the cover backdrop's 0.8 s crossfade (a full-window redraw per frame on the CPU), scale effects, the Mac present path (Timer at 120 Hz, CGImage per draw) which cannot be checked headlessly.

## 2026-12-16: hostile input, byte conversion, Windows build

- Float-to-byte conversions go through `byteClamped(_:)` (PolymerBase/Color.swift): comparisons instead of `min`/`max`, so NaN lands on 0 instead of trapping in `UInt8(_:)`. Used by the GPU batch compiler, glyph atlas, shader readback and colour emoji.
- Decoders never trust sizes from files: `Zlib.decompress(_:limit:)` stops at the expected output size; PNG validates IHDR length, bit depth/colour type and caps 32768 px per side and 2^26 pixels before inflating; AIFF sample rates outside 1 Hz-10 MHz are ignored (was an Int overflow); FLAC caps its up-front reserve (was a 118 GB allocation on a damaged header). Both crashes were found by the new `fuzz.*` checks: fixed-seed byte flips, truncations and splices over generated files and the image fixtures, identical on every OS.
- WASAPI COM headers are not in Swift's WinSDK module map, so a tiny C target (`PolymerWindowsC`, header only, Windows only) includes them. Chosen over hand-written vtable declarations: fewer lines, and the SDK stays the source of truth.
- Function keys: backends name them "f1"..."f12" and `KeyEquivalent` uses AppKit's characters (F1 = U+F704), so `.keyboardShortcut("cmd+f5")` means the same on both OSes.
- Window callbacks that can arrive off the UI thread (Win32 window procs, the Mac legacy timer) fall back (DefWindowProcW, or a hop to the main queue) instead of `MainActor.assumeIsolated` trapping.
- `MetalOffscreen.makeDevice()`/`readBitmap` exist on every OS (nil off Apple) so shared checks need no `#if`.
- App executables link with an 8 MB main-thread stack on Windows (`-Xlinker /STACK:8388608`, see `i2s/Package.swift`), matching macOS. Windows' 1 MB default overflowed in 28 i2s self-tests: a debug view-tree update recurses ~370 frames. Apps built on Polymer should copy that line.
- Commits are no longer GPG-signed (owner, 2026-12-16): signing needed the owner at the PC to type a passphrase, which left finished work uncommitted. Author stays `xpgr`, no AI attribution.

## 2026-12-16: bright covers, mixed-font text, title-band buttons, fixed parts

- Text runs: `shapeParagraph` measured each run's width after moving it, so every run past the second started twice as far along. A fallback face switches runs at each space, so Hangul lyrics broke into one word per line with huge gaps. Fixed; `text.styled-runs` now checks five runs.
- Striped tables wash alternate rows with `ThemeColors.stripe` (new; defaults to the primary text colour at 3 %) instead of filling them with `surface`, which was opaque and drew black bars over glass.
- A button or tap handler nearer the press now wins over a zero-distance `DragGesture` around it (SwiftUI's rule), unless that gesture is high-priority or simultaneous. Window buttons inside a `WindowDragArea` were starting window drags instead of closing the window. Drags that wait for movement are unchanged.
- Mac: windows that draw their own buttons (`windowButtonsHidden`) accept the first click, as the system buttons do; before, the first press on a background window's close button only brought it forward.
- i2s, cover backdrop: the blurred cover is darkened to a mean brightness of at most 0.55 before the veil, and on the art backdrop the secondary, muted and disabled text tones become the primary ink at partial strength (at least 68 %, 46 % and 34 %, meimei's glass skin). Opaque greys tuned for black vanished over bright covers.
- i2s, window buttons: drawn as meimei's `WindowControls` (style, shape, colouring, hover, glyphs on hover, close last from Settings), no longer fixed dark squares.
- i2s Customize (owner, 2026-12-16): parts never take free pixel offsets. Freedom stays in style, scale, hiding, pane arrangement, section order and alignment, so a layout cannot overlap or leave its pane. Offsets saved by older versions are ignored; arrow-key nudges, the position controls and the snapping toggle are gone.

## 2026-12-16: Customize trimmed to the design rules; meimei menus, search and glass everywhere

- Element styles keep only what holds the look: text family, weight, theme tone (primary, secondary,
  muted, accent; no free hex), letter spacing, alignment, lines, legibility shadow; panel fill (a tint
  of at most 50 % under the glass), a 1px border in a theme tone on chosen sides, padding, bar height;
  controls take the accent or the theme's colour at 40–100 %. Gone: gradients, panel shadows, per-part
  corner radius, 2px borders, corner ticks, text opacity, the separate text size (size is the part's
  scale). Old files still load; the dropped fields are ignored.
- One home per setting. The theme holds the accent, panel strength and lines (the tokens' copies move
  into the theme on load); buttons, window buttons, icons and the track table live in Settings, which
  Customize links to. Removed: the top-highlight slider and corner-tick colour (they drew nothing),
  the Flat preset. Theme lines are 1 px or none; corner radius 0–6 pt. Primary text keeps a clear
  distance from the background whatever is picked.
- Menus are meimei's AppMenu: frosted glass in the window's cover-derived tint, a white hairline and
  top highlight, a title band naming what the menu acts on, an icon per row, ↩/⌫ glyphs, groups set
  apart by space and a lower-case label (no rules), destructive rows in the accent.
- The search pill and command palette are meimei's glass; subwindows draw the main window's blurred
  cover and skin, so every window shares one colour.
- Headless renders with input steps run animations to their end before drawing.

## 2026-12-16: Customize is a hot bar with glass popovers

- Owner, 2026-12-16: the studio band was too much at once. Modelled on Photoshop's contextual task
  bar, Procreate's simple surface over deep tools, Figma's property panel, Linear's few-input themes
  and Webflow's changed-value dots: Customize takes the search field's place in the title strip as one
  slim bar, so the window keeps its size and nothing is covered.
- The bar: what is selected (a click opens Layers, every part with search and an eye to hide);
  the few controls for that kind of part (text: family, weight, tone, size, legibility shadow;
  panels: fill, line, spacing; controls: colour, size) and Style with every property; then Theme,
  Layout, the ⋯ menu (looks, files, reset all), undo, redo and Done. A control that holds a change
  shows an accent dot; a click on the dot resets that control alone.
- Theme opens on presets, saved themes and the swatches beside the accent, backdrop and glass;
  "All Colours" opens surfaces, text and shape. Layout holds the type and spacing presets; panes are
  still arranged by dragging them on the window.
- Polymer: a `.popupMenu` with `menuClosesOnTap` false is a popover. A tap inside runs and it stays;
  its fields focus and its sliders drag. A menu opened from inside it stacks on it and closes back to
  it. Escape or a click outside closes it. Check `ui.popover`.
- Polymer stacks: when every child fits at its largest and none takes more when offered everything,
  each gets its largest. Equal shares cut a wide child that was less flexible than a narrow one.
- Customize's own popovers are not parts of the window: inside them the customize state is off, so
  their controls take clicks while customizing.

## 2026-12-16: Customize is a global hot bar plus a point-and-tweak sheet

The hot bar keeps only what is global, as icons with tooltips: Layers, Theme, Type (typeface
tiles, text size), Layout (presets, density, gap, pane reset), Buttons, Window buttons, a Settings
menu (every section, with its icon), the ⋯ menu (looks, files, reset all), undo, redo, help, Done.
What belongs to one part lives on that part's sheet: a glass panel beside the selection with its
font tiles, weight, colour, letter spacing, alignment, lines, legibility shadow, fill and strength,
outline and its sides, padding, height, size, and the preferences that are about that part (the
player bar's buttons and sizes, the table's rows, columns and grouping, the status bar's readouts,
the filter field, window buttons, lyric timing, cover size), with a link to its Settings section.
Settings stays the home of those values; the sheet edits the same ones.

Placement is pure geometry (`TweakPlacement`, checked in `customize-sheet`): right of the part,
then left, below, above, then the window's corners; never over the part, inside the window,
below the title strip. When the pointer rests 0.45 s on another part the sheet covers, it slides
off it; if the pointer leaves that part sooner (heading into the sheet), it stays. A part wholly
under the sheet is reached through Layers. The grip drags it by hand, the pin keeps it across
selections, Escape closes it before it ends Customize.

Text is sentence case everywhere in Customize; explanations are "?" marks with tooltips, not
notes. Polymer's own parts (the table, menus) are no longer selectable in i2s
(`CustomizeState.selectsBuiltIns = false`): a click on the track table selects i2s's track list
part instead of an inert built-in one. `CustomizeState.frame(of:)` gives a part's window frame;
`ViewTree.frame(ofID:)` gives an element's for tests.

## 2026-12-16: One slider, one inspector scale, sentence case, no explanatory lines

`PolymerSlider` is the slider everywhere outside the player bar: a 4 pt rounded track filled in
the accent, a 14 pt round white thumb with a hairline ring and a soft shadow; a press sets the
value under the pointer exactly and a drag follows it (no 21-step tap grid); arrows, Home, End.
The player's scrubber and volume keep a thin line whose round knob shows on hover (media
convention), with "accent-coloured progress" now actually applied. The unused "slider style"
setting is gone from Settings.

The Customize inspector (sheet and popovers) is one grid: 280 pt wide, 12 pt insets, 28 pt rows,
a 78 pt label column, 24 pt controls, 11.5 pt text, 13 pt icons, 1 pt lines. Choices with long
names or many options are dropdowns (font, density, group by, preset), short ones segments.
Settings editors use the same idea: the label on the left, the control in the slider row's column.
One switch (a pill) in both.

Every label is sentence case, menu headers included. Explanations are a "?" with a tooltip
(`HelpMark`), never a grey line under a control; descriptions that only restated the label are
gone.

## 2026-12-16: Customize is one docked Look panel, a quick bar, and pictured layouts

A design study found the hot bar and its popovers made every change a hunt: nine icons with no
order of importance, each opening a different window. Customize is now one panel docked on the
window's right (280 pt; the app area narrows beside it, nothing is covered), read top to bottom
from biggest change to smallest:

- **Looks**: every theme as a picture of a small window; one click applies it. ", edited" shows
  when the theme matches no look; the ⋯ menu saves, saves as new, renames, deletes, exports and
  imports looks.
- **Four dials**: Colour (the cover or one of eight swatches, or any colour), Type (six faces as
  "Aa" tiles, every face in the menu, text size), Density (three tiles), Surface (cover, dim cover,
  solid).
- **Layout**: six pictured arrangements drawn from the real pane geometry (Standard, Lyrics, Four
  columns, Two columns, Focus, List only) and the spacing.
- **All parts** and **Fine-tune** folds: the parts list, then Colours and glass, Buttons, Window
  buttons, Icons, and Setups and files (a setup is every part's style and the layout; a look is
  the theme).

Clicking a part turns the panel into that part's level ("‹ Customize" goes back): its weight,
colour and alignment as tiles and dots, size, its own preferences, then its Fine-tune fold with
every style property. The weight shown is the part's real one (each text part notes its design
weight as it draws), so Bold is lit on a title that is bold by design.

A quick bar sits on the selected part for the five things changed most: smaller, larger, bold,
tone, alignment (text); fill and hide (panels); tone and hide (controls). It goes above the part,
below it when the title strip is in the way, and inside a pane's top-right corner for a whole
pane; content wider than its pane counts only up to the next pane. It is placed after layout
(a probe re-reads part frames once the window has been laid out after any change).

A pane's ⠿ grip shows only on the selected pane, in its top-left corner, clear of the quick bar;
any pane still moves by dragging its body and resizes from its edges.

When the window is narrow, the fixed columns give up width (down to 160 pt each, by what they can
spare) before the library goes below 360 pt; before, the library could shrink to nothing and the
playlists pane drew over it.

Settings has no Appearance page: its rail's Appearance row opens Customize. Button and window
button editors live in Fine-tune only (one home per setting).

## 2026-12-16: Windows input, DPI and the live probe

- Ctrl on Windows reports as `.command` and the Windows key as `.control`, so every `KeyShortcut(_, modifiers: .command)` means the same key on both OSes (Ctrl+K on Windows is Cmd+K on the Mac). AltGr (Ctrl+Alt) types text and never counts as a shortcut. Shortcut labels still read "Cmd+K" on Windows: that is design-visible and waits for the owner.
- Text reaches the app only through WM_CHAR (layout, Shift, AltGr, dead keys and IME applied). WM_KEYDOWN sends named keys (arrows, tab, F-keys...) and, for printable keys, only shortcut presses; before this, letters and space were typed twice. Printable key names come from `MapVirtualKeyW(_, MAPVK_VK_TO_CHAR)`, so punctuation keys can be shortcuts too.
- Processes are per-monitor DPI aware (v2); WM_DPICHANGED applies the suggested rect and the new scale, and WM_SIZE no longer re-reads the DPI (it raced the suggested-rect resize). Without this Windows bitmap-stretched the window and text was blurry on scaled displays.
- Alt or F10 alone no longer enters menu mode (it ate the next key), and Alt+letter no longer plays the error sound (WM_SYSCHAR swallowed; Alt+Space still opens the system menu).
- `polymer probe` (Windows) opens a real but never-shown window, posts input to it (mouse, typing with an emoji, Ctrl+K, Alt then a key, wheel, resize, a DPI change), presents through GDI into a memory bitmap and checks what the app saw; then it opens the default audio output in shared mode, renders silence, stops and reopens it. It is a separate command, not a `polymer check` case, because it touches the window manager and an audio device, which checks never do. Modifier state is set with SetKeyboardState (this thread only), so the real keyboard is never touched. Mouse capture is only taken by a visible window.
- Windows keeps presenting through GDI (StretchDIBits of the CPU canvas). The D3D12 offscreen renderer matches the CPU canvas (`gpu` checks), but a live swap chain cannot be proven headless; the Mac presents through Metal. Moving Windows to D3D12 presentation is the next step once it can be watched on screen.
- i2s Customize used Foundation's `replacingOccurrences` (it compiles on the Mac only because Foundation comes in implicitly), so the Windows build broke; it is now `String.idSlug` (stdlib). And Swift 6.4.2 on Windows crashes optimising `Set` of key-path literals (inferred as `WritableKeyPath & Sendable`): spell the type out, `Set<WritableKeyPath<AppSettingsData, Bool>>`. Mac sessions: build Windows-clean code without Foundation string APIs.

## 2026-12-27: performance pass and fewer files

Every change keeps the output bit-identical: the headless i2s screens were compared byte for byte.

- GPU: path and clip coverage is kept from frame to frame, keyed by shape and by where its origin
  falls inside a pixel, so scrolling by whole pixels reuses it. The atlas starts over between
  frames when nearly full, never during one. Check `gpu.coverage-cache`.
- GPU: image textures stay until they pass 128 MB, then the ones not drawn for a few frames go.
  Before, they were never released.
- Views link `@State` and the like through byte offsets found once per type, instead of
  reflecting every value. A type whose offsets are not the same in every value (an enum, a class,
  an optional property) keeps the slow, safe search.
- Text: a small bit filter skips kerning and substitution lookups that cannot match; ASCII glyphs
  come from a table; a paragraph whose lines still fit a new width is not wrapped again.
- Canvas: compositing works on four channels at once without branches.
- Files that held one small type, or one half of a feature, were merged into the file they serve.
  The Linux backend is one file. Platform backends stay separate targets.
- Removed: the empty `I2SCore` target, superseded prompts and Windows first-build notes, the
  `Docs/Templates` starter files (nothing used them), and i2s code nothing called. Public Polymer
  API that i2s does not use stays: it is the framework's surface. All of it is in git history.
- The image decoding checks (`ImageChecks.swift`) existed but were never registered, so they never
  ran; `polymer check` runs them now. Our JPEG decoder failed against five ImageIO references (up to
  72/255 off), but is within 2/255 of WIC on the same files, so those references are now WIC's
  decode, with the same limits. YCCK has its own reference and tighter limits (it was compared with
  the CMYK file, which really is a different picture), and 4:1:1, which WIC upsamples by
  repetition and we interpolate, is guarded by the pinned hash. The decode and resize hashes were still the placeholder 0 and are now filled
  in; the decoder and resizer are unchanged.

## 2026-12-28: New looks, a tabbed Customize panel, softer Settings (owner's request)

The owner asked for professional, luxury looks that differ drastically from each other, a cleaner
Customize menu and a softer Settings. Five looks join the gallery, each a full set of fields so it
stands alone and every dial still works on top of it; one undo restores all of it:

- **Tonal**: solid tonal panes, radius 16, the accent from the cover, Inter.
- **Plain Text**: no panes at all, Commit Mono, green on black.
- **Pebble**: glass with radius 20 and wide gaps, Geist.
- **Noir**: warm black, champagne hairlines, no gaps, Space Grotesk.
- **Bordeaux**: wine and rose, radius 8, Geist.

Rounded corners, coloured panes and proportional faces depart from "brutalist grid, mono fonts" on
purpose. The default look keeps its square corners and mono face, and gradients, glow and ALL CAPS
stay out of every look. A look chooses its pane style (`glass`, `solid`, `bare`) and corner radius;
views draw through `.box`, `.ring` and `.coverRing`, so none of them knows which look is on. All
looks are dark: views still assume light text on dark, so a light look is its own piece of work.

Customize has three tabs instead of one long column: **Looks** (the gallery), **Style** (colour,
type, density, surface, corners) and **Layout**. Settings drops the boxed rows for borderless cards,
36 pt rows, a title and one line of context per page, and a 720 pt width cap.

Shortcuts are written the way the keyboard in front of the user has them (`KeyShortcut.label`):
"Ctrl+Shift+D" on Windows and Linux, symbols on the Mac. The symbols were also missing from some
icon sets, which drew an empty box. The handoff had left this wording to the owner; it was taken as
part of the usability request and is easy to undo.

A frame with both a minimum and a maximum now shrinks to its minimum when space is short, as in
SwiftUI. It used to stop at its content's size, so the library pane was laid out wider than the window
gave it and its toolbar never switched to icons. Without a minimum, content size is still the floor.

The earlier alternates (Graphite, Midnight, Ember, Clear Glass, Monochrome) are removed at the owner's
request: they only changed colours and glass on the default. The default itself (`AppTheme()`, "i2s") stays: it is the
design, what each dial resets to and what a theme file falls back to. A theme file stores the whole
theme, so someone already using a removed look keeps it until they pick another.

## 2026-12-28: Mac pass (input under inert drawings, rounded looks, resize)

A drawing inside `.allowsHitTesting(false)` no longer blocks what is behind it. Its buttons were off, but
the drawing itself was still the front-most hit, so with a zero gap (Noir) the seam canvas over the panes
swallowed every click and scroll in them. The search now passes over an inert hit when no handler around
it, inside the same container, can act on it; it is kept as the answer when nothing else is there.
Customize relies on that: inert content still leads to the element's own click handler. Checks
`ui.hit-testing-off` and `customize-panes`.

Large rounded shapes: the rasteriser fills eight pixels at a time where no edge touches a row. The values
are the same, so no cache of masks was added. On the owner's Mac a scroll step went from 13.4 to 6.6 ms in
Bordeaux and from 8.8 to 5.5 ms in Tonal. `I2S_PERF_LOOK=<n>` runs `--self-test perf` in another look.

Resizing: the clear is skipped when the first item covers the canvas opaquely, whole-canvas layers are
drawn in bands of 64 rows, and the backdrop image blends without a branch on its alpha. About 9 % (24.0
to 21.8 ms); every screen is pixel-identical. What is left is full-window pixel work on one core, so the
next real step is drawing rows on several cores, which needs a thread interface in the platform layer.

Found by comparing screens with `meimei`:

- A stack offers its `Spacer`s room last, as SwiftUI does; until then they only keep their minimum. An
  equal share cut texts that fitted ("Fo…", "Qu…") and wrapped descriptions at half
  the width. Check `ui.spacer-yields`.
- `fixedSize(horizontal:vertical:)` exists now. The port had dropped it, so the notes on one setup page
  were cut in mid-sentence, at the real window size too. Check `ui.fixed-size`.

Fonts, sentence case, accent, corners and the Settings cards differ from the references on purpose.

## 2026-12-28: Themes and flavors, one Customize (owner's request)

The owner: a look should be a canvas (layout, type, stylization, icons, feel), not a set of colors;
colors come as flavors; everything about customization belongs in Customize, in plain sight; resizing
stays, with snaps; dragging a pane should show blank shapes; spacing was uneven.

- **Themes** replace looks in every visible text (types and file keys keep their names, so saved files
  load). `LookStyle` now also holds the pane layout, player position and style, heading size and weight,
  and how a chosen row shows. Applying a theme sets all of it in one undo step. The six are i2s
  (unchanged), Gallery, Tonal, Editorial, Terminal and Atelier; no two share a layout. Plain Text,
  Pebble, Noir and Bordeaux are gone; a file that uses one keeps it as a theme of its own.
- **Flavors** recolor any theme and change nothing else: Album (follows the cover), Graphite, Midnight,
  Forest, Bordeaux, Champagne. Text has at least 7:1 contrast on its background, accent text 4.5:1.
  Under a fixed flavor, glass keeps the cover behind it, nearly grey and darker. Check `customize-theme`.
- **Player**: Classic, Slim and Center layouts. The Classic song block narrows with the window, so it no
  longer meets the buttons beside it.
- **Customize** is a 360 pt panel: a labelled rail of ten sections and one page each. There are no folds. A
  section and the part it concerns show the same `OptionGroup`, so an option has one editor. Options are
  undone with styles and themes, in order; a slider's changes of one option are one step.
- **Settings** keeps Behavior, Equalizer and Sources, and links to Customize. Its reset leaves Customize's
  values alone. Switches that changed nothing are no longer shown (crossfade, resume, reopen the last list,
  sidebar width mode, spectrum style); their stored fields stay. Options that were stored but not
  read now work: format strip, album and year, button style in the library toolbar, control size, seek
  bar style, spectrum bars, cover size, lyrics offset.
- **Resizing** is always on, in Customize or not. The line between panes shows under the pointer and locks
  within 12 pt of the design width, another column's width or edge, equal halves, or the cover's natural
  height; Option moves freely, a double click resets. Checks `customize-panes`, `customize-snap`.
- **Dragging a pane** hides the panes and draws their shapes in the arrangement a release would give, the
  held one in the accent. The overlay, brackets and grips are gone.
- **Spacing**: one gap between rows, panes and the window's edge; at no gap every line is one point.
- The engine has pointer shapes (`.pointerStyle`) and modifiers on drags. Windows stores the shape but
  does not show it yet. Check `ui.pointer-style`.
- A switch on a light accent has a dark thumb.

## 2026-12-28: No crash while a track is read ahead (owner's crash report)

- The playback engine's reader and the main thread could change one resampler at once (seek, queue change,
  stop), which ended in an index out of range. The producer is now under a lock, files are read outside
  it and never on a click, and the ring, position and end of a stream belong to one generation.
- Checks `audio.engine-threads`, `audio.engine-fixes`, and the self-tests `monkey-0` to `monkey-5`: random input on
  every screen, repeatable with `I2S_MONKEY_SEED`, `I2S_MONKEY_STEPS` and `I2S_MONKEY_SCREEN`.
- Headless runs never use the real clipboard, Finder, network or sound.

## 2026-12-28: Light themes, whole icon packs, Animations, lyrics (owner's request)

- **Light** is a side of every theme and flavor, not themes of its own: Customize, Themes has Dark, Light and
  System. A theme is light when its background is; no flag is stored, so old files load. Applying a
  theme or flavor keeps the side in use. Colors of one's own turn over in lightness and keep their hue.
- Views ask for `skin.lift` (a wash: white on dark, black on light), `sink` (a well), `shade` (a shadow) and `veil`, or
  the same on `ThemeColors`; a fixed white or black does not follow the theme. The cover backdrop is
  washed pale to a mean brightness of 0.84 on light, as it is dimmed on dark.
- Check `look-contrast`, light and dark, every theme and flavor over six covers: primary and selected text 7:1,
  secondary and text on the accent 4.5:1, muted text and accent 3:1. It found white text on some dark
  cover accents at 3.6:1; the ink is now chosen from the color as drawn.
- **Icons**: every pack draws all 119 roles from one family; packs missed up to 100 and filled in with Material.
  Octicons has no player controls, note or undo, so those come from Material as whole sets. The sidebar,
  pages, equalizer and menus follow the pack; Font Awesome, Octicons and Codicons are drawn a little
  smaller to match in weight. Customize's own tools stay Material. Check `icons-packs`.
- **Animations** in Customize: amount (full, reduced, off), speed, page change, cover fade, hover, press and
  lyrics. Speed and off are `Animation.motionSpeed` in the engine; reduced turns moves into fades,
  also when the system asks for it. Themes set the page change and the lyric style. Check `look-motion`.
- **Lyrics**: no line beside the text. The line being sung is a Spotlight (the others fade back), or steps in, sits
  on a card, takes the accent, or lights word by word (`.lrc` times lines, so words share the line's time by
  length). Hover is bright, step, card or none. No style moves another line. Check `look-lyrics`.
- **Dragging a pane** shows shapes without names.

## 2026-12-28: Downloads removed (owner's request)

- The peer-to-peer client, its tunnel, the Downloads and legal windows, their Settings page, commands,
  icons, screens and tests are gone, and will not be ported. i2s plays the owner's own files only.
- What it left in the data folder is not read, changed or deleted.

## 2026-12-28: Playback features, Settings and the Library window (owner's request)

- **Crossfade** lives in the engine's one fade path, 0 to 12 s, any sample rates, at most half of either song.
  Consecutive songs of an album stay gapless (`AudioTrackSource.joinsPrevious`) unless Settings says
  otherwise. The next song becomes the current one when the fade ends. Checks `audio.engine-fades`, `play-crossfade`.
- **Sleep timer**: minutes, end of song or end of album. The countdown fades out and pauses; the other two use
  the engine's `pausesAtTrackEnd`, so the next song waits at its start and counts as played only when it plays.
  Check `play-sleep`.
- **Volume leveling** reads ReplayGain tags only; songs are not analysed. Gain is held below the tagged peak,
  so there is no limiter. Songs scanned earlier get their values with Read Tags Again.
- **Session**: `session.json` (every 3 s when changed, as there is no quit hook) and `queue.json` (when the queue
  changes) in the data folder. The queue comes back paused. Headless runs neither read nor write them.
- **Output device** is stored by name. Away, sound goes to the system's device; the stream reopens on changes.
- **Space** plays and pauses only when no view takes the key; a shortcut without modifiers is left out of the
  system menu, which would take it from text fields.
- **Settings** has General, Playback, Sound, Shortcuts (read from the commands) and About. Stored fields nothing
  read are gone. Reset to Defaults covers these pages and leaves Customize alone.
- **Library window**: controls that did nothing are gone or work (cover and lyrics search). Lyrics are kept as `.lrc`
  beside the song and never replace one in the batch search. Scanning is called Options.

## 2026-12-28: Overview, settings and About (owner's request)

- **Library overview** is about the music first: totals that open their page, new albums, most played, songs not heard
  for two months (or never), genres, decades, then the files and what needs fixing. Covers and songs play from it.
  `OverviewModel` works it out once per library change (`library-overview`).
- **Settings** gained Library and Privacy. New options, each doing something at once (`play-settings`, `library-sorting`,
  `data-backup`): what a double click does, shuffle by albums, whether Previous restarts, skip length, pause when the output
  goes away (on by default), when a play counts, ignoring "The", keeping and clearing the history, resetting plays, a backup.
  Folder scanning switches show here and in the Library window; both edit the same `ScanOptions`.
- A song counted "halfway" counts by time played, not by position, so seeking ahead adds nothing.
- **About** holds the notices and every bundled license in full (`Attribution`; `settings-pages` checks each has its text).
  The symbols font's own sets (Material Design Icons, Codicons, Font Awesome, Octicons) had no license file; they do now.
  The licenses left from the removed peer-to-peer client are not listed. The notices' wording is the owner's to confirm.

## 2026-12-28: Icon packs and typefaces (owner's choice)

- **Icons**: Phosphor (regular, light, bold, fill), Tabler, Material Symbols and Remix (line and filled) and Carbon join the
  packs, in one font of our own, `I2SIcons.ttf`, last in the fallback list so an icon draws wherever it appears. Built by
  `Tools/Icons/make_icons.py` from `roles.txt`; a new icon role needs a line there. By theme: i2s Carbon (drawn for Plex),
  Gallery Phosphor Fill, Tonal Material Symbols Filled, Editorial Phosphor Light, Terminal Tabler, Atelier Remix. Material
  Design (the pack before) stays, as do the others; settings already saved keep their pack.
- **Typefaces**: SN Pro (Tonal) and Satoshi (Gallery) join. Every typeface has all its weights up to Bold (no Extra Bold or Black, owner), italics and versions (Plex
  Condensed and Serif, Inter Display, Iosevka Extended, five Monaspices) in `Fonts/Families`, chosen under Customize → Type →
  Variant, for the window and for single parts (`FontVariant`). The control shows only where there is a choice. For the window
  the weight is what regular text takes and bold stays 300 heavier; for a part it is exact.
- **Variable fonts**: `FontFace(data:variations:)` draws any instance (`gvar`, `HVAR`); one file holds every weight. Kerning
  stays the default instance's. `type-variable` compares outlines and advances with fontTools.
- **Satoshi** may ship in an app but not in a public repository, so its files are git-ignored and `Tools/fetch_satoshi.sh`
  gets them (`build_app.sh` runs it). Without them Geist draws in its place and Satoshi is not offered.
- **First launch**: `Tools/fresh.sh` runs i2s on a throwaway `--data` folder instead of a second repository or a reset button.
  One-time screens must keep their "seen" mark in the data folder, or it cannot bring them back.

## 2026-12-28: Herald, Blackout and Ledger (owner's request; not yet built or checked)

- Three themes join the presets, from the owner's picks on the theme studies: **Herald** (one dark orange ink, covers printed
  in it, Up next as a timetable; Herald and Departures merged), **Blackout** (true black, no lines, lyrics open beside the
  songs; Readout and Nocturne merged, with Readout's extra readings left out) and **Ledger** (light, one wide ruled table).
  No pane titles, captions or labels were added for them.
- Three flavors join, each with a light and a dark side, so every theme can wear them: **Ember** (every tone the same orange),
  **Night** (true black, warm dim type) and **Paper** (white, black type, one blue). Their tones were picked against the
  `look-contrast` and `studio` limits on paper (solid and bare panes); over glass and covers they are unchecked.
- **Ink covers** (`coverInk`, Customize → Album covers and Now playing): every cover drawn in two colours, the accent and the
  background, by an 8×8 Bayer dither of its brightness. Made off the main actor from the decoded cover and cached beside it
  (`MusicLibrary.inkCover`); fixture covers (`rec:`) are not inked. Changing the accent recolours the covers.
- **Up next start times** (`upNextClock`, Customize → Player): each queued track shows the clock time it starts and the
  header shows when the queue ends. Recomputed from the player's position, so with the sheet open it updates as play goes on.
  12-hour times for now ("h:mm a"); following the system's 12/24-hour choice needs a platform setting we do not read yet.
- **Dot-matrix times** (`dotNumerals`, Customize → Player): the player's times and Up next's in Doto (OFL 1.1, Google Fonts'
  variable file in `Fonts/Families/Doto.ttf`, round dots at full weight: lighter ones fade to nothing at 10 to 14 pt),
  1.4 times larger so the dots stay whole. Added by
  hand, not by `Tools/Fonts/make_fonts.py`: keep it if the families are made again. Geist Mono stands in if the file is missing.
- **Flip digits** (`flipDigits`): a changed character of the player's times drops in over 120 ms (`FlipText`).
- **Format under the title** (`playerFormat`): "FLAC 24/96" beside the artist in the player bar. Its tooltip says whether
  the file plays at its own rate or is resampled to the engine's 48 kHz. No "bit-perfect" claim: the engine resamples
  everything to 48 kHz and applies volume, so nothing is bit-perfect today.
- **Waveform seek bar** (`SliderStyleOption.waveform`): the track's loudness (RMS of 240 slices) as 2 pt bars every 3 pt,
  the played part in the progress colour. Read off the main actor the first time a track shows it, by decoding the file
  once more, and kept for the last 64 tracks (`Waveforms`); a line until it is ready. Not stored in the library yet.
- **Idle fade** (`idleFade` seconds, Customize → Player): after that long with no input in any window, the top bar, the
  player bar and the browse and playlists panes dim to 35 % over 0.8 s; any input brings them back at once. Polymer now
  keeps the time of the last input (`UserActivity`, set in `WindowHost.handle`); i2s looks twice a second while it is on.
  Off while customizing.
- **Ledger groups by album** (`LookStyle.groupByAlbum`): a theme can turn album grouping on but never turns the user's
  grouping off, so changing themes keeps the grouping they chose.
- **Ledger starts light** (`AppTheme(…, light:)`): a preset can start on its flavor's light side; the others stay dark.
- **Up next start times are kept** between position ticks (`TimetableCache`): the sheet's body runs on every tick (10 a
  second) while they show, so the times are made again only when the current song's end moves by 10 s or the queue
  changes, and the queue is read once per update. The dither and waveform jobs run at utility priority.
- `Task.sleep(nanoseconds:)` is gone in favour of `Task.sleep(for:)`. Neither package depends on anything outside the
  repository, and the manifests are at tools version 6.2; no deprecated platform calls were found (CVDisplayLink, master
  audio elements, NSOpenGL and the like).
- **The three themes reworked after the owner's look at the previews** ("unfinished, not high end"):
  - Herald is one ink on cream paper (Ember's light side, now a deeper brown ink with a brighter orange accent), set in
    Geist Mono, edge to edge with hairline seams, the playing cover large at the right, the player below, chosen rows in
    the accent rather than filled.
  - Blackout is set in IBM Plex Sans Condensed with bold headings, the songs in the middle and the cover over its lyrics
    at the right; the chosen row is a bar, the buttons and search are filled so they can be seen on black.
  - Ledger has roomy rows with no column rules, bold Inter headings, a bar for the chosen row, filled buttons and the
    centred player below.
  - Dot-matrix times take the secondary ink: dots cover less of their cell than strokes, so muted dots read as faint.
- The earlier previews drew their own rough icons; the app's icons come from `I2SIcons.ttf` and were never missing.
  Previews now draw with that font, the real labels and the real sizes.
- **Built and checked on Linux** (Swift 6.2.3, debug): i2s builds; the theme work passes `look-light`, `look-contrast`,
  `customize-theme`, `customize-studio`, `theme-model`, `up-next` and `settings-pages`, and 84 of the 88 self-tests run
  pass (perf, player, eq-audible, play-crossfade and monkey 2 to 5 were not run). `customize-perf` fails by one body
  (51 for 50 when scaling a part) at 2915890 too, before this work. A light preset turns over and back (the check no
  longer assumes presets are dark); the checks scroll the Customize panel to tiles below the fold; a theme without album
  grouping turns album grouping off (other groupings stay), so undo comes back exactly.
- Fixture covers (`rec:`) are inked too under Ink covers, so headless screens show the look; screens' browsers follow
  their settings, so a look's grouping shows.
- **The compact player bar centres its seek bar** (owner: "why's the play bar off-center"): the controls and the song
  fill the left half and the side buttons the right one, each as wide as the other, so the timeline sits on the window's
  centre line whatever the song's length; the bar grows to 360 pt. The centred style was already centred.
- **Audit of the day's additions, performance first:**
  - The waveform reader runs one file at a time: a skip cancels the reading of the song left, so quick skips never pile
    up decodes; an unreadable file is not tried again this session.
  - The idle fade polls nothing. Polymer calls `UserActivity.onInput` on each input (i2s only checks a flag there); one
    sleep runs until the time could be up, and while dimmed nothing runs until input.
  - Under Ink covers the full-colour picture is dropped from the cover cache once its inked version is made, so the
    cache holds one picture per cover, not two.
  - Times an hour or longer get room for the hour in the player bar.
  - Read and left as they are: the new pointer loops in `Canvas` (bounds come from the clip mask, as before; a debug
    `assert` there would catch a mismatch early) and the Windows frame thread (it ends on `quit` and sleeps a frame when
    the compositor does not wait).

## 2026-12-28: Frame pacing on Windows and faster clipped drawing (owner's request; not yet built or checked)

Written without a Swift compiler (none can be installed on the machine that wrote it) and pushed on the owner's word. Build
and run the checks first; every drawing change is meant to be bit-identical, so `render.display-list`, `ui.damage`, the
`gpu` parity checks and the byte-for-byte screen comparison must pass unchanged. Then run `I2S --self-test perf`.

- **Windows animations follow the display.** A window that animates now gets one frame per display refresh from a thread
  that waits on the compositor (`Win32FramePacer`): `DCompositionWaitForCompositorClock` on Windows 11 (count 0, 100 ms
  timeout, as Chromium's vsync thread), else `DwmFlush`, both loaded at run time. Before, an 8 ms `SetTimer` drove every
  animation, but user timers fire on the 15.6 ms system tick: 64 frames a second at best, never in step with the screen,
  so motion stuttered on every display and wasted 120, 144 and 240 Hz screens. The window asks for each frame, so at most
  one frame message is queued; a wait that returns in under 1 ms (display off, desktop occluded) sleeps 16 ms instead of
  spinning, as Zed's gpui does. After three failed compositor-clock waits the thread uses `DwmFlush`. Posted messages are
  dispatched inside the modal loops too, so live resizing and menus animate as before. If neither function exists the old
  timer is kept. To check by eye on the owner's PC: an animation on a 120 Hz or faster screen.
- **Scroll blits are one memmove per row.** `Canvas.scroll` copied every float through a bounds-checked array subscript
  (16 bytes a pixel, the whole viewport on every scroll step); it now moves whole rows like `Bitmap.scroll`. The index
  arithmetic was compared with the old loop on 3,000 random rectangles and offsets.
- **Clipped drawing uses pointers.** `fillClipped`, `compositeClipped`, `drawImageClipped` and `backdropBlurClipped` (what
  rounded panes, rounded covers and glass with corners draw through) had the same per-pixel subscripts and `blend` calls
  that `fill` and `composite` lost in the 2026-12-27 pass. They now inline the blend over pointers with the same arithmetic
  in the same order, so the pixels are the same and rounded themes (Gallery, Tonal, Atelier) should scroll and resize faster.
- **Windows present conversion** swaps R and B with one 32-bit load and store per pixel instead of four byte copies.

Not done, worth trying next (in order of expected gain):

1. **Rows on several cores.** Resizing and first frames are full-window pixel work on one core. The canvas already draws
   whole-canvas layers in 64-row bands; giving each band to a worker needs a small `ParallelRows` interface in
   `PolymerPlatform` (pthreads on macOS and Linux, a Win32 thread pool on Windows, standard library only above it) and a
   canvas that draws a band into a shared pixel buffer without touching shared state (`clip`, `origin`, the glyph cache).
2. **GPU presentation in windows.** The Metal and D3D12 backends render the display list offscreen and pass parity checks,
   but windows still show CPU frames (Mac: IOSurface ring; Windows: GDI `StretchDIBits`). A `CAMetalLayer` on Mac and a
   flip-model swap chain with a frame-latency waitable object on Windows would move compositing, blur and image scaling
   to the GPU. On Windows that also allows DirectComposition and per-pixel transparency later.
3. **An 8-bit premultiplied kept canvas.** The kept CPU canvas is 16 bytes a pixel; 4 bytes would cut memory traffic in
   every clear, blend and copy by four. It changes rounding, so it needs its own reference images and the owner's eye.
4. **One conversion instead of two.** Frames go premultiplied float to straight RGBA8 (`Canvas.copy`) and then to
   premultiplied BGRA (Mac) or BGRA (Windows). Writing the platform's format straight from the canvas saves a pass.
5. **Effects, for the owner to judge first (design-visible):** a dual-Kawase blur for glass (fewer passes than three box
   blurs at large radii, smoother falloff), blue-noise dither on blurred glass to hide 8-bit banding, and spring-based
   motion that keeps velocity when an animation is interrupted.

## 2026-12-28: Springs keep their speed; fine noise on glass (owner's yes to both; not yet built or checked)

Written without a compiler, as the entry above. Both change what moves or shows, on the owner's yes.

- **Interrupted springs keep their speed.** A value that is moving and gets a new target under a spring used to start
  again from rest (`from = current`, velocity 0), so a quick second tap or hover made the motion stop and restart.
  `AnimatedDouble` and `AnimatedPoint` (opacity and offset animations) now measure the value's speed over the last 1/240 s
  and hand it to the new spring, which follows the closed form of the damped oscillator with both a starting distance and a
  starting speed (`Animation.springDisplacement`), as SwiftUI's springs do. Timing curves still start from rest. A motion
  that starts from rest takes the old code path, so its frames are unchanged. The formulas were checked numerically: with no
  speed they match the old curve to 1e-14, they start at the given speed, and they satisfy the spring's equation. Checks
  that retarget a running spring may see different (smoother) frames.
- **Glass has fine noise instead of bands.** A blur's soft slopes cross few 8-bit levels, so frosted glass over dark covers
  showed steps. `ViewTree.render` now marks the frame's backdrop blurs (`Canvas.ditherGlass`), and `Canvas.copy` adds
  interleaved gradient noise (Jimenez 2014, under half a level: -0.48 to 0.48) to their colours before rounding. A pixel
  already on an 8-bit level never changes; others move by at most one level. The noise depends only on the pixel's place,
  so a damage redraw still equals a whole one; glass moved by a scroll blit is converted again where it lands. Canvases
  outside `ViewTree.render` (and the GPU path) are not dithered. Screen references with glass change by one level at most
  inside the glass; take new ones after looking.
- **A Kawase blur was not added.** On the CPU the glass blur already costs the same at any radius: three running box
  passes, at a reduced resolution once the radius passes 16 pixels (`blurDownscale`), and kept between frames while what is
  under it stays. A dual-Kawase blur pays on the GPU, where box passes cost a texture read per tap; it belongs with GPU
  presentation (idea 2 above), and the Metal and D3D12 blur shaders would change with it.

## 2026-12-28: Memory: no frame copy per frame on Windows, no double canvases (owner: 250 MB during playback)

Built on Linux (Swift 6.2.3): 156 checks pass in debug and release. The Windows backend cannot be compiled there.

- Where the memory goes (heaptrack on `I2S --self-test perf`, 1240 x 780 points at 2x): 92 % of the heap is pixel
  buffers, each a whole window: the float canvas (62 MB, 16 bytes a pixel), the kept backdrop (62 MB), the 8-bit frame
  (15.5 MB), and during a resize a second backdrop or canvas while the old one was still held (another 62 MB). Fonts,
  views and caches are a few MB. Peak 235 MB.
- **Resizing frees before it allocates.** `Canvas.reset` drops the old pixels before reserving larger ones (they are drawn
  over), and `keepBackdrop` reuses or frees its buffer before making a new one. Peak 235 to 181 MB in the same run.
- **Windows no longer copies the whole frame every frame.** The window kept the last `FrameBuffer`, whose pixels are the
  same array as the view tree's kept 8-bit image, so the next render's first write copied the whole image (a fresh
  full-window allocation and memcpy). The window now keeps only the frame's size (`frameSize`); its pixels live on in
  `bgraScratch`. Measured on Linux by holding the frame the same way: a position tick went from 3.9 to 6.1 ms, a hover
  from 2.0 to 4.8 ms and a row click from 5.1 to 8.2 ms, and the peak rose 27 MB; that is what Windows paid on every frame
  (more at its larger frames). The live probe compares the screen with `bgraScratch` now.
- Debug builds assert the bounds of the pointer loops added today (scroll rows, clipped fills, masks, images, blurs);
  release builds are unchanged.
- Next and largest: pixels as 4 bytes (premultiplied RGBA8) instead of 16 cuts the canvas and the kept backdrop to a
  quarter and every pixel pass's memory traffic with them. It rounds after each layer, as CoreGraphics does, so screens
  move by a level or two where layers stack; references need new images after a look.
- Playback (not touched here; the audio work owns it): `AudioFileStream` keeps each compressed FLAC, MP3 or ALAC file
  whole in memory while it plays (a hi-res album track is 100 MB or more), the waveform reads the file once more, and the
  engine's queue keeps finished sources. Streaming those files from disk like WAV is the other large win.

## 2026-12-28: Bit-perfect playback (owner: "lossless, perfect, studio-grade fidelity"; playback must not be limited)

Before, every file was resampled to a fixed 48 kHz, the ten-band equalizer ran even when flat (its bells at 0 dB still
round), and the Mac's output unit converted rates. Now, with **Bit-perfect** on (the default, Settings > Sound > Output),
a file's own samples reach the device unchanged. Built and checked on Linux (Swift 6.2.3); the WASAPI and CoreAudio parts
are written without their compilers and are marked UNVERIFIED in their files.

- **Each track at its own rate.** `GaplessPlaybackEngine.trackRates` maps a source rate to the output rate it plays at.
  The producer stops in front of a track that wants another rate (no resampling, no crossfade across it), the audio
  thread plays what is buffered and then silence (not counted as underruns), `outputRateNeeded` turns non-nil, and the
  app stops its stream, calls `setOutputRate` and opens the device at the new rate; playback goes on from that track's
  first frame. Tracks at one rate stay gapless. i2s's pump task notices within 5 ms. A rate the device lacks goes to its
  highest rate of the same family (DXD 352.8 kHz to 176.4 kHz on a 192 kHz DAC), resampled and labelled so.
- **Transparent nodes are skipped, not run.** `AudioNode.isTransparent` (gain 1, an equalizer of 0 dB bells and shelves,
  crossfeed off) makes `AudioGraph` leave a node out, so samples pass bit for bit; a node that runs again after being
  skipped is reset first, so it never starts from stale history. The master gain at 1 already skipped its multiply.
- **Integers straight from 64 bits.** Integer device formats are encoded from the engine's doubles, not through float32,
  so 32-bit integer sources reach an int32 device exactly. Exclusive mode tries the device's own integer formats first
  (32, 24-in-32, 24, 16, then float32), any format that would drop bits of the source last.
- **Windows:** bit-perfect means WASAPI exclusive mode (`AudioStreamFormat.exclusive`). When the device refuses (in use,
  not allowed), the stream opens shared and `path.refusal` says why; the status line then says it is not bit-perfect.
- **Mac:** an exclusive stream switches the device's nominal rate to the file's, picks the physical format that holds the
  source (widest integer), and takes the device in hog mode, so the AUHAL converts nothing and no other app mixes in.
  The AUHAL still takes float32, which carries 24-bit samples exactly; 32-bit integer files are cut to 24 bits on the Mac.
  The device's rate is not put back when i2s stops (switching back and forth on every track change clicks).
- **An honest label.** `PlaybackSignal` (what the engine does: resampled, gain, graph or volume, channels) plus
  `AudioOutputPath` (what the OS does: device rate, encoding, exclusive, system resampling) make i2s's `OutputStatus`:
  bit-perfect only when nothing on either side touches the samples, else the reasons in plain words. A volume below 100%
  is a reason: the level belongs on the amplifier or DAC. The format line's tooltip and the Settings note show it.

Left for later: hardware volume from i2s's slider (IAudioEndpointVolume, kAudioDevicePropertyVolumeScalar); giving the
device back to other apps while paused; DSD (DoP or native).

## 2026-12-28: FLAC, MP3 and ALAC stream from disk

`AudioFileStream` used to read a whole FLAC, MP3 or ALAC file into memory before its first block, and keep it while the
song played (100 MB and more for a hi-res track). Now each decoder keeps its file open and holds only its index: FLAC and
MP3 find their frames by reading the file through a 1 MB window (`FileWindow`) that is let go after the scan, ALAC reads
only its movie box. Each block then reads just its own bytes. A playing song holds one decoded block (16k frames, 256 kB
for stereo) and the index, whatever the file's size. Decoding is unchanged, so the samples are the same, and gapless and
seeking work as before (`music-decode` compares every block with a whole-file decode, also with a 4 kB window so frame
headers fall across its edges). A FLAC picture block is stepped over without being read.

## 2026-12-28: i2s on iPhone, on Polymer

The owner chose Polymer itself on iOS over SwiftUI, so the themes, look and motion carry over.

- **One app, not a split.** The iPhone app is the same `I2S` target built for iOS; `makeBody` shows `PhoneRoot`
  (`i2s/Sources/I2S/Phone/`) when `Platform.operatingSystem == .iOS`, else `MainWindow`. The library, player, engine,
  themes and settings are the same code by construction. A separate shared module would have needed `public` on most
  of the app's 30k lines and moved files other sessions were editing; the cost of one target is the other platform's
  screens in each binary. Split later if that size matters.
- **Touch is shared code.** A finger arrives as `WindowEvent.touch`; `TouchTracker` (PolymerApp) turns it into what the
  views know: a tap is a press and release, past 10 pt it scrolls the list under where it went down and flings with
  the release speed, a drag gesture under the finger takes it from the start, and 0.5 s at rest opens the context menu
  (lifting then runs nothing). One finger only. Checked headless by `ui.touch`.
- **Safe area** reaches views as `EnvironmentValues.safeAreaInsets` (`WindowEvent.safeAreaChanged`), not as SwiftUI's
  automatic padding: the phone screens pad themselves and the backdrop draws to the edges.
- **The iOS backend** (`PolymerPlatformIOS`) reuses the Mac's POSIX file system and process, and the Metal device
  (`PolymerGPUMetal` now builds for iOS). A CADisplayLink paces frames up to 120 Hz; the GPU path draws first, as on the
  Mac; CPU frames upload only their damaged rectangles into one of three textures and blit to the drawable.
  Audio is RemoteIO under a playback session that asks the route for the stream's rate; iOS mixes every app, so
  `path` never claims exclusive.
- **Builds without a Mac.** `.github/workflows/apple.yml` builds the Mac packages and checks, the unsigned iPhone app
  (`i2s/Tools/build_ios_app.sh`, SwiftPM with the iOS SDK, then a hand-made bundle like `build_app.sh`), and runs a
  Simulator build: the phone screens drawn headless inside the Simulator, then the live app with a screenshot. The repo
  is public, so the hosted Mac minutes cost nothing. Signing and TestFlight are the owner's (`Docs/IOS.md`).
- Found on the way: `GeometryReader`'s content is rebuilt only when its size changes (`DIFFERENCES.md`), so state a
  screen switches on is read before the reader (`PhoneShell`).
## 2026-12-28: Frames are drawn in strips; no whole-window float canvas (owner: memory at most a fifth)

`ViewTree.render` used to keep a float canvas of the whole window (16 bytes a pixel) and a float copy of its backdrop,
beside the 8-bit frame: 140 MB at 1240 x 780 points at 2x, before the frame copies. It now keeps only the 8-bit frame and
draws each damaged region 32 rows at a time into a float strip that it converts into the frame. A region drawn alone has
always matched the whole image there (`Canvas.draw(_:in:)`), so the strips make the same pixels: all 170 i2s screens are
byte-identical before and after, and the 157 checks pass, the damage and scroll-blit checks included.

- `Canvas` can store just part of itself (`store(only:background:)`, `stored`): positions, clamps and coverage stay the
  canvas's; only the pixel index is offset. Scroll and the kept backdrop work only on a canvas that stores everything.
- Shapes taller than a strip would be rasterised once per strip, so path coverage (by item index) and clip-path masks are
  kept for the frame (`cachesMasks`, `forgetMasks()`).
- A backdrop blur reads the pixels under its whole bounds. When a region covers a blur (what is under it changed) but no
  single strip does, or no result is kept yet, the blur is made first: the items before it are drawn over its bounds into
  a second canvas that stores only those (`backdropBlur(of:at:blurs:background:)`), then blurred and kept as before.
- Glass moved by a scroll blit is drawn again where it lands (its noise depends on the pixel's place).
- 32 rows was fastest of 16, 32 and 64 (the strip of a 2480-pixel window is 1.3 MB and stays in the cache).
- `render.kept-backdrop` no longer expects a kept backdrop (`ViewTree` keeps none; `keptBackdropItemCount` is 0); its
  checks that every frame equals a whole draw stay.

Measured with `I2S --self-test perf` on Linux (heap high-water mark; milliseconds per frame, best of three, same machine):

| | Before | After |
|---|---|---|
| Peak memory, default look | 235 MB | 65 MB |
| Peak memory, other looks | 117-139 MB | 61-81 MB |
| Position tick (playback) | 3.9 | 1.0 |
| Pointer idle | 6.9 | 1.1 |
| Resize by 1 px | 61 | 53 |
| Click a row | 5.1 | 5.6 |
| Scroll | 15.8 | 17.9 |

Idle and playback frames got cheaper because keeping the backdrop compared and copied the leading items on every frame,
damage or not. Scrolling over the cover now draws the cover, its dim and the rows again instead of copying a kept
backdrop; winning that back without a whole-window buffer is the next step.

## 2026-12-28: Customize's title strip is skipped when it shows the same

Scaling one part ran 51 view bodies (the limit is 50, `customize-perf`): every edit runs `LookPanel`'s body, since it
reads the store, and that rebuilt the title strip (the window drag area, back, undo, redo and Done, each with its
tooltip). The strip is its own `Equatable` view now (`LookPanelHeader`) that takes what it shows (a part selected, undo
and redo available) as values and reads the store only in its actions, so it is skipped while those stay the same: 45
bodies. Every i2s self-test passes and the screens are unchanged.

## 2026-12-28: A frame's strips are drawn on every core

The strips of a frame do not share pixels, so `ViewTree.render` now hands them to the OS's thread pool: `ParallelWork`
(PolymerBase, standard library only) with `SerialWork` by default; each backend installs libdispatch's
`concurrentPerform` as `Platform.parallel` (Linux, macOS and iOS: one thread per online core; Windows: per active
logical processor, written without a Windows compiler), and `PolymerApplication.main` and the `polymer` command give it
to `ViewTree.parallelWork`. Each thread has a strip canvas of its own (`StripLane`), with its own glyph and mask caches,
and takes the next strip from an atomic counter; it writes only its strip's rows of the frame (`Canvas.copy(_:into:)`
over a raw pointer). Every blur a frame needs is made before the strips (`prepareBlurs`), and strips never make one
(`Canvas.makesBlurs = false`), so the threads only read the kept blurs. Strips that would share a pixel (a moved glass
region over the damage) are drawn one after another.

The 158 checks pass with four threads, and all 170 i2s screens are byte-identical (one, the profile page, shows the
time, so it changes from run to run). `I2S --self-test perf` on the same 4-core Linux machine, milliseconds per frame,
best of three, with the strips of the entry before (one thread) and now (four):

| Frame | One thread | Four |
|---|---|---|
| Scroll | 17.9 | 8.2 |
| Resize by 1 px | 52.6 | 28.9 |
| Filter clear | 36.3 | 27.2 |
| Open albums page | 57.3 | 44.9 |
| First frame | 202 | 180 |

What is left in those frames is mostly layout and body updates on the main thread (`update` in the perf lines). Peak
memory is 72 MB (each thread's 1.3 MB strip and caches). Still to do on Windows: `bgraScratch` is a second copy of the
frame that GDI reads; presenting from a DIB section the frame is converted into directly would drop it.

## 2026-12-28: Labels stay whole between scales

Frames snap to whole pixels, so at 110, 125, 150 or 175 % a text could be offered up to a pixel less than it asked for. It
was then measured as cut, kept that narrower size and ended in "…" (60 labels over 13 screens at 110 %, 42 at 125 %). A
text that fits with one more pixel is now neither wrapped nor cut (`TextNode.lines`), so what is cut is the same at every
scale. `ui.text-between-scales` draws labels from 100 to 300 %.

## 2026-12-28: Newest save wins, and quitting finishes saving

- `library.json` written on the spot (`saveNow`) could be overwritten by an older background save still running: a like or a
  play was lost (`music-persist` failed 11 times in 60). `SaveQueue` numbers the writes of one file; one older than what is on
  disk is dropped, and of several waiting only the last is written. The session's files use it too.
- Settings, themes, Customize and the equalizer write 0.4 s after a change and the session every 3 s, so quitting right after
  lost it. `PolymerApplication.willQuit()` runs when the last window has closed; i2s writes what is waiting there and nothing
  else, so a fresh install that changed nothing gets no files. A phone app that is ended by the system does not get it.

## 2026-12-28: Views say how they resolve

`View._resolve` is a protocol requirement (built-in views and views with a body each have their default), in place of a
dynamic cast per view per update. `@State` reads use one key path made once, hover views carry a flag instead of being
searched for, and a view type's name is made only when asked for. Linux, two cores, release, median of seven, milliseconds:

| Frame | Before | After |
|---|---|---|
| First frame | 131.7 | 108.0 |
| Open albums page | 32.3 | 28.3 |
| Double-click a row | 8.6 | 6.7 |
| Resize by 1 px | 23.7 | 22.4 |

Most of what is left in `update` is the Swift runtime looking up types of modifier chains. Building with
`-Xswiftc -cross-module-optimization` took another 10 to 20 % off `update` before this change; not turned on, as it was only
tried on Linux with Swift 6.1.

## 2026-12-29: Everyday use: drop, find, Space, like, playlist files

From using i2s as a listener would, with a self-test for each (`use-*`):

- Music dragged from Finder or Explorer onto the main window did nothing (meimei took it; the port never put a
  `.dropDestination` on the window). `MusicDrop`: a folder joins the library and is scanned; songs play in the order dropped,
  at once when the library has them, else after the folder holding them is added (or, inside a library folder, rescanned).
  Anything else is refused. The empty library says the window takes a drop. `LibraryFolders.addFolders` returns its scan.
- ⌘F (`library.find`, "Find in View") puts the keyboard in the filter; on the album and artist grids and the profile, which
  have none, it opens the search (⌘K).
- Space did nothing once a song in the table had been clicked: the table's type-select took every printable key, even with
  no match. A space with nothing typed before it is now left to the app (`design.table` checks it). A space after letters
  still types on, as in Finder.
- ⌥⌘L (`playback.like`) likes or unlikes the playing song; the search offers it while a song plays.
- Return in the filter plays the first song it leaves, as a click on it would (Settings' song click), so ⌘F, a few
  letters and Return play a song without the mouse.
- The wheel over the volume control sets the volume, 5 % a notch (40 pt), finer on a trackpad (`use-volume-wheel`).
- Windows scrolled the wrong way, by reading: `WM_MOUSEWHEEL` is positive for a turn away from the user (up) and
  `WM_MOUSEHWHEEL` for a tilt right, but they became dy +40 (toward the bottom) and dx −40 (toward the left). The Mac's
  `-scrollingDeltaY` sets the meaning (dy negative toward the top). Both are turned round; not yet tried on a Windows PC.
- A track's menu has Refresh from File (Refresh N Tracks from Files): tags edited in another app are read again at once,
  through `LibraryFolders.refreshFromFiles`; plays, likes and dates added stay.
- Show in Explorer did nothing on Windows (no `Workspace` there). `WindowsWorkspace` starts `explorer.exe /select,"…"` to
  reveal and `explorer.exe "…"` to open, without waiting, through `CreateProcessW` as `WindowsProcess` does, so no new
  library is linked. Never compiled.
- A song whose file has gone ends at once and play goes on (`use-missing`; it already did, now checked).
- Playlists move between players: M3U and M3U8 files (`PlaylistFile`) come in by a drop on the window or Import Playlist…
  (Library menu, search) and become a playlist of the file's name, which opens; entries the library lacks bring their folder in
  first, and paths match in any case (Windows and macOS disks ignore it). A playlist's menu has Export Playlist…, which writes
  M3U8 with absolute paths and `#EXTINF` lines. Relative entries, Windows separators and `file://` addresses are read;
  streams are skipped. Duplicates in a file are kept once (a playlist holds a track once).

## 2026-12-29: Windows builds on GitHub

Windows code is written on other machines (the Windows backends, frame pacing, WASAPI exclusive, the wheel and Explorer of
2026-12-29) and first compiled on the owner's PC. `.github/workflows/windows.yml` builds both packages on GitHub's Windows
machines on every push, with the swift.org Swift 6.2.3 installer and the Visual Studio tools already on them, and runs
`Tools/check.sh debug`, then the i2s self-tests but the monkeys. No third-party actions; nothing leaves the job. Its first run
found main not compiling on Windows (`ParallelWork` without `import PolymerBase` in the backend); fixed, then all 159 checks
passed and i2s built (2026-12-29). `check.sh` asks SwiftPM for the tool's folder when it is not where Swift Build puts it.


## 2026-12-29: Windows keeps no copy of the frame

The Windows window kept the whole frame as BGRA (`bgraScratch`, 4 bytes a pixel: 15.5 MB at 2480 x 1560) beside the
view tree's kept image, only so WM_PAINT could copy from it. It now keeps none. A render puts its damage on screen
straight away through a window DC (`renderNow`): the rects are converted to BGRA a band of rows at a time into a 1 MB
`stripScratch`, and StretchDIBits copies each band. WM_PAINT (first show, resize, uncovering) asks for the frame again;
with nothing changed `renderFrame()` draws nothing and hands back the kept image, which goes out the same way
(`paint(area:)`). The frame is dropped before the next render, so nothing shares its pixels (no copy on write). The
conversion is the same one-word R/B swap per pixel, now over the damage only, as before. The live probe
(`polymer probe`) presents a frame through `present` into a DIB section and now compares every pixel, so band seams
would show; GitHub's Windows job runs it. Not measured on Windows yet: by size, peak memory there drops by the frame's
4 bytes a pixel, to about what Linux measures (72 MB with today's strips).

## 2026-12-30: At most four drawing threads; no slack on a frame that never grew

Where the playing main window's 73 MB goes on Linux (`I2S --self-test perf`, 1240 x 780 at 2x, heaptrack and RSS): the
kept frame 15.5 MB, each drawing lane about 3.3 MB (its 1.27 MB strip canvas and its own glyph cache: one lane 64 MB,
four 74 MB), font files read whole 3.6 MB, glyph masks and outlines about 5 MB, the view tree about 5 MB, the audio ring
1 MB, and about 27 MB that is not heap (program code and libraries). Lanes followed the logical processors, so a
16-thread PC paid for 16: about 50 MB more than four. `ViewTree.maxLanes` caps them at 4, where this machine's frame
times were measured (scroll 17.9 to 8.2 ms); a shared, read-only glyph cache would make more lanes cheap again. A bitmap
also reserved an eighth more than it needed on its first size; it now does so only once it grows, so a window that is
never made larger commits 1.9 MB less (reserved pages were not resident, so RSS is the same). GitHub's Windows job now
prints peak working set and private bytes of `perf` and `music-decode`.

## 2026-12-30: Strips rasterise only their rows; the filter keeps folded text

Each drawing thread used to make whole masks of tall shapes; it now makes its strip's rows, bit for bit the same
(`render.mask-rows`). The library filter folds each track's text once while a filter is typed and searches ASCII by bytes.

## 2026-12-30: Closures handed to macOS are @Sendable; streaming services taken out

Playing any song with a cover ended the app: the cover's closure for Control Center was made in a main-actor method, so it
belonged to the main actor, and MediaPlayer calls it on its own queue. Closures an OS framework keeps are now `@Sendable`
and go to the main actor themselves (`onMain`). Headless checks cannot see this; `polymer probe` shows a real cover.
Apple Music and Spotify were built and taken out the same day (owner: too many constraints); the code is in `f792543`.

## 2026-12-30: A device i2s has to itself is not left because the system's default moved

macOS makes another output the default while an app has the default one to itself (hog mode). i2s followed that: it gave the
device back, which made it the default again, and took it again, several times a second (a USB DAC chirped and the app
stalled). While bit-perfect playback holds the system's device, the player stays on it, also across rate changes, and moves
only to a device plugged in since or to a second change of default, which is the user's (`play-device-taken`).

## 2026-12-30: The output opens off the main actor

Starting a song at another rate held the window for up to a second: the DAC's rate change, and opening the stream, ran on
the main actor. Both run on a `SerialWorker` now, and so does reading `.lrc` files. The song's place moves on once it sounds.

## 2026-12-30: One inset for the whole window (owner: margins looked off)

Each pane had an inset of its own, 8 to 22 pt, carried over from meimei. `Skin.edge` is the only one now: from the density
(10, 14, 18), at least the corner radius, less for panes without a box, which have the gap. Text, covers and the table's
first column stand on it; a row's highlight stands 8 pt outside. Header labels stand over their cells (meimei: 5 pt apart;
the `parity` test follows). The table leaves columns out where a pane is too narrow (quality, plays, format, year, genre,
album, number, in that order) rather than cut them; the cover card may take 62% of its column, so the cover keeps the inset.

## 2026-12-30: The Artists page leads with who is played, and an artist has a profile (owner: covers alone were empty)

First the artist played most, with the runners-up, then who was played lately, then everyone: picture, facts and the four
songs played most, so a small library fills the page too. "Covers Only" in the sort menu is the plain grid. A profile has
the listener's figures with the artist, listens over twelve months, ten songs, albums, appearances and others in the genre;
a section with nothing to show leaves no gap. The picture is four of their covers, or a file the user chose
(`library.json`, `artistPictures`). The artist's name opens the profile everywhere, the now playing pane included.

Customize, Mix (theme parts taken one by one) was built and taken out the same day: the owner did not want it.
Every effect keeps its own control under Player and Library.

## 2026-12-30: Panes to add: Up next, Song details, Recently played

Hidden until asked for (Customize, Layout, or Panes in a pane's right-click menu), under the playlists at first. A layout
saved before them reads as the same layout. Up next is the sheet's own list, so both work alike.

## Windows are glass, one surface for what floats (2026-12-30)

- **Hover text** rides the tree's top layer (`floatingLabel`, PolymerUI): drawn last, over later views, clips and menus, kept inside
  the window, wrapped at 320 pt, hidden by a press. It has the right-click menu's surface and type (`menuSurface`, which sheets use
  too). An overlay under the view, as before, was painted over by whatever the parent drew next.
- **Windows besides the main one** draw no cover and no backdrop of their own: `WindowGlass` lays the theme's glass tint at the panes'
  strength over the desktop, blurred by the OS (`WindowControl.setBlurBehind`; macOS only, `canBlurBehind`). A look without glass, and
  a system that cannot blur, draws the solid background. The OS chooses the blur's strength; the theme's blur slider does not reach it.
- **Window shape** is Customize, Shape, Window: match the theme (its corners plus the gap), square, rounded, round or any radius up to
  30 pt, for every window. `WindowCornerStyle.rounded` cuts a borderless window's own layers. The "System frame" switch is gone: it
  rounded only the main window, and hid the other windows' close buttons without giving them the system's. Whoever had it on gets
  rounded corners.
- Under glass the `surface` and `surfaceElevated` tokens are washes of the ink, so every Polymer button, field and menu button
  follows the glass instead of lying on it as a dark slab.

## Find Music (2026-12-30, owner's request; reverses "Downloads removed" of 2026-12-28)

- **Name.** The page is Find Music. "Soulseek" appears only in the small print of the setup and the Account tab.
- **Setup** is four short screens in the page: what it is, a name, the folder, whether to share. A new name needs no password from
  the listener: i2s makes one and keeps it in the Keychain (`Platform.secrets`), which also keeps people from sending a password they
  use elsewhere over a network that does not encrypt it. The name is checked before the next question. Sharing is off until chosen.
- **`SlskEngine`** is one actor with a task per socket; every deadline is in `tick`, which a check can call with any time. People are
  reached directly and through the server at once; the first to connect wins. Losing the server leaves transfers running.
- **`SoulseekStore`** keeps the queue. A file that fails goes to the next person with the same bytes (same size and kind), then waits and
  is asked for again, sooner if they come back. Parts live in the app's data folder, so the music folder and its watcher only see whole
  files. Names from others are made harmless (`safe`), and only music, pictures, lyrics and text are ever fetched.
- **Results** are albums first: files of one folder, discs joined, copies with identical sizes from several people merged into one row.
  Rows do not move while the pointer is over them.
- Left out on purpose: private messages, chat rooms, the tunnel and the log page. A private message is not acknowledged, so the server
  keeps it for another client.
- Checked on an in-process network and this computer's TCP with a small stand-in server (`find-*` self-tests), never by us on the real one.

## Find Music trusts nobody and does its work elsewhere (2026-12-30, owner's request: private, safe, fast)

- **Online only for a reason**: the page is open, something is on its way, or the listener shares; ten minutes after the last reason it
  signs out. Launching i2s used to sign in every time. "Go Offline" holds over launches. Whose files are no longer wanted is no longer watched.
- **Sharing** shows songs under the library's folders only, by their path inside them, never hidden folders. A song outside used to be named
  by its last three folders, which could hold the user's name.
- **Lists are read only when asked for**: every message has a length allowed by its kind, checked before it is kept. Unpacked lists have limits too.
- **Who is who**: a connection that dialed in is not believed when it offers a file until its address is the one the server gives for that name.
  Closing it costs an honest program nothing: it then asks through the server and we dial it. Home network addresses are never dialed.
- **What arrives** may not be far larger than listed, and is thrown away when it begins like a program, archive, script or web page.
- **Names** lose control and direction characters before they are shown. People can be blocked. Searches can go unremembered. Passwords are
  copied so that clipboard managers skip them, and a password the OS would not keep is said so.
- **Not possible**: the network has no encryption, and people who exchange files see each other's address. The Account tab says both.
- **Speed**: answers are sorted off the main actor and shown at once, then four times a second. Songs of an album are asked of up to four
  people who have the same files; who is done takes over what waits elsewhere. `find-speed`, owner's Mac, ms, before and after: 1,000 answers
  sorted 1065 / 83 (and no longer on the main actor), 1,000 searches of 50,000 songs 434 / 56, ordering 3,000 finds 23 / 4.
  300 MB over local TCP took 59, so the code is far from the limit of any real connection.
- `Zlib` reads Huffman codes by table (ten bits at once).

## 2026-12-31: Bit-perfect playback shares the device (owner: other audio and the system's volume must work)

Hog mode silenced every other app, and macOS moved its default output, and with it the volume keys, to another device. It is no longer
the way to bit-perfect on the Mac:

- `AudioStreamFormat.matchesDevice` switches the device to the file's rate and widest integer format and leaves it shared. The HAL adds
  up in float32 what the apps play; from one app at the device's own rate that is that app's samples, exact to 24 bits (32-bit files are cut
  to 24, as before, and now labelled so). A DAC's own volume control is set in the DAC, after the samples.
- The label stays honest: `AudioOutputPath.isAlone` asks the HAL which processes play to the device, at most once a second and off the
  main thread. While another app plays, the status reads "Other apps are mixed in"; it is bit-perfect again when that stops. Another app
  changing the device's rate shows too.
- **Silence other apps** (`exclusiveOutput`, off) is the old way for who wants the guarantee. On Windows it is the only way: the shared
  engine there always converts and has no setting of its own rate, so by default Windows is shared and says it is not bit-perfect.
- A new song at another rate switches the device, which other apps' sound hears as a short gap.
- Not measured with a digital capture of a DAC's output: that the HAL leaves a lone stream alone rests on how it is documented to work.
