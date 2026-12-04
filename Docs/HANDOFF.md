# Handoff

Keep this file short and current (no session essays; history lives in git log).
Design: `Docs/DESIGN.md`. SwiftUI deltas: `Docs/DIFFERENCES.md`.

## Status (2026-11-24, session 6c)

- Builds cleanly in debug and release with zero warnings (`swift build -Xswiftc -warnings-as-errors`, `bash Tools/check.sh release`).
- **67 checks pass** across `base`, `text`, `render`, `ui`, `app`, `design`, `audio`, `gpu`, and `platform`. CoreText reference match: mean error **1.122/255**, worst **1.930/255** (regression bound 1.2) — identical on Windows and Linux.
- PR #2 (branch `cursor/polymer-core-design-audio-gpu-ea0b`) is merged into the Mac working tree but NOT committed or pushed: GPG signing needs the owner's cached passphrase (`echo x | gpg --pinentry-mode error --clearsign -u 8FDBF5E546CF3D68` fails with "Pas de pinentry"). Owner: cache it, then commit the merge as xpgr (no attribution) and push. Debug and release `check.sh` pass 69/69 on the Mac. The debug `text` "hang" was debug-only slowness (unspecialised `for in` ranges and array subscripts over ~25 MB of reference PNGs, 122 s CPU) plus the Mac sleeping during runs; pixel loops are now pointer loops (19 s CPU, identical output). See DECISIONS.
- Modules in `Package.swift`: `PolymerBase`, `PolymerPlatform` (`…Windows`, `…Mac`, `…Linux`), `PolymerText`, `PolymerRender`, `PolymerGPU`, `PolymerUI`, `PolymerApp`, `PolymerDesign`, `PolymerAudio`, `PolymerBackends`, `Polymer`, `PolymerChecks`, `PolymerTools` (`polymer` CLI). Polymer stays strictly framework-only (zero app-specific code).

## Implemented

- **`PolymerBase`**: `Point`, `Size`, `Rect`, `EdgeInsets`, `PixelRect`, `AffineTransform`, `Path` (rect, roundedRect, ellipseIn, flattening), `Color` (exact sRGB + pure-Swift `Math.log/exp/sin/cos`), `StableID`/`StableHasher` (pinned), `Logger`, `ByteReader`, strict deterministic `JSON`, zlib inflate/deflate, CRC-32, Adler-32.
- **`PolymerPlatform`**: `FileSystem`, `Process`, `WindowRunner` (`WindowEvent`, `WindowOptions`, `FrameBuffer`, `HeadlessWindowRunner`), `Clipboard`, and `AudioOutputBackend` installed via `Platform.install(...)` + `Platform.installDesktop(...)`.
  - `…Windows`: Win32 UTF-16 files/process, `WindowsWindowRunner` (`CreateWindowExW`, DPI scaling, DWM dark title bar, `StretchDIBits` BGRA presentation, mouse/right-click/wheel/keyboard/resize/timer), `WindowsClipboard`, `WindowsAudioOutputBackend` (written, ready to compile/test on Windows PC).
  - `…Mac`: POSIX files/process, `MacWindowRunner` (`NSWindow` + `NSView`/`CGImage` presentation + input loop), `MacClipboard`, `MacAudioOutputBackend` (CoreAudio HAL enumeration + `MacAudioOutputStream`, an AUHAL float32 stream fed by `AudioRenderBridge`; compiled, not yet heard on a real device).
  - `…Linux`: POSIX Glibc files/process, `LinuxWindowRunner` (headless scripted mode), `LinuxClipboard` (verified on Linux).
