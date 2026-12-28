# i2s on Polymer: port plan

Survey of `~/meimei` (read-only) on 2026-12-02, for rebuilding i2s as a pure
Polymer app: one `Package.swift`, only `import Polymer`, no `#if os`, the
same source on every OS (DESIGN §9, `Docs/APP_GUIDE.md`).

**Owner's rules (2026-12-09).**

- The source of truth is `meimei/macOS` and `meimei/Core`, read-only. Port line by line, 1:1:
  constants, spacing, colours, strings, behaviours, shortcuts, menus, defaults. The reference
  images are only the check, never the source.
- The default look is the owner's own: a theme derived from the album cover (accent, and the
  tinted, blurred cover behind the whole window); lyrics above the sidebar on the left, the table
  in the middle, big cover, now playing, profile and playlists on the right; glass panes, 1px lines.
- The old skins are dropped. The theme creator lives in Customize.
- Performance is first-class: nothing allocated per frame, only damage redrawn. The limits of
  `--self-test perf` are never loosened. Measure headless.
- Every element has an id, `.customizable` and a right-click menu.

**Status.** Every phase 1 wave is done. The app is one target, `i2s/Sources/I2S`; where the plan
below says `I2SCore`, that code is in `I2S/Core` and the folder of its area.

**Scope (owner, 2026-12-02).** Phase 1: the new app looks and behaves
**identically** to the SwiftUI Mac app for everything local: library,
Albums/Artists/Profile pages, player bar, now playing, mini player, local
lyrics, equalizer, settings, Customize, command palette, themes and fonts,
audio playback, and today's data read unchanged. Phase 2 (deferred, §6):
networking (Soulseek, Raven tunnel, online covers/lyrics/metadata), crypto
(listening history seal, Keychain secrets) and the formats the Mac app
doesn't play (wv, ape, dsf, wma, ogg, opus). The Downloads UI may be ported
in Phase 1 against a fake network so its screens match `Reference/`.

Source sizes (verified with `wc -l`): `macOS/` 84 files, 34,414 lines;
`Core/` 23 files, 6,214 lines (+ `Core/include/i2s_core.h` 179);
`RavenTunnel/` Go 589 lines; `Reference/` 90 PNGs (index: handbook §9).
Locally played formats (`LibraryStore.audioExtensions`): mp3, m4a, m4b,
aac, flac, wav, aiff, aif, aifc, caf, alac.

---

## 1. Feature inventory by area

Lines per file in brackets. "→" is the Polymer construct each SwiftUI/AppKit
construct maps to; **bold** = missing in Polymer (see §3 for the gap).

