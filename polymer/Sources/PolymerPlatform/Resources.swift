// App resources (fonts, icons, data files shipped with the app): where they
// are at run time, and how `polymer bundle` lays out a runnable app. Both are
// shared logic over `FileSystem`; backends only report the executable path
// and the current folder.
import PolymerBase

/// The OS the backends were built for (`Platform.operatingSystem`). Shared
/// code uses it only where output differs by OS on purpose (bundle layout).
public enum OperatingSystem: String, Equatable, Hashable, Sendable {
    case macOS, windows, linux
    /// iPhone and iPad (`PolymerPlatformIOS`).
    case iOS
    /// No backend installed (checks before install, tools that never install one).
    case headless
}

public enum ResourceLocator {
    /// Where an app's resources are:
    /// 1. inside a macOS app bundle (`X.app/Contents/MacOS/x`): `X.app/Contents/Resources`;
    /// 2. run from SwiftPM: the `Resources` folder beside the `Package.swift`
    ///    found in a parent of the executable's folder, else of `currentDirectory`;
    /// 3. otherwise the executable's folder (Windows and Linux app folders).
    public static func resolve(executablePath: String, currentDirectory: String, files: any FileSystem) -> String {
        let exeDir = Path.parent(executablePath)
        if exeDir.hasSuffix(".app/Contents/MacOS") {
            return Path.join(Path.parent(exeDir), "Resources")
        }
        for start in [exeDir, currentDirectory] {
            var dir = start
            while !dir.isEmpty {
                if files.exists(Path.join(dir, "Package.swift")) {
                    let res = Path.join(dir, "Resources")
                    if files.exists(res) { return res }
                }
                let up = Path.parent(dir)
                if up == dir { break }
                dir = up
            }
        }
        return exeDir
    }
}

/// Lays out a runnable app from a built executable: a macOS `.app` or, on
/// Windows and Linux, a folder with the executable and the resources beside
/// it. `polymer bundle` builds the product, calls `assemble`, then signs.
public struct AppBundleLayout: Sendable {
    public var name: String
    public var identifier: String
    public var version: String
    /// The built executable.
    public var executablePath: String
    /// The package's `Resources` folder, copied as the app's resources (may be missing).
    public var resourcesPath: String
    /// Info.plist text with `$(NAME)`, `$(IDENTIFIER)`, `$(VERSION)`, `$(EXECUTABLE)`, `$(ICON)` in it.
    public var infoPlistTemplate: String
    /// An `.icns` file for the macOS bundle, if any.
    public var iconPath: String?

    public init(name: String, identifier: String, version: String, executablePath: String, resourcesPath: String,
                infoPlistTemplate: String = AppBundleLayout.defaultInfoPlist, iconPath: String? = nil) {
        self.name = name
        self.identifier = identifier
        self.version = version
        self.executablePath = executablePath
        self.resourcesPath = resourcesPath
        self.infoPlistTemplate = infoPlistTemplate
        self.iconPath = iconPath
    }

    /// The Info.plist used when the package has no `Bundle/Info.plist`.
    public static let defaultInfoPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \t<key>CFBundleName</key><string>$(NAME)</string>
        \t<key>CFBundleDisplayName</key><string>$(NAME)</string>
        \t<key>CFBundleIdentifier</key><string>$(IDENTIFIER)</string>
        \t<key>CFBundleExecutable</key><string>$(EXECUTABLE)</string>
        \t<key>CFBundleIconFile</key><string>$(ICON)</string>
        \t<key>CFBundlePackageType</key><string>APPL</string>
        \t<key>CFBundleShortVersionString</key><string>$(VERSION)</string>
        \t<key>CFBundleVersion</key><string>$(VERSION)</string>
        \t<key>LSMinimumSystemVersion</key><string>15.0</string>
        \t<key>NSHighResolutionCapable</key><true/>
        \t<key>NSPrincipalClass</key><string>NSApplication</string>
        </dict>
        </plist>

        """

    /// Where the bundle goes for `out`: macOS `out` if it ends in `.app`, else
    /// `out/<name>.app`; other OSes `out` itself.
    public func bundlePath(_ out: String, for os: OperatingSystem) -> String {
        guard os == .macOS else { return out }
        return out.hasSuffix(".app") ? out : Path.join(out, name + ".app")
    }

    /// Writes the bundle; returns its path. An existing bundle there is
    /// replaced; any other existing file or folder is left alone and reported.
    @discardableResult
    public func assemble(into out: String, for os: OperatingSystem, files: any FileSystem) throws(FileError) -> String {
        let root = bundlePath(out, for: os)
        let exeName = Path.fileName(executablePath)
        let marker = os == .macOS ? Path.join(root, "Contents/Info.plist") : Path.join(root, exeName)
        if files.exists(root) {
            if files.exists(marker) {
                try files.remove(root)
            } else if os == .macOS || !((try? files.list(root))?.isEmpty ?? false) {
                throw FileError(path: root, message: "already exists and is not a bundle made by `polymer bundle`: choose another output or delete it")
            }
        }
        let binDir = os == .macOS ? Path.join(root, "Contents/MacOS") : root
        let resDir = os == .macOS ? Path.join(root, "Contents/Resources") : root
        try files.createDirectory(binDir)
        try files.createDirectory(resDir)
        try files.copy(executablePath, to: Path.join(binDir, exeName))
        if files.exists(resourcesPath) {
            let prefix = resourcesPath.count + 1
            for entry in try files.walk(resourcesPath) {
                let target = Path.join(resDir, String(entry.path.dropFirst(prefix)))
                if entry.info.isDirectory { try files.createDirectory(target) } else { try files.copy(entry.path, to: target) }
            }
        }
        if os == .macOS {
            var icon = ""
            if let iconPath, files.exists(iconPath) {
                icon = Path.fileName(iconPath)
                try files.copy(iconPath, to: Path.join(resDir, icon))
            }
            var plist = infoPlistTemplate
            for (key, value) in [("NAME", name), ("IDENTIFIER", identifier), ("VERSION", version),
                                 ("EXECUTABLE", exeName), ("ICON", icon)] {
                plist = plist.replacing("$(\(key))", with: Self.xmlEscaped(value))
            }
            try files.write(plist, to: Path.join(root, "Contents/Info.plist"))
            try files.write("APPL????", to: Path.join(root, "Contents/PkgInfo"))
        }
        return root
    }

    static func xmlEscaped(_ s: String) -> String {
        s.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
    }
}
