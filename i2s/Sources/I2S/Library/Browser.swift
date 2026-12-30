import Polymer

/// The centre column's state, shared with the sidebar (which view) and the status bar (how many
/// shown): section, filter, column sort and grouping, plus back / forward history (meimei
/// LibraryStore's `source`, `filterText`, `goBack`/`goForward`). `rows` is the table in the order
/// shown, worked out again only when the library or one of these changes.
@MainActor
@Observable
final class Browser {
    /// The user's files, or the streaming service showing (`use`).
    private(set) var library: MusicLibrary
    /// The streaming services, for the browse list (set by the app).
    @ObservationIgnored var services: ServiceHub?
    /// Changing it clears the column sort (a playlist opens in its own order) and the selection,
    /// and lands on the back list.
    var section = LibrarySection.all {
        didSet {
            guard section != oldValue else { return }
            sort = nil; ascending = true
            selection = []
            noteNavigation(from: oldValue)
        }
    }
    /// Every word must match the title, artist, album, album artist, genre or composer.
    var filter = ""
    /// Counts ⌘F presses; the filter field takes the keyboard each time it changes.
    private(set) var findRequests = 0
    /// The clicked column, nil for the section's own order.
    private(set) var sort: MusicSort?
    private(set) var ascending = true
    /// Group headings in the table (Settings `groupBy`, saved there when `settings` is set).
    var groupBy: TableGroupMode = .none {
        didSet { if groupBy != oldValue, let settings, settings.data.groupBy != groupBy { settings.data.groupBy = groupBy } }
    }
    /// The app's preferences: grouping, and whether removing tracks asks first.
    @ObservationIgnored var settings: AppSettings? {
        didSet { if let g = settings?.data.groupBy { groupBy = g } }
    }
    /// The library sheet or confirmation showing over the window (`librarySheets(browser:)`).
    var sheet: LibrarySheet?
    /// Selected rows of the table, by track id (kept across sorting and filtering).
    var selection: Set<UUID> = []
    /// The sidebar's genres are listed (else folded under their heading).
    var genresExpanded = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    /// The last back (-1) or forward (1) move, for the pane's slide; 0 after a new visit (no slide).
    private(set) var navigationMove = 0
    /// The listening history the profile shows (set by the app and the screens).
    @ObservationIgnored var history: ListenHistory?

    @ObservationIgnored private var cacheKey: Key?
    /// Changes each time `rows` is worked out again (the table redraws its visible rows then).
    @ObservationIgnored private(set) var rowsVersion = 0
    @ObservationIgnored private var cached: [MusicTrack] = []
    @ObservationIgnored private var cachedTable: [LibraryRow] = []
    @ObservationIgnored private var cachedDuration = 0.0
    @ObservationIgnored private var cachedHeadings: [Int] = []
    @ObservationIgnored private var searchTexts: [UUID: SearchText] = [:]
    @ObservationIgnored private var searchRevision = 0
    @ObservationIgnored private var indexKey: Key?
    @ObservationIgnored private var cachedIndex: [UUID: Int] = [:]
    @ObservationIgnored private var tableIndex: [UUID: Int] = [:]
    @ObservationIgnored private var backPlaces: [LibrarySection] = []
    @ObservationIgnored private var forwardPlaces: [LibrarySection] = []
    @ObservationIgnored private var movingThroughHistory = false
    private static let historyLimit = 100

    /// ⌘F: puts the keyboard in the filter when this view shows one (track lists, with the field
    /// on in Settings); false on the album and artist grids, where the app's search does the job.
    @discardableResult
    func find() -> Bool {
        guard !section.isGrid, section != .profile, settings?.data.showSearchField ?? true else { return false }
        findRequests += 1
        return true
    }

    private struct Key: Equatable {
        let library: ObjectIdentifier, revision: Int, playlists: Int, section: LibrarySection, filter: String, sort: MusicSort?, ascending: Bool,
            groupBy: TableGroupMode
    }