| Area | i2s files (lines) | What it does | SwiftUI/AppKit used → Polymer |
|---|---|---|---|
| App | `App/MeimeiPlayerApp` 264, `AppSession` 92, `DebugHooks` 1619, `Bench` 179, `FakeSlskNetwork` 312 (Phase-1 fake for Downloads) | Scenes: main `WindowGroup` + `Window`s equalizer, settings, library, downloads, legal, mini-player; menus Playback, Go, view toggles, window list (`.commands`); self-test, `--snapshot --open <state>` fixtures | `WindowGroup`/`Window(id:)` → `WindowGroup` (**multi-window G4**); `.commands`/`CommandMenu` → `CommandRegistry` + system menu; DebugHooks → app screens registry + `polymer render` (**G33**) |
| Chrome | `Views/MainWindowView` 621, `Chrome/WindowChrome` 480, `Glass` 372, `AppDialog` 121, `PaneLayouts` 68 | Borderless window, 46 pt title band, configurable window buttons, backdrop (art blur/wallpaper/solid/grid), glass veils, pane grid (columns, stacks, weighted heights), square sheets, file drop | `NSViewRepresentable`/`NSWindow` → `WindowRunner` (**G5 chrome**); `NSVisualEffectView` → `BackdropBlur`, `WindowBackdrop.darkGlass`; `.sheet` → **G3**; `.onDrop` files → `.dropDestination`; `.onDrag` panes → **G6**; `NSCursor` → `CursorShape` |
| Sidebar | `Sidebar/SidebarView` 137, `SmartPlaylistEditor` 186 | Browse list (views, collections, genres + counts), smart playlist editor sheet (17 fields, any/all, order, limit) | `LazyVStack`, `TextField`, `Menu` (**G2**), `Toggle` → `PolymerToggle` |
| Library views | `Views/Library/*` 14 files 6,303: `TrackTableView` 1059, `LibraryPages` 792, `ProfilePage` 581, `LibraryManagerView` 749, `MetadataPage` 1168, `MetadataSheets` 369, `MetadataEditorView` 330, `LibraryChrome` 279, `LibraryHeaderView` 263, `CollectionRailView` 203, `PageParts` 176, `DuplicateReviewView` 163, `ArtistGridView` 94, `AlbumDetailView` 77 | Virtualized track table (columns, sort, group, stripes, hi-res badge, multi-select, drag to playlist / reorder, keyboard); Albums/Artists/Profile pages with sections; album detail; playlists rail; Library window (folders, scan, missing, upkeep, metadata editor, duplicates); Get Info | `NSTableView` (20 refs) → **G1 Table**; `LazyVGrid`/`LazyVStack` → same; `.help` (35) → **G13**; `GeometryReader` (6) → **G11**; `NSOpenPanel` → `Platform.fileDialogs`; `NSPasteboard` → `Clipboard`; `activateFileViewerSelecting` → **G27**; back/forward slide → **G16**, mouse side buttons **G17** |
| PlayerBar | `PlayerBar/PlayerBarView` 379, `UpNextView` 106 | Transport, cover/title/artist, seek line + times, lyrics/Up Next/EQ/mini/volume; comfy/compact, top/bottom; Up Next popover | `Slider` → `PolymerSlider` (**G7 styles**); `.popover` → `.polymerPopover` |
| NowPlaying | `NowPlaying/NowPlayingPanelView` 156 | Largest square cover, title, artist, format strip, optional spectrum | `GeometryReader` → **G11**; `appContextMenu` → `.contextMenu` (**G2**) |
| MiniPlayer | `MiniPlayer/MiniPlayerView` 88 | Separate small window, transport, seek | second window → **G4** (always-on-top flag) |
| Lyrics | `Lyrics/LyricsPanelView` 462, `Models/LyricsStore` 86 | `.lrc` beside the file or embedded tags, synced highlight, spring scroll to line, click to seek, offset, per-line Customize outline, copy | `ScrollView` + scroll-to → **G15**; `NSPasteboard` → `Clipboard`; reduce motion → **G31** |
| Equalizer | `Equalizer/EqualizerView` 995, `Settings/SignalPathView` 72, `Audio/Equalizer` 267, `Core/EqualizerData` 395 | Up to 48 bands, response graph with draggable nodes over live analyzer, knobs, typed values, presets, A/B, undo, APO/AutoEQ import/export, output peak meter | `Canvas` (5) → **G9**; `TimelineView` → **G10**; `DragGesture` → same; `NSOpenPanel/NSSavePanel` → `fileDialogs`; `AVAudioUnitEQ` → `ParametricEQ` |
| CommandPalette | `CommandPalette/CommandPaletteView` 412 | ⌘K overlay: songs, albums, artists, commands; keyboard driven | `NSViewRepresentable` key monitor → `.onKeyPress`, `@FocusState`; commands → `CommandRegistry` |
| StatusBar | `StatusBar/StatusBarView` 81 | Totals, selection, scan progress | `TimelineView` → **G10** |
| Settings | `Settings/SettingsView` 1184, `SettingsComponents` 216, `SettingsPreviews` 240, `IconSettings` 272, `ThemeGeneratorSheet` 207 | Seven pages (Layout, Panels, Table, Equalizer, Appearance, Behavior, Sources) with live previews, theme library editor + generator, icon editor, window-button editor | `Slider` (22) → `PolymerSlider`; `Toggle` (40) → `PolymerToggle`; `Picker`/`Menu` → **G2**; `.sheet` → **G3**; `Canvas` → **G9** |
| Customize | `Customize/CustomizeStore` 416, `CustomizeInspector` 754, `CustomizeOverlay` 775, `CustomizeModifiers` 153, `PaneResize` 197 | Live editor: outlines, hover/select, inspector (Element, Layers, Global, Spaces), pane drag/resize with snapping, undo, workspaces, import/export | `.customizable` + `CustomizeState` (**G35 style payload**); `DragGesture` → same; `NSEvent` scroll/arrow monitors → `.onKeyPress` + **G18 scroll/modifiers**; `NSCursor` → `CursorShape` |
| Controls | `Controls/AppMenu` 636, `GlassControls` 514, `CustomColorPicker` 441, `FontMenu` 109, `SpectrumView` 136, `TransportButton` 88, `MinimalSlider` 76, `ArtworkView` 51 | Own menus (popup panels, submenus, type-select), glass buttons, colour picker with saved colours, font menu previewed in itself, spectrum bars/LED/mirror | `NSPanel` menus → **G2**; `NSViewRepresentable` → Polymer views; `Canvas`/`TimelineView` → **G9/G10** |
| Theme | `Theme/Theme` 311, `AlbumTheme` 266, `Typography` 242, `AppSettings` 130, `ThemeCatalog` 55 (+ Core `CustomTheme` 215, `Palettes` 182, `SkinRules` 200, `ThemeGenerator` 124, `IconPackTables` 467, `IconRoles` 126) | 15 themes + live "From Cover", tonal gray skin, 10 bundled families + Nerd symbols, face rule, 8 icon packs × 116 roles | `NSColor` → `Color`; `CTFontManager` registration → `FontFace` from files (**G19 resources**); `CIImage` cover colour → app pixel code on `Bitmap`; `.monospacedDigit()` → **G20 tnum** |
| Audio engine | `Audio/AudioEngine` 494, `PlayerController` 466, `Spectrum` 223, `MetadataReader` 246, `MetadataWriter` 450; Phase 2: `MetadataLookup` 168, `OnlineMetadata` 372 | Two-deck gapless + crossfade, queue/shuffle/repeat, session restore, sleep timer, media keys, spectrum FFT, tag read, tag write (FLAC Vorbis, ID3v2.4, MP4) | `AVAudioEngine`/`AVAudioFile` → `GaplessPlaybackEngine` + decoders + `AudioOutputBackend`; `vDSP` → **G21 FFT**; `AVMetadata*` → `AudioMetadataParser`; writer → **G22**; `MPRemoteCommandCenter`/`MPNowPlayingInfoCenter` → `Platform.mediaControls` |
| Models | `Models/LibraryStore` 923, `LibraryScanner` 523, `ListenHistory` 229, `LyricsFinder` 233, `ArtworkStore` 129, `MetadataSaver` 81, `LyricsStore` 86 | Library load/save (coalesced), import, FSEvents watching, artwork cache, history tracker (Phase 2 for the sealed log) | `Combine`/`@Published` (109) → `@Observable`; `FileManager` → `Platform.files` (**G24**); FSEvents → **G28**; `CGImageSource/Destination` → **G23** |
| Core | `Core/*` 23 files 6,214 | Models, rules, settings/customize/EQ data, profile stats, lyrics parse, icon tables; `CInterface` 609 + `CoreChecks` 523 | Foundation only: see §2.2. `CInterface` is not needed (no Qt): drop it |
| Downloads (Phase 1 UI on fake, network Phase 2) | `Views/Downloads/*` 5,581: `SearchPage` 1613, `DownloadsView` 1420, `SoulseekOverview` 697, `SearchSyntax` 555, `MessagesPage` 442, `SoulseekSetupView` 460, `LogConsole` 394; `Soulseek/*` 2,969 | Setup wizard, search with typed syntax/autocomplete, results, transfers, browse, messages, sharing, network, log console, legal window | `.popover` → `.polymerPopover`; `TimelineView` → **G10**; `SecureField` → **G8**; `NWConnection` etc. → Phase 2 |

