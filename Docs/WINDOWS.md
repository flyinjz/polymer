# i2s on Windows: first build

Nothing below has been compiled on Windows yet. `~/polymer` and `~/i2s` must sit side by side (the manifest uses `../polymer`). Git Bash, from each repository root:

1. `cd polymer && git pull && bash Tools/check.sh release` (builds Polymer, MiniApp, runs every check).
2. `swift run -c release polymer preview design`: a live window. Hover, click, resize, scroll.
3. `cd ../i2s && swift build -c release`
4. `swift run -c release I2S --list-screens`, then every self-test it lists:
   `for t in music-scan music-tags music-sort music-persist music-rescan music-decode music-broken fixtures perf player modes app-library app-play app-browse; do swift run -c release I2S --self-test $t || echo "FAIL $t"; done`
5. `swift run -c release polymer check app.purity --path ../i2s` (run inside `polymer`).
6. `swift run -c release I2S --music "C:/Users/<you>/Music"`: play a track, watch the time advance, pause, seek, resize, choose another folder (Library panel). Also try it from another folder (fonts are found through `Platform.resource(named:)`, any cwd) and with a `--music` folder that does not exist (expect an empty library, no crash).

## Written blind (UNVERIFIED) and the likely fixes

- `polymer/Sources/PolymerPlatformWindows/Win32Window.swift`, per-batch render: `PeekMessageW`/`PM_REMOVE`, `MsgWaitForMultipleObjectsEx` (literals for INFINITE, QS_ALLINPUT, MWMO_INPUTAVAILABLE), `InvalidateRect(hwnd, &rc, false)`. The main queue is pumped through libdispatch's `_dispatch_get_main_queue_handle_4CF` / `_dispatch_main_queue_callback_4CF` (`@_silgen_name`, `import Dispatch`). Unresolved symbol: check `dumpbin /exports dispatch.dll`; if absent, fall back to `import Foundation` and `RunLoop.main.run(mode:before:)` between message drains.
- `WindowsFiles.swift` (new): `GetFileInformationByHandle`, `MoveFileExW`, `CopyFileW`, `FlushFileBuffers`, `FILE_APPEND_DATA`, `FILE_FLAG_BACKUP_SEMANTICS`, positional `ReadFile` with OVERLAPPED offset written at byte 16/20, `CreateProcessW`, `GetSystemTimePreciseAsFileTime`, `SystemTimeToTzSpecificLocalTime`, `GetModuleFileNameW`. Likely fixes: wrap macros in `DWORD(...)`, `Bool` vs `WindowsBool` returns, `INVALID_FILE_ATTRIBUTES` type.
- `WindowsServices.swift`: known folders (`Platform.paths.music`/`appData`, fallbacks under `C:/Users/Default`), folder dialog (returns nil on failure: nothing happens). `WASAPIOutput.swift`: the player prints `i2s: no audio output: ...` and keeps running if a stream cannot open.
- `polymer/Package.swift` links `uuid` for the GUIDs; drop it if the linker complains of duplicates.

## Known gaps (no crash, less function)

- No `FileWatcher` on Windows: the library does not update by itself; restart or choose the folder again.
- No `Workspace` (reveal/open in Explorer) and no SMTC now-playing.
- Main-actor tasks pause during live resize and the tray menu (modal loops); playback continues.
- `--data` only applies to headless runs (as on the Mac); a windowed run uses `%APPDATA%/i2s-polymer`.

## Report back

The first compiler errors per file (verbatim, 3 lines each), failing checks/self-tests by name, whether hover stays smooth, the time label advances during playback, audio plays (shared mode), the folder dialog opens, and any crash with its last stderr lines.
