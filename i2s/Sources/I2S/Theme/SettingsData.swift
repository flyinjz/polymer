import Polymer

// Ported 1:1 from meimei Core/SettingsData.swift, with the option types it stores (meimei
// Core/Options.swift, LibraryRow.swift, MetadataTools.swift) and `LenientDecodable`
// (Core/Persistence.swift) on Polymer's JSON. `Double` is `Double`.

// MARK: - Enumerated customization options

/// Row height, bar heights, and type size app-wide.
enum LayoutDensity: String, CaseIterable, Codable, Identifiable, Sendable {
    case compact, comfortable, spacious
    var id: String { rawValue }
    var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    var rowHeight: Double {
        switch self {
        case .compact: return 18
        case .comfortable: return 21
        case .spacious: return 26
        }
    }
    var rowFontSize: Double {
        switch self {
        case .compact: return 10.5
        case .comfortable: return 11.5
        case .spacious: return 13
        }
    }
}

/// Optional library table columns. Title is always shown.
enum TrackColumnKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case track, artist, album, year, time, genre, plays, format, quality
    var id: String { rawValue }

    var label: String {
        switch self {
        case .track: return "Track #"
        case .artist: return "Artist"
        case .album: return "Album"
        case .year: return "Year"
        case .time: return "Time"
        case .genre: return "Genre"
        case .plays: return "Plays"
        case .format: return "Format"
        case .quality: return "Quality"
        }
    }

    static let defaults: [TrackColumnKind] = [.track, .artist, .album, .time, .genre, .format]
}

enum SliderStyleOption: String, Codable, CaseIterable, Identifiable, Sendable {
    /// `waveform`: the track's loudness as thin bars, the played part in full ink (seek bar only; the volume is a line).
    case line, knob, waveform
    var id: String { rawValue }

    /// Styles from older builds (e.g. "diamond") read as `.line`.
    init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .line
    }
    var label: String {
        switch self {
        case .line: return "Line"
        case .knob: return "Knob"
        case .waveform: return "Wave"
        }
    }
}

/// How buttons are drawn, app-wide.
/// The close / minimize / full-screen buttons in i2s's own window frame.
enum WindowControlStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case outline, filled, bare
    var id: String { rawValue }
    var label: String {
        switch self {
        case .outline: return "Outline"
        case .filled: return "Filled"
        case .bare: return "Icon only"
        }
    }
}

enum WindowControlShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case square, rounded, circle
    var id: String { rawValue }
    var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// What color the window buttons are at rest.
enum WindowControlColoring: String, Codable, CaseIterable, Identifiable, Sendable {
    case theme, accent, custom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .theme: return "Theme"
        case .accent: return "Accent"
        case .custom: return "Per button"
        }
    }
}

/// What a window button turns under the pointer.
enum WindowControlHover: String, Codable, CaseIterable, Identifiable, Sendable {
    case accent, own, brighten
    var id: String { rawValue }
    var label: String {
        switch self {
        case .accent: return "Accent"
        case .own: return "Its colour"
        case .brighten: return "Brighten"
        }
    }
}

enum WindowControlGlyphs: String, Codable, CaseIterable, Identifiable, Sendable {
    case hover, always, never
    var id: String { rawValue }
    var label: String {
        switch self {
        case .hover: return "On hover"
        case .always: return "Always"
        case .never: return "Never"
        }
    }
}

enum ButtonFill: String, Codable, CaseIterable, Identifiable, Sendable {
    case solid, outline, text
    var id: String { rawValue }
    var label: String {
        switch self {
        case .solid: return "Solid"
        case .outline: return "Outline"
        case .text: return "Text only"
        }
    }
}

/// What a labeled button shows.
enum ButtonContent: String, Codable, CaseIterable, Identifiable, Sendable {
    case iconAndText, text, icon
    var id: String { rawValue }
    var label: String {
        switch self {
        case .iconAndText: return "Icon + text"
        case .text: return "Text"
        case .icon: return "Icon"
        }
    }
}