- **`PolymerText`**: OpenType (`glyf`, CFF Type 2/subrs/flex/CID), `GDEFTable` (`GlyphClassDef`, `MarkAttachClassDef`, `MarkGlyphSetsDef`) wired into GSUB `LookupFlag` mark-skipping, GPOS pair kerning + `kern`, GSUB (`ccmp locl rlig liga clig calt rclt`), pure-Swift UAX #14 `UnicodeLineBreak` integrated into `TextLayout.lines`, `FontFallbackChain`, variable fonts (`fvar`/`avar`/`gvar` + IUP interpolation), `COLR`/`CPAL` v0 color glyph layers (`ColorGlyphTable`), exact analytic rasteriser with Mac-style stem darkening, `GlyphCache`, and `TextBuffer`/`TextEditorState` (grapheme cursor, directional selection, word/line nav, coalescing undo/redo, IME `MarkedText`, caret hit-testing).
- **`PolymerRender`**: `Bitmap`, `RenderImage` (O(1) atomic-token identity), own PNG codec, CPU `Canvas` (rects, paths, glyphs, nearest/premultiplied-bilinear images, 3-pass separable Gaussian `backdropBlur`, in-place `scroll` blit, rectangular clipping, and analytical anti-aliased `clipPaths` masking across all operations with bit-exact partial damage parity), `DisplayList` with `withOpacity`, blur-safe damage expansion, and `damagePlan` scroll-blit diffing.
- **`PolymerGPU`**: Backend-agnostic `GPUDevice`/`GPUBuffer`/`GPUTexture`/`GPUPipeline`/`GPUCommandEncoder` + headless `RecordingGPUDevice`, skyline `GlyphAtlas` packer (`r8Unorm`, 1px padding), `DisplayListCompiler`, unified Metal MSL & D3D12 HLSL shader sources (`GPUShaderSources`), `SoftwareGPURasterizer` verified at `0.04/255` mean error against CPU `Canvas`, `GPUBackends` registry (nil = CPU path), clip-path masks and backdrop blur on GPU. `PolymerGPUMetal` passes parity incl. blur, clip paths and 3 frames in flight; `PolymerGPUD3D12` written, unverified. See ARCHITECTURE.
- **`PolymerUI`**: Retained `Node` tree, `HostNode` (`@State`, `@Binding`, `@Bindable`, `@Environment`, `@Observable`, `Equatable` skipping, `Epoch` cleanup), `ViewBuilder`/`Group`/`ForEach`/`.id(_:)`, `Text`, `TextField`, `TextEditor`, `Color`, `Shape` (`Rectangle`, `RoundedRectangle`, `Circle`, `Capsule`, `Path`), `Image`, `BackdropBlur`, `Spacer`, `Divider`, `HStack`/`VStack`/`ZStack`, `Button`/`ButtonStyle`, `ScrollView`, `LazyVStack`/`LazyHStack`, `LazyVGrid`/`LazyHGrid` (`GridItem`), `DragGesture`, focus (`@FocusState`, `.focusable()`, `.onKeyPress`, Tab/Shift-Tab), pointer/hover/`.disabled(_:)`, modifiers (`padding`, `frame`, `aspectRatio`, `background`, `overlay`, `border`, `clipped`, analytical pixel-masked `clipShape`, `zIndex`, `layoutPriority`, `contextMenu`, `opacity`, `offset`, `font`, `foregroundStyle`, `lineLimit`, `multilineTextAlignment`, `environment`, `onTapGesture`, `onChange`, `accessibilityIdentifier`, `animation(_:value:)`), deterministic `Animation` + `ScrollPhysics` (`ViewTree.tick(_:)`, `fling`), `ViewTree.rightClick`/`secondaryClick`, `AccessibilityNode` export, `Node.stablePath`/`stableID`, `ImageRenderer`.
- **`PolymerApp`**: `PolymerApplication` protocol + `WindowHost` runtime (auto-injects `CommandRegistry`/`SettingsStore`, dispatches keyboard shortcuts before view keys, drives native/headless `WindowRunner`), unified `Command`/`CommandRegistry`, deterministic JSON `SettingsStore` on `PolymerPlatform.FileSystem`, `WindowConfig`/`Scene`/`WindowGroup`, and `ScreenRegistry`.
- **`PolymerDesign`**: Style-agnostic swappable `Theme` tokens (`Theme.pgr`, `Theme.dark`, `Theme.light`); opt-in `DesignLint`; themed controls (`PolymerButtonStyle`, regular pill-shaped `PolymerToggle`, drag+click `PolymerSlider`, `PolymerTextField`, `PolymerSegmentedControl`, `PolymerProgressBar`, `PolymerBadge`, `PolymerTabs`, `PolymerPopover` / `.polymerPopover`, `PolymerScrollBar`, `PolymerPanel`, `FocusRingModifier`, `PolymerContextMenu`, `HairlineDivider`); and `CustomizeState` keyed by `#id` / `Node.stablePath`.
- **`PolymerAudio`**: Lock-free power-of-two `SPSCRingBuffer` (`Atomic`), 64-bit float zero-allocation `AudioGraph` + metering, pure-Swift WAV, AIFF (80-bit extended rate), FLAC (FIXED/LPC/mid-side/Rice + CRC-8/16), ALAC/M4A (adaptive Golomb-Rice + dynamic FIR LPC + stereo decorrelation, verified bit-exact against FFmpeg), and MPEG-1/2 Layer III MP3 decoders, generic `AudioMetadataParser` (FLAC/ID3v2.3/ID3v2.4/MP4-ALAC/WAV/AIFF tags, ReplayGain, artwork), Kaiser-windowed polyphase `SincResampler` (< -117 dB THD+N), `TPDFDither`, RBJ `BiquadFilter`/`ParametricEQ`, EBU R128 `LoudnessMeter`/ReplayGain, 4x oversampled `TruePeakLimiter`, `Crossfader`, `HeadphoneCrossfeed`, `GaplessPlaybackEngine` (`-200 dB` gapless boundary null), and `AudioMetrics`.
- **`PolymerTools`**: `polymer check`, `render`, `preview <screen>` (live Win32/AppKit interactive window), `tree [--a11y]` (steps: `--click`, `--click-id`, `--right-click`, `--right-click-id`, `--scroll`, `--key`, `--hover`, `--press`, `--scale`), `describe [section] [--json]`, `zoom`. Screens: `albums`, `counter`, `list`, `library`, `design`.