---

## 2. Framework replacements

### 2.1 Mac frameworks in `macOS/` (files verified by grep)

| Framework (files) | Used for | Polymer replacement | Phase |
|---|---|---|---|
| SwiftUI (62) | all UI | PolymerUI + PolymerDesign | 1 |
| AppKit (39): `NSWindow`/`NSView` (82 refs), `NSEvent` (48), `NSTableView` (TrackTableView, Bench), `NSVisualEffectView` (AppMenu, Glass), `NSOpenPanel` (8 files)/`NSSavePanel` (3), `NSPasteboard` (7), `NSWorkspace` (open, reveal: 8), `NSCursor` (3), `NSImage` (11), `NSColor` (6), `NSFont` (2), `NSApp` (8) | window chrome, input monitors, table, menus, dialogs | `WindowRunner`/`WindowHost`, `ViewTree` input, **G1**, **G2**, `Platform.fileDialogs` (exists), `Clipboard` (exists), **G27**, `CursorShape`, `RenderImage`, `Color`, `FontFace`, **G4** | 1 |
| AVFoundation (AudioEngine, MetadataReader, MetadataWriter, Spectrum, DebugHooks) | playback, decode (incl. AAC, CAF), EQ unit, tags | `GaplessPlaybackEngine`, WAV/AIFF/FLAC/ALAC/MP3 decoders (exist), AAC (being added), **CAF G25**, `ParametricEQ`, `AudioMetadataParser`, **G22** | 1 |
| Accelerate (Spectrum) | vDSP FFT | **G21** | 1 |
| MediaPlayer (PlayerController) | media keys, Now Playing | `Platform.mediaControls` (exists; Windows SMTC missing) | 1 |
| ImageIO (ArtworkStore, MetadataWriter, MetadataPage) | decode JPEG/PNG, thumbnail ≤ max px, encode JPEG | PNG exists; JPEG decode (being added); **G23** downscale + JPEG encode | 1 |
| CoreImage (AlbumTheme, Glass) | cover accent extraction, blur | app pixel code on `Bitmap`; `BackdropBlur` | 1 |
| CoreGraphics (AlbumTheme), CoreText (Typography) | geometry, font registration | PolymerBase geometry; `FontFace` | 1 |
| CoreServices (LibraryScanner) | FSEvents watch | **G28** | 1 |
| UniformTypeIdentifiers (8) | file type filters | `FileTypeFilter` (extensions) | 1 |
| Combine (AppSession, LibraryStore, ListenHistory) | `@Published`, sinks | `@Observable` + `.onChange` | 1 |
| CryptoKit (ArtworkStore SHA256 names; ListenHistory/ListenLog P256, ChaChaPoly) | cover file names; sealed history | SHA-256 for new cover names: **G26**; history: PolymerCrypto | 1 (hash) / 2 |
| Security (SoulseekStore Keychain; ListenHistory Keychain + Secure Enclave) | secrets | secure storage service (PolymerPlatform, per OS) | 2 |
| Network (SlskClient, SoulseekStore, FakeSlskNetwork) | TCP, listener, DoT resolver | PolymerNet sockets | 2 |
| Compression (SlskWire) | zlib for shared-file lists | PolymerBase inflate/deflate (exists) | 2 |
| `URLSession` (MetadataLookup, OnlineMetadata): itunes.apple.com, musicbrainz.org, coverartarchive.org, api.deezer.com, lrclib.net, api.lyrics.ovh | online covers/lyrics/tags | PolymerNet HTTPClient + TLS | 2 |
| RavenTunnelC + Go `RavenTunnel/` (wireguard-go c-archive, SOCKS5 on loopback) | WireGuard route | owner decision (§6) | 2 |

### 2.2 Foundation (45 files; Core and app)