enum ButtonSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact, regular, large
    var id: String { rawValue }
    var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// Added to the base height; the font steps with it.
    var delta: Double {
        switch self {
        case .compact: return -3
        case .regular: return 0
        case .large: return 5
        }
    }
}

/// Where the player bar sits.
enum PlayerBarPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case top, bottom
    var id: String { rawValue }
    var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// How the player bar is laid out: controls left and the song in the middle; one slim line; or
/// the song left with the controls centred over a long seek bar.
enum PlayerBarStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case comfy, compact, centred
    var id: String { rawValue }
    var label: String {
        switch self {
        case .comfy: "Classic"
        case .compact: "Slim"
        case .centred: "Center"
        }
    }

    var height: Double {
        switch self {
        case .comfy: 58
        case .compact: 44
        case .centred: 84
        }
    }
}

/// How the chosen row of a list shows: filled in the accent, a bar at its edge, or its words in
/// the accent.
enum SelectionStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case fill, bar, text
    var id: String { rawValue }
    var label: String {
        switch self {
        case .fill: "Filled"
        case .bar: "Bar"
        case .text: "Accent text"
        }
    }
}

// MARK: - Persisted settings

extension AppSettingsData {
    /// Stored settings. The "System frame" switch is gone; whoever had it on wanted rounded windows.
    static func read(_ bytes: [UInt8]) -> AppSettingsData {
        var d = decodeLeniently(from: bytes)
        if let o = (try? JSON.parse(bytes))?.object, o["systemWindowFrame"] == .bool(true), o["windowRadius"] == nil {
            d.windowCornersFollowTheme = false
        }
        return d
    }

    /// The windows' corners in a look whose panes have `radius`.
    func windowCorners(_ radius: Double) -> WindowCornerStyle {
        let r = windowCornersFollowTheme ? following(radius) : windowRadius
        return r > 0 ? .rounded(r) : .square
    }

    /// Corners that run alongside panes of `radius`, the gap apart.
    func following(_ radius: Double) -> Double { radius > 0 ? radius + Corners.inset : 0 }
}

/// Every user preference, stored as one blob. Defaults reproduce the stock
/// look; keys missing from an older payload fall back to them.
struct AppSettingsData: LenientDecodable, Equatable, Sendable {
    // Panels
    var showSidebar = true
    var showAlbumGrid = true
    var showStatusBar = true
    /// Every window's corners follow the theme's (just outside its panes'); off, `windowRadius`.
    var windowCornersFollowTheme = true
    /// The windows' own corner radius, in points.
    var windowRadius: Double = 10

    // Metadata
    /// Covers and lyrics may be looked up online when asked for; off hides those commands.
    var onlineLookups = true
    /// Edits go into the audio files' tags, not just the library.
    var writeTagsToFiles = true
    var cleanupRules = CleanupRules()
    // Lyrics
    /// Take only timed lyrics; plain text counts as not found.
    var lyricsSyncedOnly = false

    // Icons
    var iconPack: IconPack = .carbon
    /// Drawn size within each icon's box (0.8…1.25).
    var iconScale: Double = 1
    /// Icon role → a glyph chosen by hand.
    var iconOverrides: [String: UInt32] = [:]

    // Buttons
    var buttonFill: ButtonFill = .solid
    var buttonContent: ButtonContent = .iconAndText
    var buttonSize: ButtonSize = .regular
    /// Primary actions (Play, Save) in the accent; otherwise like the rest.
    var buttonAccentPrimary = true

    // Window controls (own frame only)
    var windowControlStyle: WindowControlStyle = .outline
    var windowControlGlyphs: WindowControlGlyphs = .hover
    /// Tint the controls with the accent at rest, not only on hover.
    var windowControlAccent = false
    var windowControlShape: WindowControlShape = .square
    /// Box size, in points.
    var windowControlSide: Double = 13
    var windowControlSpacing: Double = 6
    /// The icon's size within its box.
    var windowControlIconScale: Double = 0.62
    var windowControlBorder: Double = 1
    var windowControlColoring: WindowControlColoring = .theme
    /// Per button ("close", "minimize", "zoom") when coloring is Custom.
    var windowControlColors: [String: UInt32] = [:]
    var windowControlHover: WindowControlHover = .accent
    /// How strong the icons are before you point at them.
    var windowControlRestOpacity: Double = 0.6
    /// Close at the far end instead of first.
    var windowControlCloseLast = false
    var showSpectrum = false