    init(library: MusicLibrary) { self.library = library }

    /// Shows another library from its first page: places visited in the last one are not in it.
    func use(_ new: MusicLibrary) {
        guard new !== library else { return }
        sheet = nil
        filter = ""
        searchTexts = [:]
        section = .all
        selection = []
        backPlaces = []
        forwardPlaces = []
        navigationMove = 0
        library = new
        updateHistoryFlags()
    }

    // MARK: Navigation (hooks for the pages)

    /// Shows `section` (a sidebar row, an album, the profile ...).
    func open(_ section: LibrarySection) { self.section = section }

    func goBack() { move(-1) }
    func goForward() { move(1) }

    /// Every visit lands on the back list, as in a browser; a new visit clears what was ahead.
    private func noteNavigation(from old: LibrarySection) {
        guard !movingThroughHistory else { return }
        backPlaces.append(old)
        if backPlaces.count > Self.historyLimit { backPlaces.removeFirst() }
        forwardPlaces.removeAll()
        if navigationMove != 0 { navigationMove = 0 }
        updateHistoryFlags()
    }

    private func move(_ direction: Int) {
        while let next = direction < 0 ? backPlaces.popLast() : forwardPlaces.popLast() {
            // A removed album or a deleted playlist is skipped.
            if case .playlist(let id) = next, library.playlist(id) == nil { continue }
            if case .album(let k) = next, !library.albums.contains(where: { $0.key == k }) { continue }
            guard next != section else { continue }
            if direction < 0 { forwardPlaces.append(section) } else { backPlaces.append(section) }
            movingThroughHistory = true
            section = next
            movingThroughHistory = false
            navigationMove = direction
            break
        }
        updateHistoryFlags()
    }

    private func updateHistoryFlags() {
        if canGoBack != !backPlaces.isEmpty { canGoBack = !backPlaces.isEmpty }
        if canGoForward != !forwardPlaces.isEmpty { canGoForward = !forwardPlaces.isEmpty }
    }

    // MARK: Sorting

    /// A click on a column title: sorts by it, a second click reverses it.
    func sortBy(_ column: MusicSort) {
        if sort != column { sort = column; ascending = true } else { ascending.toggle() }
    }

    /// The header's sort for the table; setting it acts like a click on that column's title.
    var tableSort: TableSort? {
        get { sort.map { TableSort(column: $0.rawValue, ascending: ascending) } }
        set {
            guard let column = newValue.flatMap({ MusicSort(rawValue: $0.column) }) else { sort = nil; ascending = true; return }
            sortBy(column)
        }
    }

    // MARK: Rows

    /// The heading of the section (album and playlist names from the library).
    var title: String {
        switch section {
        case .album(let key): library.albums.first { $0.key == key }?.title ?? "Album"
        case .playlist(let id): library.playlist(id)?.name ?? "Playlist"
        default: section.title
        }
    }

    /// The open playlist when it is a manual one (rows reorder by drag, Delete removes from it).
    var manualPlaylist: UUID? {
        if case .playlist(let id) = section, library.playlist(id)?.isSmart == false { return id }
        return nil
    }

    /// Where the track with `id` is in `rows`, nil when not shown.
    func row(of id: UUID) -> Int? {
        refreshIndex()
        return cachedIndex[id]
    }

    /// Where the track with `id` is in `tableRows` (headings counted), nil when not shown.
    func tableRow(of id: UUID) -> Int? {
        refreshIndex()
        return groupBy == .none ? cachedIndex[id] : tableIndex[id]
    }

    private func refreshIndex() {
        refresh()
        guard indexKey != cacheKey else { return }
        cachedIndex = [:]
        cachedIndex.reserveCapacity(cached.count)
        for (i, t) in cached.enumerated() { cachedIndex[t.id] = i }
        tableIndex = [:]
        if groupBy != .none {
            for (i, r) in cachedTable.enumerated() { if let t = r.track { tableIndex[t.id] = i } }
        }
        indexKey = cacheKey
    }