| Foundation API (where) | Polymer replacement |
|---|---|
| `JSONEncoder/JSONDecoder` + `Codable` (49 refs; Core: CInterface, ListenLog, Persistence, EqualizerData, SkinRules, LibraryRules; app 10 files), `JSONSerialization` (lenient merge in `Persistence.swift`) | stdlib `Codable` stays; **G29** `JSONEncoder/JSONDecoder` over `PolymerBase.JSON` (lenient merge works on `JSON` values directly) |
| `UUID` (12 Core files, 79 refs) | **G30** `UUID` in PolymerBase (parse/format uppercase, v4 from `SystemRandomNumberGenerator`, stdlib) |
| `Date`, `Calendar` (ProfileStats, ListenLog), `DateFormatter` (ProfileStats + 6 view files), `ISO8601` (1) | **G30** `Date` (seconds since 2001-01-01, as Foundation), civil calendar maths, local UTC offset from **G32 clock**, a small `format` set (no ICU; app is English only) |
| `NumberFormatter` (ProfileStats, DownloadsView), `ByteCountFormatter` (3), `String(format:)` (Core 4 files) | **G30** `Format.decimal(_:places:)`, grouping, bytes, durations |
| `NSRegularExpression` (Lyrics, Duplicates, ThemeGenerator, MetadataTools) | Swift `Regex` (stdlib `_StringProcessing`, macOS 13+, Windows toolchain) |
| `localizedStandardCompare` / `folding(.caseInsensitive, .diacriticInsensitive)` (Core 6 files: Track, LibraryRules, LibraryRow, Duplicates, MetadataTools, SmartPlaylist) | **G30** `Collation` (natural numeric order, case + diacritic folding via a Unicode decomposition table). Track-table order must equal Finder order: check against fixtures |
| `components(separatedBy:)`, `trimmingCharacters`, `replacingOccurrences`, `range(of:)`, `CharacterSet` (Core 8 files) | stdlib `split`, `Regex`, small string helpers in I2SCore |
| `Data` (151 refs), `URL` (58) | `[UInt8]`; path `String` + `Path.join/parent/stem` |
| `FileManager` (63 refs, 19 files), `FileHandle` (4), `write(options: .atomic)` | `Platform.files` + **G24** (remove, move, atomic replace, stat, recursive walk, ranged read, append) |
| `UserDefaults` (7 files) | `SettingsStore`-style per-key JSON files (§4) + one-time import **G34** |
| `DispatchQueue` (46), `DispatchSource` timers, `Timer`, `NSLock` | Swift concurrency `Task`, `Synchronization.Mutex`; main-actor timers from **G32** |
| `ProcessInfo` environment (8) | `Platform.process.environment` |
| `NotificationCenter` (12) | `@Observable` state; window notifications from **G4** |
| `Bundle.main` (Typography: fonts) | **G19** resources path |
| `Process(` (DebugHooks only) | not needed |

---

## 3. Gaps still missing in Polymer (Phase 1)

Sizes are new shared lines (+ per-OS backend lines). "Owner" is the Polymer
module the code belongs in. Each gap lands with a `polymer check` case.

