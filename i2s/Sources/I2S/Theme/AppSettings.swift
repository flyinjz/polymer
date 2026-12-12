import Polymer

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
        }
    }

    /// Runs after every change (the app points it at `IconTheme.apply`).
    @ObservationIgnored var onChange: (@MainActor (AppSettingsData) -> Void)?

    @ObservationIgnored let file: String?
    @ObservationIgnored private let files: any FileSystem
    @ObservationIgnored private var saving: Task<Void, Never>?

    /// `folder` nil: nothing is read or written (screens and tests).
    /// The newest settings: the ones the open window draws with (the Customize studio edits them).
    static weak var current: AppSettings?

    init(folder: String? = nil, files: any FileSystem = Platform.files, data: AppSettingsData? = nil) {
        defer { Self.current = self }
        file = folder.map { Path.join($0, Self.fileName) }
        self.files = files
        if let data {
            self.data = data
        } else if let file, let bytes = try? files.read(file) {
            self.data = AppSettingsData.decodeLeniently(from: bytes)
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

    func saveNow() {
        saving?.cancel()
        guard let file, let json = try? JSONEncoder().encodeJSON(data) else { return }
        try? files.createDirectory(Path.parent(file))
        try? files.writeAtomically(Array(json.pretty.utf8), to: file)
    }

    func resetToDefaults() {
        data = AppSettingsData()
    }

    /// Enabled optional columns, in the table's canonical order.
    var orderedVisibleColumns: [TrackColumnKind] {
        TrackColumnKind.allCases.filter { data.visibleColumns.contains($0) }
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
