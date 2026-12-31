# Handoff

Read `AGENTS.md` first. This file says where work stands and what is next; history is in
`git log`, reasons in `DECISIONS.md`, how things work in `ARCHITECTURE.md`. Keep it under 150 lines.

## State (2026-12-28)

- The engine (`polymer/`) and i2s (`i2s/`) build and run on Windows and macOS from the same source.
  i2s is one target, `I2S`, that imports only `Polymer`. Every phase 1 wave of the port is done;
  of phase 2, lyrics and cover lookups work; album matching and the crypto seal are not started.
- GitHub builds Windows on every push (`windows.yml`): 159 checks pass and i2s builds (2026-12-29). On the owner's PC: 150 polymer checks and 73 i2s self-tests pass, and `polymer probe` (a real,
  never shown window plus a silent audio stream) passes.
- macOS (2026-12-30, Swift 6.4.4, arm64): both packages build, 166 polymer checks, 118 i2s self-tests and `polymer probe` (run it
  before handing over an app: it shows a real cover in Control Center) pass, `i2s/dist/i2s.app` builds. `app.purity --path ../i2s` fails on four known lines.
- The Mac session also changed shared code, not built on Windows yet: input under inert drawings, stack
  spacers, `fixedSize`, the rasteriser, the canvas loops, pointer shapes, drag modifiers, the playback
  engine's threads and crossfade, the headphone crossfeed, `Animation.motionSpeed` and the light and dark helpers of `ThemeColors`.
- The Linux backend compiles; i2s builds and renders headless there (2026-12-28, Swift 6.1.3, with the tools version lowered and
  three actor-isolation lines adapted in a scratch copy only). 82 i2s self-tests pass in debug. No window or audio was tried.
- Built only on Linux (build and check on Windows and macOS): 2026-12-28's overview, settings, About, icon and typeface work; 2026-12-29's music drop, ⌘F, Space, ⌥⌘L and M3U import and export (`DECISIONS.md`).
- iOS (2026-12-28): an iOS backend and i2s phone screens, built and run in the Simulator by GitHub, never on a phone (`IOS.md`).
- 2026-12-30: Find Music (`i2s/Sources/I2S/Soulseek`, `DECISIONS.md`): works against a stand-in server; the real network and the Keychain are untried.
- 2026-12-27: performance pass and file consolidation; 2026-12-28: frames drawn in 32-row float strips, peak memory 235 to 65 MB (`DECISIONS.md`).
- 2026-12-28: themes (layout, type, player, controls) with color flavors, and one Customize panel that
  holds everything about how the app looks, animations included. Every theme and flavor has a light side.
  A crash in the playback engine is fixed. See the last entries of `DECISIONS.md`.

## Layout and commands

- `polymer/` engine, `i2s/` app (`Package.swift` points at `../polymer`), `meimei/` the old app:
  read-only, its own repository, ignored here, the source of truth for i2s behaviour.
- `cd polymer && bash Tools/check.sh [debug|release] [filter]` builds the engine and
  `Examples/MiniApp` and runs the checks. `polymer probe` runs the live window checks (Windows).
- `cd i2s && swift run -c release I2S`: the app. `--music <dir>` chooses the library,
  `--list-screens` lists the headless screens and self-tests, `--self-test <name>` runs one.
  `--data <dir>` keeps all app data in `<dir>`, in windowed runs too. `bash Tools/fresh.sh` opens i2s as a new install
  (`--keep`, then `--again` for the second launch), to see what shows only once.
- `polymer check app.purity --path ../i2s` checks that i2s is pure Polymer.
- One build per package folder at a time (SwiftPM locks its database).
- Commit as `xpgr`, no AI attribution, and push after every batch (`git push origin main`).

## Performance reference

`I2S --self-test perf`, release, Windows, CPU canvas, milliseconds per frame, best of three
interleaved runs, before and after the 2026-12-27 pass. Compare on one machine only.

| Frame | Before | After |
|---|---|---|
| First frame | 129.7 | 116.0 |
| Scroll | 11.1 | 9.1 |
| Click a row | 2.8 | 2.2 |
| Filter typing | 9.2 | 7.5 |
| Filter clear | 29.6 | 19.2 |
| Open albums page | 37.0 | 28.5 |
| Open all music | 33.9 | 22.9 |

Resizing (about 50 ms) is the slowest frame left. The perf limits are never loosened.

The same test on the owner's Mac (12 cores), 2026-12-28, best of three; not comparable with Windows.

| Frame | Before | After |
|---|---|---|
| First frame | 64.4 | 64.4 |
| Scroll | 4.1 | 4.0 |
| Click a row | 1.5 | 1.5 |
| Filter typing | 3.8 | 3.8 |
| Filter clear | 9.7 | 9.6 |
| Open albums page | 15.7 | 15.5 |
| Open all music | 11.8 | 11.6 |
| Resize by 1 px | 22.0 | 21.1 |

`I2S_PERF_LOOK=<1-5>` measures another theme. Scroll / resize there: Gallery 3.9 / 23.4, Tonal 5.4 / 14.9,
Editorial 2.9 / 10.1, Terminal 5.7 / 13.6, Atelier 4.8 / 13.1.

## Needs a person (cannot be proven headless)