| # | Gap | Needed by | Size | Where |
|---|---|---|---|---|
| G1 | `Table`: virtualized rows over indices, column set/order/width (drag resize, reorder), header click sort with indicator, group headers, striping, row selection (click, ⇧ range, ⌘ toggle), keyboard (arrows, ⇧arrows, Return, type-select), double-click action, drag rows out, drop between rows | TrackTable, Downloads results, Metadata page, Library window | 1,500 | PolymerDesign (on `LazyVStack`) |
| G2 | Menus: `Menu { }` button, nested submenus, checkmarks, disabled, shortcut hints, keyboard nav + type-select, popup that may leave the window (own top-level popup window), `Picker` as menu; `contextMenu` from `CommandRegistry` items with submenus | AppMenu 636, every page's right-click menus, Settings | 700 + 150/OS | PolymerDesign + PolymerPlatform (popup window) |
| G3 | `.sheet` (modal overlay, square frame, dim, focus trap, Esc/Return), `.alert`-style confirm (`AppDialog`) | 19 sheet uses (10 files) | 300 | PolymerDesign |
| G4 | Multiple windows: `Window(id:)` scenes, `@Environment(\.openWindow)`, per-window config (min size, borderless, child glass, always on top for mini player), close/focus/resize events, saved frames | Settings, Library, Equalizer, Downloads, Legal, Mini Player | 600 + 250/OS | PolymerApp + PolymerPlatform |
| G5 | Window chrome: borderless window, drag region (`.windowDragArea()`), app-drawn minimize/zoom/close actions, resize edges, Windows snap layouts, double-click title to zoom | WindowChrome 480 | 200 + 200/OS | PolymerPlatform `WindowSession` + PolymerApp |
| G6 | In-app drag and drop: `.draggable(payload)`, `.dropDestination(for:)` typed, drop indicator, list reorder; drag preview | tracks → playlists, playlist reorder, pane moves, EQ preset files | 500 | PolymerUI |
| G7 | Slider styles: thin line thickening on hover, knob on hover/always, vertical, custom track drawing | PlayerBar, Settings, Mini, EQ | 120 | PolymerDesign (`PolymerSlider`) |
| G8 | TextField extras: secure entry, select-all on focus, focus by command (⌘F), standard edit context menu, number fields, inline suggestion/autocomplete | Filter, Get Info, Customize values, palette, search syntax | 300 | PolymerUI/PolymerDesign |
| G9 | `Canvas { context, size in }` immediate drawing (paths, fills, strokes, text) | EQ graph, spectrum, profile charts, colour picker | 250 | PolymerUI |
| G10 | `TimelineView(.animation)`: per-display-frame updates, paused when off screen | spectrum, progress glide, status bar | 150 | PolymerUI |
| G11 | `GeometryReader` (26 uses) | cover sizing, pages from 640/860 pt, lyrics | 120 | PolymerUI |
| G12 | Transitions: `.transition(.move/.opacity)`, insertion/removal animation | back/forward slide (44 pt, spring 0.42/0.84 + 0.24 s fade), panels show/hide | 250 | PolymerUI |
| G13 | Tooltips `.help(_:)` (100+ uses): delayed overlay, themed | everywhere | 120 | PolymerDesign |
| G15 | `ScrollViewReader`/`scrollTo(id, anchor)` with spring; hidden scroll bars; wheel notch glide 0.16 s, trackpad untouched | lyrics follow, table selection, palette | 200 | PolymerUI |
| G16 | Matched geometry (3 uses) | tab underline moves | 100 (or explicit animation) | PolymerUI |
| G17 | Mouse back/forward buttons in `WindowMouseButton` | ⌘[ / ⌘] equivalents | 20 + 20/OS | PolymerPlatform |
| G18 | Pointer modifiers (⇧/⌘/⌥ on click, scroll, drag) and scroll-wheel events to views (`.onScroll`) | multi-select, ⇧-click Customize, scroll-to-size | 150 + 30/OS | PolymerUI + PolymerPlatform |
| G19 | App resources: `Platform.resourcesPath` (bundle `Resources/` on Mac, exe dir on Windows) + packaging (`polymer bundle`: `.app`/folder, Info.plist, icon) | bundled fonts (7.3 MB, 31 files), icons | 150 + 50/OS + tool 300 | PolymerPlatform + PolymerTools |
| G20 | Text: `tnum` (tabular figures), letter spacing (tracking), text shadow, middle/head truncation, concatenated styled runs | all text roles (Customize tracking, shadow), times | 300 | PolymerText + PolymerUI |
| G21 | Real FFT (radix-2 real, windowing) + band aggregation | Spectrum 223, EQ analyzer | 250 | PolymerAudio |
| G22 | Tag writer keeping unknown frames: FLAC Vorbis comments + PICTURE, ID3v2.4, MP4 `ilst` (+ `covr`), padding reuse | Get Info, metadata editor, MetadataWriter 450 | 900 | PolymerAudio |
| G23 | Image: area-average downscale to max side, JPEG baseline encoder (quality), EXIF orientation | cover cache `cover_*.jpg` normalisation | 600 | PolymerRender |
| G24 | `FileSystem`: remove, move, atomic replace (write temp + rename), stat (size, mtime, isDirectory), recursive walk, ranged read/streaming open, append | library save, scanner, lyrics, artwork prune, audio streaming | 150 + 150/OS | PolymerPlatform |
| G25 | CAF container (LPCM, ALAC, AAC inside); MP4 AAC in m4a/m4b with the AAC decoder being added; chapters ignored for m4b | `.caf`, `.m4a`, `.m4b`, `.aac` | 300 | PolymerAudio |
| G26 | SHA-256 (hash only, not a secret primitive) to name new covers `cover_<24 hex>.jpg` | ArtworkStore | 120 | PolymerBase (or PolymerCrypto when it lands) |
| G27 | `Platform.workspace`: reveal in Finder/Explorer, open file/folder with the default app | "Show in Finder" (8 files) | 40 + 40/OS | PolymerPlatform |
| G28 | `FileWatcher` (FSEvents / ReadDirectoryChangesW / inotify), coalesced events | LibraryScanner watching | 120 + 150/OS | PolymerPlatform |
| G29 | `JSONEncoder`/`JSONDecoder` conforming to stdlib `Encoder`/`Decoder` over `JSON`, sorted keys, pretty, Foundation-compatible defaults (Date as Double since 2001, `[UInt8]` base64) | every saved format (§4) | 800 | PolymerBase |
| G30 | Value types without Foundation: `UUID`, `Date` + civil calendar + simple formatting, `Format` (decimal, grouping, bytes, durations), `Collation` (natural order, folding) | Core everywhere | 900 (+ ~40 KB decomposition table) | PolymerBase |
| G31 | System preferences as environment: reduce motion, reduce transparency, accent/wallpaper tinting | lyrics motion, glass | 60 + 40/OS | PolymerPlatform + PolymerUI env |
| G32 | `Platform.clock`: wall time, local UTC offset, monotonic (stdlib `ContinuousClock` ok), main-actor timers/sleep; display-linked frame tick for animations | listen timing, sleep timer, autosave debounce, profile | 100 + 40/OS | PolymerPlatform |
| G33 | App headless tooling: `--screen <name> --size WxH --scale N --data <dir>` for app-registered screens, `--tree` per screen, `polymer diff a.png b.png [--mask m.png] [--region]` (mean/max error, heat map) | verification of every package (§5) | 300 | Polymer `Entry.swift` + PolymerTools |
| G34 | Binary plist reader (`bplist00`, read-only) for the one-time import of Mac `UserDefaults` | §4 migration | 300 | PolymerBase (only the Mac uses it, but it is just bytes) |
| G35 | Customize engine: i2s's style model is richer than `ElementCustomization` (per-side borders, ticks, depth, padding, height, text family/weight/tracking/alignment/lines/shadow, page sections with order/span, pane layout). Polymer keeps addressing, hover/select outlines, hit-test, multi-select, scroll-to-scale; style payload becomes app-defined JSON per element (i2s stores it in its `customize.v2` shape) | Customize 2,295 + every element | 400 | PolymerDesign |

Not gaps: haptics (0 uses), localisation (English only, no `NSLocalized`
uses), Dock/menu bar (`SystemMenu` exists; Dock menu = `quickActions`),
accessibility bridge (DESIGN D11, later; 3 uses, none visual), clipboard
(exists), file dialogs (exist), media keys (exist on Mac; Windows SMTC
missing, Phase 1 Windows item), external file drop (exists).

---

## 4. Build plan (work packages)

New repository `~/i2s` (owner to confirm name/remote; git-crypt like
meimei). Layout, one target per area so packages never share files:

```
Package.swift                 one file, every OS: depends only on Polymer (path ../polymer)
Sources/I2SCore/              port of Core/ (no UI) + Models + Audio logic
Sources/I2S/App/              @main struct I2S: PolymerApplication, commands, windows, screens
Sources/I2S/Chrome/  Sidebar/  Library/  PlayerBar/  NowPlaying/  MiniPlayer/
Sources/I2S/Lyrics/  Equalizer/  Palette/  StatusBar/  Settings/  Customize/
Sources/I2S/Controls/  Theme/  Downloads/
Sources/I2S/Fixtures/         scratch library + fake Soulseek (from DebugHooks/FakeSlskNetwork)
Resources/Fonts/              copied from meimei Assets/Fonts (with Licenses/)
Tests/Reference/              the 90 Reference/ PNGs + per-screen masks
```

