# Handoff

Where work stands. Every session updates this before it ends. Keep it under
150 lines (`Tools/check.sh` warns past that): finished work moves to
`Docs/ARCHITECTURE.md` (how it works) and `Docs/DECISIONS.md` (why).

## Docs map (read only what the task needs)

| File | Read when |
|---|---|
| `AGENTS.md` | Always (loaded automatically). |
| this file | Start of every session. |
| `Docs/ARCHITECTURE.md` | Before changing a module: read that module's section only. |
| `Docs/DESIGN.md` | Making an API, look or module-boundary decision. |
| `Docs/DIFFERENCES.md` | Adding or renaming public API (SwiftUI parity). |
| `Docs/DECISIONS.md` | A choice may already have been made; append new ones. |

## State (2026-11-14, Windows session 4)

- Sessions 1 to 4 are committed and pushed (`origin/main` f72a2b4).
- Builds with `swift build` (debug and release) on Windows; `polymer check`
  passes (27 checks: base, text, render, ui).
- Modules with code: `PolymerBase`, `PolymerPlatform` (files and process
  only; Mac backend never compiled), `PolymerText`, `PolymerRender` (CPU),
  `PolymerUI`, `polymer` command. Inventory: ARCHITECTURE "What exists".
- Nothing opens a window yet: all output is headless (PNG, element tree).
- Signing needs the owner's passphrase cached on the PC; test without a
  prompt: `echo x | gpg --pinentry-mode error --clearsign -u 8FDBF5E546CF3D68`.
  If it fails, ask the owner to run (PowerShell)
  `"x" | & "C:\Program Files\GnuPG\bin\gpg.exe" --clearsign -u 8FDBF5E546CF3D68 | Out-Null`.

## In progress

Nothing.

## Next (dependency order, not a schedule)

1. **Window (Win32):** window, present the CPU canvas (damage only), mouse
   and keyboard into `ViewTree`, DPI, refresh pacing, DWM glass. `ViewTree.onInvalidate`
   is where a window asks for a frame. First point where anything is on
   screen.
2. **Images:** an image view (PNG decode exists; JPEG decoder for album art).
3. **Text field:** caret, selection, undo, clipboard; IME later.
4. **PolymerUI:** scroll bars and scroll physics, element names (stable
   paths for Customize and driving input), focus ring, animation.
5. **PolymerRender:** blur, scrolling by moving pixels; then `PolymerGPU`
   (D3D12 here).
6. **PolymerText:** GDEF mark skipping, CFF2 and variable fonts, colour
   emoji, UAX #14 line breaking, font fallback, HarfBuzz behind our
   interface for complex scripts; quantised subpixel positions if the glyph
   cache needs a higher hit rate.
7. **PolymerDesign:** tokens, components, Customize, right-click menus.
8. **PolymerApp**, then the i2s Albums page, then `PolymerAudio`.

## Windows side (where all sessions run)

- Toolchain: Swift 6.4.2 with VS Build Tools at `%LOCALAPPDATA%\Programs\Swift`.
  Known to work: debug and release, `InlineArray`, `ContinuousClock`, SIMD,
  WinSDK, `@Observable`, Synchronization, `Mirror`. `_wfopen` is deprecated
  (we use `CreateFileW`).
- Unfiltered run: `swift build -c release` then
  `.build/out/Products/Release-windows-x86_64/polymer.exe check`.
- SwiftPM can't make the `.build/debug` symlinks (no symlink privilege);
  products are at `.build/out/Products/{Debug,Release}-windows-x86_64/polymer.exe`.
  The WinSDK `wchar_t` warning is harmless. No Python on this PC: script in
  the shell or Swift.
- Build and check, quietly (errors, failures and the summary only):
  `bash Tools/check.sh [debug|release] [filter]`. Use a filter (`ui`,
  `text.cache`) while working; the full run before each commit. Text check
  about 2 s in release; all checks about 23 s in debug.

## Mac side (for a later Mac session)

- Compile `PolymerPlatformMac` (written blind) and run `polymer check`.
- `PolymerPlatformMac`, `PolymerGPUMetal`, CoreAudio output.
- Check that headless images match the Windows ones exactly.
- Add reference cases with mid-grey and coloured text, with `liga`/`calt`
  off, and with wrapped text, to `Tools/Reference/coretext_reference.swift`,
  then regenerate `Tests/Reference/Text`.

## For the owner's review (design-visible, not blocking)

- `Divider` is 1 point thick, white at 14% until tokens exist. On 2x
  screens that is 2 physical pixels; should "1px lines" mean 1 physical pixel?
- Text frames are rounded up to whole pixels and baselines snapped to the
  pixel grid vertically (glyph positions stay fractional horizontally).
- `Button` has no look of its own yet; the house style belongs to PolymerDesign.
- No visible focus ring yet. Buttons take focus from Tab but not from a
  click (macOS behaviour). The ring's look is a PolymerDesign decision.
- Element names: input is driven by visible text (`--click "Add"`). Stable
  names for Customize are not designed yet (PolymerDesign decision).
- macOS floor is 15 (Synchronization's `Mutex`/`Atomic`). If i2s must run on
  older macOS, the lock moves behind the platform layer.
- Sample screens: `polymer render albums out.png --scale 2`,
  `polymer render counter out.png --scale 2 --click Add --click Step`,
  `polymer render list out.png --scale 2 --scroll 290 --click "Track 12"`.