    // Layout
    var density: LayoutDensity = .comfortable

    // Headings and lists
    var headingSize: Double = 22
    var headingWeight: TextWeight = .bold
    var selectionStyle: SelectionStyle = .fill

    // Library table
    var groupBy: TableGroupMode = .none
    var visibleColumns: [TrackColumnKind] = TrackColumnKind.defaults
    var tableShowGridLines = false
    var tableAlternatingRows = true
    var showHiResBadge = true

    // Album grid
    var albumGridTileSize: Double = 140
    /// The Artists page lists everyone as covers alone, without their songs.
    var artistCovers = false

    // Library header
    var showSearchField = true
    var searchFieldWidth: Double = 200

    // Now playing rail
    var showFormatStrip = true
    var showNowPlayingSubtitle = true

    // Status bar
    var statusBarShowSelectionCount = true
    var statusBarShowScanProgress = true

    // Spectrum analyzer
    var spectrumBarSpacing: Double = 2
    var spectrumWidth: Double = 90
    var spectrumBandCount: Int = 24
    var spectrumShowPeaks = true

    // Player bar
    var playerBarPosition: PlayerBarPosition = .top
    var playerBarStyle: PlayerBarStyle = .comfy
    var transportButtonScale: Double = 1.0
    var volumeSliderWidth: Double = 84
    var showShuffleRepeat = true
    var showEQToggle = true
    var showLyricsButton = true
    var showQueueButton = true
    var showMiniPlayerButton = false
    var accentProgress = false
    /// Up next shows the clock time each track starts, and when the queue ends.
    var upNextClock = false
    /// Covers drawn in the theme's accent with an ordered dither, as if printed in one ink.
    var coverInk = false
    /// Times in the player bar and Up next in Doto's dot-matrix figures.
    var dotNumerals = false
    /// A changed digit of the player's times drops in on its own.
    var flipDigits = false
    /// The playing file's format and resolution under the title in the player bar ("FLAC 24/96").
    var playerFormat = false
    /// Seconds without input before the chrome dims (0: never).
    var idleFade: Double = 0

    // Appearance (the look itself is the theme: Theme/Theme.swift)
    var sliderStyle: SliderStyleOption = .line

    // Animations
    var motion: MotionLevel = .full
    /// How fast everything moves (1 as designed).
    var motionSpeed: Double = 1
    var hoverMotion: HoverMotion = .quick
    var pressMotion: PressMotion = .soft
    var pageMotion: PageMotion = .slide
    /// Seconds the backdrop takes from one cover to the next.
    var coverFade: Double = 0.8
    var lyricsHighlight: LyricsHighlight = .spotlight
    var lyricsHover: LyricsHover = .brighten
    var lyricsFollow: LyricsFollow = .glide
    /// How far the other lines fade back from the one being sung (0 not at all, 1 as designed).
    var lyricsFade: Double = 1
    /// Light or dark follows the operating system.
    var matchSystemAppearance = false

    // Behavior
    var playOnSingleClick = false
    /// What opening a song in a list does (a double click, Return, or a click with the above).
    var songClick: SongClick = .play
    var confirmBeforeRemovingFromLibrary = true
    /// i2s opens on the library page it was closed on.
    var rememberLastView = false
    /// The queue and the place in the song come back, paused, when i2s opens.
    var resumeLastSession = true
    /// Artists, albums and titles sort without a leading "The", "A" or "An".
    var ignoreArticles = false
    /// Finished listens go into the listening history (the Profile page).
    var keepHistory = true

