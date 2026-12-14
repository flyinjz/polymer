// Linux OS services. Folders follow the XDG base directory and user-dirs
// specs; dialogs, media keys, menus, notifications and sleep inhibition stay
// headless (they need D-Bus portals and a display server, which the Linux
// backend does not drive yet).
#if os(Linux)
import Glibc
import PolymerPlatform

public enum LinuxAppPaths {
    /// `$XDG_DATA_HOME`, `$XDG_CACHE_HOME`, the XDG music and documents
    /// folders from `~/.config/user-dirs.dirs`, and `$TMPDIR`, with the spec's defaults.
    public static func current(files: any FileSystem = LinuxFileSystem()) -> AppPaths {
        func env(_ name: String) -> String? {
            guard let v = getenv(name) else { return nil }
            let s = String(cString: v)
            return s.isEmpty ? nil : s
        }
        let home = env("HOME") ?? "/"
        let config = env("XDG_CONFIG_HOME") ?? Path.join(home, ".config")
        let userDirs = (try? files.readText(Path.join(config, "user-dirs.dirs"))) ?? ""
        return AppPaths(
            appData: env("XDG_DATA_HOME") ?? Path.join(home, ".local/share"),
            cache: env("XDG_CACHE_HOME") ?? Path.join(home, ".cache"),
            music: userDir("XDG_MUSIC_DIR", in: userDirs, home: home) ?? Path.join(home, "Music"),
            documents: userDir("XDG_DOCUMENTS_DIR", in: userDirs, home: home) ?? Path.join(home, "Documents"),
            temp: env("TMPDIR") ?? "/tmp",
            fallbackFontPaths: [
                "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
                "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
                "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
            ].filter { files.exists($0) }
        )
    }

    /// Reads `NAME="$HOME/Music"` lines (the only form the spec allows).
    static func userDir(_ name: String, in text: String, home: String) -> String? {
        for line in text.split(separator: "\n") where line.hasPrefix(name + "=") {
            var value = line.dropFirst(name.count + 1)
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 { value = value.dropFirst().dropLast() }
            var s = String(value)
            if s.hasPrefix("$HOME") { s = home + s.dropFirst(5) }
            while s.count > 1, s.hasSuffix("/") { s.removeLast() }
            return s.isEmpty ? nil : s
        }
        return nil
    }
}
#endif