## Next Agent Log (Resume Here)

1. **Windows PC live verification & native GPU/audio streaming backends:**
   - Pull `main`, run `swift build -c release`, test `polymer preview design` on Windows (`Win32Window.swift` + `WASAPIOutput.swift`), fix any WinSDK Swift 6 signature quirks if encountered.
   - Build `PolymerGPUD3D12` and run `polymer check gpu` (see "Needs first Windows build").
2. **Mac session (deferred until on macOS):**
   - Compile `PolymerPlatformMac` (`MacPlatform.swift`, `MacWindow.swift`, `CoreAudioOutput.swift`), test `polymer preview design`.
   - Wire Metal/D3D12 presentation into the window runners (renderer uses `GPUBackends.makeDevice()`, falls back to Canvas). Listen to `MacAudioOutputStream` once by hand (checks never open a device); verify bit-identical headless PNGs vs Windows/Linux; add mid-grey/coloured/no-`liga`/wrapped cases to `Tools/Reference/coretext_reference.swift`.
3. **`PolymerText` & `PolymerGPU` remaining extras:**
   - `CFF2` variable charstrings, bitmap color emoji (`sbix`/`CBDT`), `COLR` v1 gradients, and optional HarfBuzz adapter behind Polymer's interface for complex scripts (Arabic/Indic/Thai).
   - GPU efficiency: path atlas `reset()` re-uploads the whole 1024² page each frame; instance buffers are allocated per frame.
4. **External app integration (in separate repos, not inside Polymer):**
   - Rebuild i2s ground-up as a pure Polymer app in its own repo (DESIGN §9, `Docs/APP_GUIDE.md`, template `Examples/MiniApp`).
   - `MiniApp` builds and renders headless on the Mac; not yet built on Windows (`bash Tools/check.sh` now builds it). Polymer still lacks a bundled default font (MiniApp reads a test fixture).

## Needs first Windows build