    /// The selected tracks in table order.
    var selectedRows: [MusicTrack] { selection.isEmpty ? [] : rows.filter { selection.contains($0.id) } }

    /// The songs shown, in table order (headings left out): what plays from here.
    var rows: [MusicTrack] {
        refresh()
        return cached
    }

    /// The table's rows: the songs with group headings when grouped.
    var tableRows: [LibraryRow] {
        refresh()
        return cachedTable
    }

    /// Where the group headings are in `tableRows`.
    var headingRows: [Int] {
        refresh()
        return cachedHeadings
    }

    /// The length of the shown songs.
    var shownDuration: Double {
        refresh()
        return cachedDuration
    }

    private func refresh() {
        // Plays and likes change only the sections and the sort that show them; others keep their rows.
        let live = sort == .plays || section.followsListening
        let key = Key(library: ObjectIdentifier(library), revision: live ? library.revision : library.tracksRevision, playlists: library.playlistsRevision,
                      section: section, filter: filter, sort: sort, ascending: ascending, groupBy: groupBy)
        guard key != cacheKey else { return }
        var list = compute(key)
        if key.groupBy != .none {
            cachedTable = LibraryRow.build(from: list, groupBy: key.groupBy)
            list = cachedTable.compactMap(\.track)
            cachedHeadings = cachedTable.indices.filter { cachedTable[$0].isHeader }
        } else {
            cachedTable = list.enumerated().map { .track($1, stripe: $0 % 2 == 1) }
            cachedHeadings = []
        }
        cached = list
        cachedDuration = list.reduce(0) { $0 + $1.duration }
        cacheKey = key
        rowsVersion &+= 1
    }

    private func compute(_ key: Key) -> [MusicTrack] {
        if key.section.isGrid || key.section == .profile { return [] }
        let library = library
        var list = LibraryRules.base(for: key.section, tracks: library.tracks, now: MusicLibrary.now(),
                                     playlist: { library.playlist($0) }, contents: { library.tracks(inPlaylist: $0.id) },
                                     album: { library.tracks(inAlbum: $0) })
        list = filtered(list, by: key.filter)
        if let sort = key.sort { list = sort.sorted(list, ascending: key.ascending) }
        return list
    }

    /// `list` filtered. Each track's text is folded once and kept while a filter is typed, until the tracks change.
    private func filtered(_ list: [MusicTrack], by filter: String) -> [MusicTrack] {
        if filter.isEmpty || searchRevision != library.tracksRevision { searchTexts = [:] }
        searchRevision = library.tracksRevision
        return LibraryRules.filter(list, by: filter) { t in
            if let known = searchTexts[t.id] { return known }
            let text = SearchText(LibraryRules.searchHaystack(t))
            searchTexts[t.id] = text
            return text
        }
    }

    /// Albums or artists for the group lists, filtered.
    var albums: [MusicAlbum] {
        let words = LibraryRules.searchWords(filter)
        return words.isEmpty ? library.albums
            : library.albums.filter { a in
                let hay = Collation.fold(a.title + " " + a.artist)
                return words.allSatisfy { hay.contains($0) }
            }
    }

    var artists: [MusicArtist] {
        let words = LibraryRules.searchWords(filter)
        return words.isEmpty ? library.artists
            : library.artists.filter { a in words.allSatisfy { Collation.fold(a.name).contains($0) } }
    }

    /// How many items the section shows (songs, or albums / artists).
    var shownCount: Int {
        switch section {
        case .albums: albums.count
        case .artists: artists.count
        default: rows.count
        }
    }
}

extension String {
    /// Without leading and trailing spaces and newlines.
    var trimmingSpaces: String {
        var s = Substring(self)
        while let f = s.first, f == " " || f == "\n" || f == "\t" { s.removeFirst() }
        while let l = s.last, l == " " || l == "\n" || l == "\t" { s.removeLast() }
        return String(s)
    }
}