Rules for every package: only `import Polymer`; data and settings only
under `--data <scratch>` (never the real support folder); each screen
registered by name for `--screen`; right-click menu + `.customizable` on
every element from the start (handbook §3.1: retrofitting is the costliest
mistake). Polymer gaps are done in the Polymer repo by separate packages
(P-*), each with a check.

### 4.1 Polymer packages (in this repo, parallel, disjoint files)

| WP | Gaps | Files (new unless noted) |
|---|---|---|
| P-base | G29, G30, G26, G34 | `PolymerBase/Codable.swift`, `Time.swift`, `StableID.swift`, `Format.swift`, `Collation.swift`, `SHA256.swift`, `PropertyList.swift` |
| P-files | G24, G27, G28, G32, G19, G31 | `PolymerPlatform/Platform.swift` (edit), `FileWatch.swift`, `Clock.swift`, `Workspace.swift`; per-OS backend files |
| P-windows | G4, G5, G17, G18 (platform half) | `PolymerApp/Scene.swift`, `Application.swift` (edit), `PolymerPlatform/Window.swift` (edit), Mac/Win32 window files |
| P-ui | G9, G10, G11, G12, G15, G16, G18 (view half), G6 | `PolymerUI/Canvas.swift`, `Timeline.swift`, `GeometryReader.swift`, `Transition.swift`, `ScrollReader.swift`, `DragDrop.swift` |
| P-text | G20, G8 | `PolymerText/*` features, `PolymerUI/TextField.swift` (edit) |
| P-design | G1, G2, G3, G7, G13, G35 | `PolymerDesign/Table.swift`, `Menu.swift`, `Sheet.swift`, `Tooltip.swift`, `Controls.swift` (slider edit), `Customize.swift` (edit) |
| P-audio | G21, G22, G25 | `PolymerAudio/FFT.swift`, `TagWriter.swift`, `CAF.swift` (AAC from the agent already on it) |
| P-image | G23 (JPEG decode is with its own agent) | `PolymerRender/JPEGEncoder.swift`, `Resample.swift` |
| P-tools | G33 | `Sources/Polymer/Entry.swift` (edit), `PolymerTools/DiffCommand.swift` |

### 4.2 i2s packages, in dependency order

Waves: everything in a wave can run in parallel; each needs the waves
above it (and the P-* packages named).

| Wave | WP | Owns | Needs | Done when (headless) |
|---|---|---|---|---|
| 0 | **A. Skeleton** | `Package.swift`, `App/`, `Fixtures/` (scratch library generator: "Artist N", "Record N-M", "Echo N M", generated covers, as DebugHooks), `Resources/Fonts` | P-tools | `I2S --screen main-empty --data /tmp/x --headless-render` renders; `polymer check app.purity` passes on `~/i2s` |
| 0 | **B. Core port** | `Sources/I2SCore/` from `Core/` minus `CInterface.swift`; `CoreChecks` → `I2S --self-test core` | P-base | the 114 core checks pass; Codable round trips byte-compatible with Mac-written fixtures (§4) |
| 1 | **C. Library model** | `I2SCore/Library/` (LibraryStore 923, LibraryScanner 523, ArtworkStore 129, MetadataSaver 81, LyricsStore 86) | B, P-files, P-image, P-audio (tag read exists) | reads a copy of a Mac `library.json` fixture, sorts/filters equal to `TextRanks`; import of a folder of generated files; watch picks up a new file |
| 1 | **D. Playback** | `I2SCore/Playback/` (PlayerController 466, AudioEngine 494 → Polymer engine, Equalizer 267, Spectrum 223, listen tracker logic from ListenHistory 229 without the seal) | B, P-audio, P-files | gapless null test over two fixture tracks, crossfade curve, shuffle/repeat/session round trip, EQ response = `EqualizerResponse.gain`, media command → transport |
| 1 | **E. Theme + skin + fonts** | `Theme/` (Theme 311, AlbumTheme 266, Typography 242, AppSettings 130, ThemeCatalog 55) | B, P-text | font registry loads 30 faces + symbols; skin RGBA equals Core `SkinRules` for all 15 themes; cover accent equals Mac on fixture covers |
| 2 | **F. Controls + Customize plumbing** | `Controls/` (GlassControls, AppMenu, TransportButton, MinimalSlider, ArtworkView, FontMenu, CustomColorPicker, SpectrumView) + `Customize/CustomizeModifiers` + `CustomizeStore` | E, P-design, P-ui | `buttons-*.png`, `menu-menu.png`, `icons-icons.png` |
| 3 | **G. Main window shell** | `Chrome/` (MainWindowView, WindowChrome, Glass, PaneLayouts, AppDialog), `StatusBar/` | F, P-windows | `main-empty`, `main-default`, `main-solid`, `main-artbackdrop`, `downloads-window-buttons*` |
| 4 | **H. Track table + library header** | `Library/TrackTableView`, `LibraryHeaderView`, `LibraryChrome`, `AlbumDetailView` | G, C | `main-playing`, `main-liked`, `main-album`, `menu-menu` |
| 4 | **I. Pages** | `Library/LibraryPages`, `ProfilePage`, `ArtistGridView`, `PageParts` | G, C | `main-albums(-wide)`, `main-artists(-wide)`, `main-artist`, `main-profile(-wide)` (profile from fixture listens) |
| 4 | **J. Sidebar + rails** | `Sidebar/`, `Library/CollectionRailView` | G, C | sidebar/rail regions of `main-default`; `sheets-sheet-new-playlist`, `-edit-smart-playlist` |
| 4 | **K. Player bar, Now Playing, Mini, Up Next** | `PlayerBar/`, `NowPlaying/`, `MiniPlayer/` | G, D | `main-playing`, `main-npwide`, `main-cover`, `window-mini-2`, `sheets-sheet-mini-player`, `sheets-sheet-up-next` |
| 4 | **L. Lyrics (local)** | `Lyrics/` | G, D | `main-lyrics` (line positions at fixed playback times) |
| 4 | **M. Equalizer window** | `Equalizer/`, `Settings/SignalPathView` | G, D | `eq-window`, `window-equalizer-1`, `sheets-sheet-equalizer-window`, `settings-equalizer-1` |
| 4 | **N. Command palette** | `Palette/` | G, C | `palette-overlay` |
| 5 | **O. Customize editor** | `Customize/CustomizeInspector`, `CustomizeOverlay`, `PaneResize` | H–N | `main-customize*` (4 inspector tabs), `main-layout` |
| 5 | **Q. Settings window** | `Settings/` (SettingsView, Components, Previews, IconSettings, ThemeGeneratorSheet) | H–N | `settings-*-1` (7 pages), `sheets-sheet-theme-generator`, `icons-icons` |
| 5 | **R. Library window + metadata** | `Library/LibraryManagerView`, `MetadataPage`, `MetadataSheets`, `MetadataEditorView`, `DuplicateReviewView` (online parts stubbed: Phase 2) | H, C, P-audio (writer) | `library-window-*` (11), `sheets-sheet-get-info`, `sheets-sheet-duplicates`; tag write round trip keeps unknown frames |
| 5 | **S. Downloads UI on fake network** | `Downloads/` + `Fixtures/FakeSlskNetwork` + SearchSyntax (pure logic) | G, F | the 31 `downloads-*` images, `window-downloads-1`, `downloads-settings-sources` |

