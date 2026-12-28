# Handoff

Read `AGENTS.md` first. This file says where work stands and what is next; history is in
`git log`, reasons in `DECISIONS.md`, how things work in `ARCHITECTURE.md`. Keep it under 150 lines.

## State (2026-12-28)

- The engine (`polymer/`) and i2s (`i2s/`) build and run on Windows and macOS from the same source.
  i2s is one target, `I2S`, that imports only `Polymer`. Every phase 1 wave of the port is done;
  phase 2 (networking, Soulseek, online metadata, the crypto seal) has not started.
- Windows: 150 polymer checks and 73 i2s self-tests pass, and `polymer probe` (a real,
  never shown window plus a silent audio stream) passes.
- Not compiled since the changes of 2026-12-16 and later: the Mac backends. Never compiled: the Linux
  backend (`PolymerPlatformLinux/Linux.swift`).
- 2026-12-27: large performance pass and file consolidation; see `DECISIONS.md`.
- 2026-12-28: five new looks, a tabbed Customize panel, softer Settings; see `DECISIONS.md`. The
  gallery is i2s (the default), Tonal, Plain Text, Pebble, Noir and Bordeaux; the earlier looks are gone.

## Layout and commands

- `polymer/` engine, `i2s/` app (`Package.swift` points at `../polymer`), `meimei/` the old app:
  read-only, its own repository, ignored here, the source of truth for i2s behaviour.
- `cd polymer && bash Tools/check.sh [debug|release] [filter]` builds the engine and
  `Examples/MiniApp` and runs the checks. `polymer probe` runs the live window checks (Windows).
- `cd i2s && swift run -c release I2S`: the app. `--music <dir>` chooses the library,
  `--list-screens` lists the headless screens and self-tests, `--self-test <name>` runs one.
  `--data <dir>` only applies to headless runs; a windowed run uses the real app data folder.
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

## Needs a person (cannot be proven headless)

- Windows: the look and feel in a visible window, audible output, file dialogs, media keys, the
  tray, notifications, moving between monitors of different scale.
- Mac: media keys, Control Center, menu bar, Dock, notifications, `pmset` while playing, Finder
  drop, unplugging headphones; several windows (equalizer, mini player, `WindowDragArea`,
  minimise, zoom, full screen, frames restored); the partial present path of the Mac view.

## Known gaps on Windows

- No `FileWatcher`: the library does not update by itself; restart or choose the folder again.
- No `Workspace`: reveal and open in Explorer do nothing.
- Now playing appears only in the tray tooltip, not in the Windows media overlay (SMTC).
- Main-actor tasks pause during a live resize and while the tray menu is open; playback goes on.
- Windows present through GDI; the D3D12 swap chain exists but was never shown to work live.

## Mac side

For the next Mac session, in order. A real Mac is needed only for this; other work stays on Windows.

1. `git pull --ff-only` on `main`, then build both packages and run every check
   and self-test. `MacWindow`, the shared performance work and the merged files have not been
   compiled there since 2026-12-16. The `render.image` hashes were pinned on Windows x86_64: if only
   a hash differs there, look for a last-bit rounding difference before suspecting the decoder.
   `PolymerPlatformLinux/Linux.swift` (four files merged) has only been parsed, not compiled.
   `Tools/check.sh` expects `.build/release/polymer` on the Mac; newer toolchains may put it elsewhere
   (`swift build -c release --show-bin-path`).
2. Render the screens (`--list-screens`, `--screen <name> --headless-render <png>`), above all
   `main-preset-0` to `5` and `look-1` to `5`, which no Mac has drawn yet.
3. `cd i2s && bash Tools/build_app.sh release` makes `i2s/dist/i2s.app`. The owner opens it and goes
   through the Mac list under "Needs a person"; agents stay headless.
4. Record `I2S --self-test perf` on the Mac as its own table; do not compare it with Windows.
5. Refresh the CoreText reference images only if a case is added
   (`Tools/Reference/coretext_reference.swift`).

## Open questions and debts

- Look: gradients under glass are dimmed in the sidebar and panels; icon and button tint; table
  column insets and the # column about 5 pt off `main-default`; pill hover fades; the cover
  backdrop crossfade. A screen-by-screen pixel comparison with `meimei`'s references is not done.
- Text: wrapped `text.coretext` cases are judged against single-line ones (owner to decide); CFF2
  variable charstrings, bitmap emoji and COLR v1 are missing; no default font is bundled.
- Shortcut labels on Windows and Linux now name Ctrl, Alt and Shift; the owner has not confirmed this yet.
- All looks are dark; a light look needs its own pass over views that assume light text on dark.
- `app.purity` fails on one line: `i2s/Package.swift` sets the 8 MB Windows stack with `.when(platforms:)`. A CRLF bug in the check used to hide it. Either the rule allows linker settings or the stack size moves into the engine; not decided.

## Invariants

- Shared modules use the standard library only; `#if os` only in backends; apps are 100% Polymer.
- Real-time audio never allocates, locks or does I/O. Damage redraws are bit-identical to full ones.
- `PolymerToggle` is always a rounded pill (owner).
- Never loosen a check to make it pass. If a tool or safety check refuses a step, stop and report.

## Next

1. The Mac session above.
2. The Windows gaps: `FileWatcher` and `Workspace` first (the library should update by itself), then
   the media overlay (SMTC) and work that pauses during a live resize.
3. Resize speed, the slowest frame left, and the cost of the rounded looks (Tonal, Pebble), which has
   not been measured.
4. A light look, after a pass over the views that assume light text on dark.
5. The screen-by-screen comparison with `meimei`, then the other look items above.
6. Decide the `app.purity` question above.
7. Phase 2 when the owner asks (`I2S_PORT.md` §6).

## Map of the docs

`DESIGN.md` signed-off design · `ARCHITECTURE.md` how each module works · `DECISIONS.md` decisions
with reasons · `DIFFERENCES.md` differences from SwiftUI · `APP_GUIDE.md` writing an app ·
`I2S_PORT.md` the port: owner's rules, inventory, plan.