    // Playback
    /// How long one song fades into the next; 0 plays them gapless.
    var crossfadeSeconds: Double = 0
    var crossfadeShape: CrossfadeShape = .smooth
    /// Crossfade between consecutive songs of one album too.
    var crossfadeAlbums = false
    /// Pausing fades out and playing fades in, instead of cutting.
    var softPause = true
    var volumeLeveling: VolumeLeveling = .off
    /// Added to the levelled songs' gain, in dB.
    var levelingBoost: Double = 0
    var queueEnd: QueueEnd = .stop
    var shuffleBy: ShuffleBy = .songs
    /// Previous goes back to the start of a song that has played for three seconds.
    var previousRestarts = true
    /// Seconds the skip commands jump.
    var skipSeconds: Double = 10
    var countPlay: CountPlay = .start
    /// Playback pauses when the device it plays through goes away.
    var pauseOnDisconnect = true
    var headphoneBlend: HeadphoneBlend = .off
    /// The output device's name; empty follows the system.
    var outputDevice = ""
    /// Each file plays at its own sample rate and bit depth, untouched.
    var bitPerfect = true
    /// While it does, i2s has the device to itself: other apps are silent and the system's volume doesn't reach it.
    var exclusiveOutput = false
    /// The sleep timer's fade-out, in seconds.
    var sleepFade: Double = 20
    /// The length the sleep timer's own choice starts on, in minutes.
    var sleepMinutes: Double = 30
    var showSleepButton = true
    var notifyOnSongChange = false

    // Lyrics timing and the profile
    var lyricsOffset: Double = 0
    /// Empty means "use the Mac account name". Never leaves the machine.
    var localAccountName = ""
    /// The colour pickers' saved colours, newest first (meimei kept them apart, `savedColors.v1`).
    var savedColors: [UInt32] = []

    init() {}
}

// MARK: - Playback options

/// How a crossfade moves from one song to the next.
enum CrossfadeShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case smooth, linear
    var id: String { rawValue }
    var label: String { self == .smooth ? "Even loudness" : "Straight line" }
}

/// Which of a file's volume tags (ReplayGain) sets how loud it plays.
enum VolumeLeveling: String, Codable, CaseIterable, Identifiable, Sendable {
    case off, song, album
    var id: String { rawValue }
    var label: String { switch self { case .off: "Off"; case .song: "Every song alike"; case .album: "Whole albums alike" } }
}

/// What happens after the last song in the queue.
enum QueueEnd: String, Codable, CaseIterable, Identifiable, Sendable {
    case stop, similar
    var id: String { rawValue }
    var label: String { self == .stop ? "Stop" : "Play similar songs" }
}

/// What shuffle mixes.
enum ShuffleBy: String, Codable, CaseIterable, Identifiable, Sendable {
    case songs, albums
    var id: String { rawValue }
    var label: String { self == .songs ? "Song by song" : "Album by album" }
}

/// What opening a song in a list does.
enum SongClick: String, Codable, CaseIterable, Identifiable, Sendable {
    case play, next, queue
    var id: String { rawValue }
    var label: String { switch self { case .play: "Play it now"; case .next: "Play it next"; case .queue: "Add it to the queue" } }
}

/// When a song counts as played.
enum CountPlay: String, Codable, CaseIterable, Identifiable, Sendable {
    case start, seconds, half
    var id: String { rawValue }
    var label: String { switch self { case .start: "When it starts"; case .seconds: "After 30 seconds"; case .half: "Halfway through" } }

    /// Seconds of a song `duration` long that must play first.
    func needed(_ duration: Double) -> Double {
        switch self { case .start: 0; case .seconds: min(30, duration * 0.9); case .half: duration / 2 }
    }
}

/// How much each ear hears of the other side on headphones.
enum HeadphoneBlend: String, Codable, CaseIterable, Identifiable, Sendable {
    case off, light, medium, strong
    var id: String { rawValue }
    var label: String { rawValue.capitalizedFirst }
    var preset: HeadphoneCrossfeed.Preset {
        switch self { case .off: .off; case .light: .jmeier; case .medium: .cmoy; case .strong: .standard }
    }
}