- Windows: the look and feel in a visible window, audible output, file dialogs, media keys, the
  tray, notifications, moving between monitors of different scale.
- Mac: media keys, Control Center, menu bar, Dock, notifications, `pmset` while playing, Finder
  drop, unplugging headphones; several windows (equalizer, mini player, `WindowDragArea`,
  minimise, zoom, full screen, frames restored, rounded corners, the blur behind); Find Music on the real network; the partial present path of the Mac view; resizing and
  moving panes by hand (locks, shapes, the pointer's shape).

## Known gaps on Windows

- The pointer keeps its arrow: `Win32Window` stores the shape a view asks for but never sets it.
- No `FileWatcher`: the library does not update by itself; restart or choose the folder again.
- `WindowsWorkspace` (Show in Explorer, open with the default app) is written but never compiled (2026-12-29).
- Now playing appears only in the tray tooltip, not in the Windows media overlay (SMTC).
- Main-actor tasks pause during a live resize and while the tray menu is open; playback goes on.
- Windows present through GDI; the D3D12 swap chain exists but was never shown to work live.

## Mac side

The 2026-12-28 session built and checked everything (State above). For the next one:

1. Build both packages, run every check and self-test, and render the screens again
   (`--list-screens`, `--screen <name> --headless-render <png>`).
2. If only `Examples/MiniApp` fails to link in `Tools/check.sh`, its object file is stale: touch
   `Examples/MiniApp/Sources/MiniApp/MiniApp.swift` and run it again.
3. If `swift` asks for the Xcode license, use the Command Line Tools for that shell:
   `export DEVELOPER_DIR=/Library/Developer/CommandLineTools`.
4. `cd i2s && bash Tools/build_app.sh release` makes `i2s/dist/i2s.app`. The owner opens it and goes
   through the Mac list under "Needs a person" (not done yet); agents stay headless.
5. Refresh the CoreText reference images only if a case is added
   (`Tools/Reference/coretext_reference.swift`).

## Open questions and debts

- Satoshi: run `i2s/Tools/fetch_satoshi.sh` once on every machine. The script was not run against the real download yet.
- Look: gradients under glass are dimmed in the sidebar and panels; icon and button tint; table
  column insets and the # column about 5 pt off `main-default`; pill hover fades; the cover
  backdrop crossfade. A screen-by-screen pixel comparison with `meimei`'s references is not done.
- Text: wrapped `text.coretext` cases are judged against single-line ones (owner to decide); CFF2
  variable charstrings, bitmap emoji and COLR v1 are missing; no default font is bundled.
- Shortcut labels on Windows and Linux now name Ctrl, Alt and Shift; the owner has not confirmed this yet.
- `app.purity` fails on three `import Synchronization` lines in i2s and on one more: `i2s/Package.swift` sets the 8 MB Windows stack with `.when(platforms:)`. A CRLF bug in the check used to hide it. Either the rule allows linker settings or the stack size moves into the engine; not decided.

## Invariants

- Shared modules use the standard library only; `#if os` only in backends; apps are 100% Polymer.
- Real-time audio never allocates, locks or does I/O. Damage redraws are bit-identical to full ones.
- Views take whites and blacks from `skin.lift`, `sink`, `shade`, `veil`, never fixed ones, so light themes hold.
- Every icon pack draws every role from its own family (`icons-packs`).
- `PolymerToggle` is always a rounded pill (owner).
- Never loosen a check to make it pass. If a tool or safety check refuses a step, stop and report.

## Next

0. Bit-perfect playback shares the device on the Mac (`DECISIONS.md`, 2026-12-31): play 16/44.1 and 24/96 to a DAC beside another app. WASAPI is still unbuilt.
0. Also unbuilt: Windows frame pacing, scroll blits, clipped drawing, spring speed and glass noise (`DECISIONS.md`, "Frame pacing on Windows" and the entry after it).
   Herald, Blackout and Ledger and their options (ink covers, Up next start times, dot-matrix times, flip digits, the
   format line, the waveform seek bar, the idle fade) were written without a compiler and pushed on the owner's word: run
   `swift build` and the checks first, then look at `main-preset-6` to `-8` (`DECISIONS.md`, 2026-12-28).
1. The owner's Mac list under "Needs a person".
2. The Windows gaps: `FileWatcher` and `Workspace` first (the library should update by itself), then
   the media overlay (SMTC) and work that pauses during a live resize.
3. Resize speed: what is left is full-window pixel work on one core; drawing rows on several needs a
   thread interface in the platform layer. Rounded themes are measured and fixed (`DECISIONS.md`).
4. The comparison with `meimei`: 20 of the 49 screens with a reference were looked at side by side. Left:
   the other 29, and the places where `meimei` uses `fixedSize` and the port does not yet.
5. Decide the `app.purity` question above.
6. Phase 2 when the owner asks (`I2S_PORT.md` §6).

## Map of the docs

`IOS.md` the iPhone app, its builds and TestFlight · `DESIGN.md` signed-off design · `ARCHITECTURE.md` how each module works · `DECISIONS.md` decisions
with reasons · `DIFFERENCES.md` differences from SwiftUI · `APP_GUIDE.md` writing an app ·
`I2S_PORT.md` the port: owner's rules, inventory, plan.