The heavy pieces are G1 Table (H), G35 Customize (F/O) and G4 windows (G);
start them first.

### 4.3 How each package is verified headlessly

1. Render: `I2S --screen <state> --data <scratch> --size <pt> --scale 2
   --headless-render out.png`. States are the DebugHooks names: settings:
   <page>, window:<name>, sheets, menu, buttons, albums, artists, profile,
   customize, layout, lyrics, cover, solid, artbackdrop, npwide, library,
   downloads, eqwindow, palette, icons, album, artist, liked. Sizes from
   handbook §9 at 2× (e.g. `main-*` 2480×1560 → 1240×780 pt).
2. Compare: `polymer diff out.png Tests/Reference/<file>.png --mask
   <file>.mask.png`, then `polymer zoom` on regions over the limit.
   - "Render" references: compare everything except yellow AppKit
     placeholders (masked) and flat-gray child-window glass.
   - "Capture" references (real glass over the desktop): compare layout,
     text and lines with the backdrop masked; glass checked by eye once.
   - Text is CoreText in the references; Polymer's mean error vs CoreText
     is ~1.1/255, so thresholds are per region, not zero.
3. Structure: `I2S --screen <state> --tree` compared to a stored tree
   (element names, frames, text) so a later change can't drift silently.
4. Behaviour: `polymer tree` steps (`--click-id`, `--right-click-id`,
   `--key`, `--scroll`) per screen: menus open with the right items,
   Customize selects, sort changes order, back/forward slides.
5. Never: real windows, the real support folder, the installed i2s app.

---

## 5. Data compatibility (read existing data unchanged)

Do not open real user data while porting: build fixtures by running the
Mac app with `MEIMEI_SUPPORT_DIR=<scratch>` and a scratch defaults domain,
then copy those files into `Tests/Fixtures/`.

### 5.1 Where it lives today (Mac)

| Data | Location | Format |
|---|---|---|
| Library | `~/Library/Application Support/MeimeiPlayer/library.json` (`LibraryStore.defaultSupportDirectory`) | `LibraryFile {tracks, playlists}`, default `JSONEncoder`: `Date` as Double seconds since 2001-01-01, `UUID` uppercase string, optionals omitted; play counts in it ignored on read |
| Unreadable list | same folder `unreadable.json` | JSON |
| Artwork | `…/MeimeiPlayer/Artwork/cover_<first 12 bytes SHA-256 hex>.jpg` (also `art_*.jpg`), downscaled JPEG; tracks hold absolute `artworkFilePath` | JPEG |
| Listening history | `…/MeimeiPlayer/History/listens.i2s` (+ `listens-unverifiable-<t>.i2s`); keys in Keychain service `i2s.history` (debug `i2s.history.debug`, dir `History-debug`), signing key in the Secure Enclave | "I2SH" v1 sealed log (`Core/ListenLog.swift` §header) — Phase 2 |
| Lyrics | `<audio file stem>.lrc` beside the audio file, or embedded tags | text |
| Settings | `UserDefaults` domain `com.meimei.player` (release, `~/Library/Preferences/com.meimei.player.plist`); debug builds `MeimeiPlayer` | binary plist; most values are JSON `Data` blobs |
| Soulseek | key `com.meimei.player.soulseek.v1`; password Keychain service `i2s.soulseek`, account = user name | Phase 2 |
| Windows (Qt port) | `%APPDATA%\MeimeiPlayer\defaults\<key>.json`, library/History/Artwork relative to the same support folder | same JSON |