// MARK: - Stored option types (meimei Core/Options.swift, LibraryRow.swift, MetadataTools.swift)

enum IconPack: String, Codable, CaseIterable, Identifiable, Sendable {
    case phosphor, phosphorLight, phosphorBold, phosphorFill, tabler, tablerFilled, materialSymbols, materialSymbolsFilled, remix, remixFill, carbon
    case material, materialOutline, materialFilled, materialCircle, materialBox, codicons, fontAwesome, octicons
    var id: String { rawValue }
    var label: String {
        switch self {
        case .phosphor: "Phosphor"
        case .phosphorLight: "Phosphor Light"
        case .phosphorBold: "Phosphor Bold"
        case .phosphorFill: "Phosphor Fill"
        case .tabler: "Tabler"
        case .tablerFilled: "Tabler Filled"
        case .materialSymbols: "Material Symbols"
        case .materialSymbolsFilled: "Material Symbols Filled"
        case .remix: "Remix"
        case .remixFill: "Remix Fill"
        case .carbon: "Carbon"
        case .material: "Material Design"
        case .materialOutline: "Material Design Outline"
        case .materialFilled: "Material Design Filled"
        case .materialCircle: "Material Design Circle"
        case .materialBox: "Material Design Box"
        case .codicons: "Codicons"
        case .fontAwesome: "Font Awesome"
        case .octicons: "Octicons"
        }
    }
}

enum TableGroupMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, album, albumArtist, genre, year
    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "No grouping"
        case .album: return "Album"
        case .albumArtist: return "Album Artist"
        case .genre: return "Genre"
        case .year: return "Year"
        }
    }
}

enum CaseStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case title, sentence
    var id: String { rawValue }
    var label: String { self == .title ? "Title Case" : "Sentence case" }
}

enum FeatStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case parentheses, inline, asIs
    var id: String { rawValue }
    var label: String {
        switch self {
        case .parentheses: return "(feat. X)"
        case .inline: return "feat. X"
        case .asIs: return "As written"
        }
    }
}

/// How titles and names get tidied. Each rule is optional.
struct CleanupRules: Codable, Equatable, Sendable {
    var caseStyle: CaseStyle? = .title
    var feat: FeatStyle = .parentheses
    var tidySpaces = true
    var straightQuotes = false
    var removeEditionTags = false

    private enum CodingKeys: String, CodingKey { case caseStyle, feat, tidySpaces, straightQuotes, removeEditionTags }

    init() {}

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CleanupRules()
        // Present and null is "no case style" (meimei read it as the default, so None never stuck).
        caseStyle = c.contains(.caseStyle) ? try c.decode(CaseStyle?.self, forKey: .caseStyle) : d.caseStyle
        feat = try c.decodeIfPresent(FeatStyle.self, forKey: .feat) ?? d.feat
        tidySpaces = try c.decodeIfPresent(Bool.self, forKey: .tidySpaces) ?? d.tidySpaces
        straightQuotes = try c.decodeIfPresent(Bool.self, forKey: .straightQuotes) ?? d.straightQuotes
        removeEditionTags = try c.decodeIfPresent(Bool.self, forKey: .removeEditionTags) ?? d.removeEditionTags
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(caseStyle, forKey: .caseStyle)
        try c.encode(feat, forKey: .feat)
        try c.encode(tidySpaces, forKey: .tidySpaces)
        try c.encode(straightQuotes, forKey: .straightQuotes)
        try c.encode(removeEditionTags, forKey: .removeEditionTags)
    }
}

// MARK: - Lenient decoding (meimei Core/Persistence.swift)

/// Settings-style payloads that decode leniently: any key missing from the
/// stored JSON (an older build) or holding a value this build can't read
/// (a removed enum case) falls back to the type's default, so a stale
/// preference can never wipe out the rest of the user's customization.
protocol LenientDecodable: Codable {
    init()
}