- `Sources/PolymerGPUD3D12/*` (UNVERIFIED): compile, then `polymer check gpu.d3d12` (offscreen parity incl. blur and clip paths) and present a frame by hand via `D3D12SwapChain`. Likely fixes: WinSDK import of `GetCPUDescriptorHandleForHeapStart` (RetVal form), `WindowsBool` conversions, union member names, HLSL compile errors (reported with the compiler message).
- `Sources/PolymerPlatformWindows/WASAPIOutput.swift` (marked UNVERIFIED): WASAPI endpoints, event-driven shared/exclusive streams, MMCSS "Pro Audio" thread, IMMNotificationClient. Shared logic is checked (`platform.wasapi-logic`); the COM vtable calls are not. Likely fixes: Optional vs IUO on `lpVtbl`/methods, `PROPVARIANT`/`WAVEFORMATEX` import names, whether `WinSDK` exposes `mmdeviceapi.h`/`audioclient.h`. Then play a sine once by hand in shared and exclusive mode. Device-change handlers are delivered with `Task { @MainActor }`: check the Win32 `GetMessageW` loop lets main-actor jobs run, or pump them there.

- `Sources/PolymerPlatformWindows/WindowsServices.swift` (whole file UNVERIFIED) plus the WM_DROPFILES/DragAcceptFiles lines in `Win32Window.swift` and the `installServices` line in `Backend.swift`: known folders, IFileOpenDialog/IFileSaveDialog vtable calls (IUO vs Optional on `lpVtbl` members, `CLSID_*`/`IID_*` link to uuid.lib, `SIGDN_FILESYSPATH` type), tray icon (`NOTIFYICONDATAW` field names), RegisterHotKey media keys, SetThreadExecutionState. Then by hand: open/save/folder dialogs, media keys, tray menu, a balloon, `powercfg /requests` while preventing sleep, drop a file from Explorer. Windows has no SMTC (now playing) or jump list yet.
- `Sources/PolymerPlatformLinux/LinuxServices.swift`: not compiled (no Linux here); XDG paths only.

- `Win32Window.swift`: implement `runWindow(…onOpen:)` (pass the `Win32WindowState` session) so state changed by timers/tasks redraws, and present only `FrameBuffer.damage` (InvalidateRect per rect, skip when empty), as the Mac view now does (DECISIONS 2026-12-04).

## Mac side (OS services)

- `MacServices.swift` compiles; never run for real (checks use fakes). Try once by hand in a bundled app: media keys and Control Center now playing, menu bar and Dock menu, a notification (needs a bundle id), `pmset -g assertions` while playing, a Finder drop, unplugging headphones (device-change handler).

- Mac view present path (`MacWindow.swift`, 2026-12-04: render once per run-loop pass, partial `setNeedsDisplay`, draw only dirty pixels) is built but not yet watched in a real window: check by hand that frames are upright, nothing is left stale after scroll/resize, and the seek bar moves while playing without touching the mouse.

## Key Architectural Invariants & Decisions

- **Framework purity:** Polymer ships zero app-specific code (i2s and other apps depend on Polymer as a Swift package).
- **Controls UX (owner directive, 2026-11-24):** `PolymerToggle` switches are always regular rounded pill switches (`Capsule` track + `Circle` thumb) across all themes including `Theme.pgr` (never square switches).
- **Style & versatility:** Polymer core is style-agnostic; `Theme.pgr` is a built-in `PolymerDesign` preset and `DesignLint` rules are strictly opt-in.
- **Standard library only:** Zero `Foundation` anywhere; `#if os(...)` and OS imports live only inside `PolymerPlatform*` / GPU & audio backends and `PolymerBackends` (`installDefault()`, used by `PolymerApplication.main()` and `polymer`).
- **Apps are 100% Polymer (owner, 2026-11-30):** one identical `Package.swift`, only `import Polymer`, no `#if os` / `.when(platforms:)`; `@main struct App: PolymerApplication` is the entry point. Enforced by `polymer check app.purity` on `Examples/*`. See DECISIONS.
- **Real-time audio:** Zero allocations, zero locks, and zero I/O on `SPSCRingBuffer` read/write, `AudioGraph.render`, `AudioNode.process`, and `GaplessPlaybackEngine.renderOutput`.
- **Drawing & damage:** `ViewTree.render()` applies `ScrollBlit`s in-place and redraws only `damage` rects (bit-identical to full draws, including under analytical `clipPaths`); `DisplayListCompiler` + `SoftwareGPURasterizer` verify GPU batch parity against CPU `Canvas`.

