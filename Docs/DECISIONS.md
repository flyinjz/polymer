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