extension LenientDecodable {
    static func decodeLeniently(from bytes: [UInt8]) -> Self {
        guard let json = try? JSON.parse(bytes) else { return Self() }
        return decodeLeniently(from: json)
    }

    static func decodeLeniently(from json: JSON) -> Self {
        guard let stored = json.object,
              let defaults = try? JSONEncoder().encodeJSON(Self()),
              var merged = defaults.object else {
            return Self()
        }
        let template = merged
        for (key, value) in stored where template[key] != nil {
            merged[key] = deepMerged(template[key]!, value)
        }
        if let decoded = decode(merged) { return decoded }

        // Something in the stored payload is unreadable; keep every value
        // that survives on its own (inside nested objects too) and drop the rest.
        var salvaged = JSON.object(template)
        for (path, value) in leaves(.object(stored), under: .object(template)) {
            let candidate = salvaged.setting(path, value)
            if let o = candidate.object, decode(o) != nil { salvaged = candidate }
        }
        return salvaged.object.flatMap(decode) ?? Self()
    }

    /// The stored values by key path, descending into objects the defaults also hold as objects;
    /// keys the defaults lack are left out.
    private static func leaves(_ stored: JSON, under template: JSON, path: [String] = []) -> [([String], JSON)] {
        guard let s = stored.object, let t = template.object else { return [(path, stored)] }
        return s.keys.sorted().flatMap { k -> [([String], JSON)] in
            guard let tv = t[k] else { return [] }
            return leaves(s[k]!, under: tv, path: path + [k])
        }
    }

    /// Nested objects keep the defaults' keys the stored one lacks.
    private static func deepMerged(_ template: JSON, _ stored: JSON) -> JSON {
        guard var t = template.object, let s = stored.object else { return stored }
        for (k, v) in s { t[k] = t[k].map { deepMerged($0, v) } ?? v }
        return .object(t)
    }

    fileprivate static func decode(_ object: [String: JSON]) -> Self? {
        try? JSONDecoder().decode(Self.self, from: JSON.object(object))
    }
}

private extension JSON {
    /// This object with the value at `path` replaced.
    func setting(_ path: [String], _ value: JSON) -> JSON {
        guard let key = path.first else { return value }
        var o = object ?? [:]
        o[key] = (o[key] ?? .object([:])).setting(Array(path.dropFirst()), value)
        return .object(o)
    }
}

// Short names for segmented controls in the narrow Customize panel; `label` stays the full name
// (menus, tooltips).
extension WindowControlStyle {
    var short: String { self == .bare ? "Icon" : label }
}
extension WindowControlShape {
    var short: String { self == .rounded ? "Round" : label }
}
extension ButtonFill {
    var short: String { self == .text ? "Text" : label }
}
extension ButtonSize {
    var short: String { self == .compact ? "Small" : label }
}

// Ported from meimei macOS/Theme/AppSettings.swift. Settings are one JSON blob in
// `<data>/settings.json` (meimei: UserDefaults `com.meimei.player.appSettings.v1`, the same
// `AppSettingsData` shape, so a meimei blob reads as is: `importMeimei`). Writes coalesce 0.4 s.
// The look is not here: `styled(_:)` and the backdrop migrations went with the skins; the theme
// model (Theme.swift) is applied in one place, `AppTheme.resolved`.

/// Owns the persisted preferences. Every view reads through this one object.
@MainActor
@Observable
final class AppSettings {
    static let fileName = "settings.json"

    var data: AppSettingsData {
        didSet {
            guard data != oldValue else { return }
            scheduleSave()
            onChange?(data)
            onEdit?(oldValue, data)
        }
    }

    /// Runs after every change (the app points it at `IconTheme.apply`).
    @ObservationIgnored var onChange: (@MainActor (AppSettingsData) -> Void)?

    /// The options before and after every change (Customize's undo).
    @ObservationIgnored var onEdit: (@MainActor (AppSettingsData, AppSettingsData) -> Void)?