## Resume here: i2s as a pure Polymer app (2026-12-02)

- Owner decision: the whole i2s app (repo `~/meimei`, SwiftUI) is rewritten as a pure
  Polymer app, one Package.swift, only `import Polymer`, same source on every OS.
  Phase 1 = identical local app. Networking, crypto, Soulseek, tunnel, extra formats = Phase 2.
- The full plan, gap list (G1..G35) and work packages (P-*, A..S) are in `Docs/I2S_PORT.md`.
  New app goes in a new local repo `~/i2s` (not created yet; no remote). `~/meimei` is read-only.
- Stopped unfinished (usage limit), set aside in `/private/tmp/polymer-quarantine` (may be gone):
  AAC decoder (did not compile), SHA256/UUID (P-base), `polymer diff` tool (`ImageDiff.swift`,
  `DiffCommand.swift`, `AppToolsChecks.swift`: type-checker timeout in the pixel loop). Redo these.
- Kept, builds, checks pass (83): JPEG decoder + `ImageDecode.swift`, Clock/FileWatch/Workspace.
- P-base: Codable (`JSONEncoder/Decoder`), `Date`/`Calendar`, SHA-256, UUID, `Format`, binary plist reader are in with Foundation-golden checks (`base.*`, commit 30f31fb); Collation (`Collation.compare/fold`, generated table via `Tools/GenCollation.py`, `collation.*` checks) is in. Known mismatches vs Foundation (ß+letter, ẞ/ſ, Greek/Cyrillic accents, kana variants, rare symbols) are not in the checks.
- Not started: P-windows, P-ui, P-design (Table, Menu, Sheet), P-audio, then i2s packages B..S.
- Text debt: `text.coretext` wrapped cases are judged against single-line cases, not the 1.2
  bound (see DECISIONS.md). Owner to decide: tune the rasteriser or accept.

## i2s app state (2026-12-04, `~/i2s`, local repo, signed commits)

Owner runs it (agents never open windows or audio): `cd ~/i2s && swift run -c release I2S` (debug is ~7x slower). Layout matches `Tests/Reference/main-default.png` (NOT main-playing: captured mid-fade): top bar, player bar (shuffle/repeat/volume work), sidebar now-playing + library list, track table, right panel, status bar, art backdrop.
**The live window still shows FIXTURE songs (72). Owner's requirement: it must show and play the real music on the Mac.** Done and tested, not yet used by the UI: `Sources/I2S/Music/` (MusicLibrary, MusicScanner, MusicTrack, AudioFileSource: scan, tags, covers, Collation sort, persisted `library.json` under `<appData>/i2s-polymer`, FileWatch, chunked decode of WAV/AIFF/FLAC/ALAC/MP3, `--music <dir>`), `Library/Browser.swift`, `CoverView`. Self-tests `music-*`, `fixtures`, `modes`, `player` pass; `perf` FAILS (11 bodies per position tick, limit 6): fix = move PlayerBar's time labels + BarSlider into a small view reading `player.position`. Never loosen it.
**Next, in order** (the detailed plan is the "LIVE-APP WIRING" header of `Sources/I2S/Music/MusicLibrary.swift`): (1) Player on `MusicTrack` via `library.source(for:)`, real durations; (2) panels read library/browser; launch loads saved library then rescans in background with "Scanning… N files"; empty-library state with Choose Folder; fixtures only for `--screen` captures; (3) perf test green; (4) `--music` parser change has no `polymer` check yet (add one in `PolymerChecks`); (5) cheaper blur: downscale-blur-upscale is 7-9 ms vs 95 ms (release) but the error vs full-res blur was max 3-10/255 (corners/edges), see DECISIONS.md and the WIP patch idea (per-pass edge correction or f = sigma/16); until then changing album stutters (~95 ms release). Window squares and the download/library/brush/lyrics/queue/EQ icons only draw: Polymer lacks multi-window, sheets, window controls from views.
Known gaps: AAC/ogg files are skipped and counted (no AAC decoder); Polymer engine position after a seek is in mixed units when the file rate differs from 48 kHz (the Player must compensate or fix it in `PolymerAudio`); Mac CoreAudio output and the new Mac window drawing are unverified in a real window; Windows window code needs the same per-batch rendering/damage change. `polymer check app.purity` rejects `import I2SCore` (the I2SCore target exists but is empty and unused): the rule must allow an app's own modules before the core port (owner decision). Perf numbers (release/debug per frame): position tick 0.4/2 ms, hover 0.1/0.9, scroll 7.5/52, row click 2.9/14.