UserDefaults keys (all found by grep):

| Key | Value | Reader |
|---|---|---|
| `com.meimei.player.appSettings.v1` | `AppSettingsData` JSON | `LenientDecodable` (Core `SettingsData`) |
| `com.meimei.player.customize.v2` (+ legacy `customStyles.v1`) | `CustomizeState` JSON (pretty, sorted keys) | Core `CustomizeData`, lenient (unknown elements skipped) |
| `com.meimei.player.themes.v1`, `activeThemeID.v1` | theme library JSON, id | Core `CustomTheme` normalize |
| `com.meimei.player.equalizer.v1`, `equalizer.customProfiles.v1` | EQ state, `[EQProfile]` | Core `EqualizerData` |
| `com.meimei.player.session.v1` | `{trackIDs:[UUID], order:[Int], position:Int, time:Double}` | `PlayerController.Session` |
| `com.meimei.player.shuffle`, `repeatMode`, `volume` | Bool, `RepeatMode` raw string, Float | plain |
| `com.meimei.player.lastSource.v2` | `LibrarySource` JSON | MainWindowView |
| `com.meimei.player.savedColors.v1` | saved colours | CustomColorPicker |
| `com.meimei.player.ignoredDuplicateKeys` | string array | LibraryStore |
| `com.meimei.player.smartPlaylistsSeeded.v1`, `losslessBitDepthRepaired.v1`, `windowGlassMigration.v3`, `liquidGlassMigration.v1`, `neutralBackdropMigration.v2` | Bool one-time flags | keep their meaning: a set flag means "already done" |
| `com.meimei.player.dev.soulseekFirstRunEveryLaunch` | dev flag | drop |

### 5.2 Rules for the new app

1. **Same support folder, same names.** `Platform.paths.appData +
   "/MeimeiPlayer"` (Mac `~/Library/Application Support/MeimeiPlayer`,
   Windows `%APPDATA%\MeimeiPlayer`): `library.json`, `Artwork/`,
   `History/` untouched in name and shape. Override with `--data`.
2. **Settings as one JSON file per key** at
   `MeimeiPlayer/defaults/<exact Mac key>.json` on every OS (the Windows
   port's layout, so a Windows Qt install also carries over). Value = the
   JSON blob the Mac stored as `Data`, or a plain JSON scalar/array.
3. **One-time Mac import** (G34): if `defaults/` is absent and
   `~/Library/Preferences/com.meimei.player.plist` exists, read it (never
   write it) and write the per-key files. The old app keeps its own copy;
   nothing is deleted. Debug domain `MeimeiPlayer` only with an explicit flag.
4. **Decode leniently, exactly as today**: every settings type keeps
   `LenientDecodable` semantics (missing key → default; bad value → drop
   that key only); unknown customize elements and pages are skipped.
5. **Encode Foundation-compatibly**: `Date` as Double since 2001-01-01,
   UUID uppercase, same key names and enum raw values, optionals omitted
   when nil. Writing `\/` vs `/` and number spelling may differ (readers
   don't care); a check decodes Mac-written fixtures and re-encodes, then
   the Mac Core decodes the output (run once on the Mac).
6. **Atomic, coalesced writes** (0.4 s debounce, as `CoalescingFileWriter`).
7. **Artwork names** stay `cover_<24 hex of SHA-256>.jpg`; existing files
   are only read; prune only files the library no longer references (as now).
8. **History is read-only and untouched in Phase 1.** Without the seal
   (ChaCha20-Poly1305, P-256, Keychain/Secure Enclave) the new app neither
   reads nor appends `History/`; play counts, Recently/Most Played and the
   Profile page use fixture listens in screens. Phase 2 adds reading and
   appending in the same format (on the Mac the Secure Enclave key handle
   from the Keychain must be usable by the new app's signing identity).
9. **Tags**: the writer keeps every frame/comment it doesn't edit (G22).

---

## 6. Phase 2 (deferred)

| Item | Today | Plan |
|---|---|---|
| Soulseek client | `SlskClient` 1128 (`NWConnection`/`NWListener`, SOCKS5 RFC 1928/1929, DoT resolvers port 853), `SlskWire` 471 (zlib), `SoulseekStore` 1310 | PolymerNet sockets (+ listener) and a TLS client for DoT; wire + store logic into I2SCore; UI already ported (S) |
| Raven tunnel | `RavenTunnel/` Go wireguard-go + netstack c-archive, 5 exports (`RavenTunnelStart/Stop/LastHandshake/Describe/Free`) | owner decision: Swift WireGuard (Noise IK, X25519, ChaCha20-Poly1305, BLAKE2s) + userspace TCP for SOCKS, or listed as allowed outside code (DESIGN §2) behind a Polymer interface. Can't be `import Polymer`-only otherwise |
| Online metadata | `OnlineMetadata` 372, `MetadataLookup` 168, `LyricsFinder` 233 (iTunes, MusicBrainz, Cover Art Archive, Deezer, LRCLIB, lyrics.ovh) | PolymerNet HTTPClient + TLS; only on user request, as now |
| Listening history seal | `Core/ListenLog` 568, `Models/ListenHistory` 229 | PolymerCrypto (ChaCha20-Poly1305, P-256 ECDSA, SHA-256) + secure storage service (Keychain/Secure Enclave, DPAPI/TPM) |
| Secrets | Keychain `i2s.history`, `i2s.soulseek` | secure storage service in PolymerPlatform |
| Formats not played today | wv, ape, dsf, wma, ogg, opus | decoders being added by other agents; enable in `audioExtensions` once checked |