    @ObservationIgnored let file: String?
    @ObservationIgnored private let files: any FileSystem
    @ObservationIgnored private var saving: Task<Void, Never>?

    /// `folder` nil: nothing is read or written (screens and tests).
    init(folder: String? = nil, files: any FileSystem = Platform.files, data: AppSettingsData? = nil) {
        file = folder.map { Path.join($0, Self.fileName) }
        self.files = files
        if let data {
            self.data = data
        } else if let file, let bytes = try? files.read(file) {
            self.data = AppSettingsData.read(bytes)
        } else {
            self.data = AppSettingsData()
        }
    }

    /// Reads a meimei settings blob (the JSON meimei kept under `com.meimei.player.appSettings.v1`),
    /// leniently: keys this build doesn't keep (meimei's skin fields) are dropped. Its backdrop
    /// goes to the theme: `AppTheme.importMeimei(settings:)`.
    static func importMeimei(_ bytes: [UInt8]) -> AppSettingsData { AppSettingsData.decodeLeniently(from: bytes) }

    private func scheduleSave() {
        guard file != nil else { return }
        saving?.cancel()
        saving = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Before quitting: writes a change still waiting its 0.4 s.
    func finishSaving() { if let saving, !saving.isCancelled { saveNow() } }

    func saveNow() {
        saving?.cancel()
        guard let file, let json = try? JSONEncoder().encodeJSON(data) else { return }
        try? files.createDirectory(Path.parent(file))
        try? files.writeAtomically(Array(json.pretty.utf8), to: file)
    }

    /// What the Settings window itself edits; how the app looks is Customize's.
    static let preferenceResets: [(inout AppSettingsData, AppSettingsData) -> Void] = [
        { $0.playOnSingleClick = $1.playOnSingleClick }, { $0.confirmBeforeRemovingFromLibrary = $1.confirmBeforeRemovingFromLibrary },
        { $0.rememberLastView = $1.rememberLastView }, { $0.resumeLastSession = $1.resumeLastSession },
        { $0.notifyOnSongChange = $1.notifyOnSongChange }, { $0.onlineLookups = $1.onlineLookups },
        { $0.crossfadeSeconds = $1.crossfadeSeconds }, { $0.crossfadeShape = $1.crossfadeShape }, { $0.crossfadeAlbums = $1.crossfadeAlbums },
        { $0.softPause = $1.softPause }, { $0.queueEnd = $1.queueEnd },
        { $0.songClick = $1.songClick }, { $0.shuffleBy = $1.shuffleBy }, { $0.previousRestarts = $1.previousRestarts },
        { $0.skipSeconds = $1.skipSeconds }, { $0.countPlay = $1.countPlay }, { $0.pauseOnDisconnect = $1.pauseOnDisconnect },
        { $0.ignoreArticles = $1.ignoreArticles }, { $0.keepHistory = $1.keepHistory },
        { $0.writeTagsToFiles = $1.writeTagsToFiles },
        { $0.sleepFade = $1.sleepFade }, { $0.sleepMinutes = $1.sleepMinutes }, { $0.showSleepButton = $1.showSleepButton },
        { $0.volumeLeveling = $1.volumeLeveling }, { $0.levelingBoost = $1.levelingBoost },
        { $0.headphoneBlend = $1.headphoneBlend }, { $0.outputDevice = $1.outputDevice },
        { $0.bitPerfect = $1.bitPerfect }, { $0.exclusiveOutput = $1.exclusiveOutput },
    ]

    /// The Settings window's own preferences back to their defaults.
    func resetPreferences() {
        var d = data
        for reset in Self.preferenceResets { reset(&d, AppSettingsData()) }
        data = d
    }

    /// Keeps at least one optional column so the table never collapses to the title alone.
    func toggleColumn(_ column: TrackColumnKind) {
        if let i = data.visibleColumns.firstIndex(of: column) {
            guard data.visibleColumns.count > 1 else { return }
            data.visibleColumns.remove(at: i)
        } else {
            data.visibleColumns.append(column)
        }
    }
}