## Brief for the next agent (read this, then work)

**Goal:** a working pure-Polymer i2s on the Mac that matches the SwiftUI app (`~/meimei`, read-only) screen for screen. Local features only; networking/crypto/extra formats are Phase 2. Plan: `Docs/I2S_PORT.md` §3 (gaps) and §4 (packages). New app: `~/i2s`, local git repo, no remote, `import Polymer` only, no `#if os`.

**Do first, in order (stop at the first thing that is not working end to end):**
1. DONE (2026-12-04, commit 76ecf41 in `~/i2s`, signed with `-c user.signingkey=8FDBF5E546CF3D68`): skeleton (package A). `@main I2S`, screen `main-empty` (placeholder text), self-test `fixtures`, `Resources/Fonts` (31 faces) and `Tests/Reference` (90 PNGs) copied from meimei; `I2S --screen main-empty --data /tmp/x --size 1240x780 --scale 2 --headless-render out.png` renders 2480x1560; `polymer check app.purity --path ~/i2s` passes (verified it fails on a planted `#if os`). Not yet in A: generated cover images in `Fixtures/`, per-screen masks; fonts are found relative to the repo root (cwd).
2. DONE (not wired): music library and file playback, see "i2s app state". Wire it into the UI first (the owner wants a working player on real music, not references), then perf and blur.
3. Then the I2SCore port (B, 114 checks; P-base is done), Table + Menu (P-design G1, G2) to replace the plain LazyVStack rows.
4. Everything else follows `Docs/I2S_PORT.md` order. Redo `polymer diff` (fix the pixel-loop type-check timeout: split the closure into a plain function over `UnsafeBufferPointer`s).

**Efficiency rules (these are requirements, not tips):**
- Context is the budget. Read the handoff and only the `I2S_PORT.md` rows for your package. Never read whole large files: `grep -n` first, then `Read` with offset/limit. Never re-read a file after editing it.
- Owner directive: code that builds a feature is written by an Opus agent (`model: opus`), you coordinate and review. Never mistake a reference screenshot for the goal: the app is a functional player on the user's real files. Run one package at a time yourself. Spawn a subagent only for a wide search or an independent package with disjoint files; at most 2 running at once; give each a brief under 15 lines with file paths, the done-check, and "report in 5 lines". Prefer a cheaper model for read-only work.
- Build and test with `bash Tools/check.sh debug <filter>` (quiet: errors and summary only) or `swift build --scratch-path` + filtered `polymer check <filter>`. Never run the unfiltered suite until before a commit. Never paste raw logs; `| grep -E "error:|passed|failed" | head`.
- Text before images: `polymer tree`, then one cropped `polymer zoom`; never view full screenshots unless a region differs.
- Karpathy rules: state assumptions, least code that works, surgical edits, define the check first, loop until it passes. No speculative abstractions.
- Keep the tree building at all times; commit small, signed, author `xpgr`, no attribution (passphrase is the owner's; if signing fails leave uncommitted and note it here).
- Never loosen a check or tolerance to pass it, and if a tool is refused by a safety check, stop and report instead of routing around it.
- Update this file (keep under 150 lines) when you stop: what works, what is next. Move finished notes to `ARCHITECTURE.md`/`DECISIONS.md`.
- Watch usage: after each package, say how far into the 5-hour budget you are in one line; at ~70% stop starting new work, make the tree build, commit, update this file.
