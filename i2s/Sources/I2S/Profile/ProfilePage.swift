import Polymer

// Ported from meimei macOS/Views/Library/ProfilePage.swift. Differences: the bar charts are one
// Canvas each (no tooltip per bar), sections in a row keep their own heights (Polymer has no
// fixedSize), the name falls back to "Listener" (Polymer has no full user name), and the
// integrity line speaks of the checked history (no seal until phase 2).

// MARK: - Account name

/// The name the profile shows: the one set in the profile, else "Listener".
enum AccountName {
    @MainActor static func display(_ settings: AppSettings?) -> String {
        let custom = settings?.data.localAccountName.trimmingSpaces ?? ""
        return custom.isEmpty ? "Listener" : custom
    }
}

/// The profile's stats, worked out again only when the listens, the library or the range change.
/// Small histories are worked out at once; larger ones off the main actor, the page showing the
/// last stats meanwhile.
@MainActor
@Observable
final class ProfileModel {
    static let synchronousLimit = 2_000

    private(set) var stats: ProfileStats?
    @ObservationIgnored private var key: Key?
    @ObservationIgnored private var task: Task<Void, Never>?

    private struct Key: Equatable { let count: Int, last: UUID?, tracks: Int, range: ProfileRange }

    private static var models: [ObjectIdentifier: ProfileModel] = [:]

    /// The model of `history` (one per history).
    static func of(_ history: ListenHistory) -> ProfileModel {
        if let m = models[ObjectIdentifier(history)] { return m }
        let m = ProfileModel()
        models[ObjectIdentifier(history)] = m
        return m
    }

    func stats(_ history: ListenHistory, _ library: MusicLibrary, range: ProfileRange) -> ProfileStats? {
        let k = Key(count: history.listens.count, last: history.listens.last?.id, tracks: library.revision, range: range)
        guard k != key else { return stats }
        key = k
        let listens = history.listens, tracks = library.tracks, albums = library.albums, now = MusicLibrary.now()
        task?.cancel()
        if listens.count <= Self.synchronousLimit {
            stats = ProfileStats(listens: listens, library: tracks, albums: albums, range: range, now: now, calendar: .local)
            return stats
        }
        task = Task { [weak self] in
            let s = await Task.detached { ProfileStats(listens: listens, library: tracks, albums: albums, range: range, now: now, calendar: .local) }.value
            guard let self, !Task.isCancelled, self.key == k else { return }
            self.stats = s
        }
        return stats
    }
}

// MARK: - Page

/// The listener's profile: who, since when, and everything the listening history says about
/// them, for a chosen period. Sections are transparent, separated by lines only.
struct ProfilePage: View {
    let browser: Browser
    let history: ListenHistory
    let player: Player
    let settings: AppSettings?
    let type: PanelType
    @State private var range: ProfileRange = .month
    @State private var renaming = false
    @State private var nameDraft = ""
    @Environment(\.customizeStore) private var store
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    var body: some View {
        let model = ProfileModel.of(history)
        let stats = model.stats(history, browser.library, range: range)
        let all = store?.sections(.profile) ?? PageID.profile.sections
        return GeometryReader { geo in
            let width = max(0, geo.size.width - 2 * skin.edge)
            let columns = width >= 980 ? 3 : width >= 620 ? 2 : 1
            let total = stats?.totalListens ?? 0
            let visible = all.filter { total > 0 || $0 == .profileHeader }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Sections in the user's order; neighbouring cards share rows (lists three
                    // across, the small pattern cards four).
                    ForEach(Array(Self.runs(visible).enumerated()), id: \.offset) { _, run in
                        if run.span == .full {
                            ForEach(run.sections, id: \.self) { e in sectionView(e, stats, width: width).pageSection(e) }
                        } else {
                            let n = run.span == .card ? columns : (columns >= 2 ? (width >= 980 ? 4 : 2) : 1)
                            rows(n, run.sections, stats, width: width)
                        }
                    }
                    if total == 0 { emptyState }
                }
                .padding(skin.edge)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .pageBackgroundMenu { pageMenu }
            }
        }
        .accessibilityIdentifier("profile-page")
    }

    /// Consecutive sections of the same span, in order.
    static func runs(_ sections: [CustomElement]) -> [(span: SectionSpan, sections: [CustomElement])] {
        var out: [(span: SectionSpan, sections: [CustomElement])] = []
        for e in sections {
            if let last = out.last, last.span == e.span, e.span != .full { out[out.count - 1].sections.append(e) }
            else { out.append((e.span, [e])) }
        }
        return out
    }

    @ViewBuilder
    private func sectionView(_ e: CustomElement, _ stats: ProfileStats?, width: Double) -> some View {
        if e == .profileHeader {
            header(stats, wide: width >= 620)
        } else if let s = stats {
            switch e {
            case .profileTotals: totals(s, columns: width >= 820 ? 6 : width >= 420 ? 3 : 2)
            case .profileTimeline: timeline(s)
            case .profileTopArtists: rankList("Top artists", s.topArtists, kind: .artist)
            case .profileTopAlbums: rankList("Top albums", s.topAlbums, kind: .album)
            case .profileTopTracks: rankList("Top tracks", s.topTracks, kind: .track)
            case .profileRecent: recent(s)
            case .profileDiscoveries: discoveries(s)
            case .profileRecords: records(s)
            case .profileClock: clock(s)
            case .profileWeekdays: weekdays(s)
            case .profileGenres: shares("Genres", s.genres, empty: "No genre tags on these tracks.")
            case .profileDecades: shares("Decades", s.decades, empty: "No release years on these tracks.")
            default: EmptyView()
            }
        }
    }

    /// The page's own menu: the period, and customize.
    private var pageMenu: [MenuEntry] {
        var out: [MenuEntry] = [.header("Profile"),
            .submenu("Period", ProfileRange.allCases.map { r in .action(r.title, checked: range == r) { range = r } })]
        if let store { out += [.divider, store.customizeEntry(.profile)] }
        return out
    }

    /// The track a ranking or a listen points at, when it's still in the library.
    private func track(albumKey: String, title: String) -> MusicTrack? {
        browser.library.tracks(inAlbum: albumKey).first { $0.title == title }
    }

    // MARK: Header

    private func header(_ s: ProfileStats?, wide: Bool) -> some View {
        let name = AccountName.display(settings)
        return WithPageScale { k in
            VStack(alignment: .leading, spacing: 16 * k) {
                HStack(alignment: .center, spacing: 18 * k) {
                    PageText(String(name.prefix(1)).uppercased(), .pageFigures, size: 30, color: skin.textPrimary)
                        .frame(width: 76 * k, height: 76 * k)
                        .ring(skin.textPrimary.opacity(0.18))
                    VStack(alignment: .leading, spacing: 4) {
                        if renaming {
                            HStack(spacing: 8) {
                                TextField("Your name", text: $nameDraft, onSubmit: saveName)
                                    .font(type.mono(24)).foregroundStyle(skin.textPrimary)
                                    .frame(maxWidth: 320)
                                    .accessibilityIdentifier("profile-name-field")
                                PagePill(title: "Save", glyph: "", prominent: true, type: type) { saveName() }
                                PagePill(title: "Cancel", glyph: "", type: type) { renaming = false }
                            }
                        } else {
                            HStack(alignment: .bottom, spacing: 10) {
                                PageText(name, .pageTitles, size: 26, color: skin.textPrimary).lineLimit(1)
                                Button {
                                    nameDraft = settings?.data.localAccountName ?? ""
                                    renaming = true
                                } label: {
                                    Text(PageGlyph.pencil).font(type.icon(11)).foregroundStyle(skin.textTertiary)
                                        .frame(width: 22, height: 22).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(settings == nil)
                                .help("Change your name")
                                .accessibilityIdentifier("profile-rename")
                            }
                        }
                        PageText(summary(s), .pageDetails, size: 12, color: skin.textSecondary).lineLimit(1)
                        integrity.padding(EdgeInsets(top: 2, leading: 0, bottom: 0, trailing: 0))
                    }
                    Spacer(minLength: 0)
                }
                HStack(alignment: .center, spacing: 12) {
                    HStack(spacing: 0) {
                        ForEach(ProfileRange.allCases, id: \.self) { r in
                            Text(r.title).font(type.mono(12))
                                .foregroundStyle(range == r ? skin.textPrimary : skin.textTertiary)
                                .lineLimit(1)
                                // Mono type: its own width, so the row never squeezes a chip.
                                .frame(width: Double(r.title.count) * 7.3 + 14, height: 22)
                                .box(range == r ? skin.textPrimary.opacity(0.14) : Color(white: 0, opacity: 0))
                                .contentShape(Rectangle())
                                .onTapGesture { range = r }
                                .accessibilityIdentifier("range-\(r.rawValue)")
                        }
                    }
                    Spacer(minLength: 0)
                    if wide, let d = range.days {
                        PageText("Compared with the \(d == 365 ? "12 months" : "\(d) days") before", .pageDetails, size: 11, color: skin.textTertiary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(20 * k)
            .frame(maxWidth: .infinity, alignment: .leading)
            .pageGlass(skin)
        }
    }

    private func summary(_ s: ProfileStats?) -> String {
        guard let s, let since = s.since else { return "No listens yet" }
        return "Listening since \(ProfileStats.shortDate.string(from: since, in: .local)) · \(Fmt.count(s.totalListens)) listen\(s.totalListens == 1 ? "" : "s") · \(Fmt.duration(s.totalSeconds))"
    }

    private var integrity: some View {
        let r = history.report
        let unverified = r.rejected + r.implausible
        let ok = unverified == 0 && r.gaps == 0
        return HStack(spacing: 6) {
            Text(ok ? PageGlyph.shieldCheck : PageGlyph.shieldAlert).font(type.icon(10))
            Text(ok ? "History verified on this Mac"
                 : unverified > 0 ? "\(unverified) listen\(unverified == 1 ? "" : "s") couldn't be verified and aren't counted"
                 : "Some history is missing").font(type.mono(10.5))
        }
        .foregroundStyle(skin.textTertiary)
        .help("Every listen is checked when it is recorded and each time the history is read. Listens that can't have happened are left out.")
    }

    private func saveName() {
        settings?.data.localAccountName = nameDraft.trimmingSpaces
        renaming = false
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("No listens yet").font(type.mono(15)).foregroundStyle(skin.textPrimary)
                HelpMark("A track counts once you've heard half of it, or four minutes of it. Muted playback doesn't count.", size: 12)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pageGlass(skin)
        .accessibilityIdentifier("profile-empty")
    }

    // MARK: Totals

    private func totals(_ s: ProfileStats, columns: Int) -> some View {
        let p = s.previous
        let cells: [(String, String, String?)] = [
            ("Listens", Fmt.count(s.listens), p.map { Fmt.change(Double(s.listens), Double($0.listens)) }),
            ("Listening time", Fmt.duration(s.seconds), p.map { Fmt.change(s.seconds, $0.seconds) }),
            ("Artists", Fmt.count(s.artists), p.map { Fmt.change(Double(s.artists), Double($0.artists)) }),
            ("Albums", Fmt.count(s.albums), p.map { Fmt.change(Double(s.albums), Double($0.albums)) }),
            ("Tracks", Fmt.count(s.tracks), p.map { Fmt.change(Double(s.tracks), Double($0.tracks)) }),
            ("Per day", Format.decimal(s.dailyAverage, places: s.dailyAverage < 10 ? 1 : 0), nil),
        ]
        return StatCells(cells: cells.map { ($0.0, $0.1, $0.2 ?? ($0.0 == "Per day" ? "Listens on average" : " ")) }, columns: columns)
    }

    // MARK: Timeline

    private func timeline(_ s: ProfileStats) -> some View {
        let peak = max(1, s.timeline.map(\.count).max() ?? 1)
        let labelEvery = max(1, Int((Double(s.timeline.count) / 10).rounded(.up)))
        let buckets = s.timeline, gap = s.timeline.count > 60 ? 1.0 : 3.0
        return section("Listening over time", detail: s.timelineUnit) { k in
            VStack(alignment: .leading, spacing: 6 * k) {
                HStack {
                    Spacer()
                    PageText("\(peak)", .pageDetails, size: 10, color: skin.textTertiary)
                }
                .frame(height: 8 * k)
                Bars(values: buckets.map(\.count), peak: peak, height: 120 * k, gap: gap,
                     highlight: buckets.last(where: \.isCurrent)?.id, color: skin.textPrimary, accent: skin.accent)
                HStack(spacing: gap) {
                    ForEach(buckets) { b in
                        PageText(b.id % labelEvery == 0 ? b.label : "", .pageDetails, size: 9.5, color: skin.textTertiary)
                            .lineLimit(1)
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(height: 12 * k)
            }
            .padding(EdgeInsets(top: 2 * k, leading: 0, bottom: 0, trailing: 0))
        }
    }

    // MARK: Top lists

    private enum RankKind { case artist, album, track }

    private func rankList(_ title: String, _ ranks: [ProfileStats.Rank], kind: RankKind) -> some View {
        let peak = max(1, ranks.first?.count ?? 1)
        let browser = browser, actions = actions
        return section(title, detail: nil) { k in
            if ranks.isEmpty {
                quiet("Nothing in this period.")
            } else {
                VStack(spacing: 2 * k) {
                    ForEach(Array(ranks.enumerated()), id: \.element.id) { i, r in
                        RankRow(rank: r, number: i + 1, share: Double(r.count) / Double(peak), library: browser.library, type: type, menu: {
                            switch kind {
                            case .artist: return actions?.artistMenu(r.target) ?? []
                            case .album: return actions?.albumMenu(r.target) ?? []
                            case .track:
                                guard let t = track(albumKey: r.target, title: r.title) else { return [] }
                                return actions?.trackMenu([t.id], within: [t]) ?? []
                            }
                        }) {
                            switch kind {
                            case .artist: browser.open(.artist(r.target))
                            case .album, .track:
                                if browser.library.albums.contains(where: { $0.key == r.target }) { browser.open(.album(r.target)) }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Patterns

    private func clock(_ s: ProfileStats) -> some View {
        let peak = max(1, s.hours.max() ?? 1)
        let top = s.hours.indices.max { s.hours[$0] < s.hours[$1] } ?? 0
        return section("Time of day", detail: s.listens > 0 ? "most at \(Fmt.hour(top))" : nil) { k in
            VStack(spacing: 5 * k) {
                Bars(values: s.hours, peak: peak, height: 90 * k, gap: 2, highlight: s.hours[top] > 0 ? top : nil,
                     color: skin.textPrimary, accent: skin.accent)
                HStack(spacing: 0) {
                    ForEach([0, 6, 12, 18], id: \.self) { h in
                        PageText(Fmt.hour(h), .pageDetails, size: 9.5, color: skin.textTertiary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(EdgeInsets(top: 6 * k, leading: 0, bottom: 0, trailing: 0))
        }
    }

    private func weekdays(_ s: ProfileStats) -> some View {
        let names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
        let peak = max(1, s.weekdays.max() ?? 1)
        let total = max(1, s.weekdays.reduce(0, +))
        return section("Days of the week", detail: nil) { k in
            VStack(spacing: 5 * k) {
                ForEach(0..<7) { i in
                    ShareRow(name: names[i], value: "\(Int((Double(s.weekdays[i]) / Double(total) * 100).rounded()))%",
                             share: Double(s.weekdays[i]) / Double(peak))
                }
            }
        }
    }

    private func shares(_ title: String, _ items: [ProfileStats.Share], empty: String) -> some View {
        let peak = max(1, items.map(\.count).max() ?? 1)
        let total = max(1, items.reduce(0) { $0 + $1.count })
        return section(title, detail: nil) { k in
            if items.isEmpty {
                quiet(empty)
            } else {
                VStack(spacing: 5 * k) {
                    ForEach(items) { item in
                        ShareRow(name: item.name, value: "\(Int((Double(item.count) / Double(total) * 100).rounded()))%",
                                 share: Double(item.count) / Double(peak))
                    }
                }
            }
        }
    }

    // MARK: Recent, discoveries, records

    private func recent(_ s: ProfileStats) -> some View {
        var covers: [String: String] = [:]
        for a in browser.library.albums { if let c = a.coverKey { covers[a.key] = c } }
        let now = MusicLibrary.now(), library = browser.library, actions = actions
        return section("Recent listens", detail: nil) { k in
            VStack(spacing: 0) {
                ForEach(s.recent) { l in
                    HStack(spacing: 10 * k) {
                        CoverView(library: library, key: covers[ProfileStats.albumKey(l)], size: 32 * k, type: type)
                            .frame(width: 32 * k, height: 32 * k).clipped()
                            .coverRing(skin.textPrimary.opacity(0.1), size: 32 * k)
                        VStack(alignment: .leading, spacing: 3 * k) {
                            PageText(l.title, .pageTracks, size: 12, color: skin.textPrimary).lineLimit(1)
                            PageText(l.artist, .pageArtists, size: 10.5, color: skin.textTertiary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        PageText(Fmt.ago(l.endedAt, now: now, calendar: .local), .pageDetails, size: 10.5, color: skin.textTertiary).lineLimit(1)
                    }
                    .padding(vertical: 4 * k)
                    .contentShape(Rectangle())
                    .polymerContextMenu {
                        if let t = track(albumKey: ProfileStats.albumKey(l), title: l.title) { return actions?.trackMenu([t.id], within: [t]) ?? [] }
                        return actions?.artistMenu(l.artist) ?? []
                    }
                }
            }
        }
    }

    private func discoveries(_ s: ProfileStats) -> some View {
        let browser = browser, actions = actions
        return section("New artists", detail: range == .all ? nil : "first heard in this period") { k in
            if range == .all {
                quiet("Every artist you've heard is new to all time. Pick a period to see who you found in it.")
            } else if s.discoveries.isEmpty {
                quiet("No artists heard for the first time in this period.")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    PageText("\(s.discoveries.count == 10 ? "10+" : "\(s.discoveries.count)") new", .pageFigures, size: 22, color: skin.textPrimary)
                        .padding(EdgeInsets(top: 0, leading: 0, bottom: 6 * k, trailing: 0))
                    ForEach(Array(s.discoveries.prefix(6).enumerated()), id: \.element.id) { i, r in
                        RankRow(rank: r, number: i + 1, share: nil, library: browser.library, type: type,
                                menu: { actions?.artistMenu(r.target) ?? [] }) { browser.open(.artist(r.target)) }
                    }
                }
            }
        }
    }

    private func records(_ s: ProfileStats) -> some View {
        let coverage = s.libraryTracks == 0 ? 0 : Double(s.heardTracks) / Double(s.libraryTracks)
        return section("Records", detail: nil) { _ in
            VStack(alignment: .leading, spacing: 0) {
                fact("Current streak", Fmt.days(s.currentStreak))
                fact("Longest streak", Fmt.days(s.longestStreak))
                if let b = s.busiestDay {
                    fact("Busiest day", "\(ProfileStats.shortDate.string(from: b.date, in: .local)) · \(b.count) listens")
                }
                fact("Library heard", "\(Int((coverage * 100).rounded()))% of \(Fmt.count(s.libraryTracks)) tracks")
                ForEach(s.milestones) { m in
                    fact(m.number == 1 ? "First listen" : Fmt.ordinal(m.number) + " listen",
                         "\(m.listen.title) · \(ProfileStats.shortDate.string(from: m.listen.endedAt, in: .local))")
                }
                if let next = s.nextMilestone {
                    fact("Next milestone", "\(Fmt.count(next - s.totalListens)) to go to \(Fmt.count(next))")
                }
            }
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        WithPageScale { k in
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 10 * k) {
                    PageText(label, .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
                    Spacer(minLength: 8)
                    PageText(value, .pageTracks, size: 12, color: skin.textPrimary).lineLimit(1).truncationMode(.middle)
                }
                .frame(height: 27 * k)
                skin.textPrimary.opacity(0.07).frame(height: 1)
            }
        }
    }

    // MARK: Pieces

    /// A titled block; `content` gets the section's scale for its own sizes.
    private func section<Content: View>(_ title: String, detail: String?, @ViewBuilder content: @escaping (Double) -> Content) -> some View {
        WithPageScale { k in
            VStack(alignment: .leading, spacing: 8 * k) {
                HStack(alignment: .bottom, spacing: 8 * k) {
                    PageText(title, .pageHeadings, size: 15, color: skin.textPrimary).lineLimit(1)
                    if let detail { PageText(detail.capitalizedFirst, .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1) }
                    Spacer(minLength: 0)
                }
                content(k)
            }
            .padding(16 * k)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .pageGlass(skin)
        }
    }

    private func quiet(_ text: String) -> some View {
        PageText(text, .pageDetails, size: 12, color: skin.textTertiary)
    }

    /// Sections side by side, `columns` to a row.
    private func rows(_ columns: Int, _ sections: [CustomElement], _ stats: ProfileStats?, width: Double) -> some View {
        let groups = stride(from: 0, to: sections.count, by: columns).map { Array(sections[$0..<min($0 + columns, sections.count)]) }
        return VStack(spacing: 14) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                HStack(alignment: .top, spacing: 14) {
                    ForEach(group, id: \.self) { e in sectionView(e, stats, width: width).pageSection(e) }
                    if group.count < columns {
                        ForEach(0..<(columns - group.count)) { _ in Color(white: 0, opacity: 0).frame(maxWidth: .infinity).frame(height: 1) }
                    }
                }
            }
        }
    }
}

/// Figures in a ruled grid: what, how many, and a line under it.
struct StatCells: View {
    let cells: [(String, String, String)]
    let columns: Int
    @Environment(\.skin) private var skin

    var body: some View {
        let rowsOfCells = stride(from: 0, to: cells.count, by: columns).map { Array(cells[$0..<min($0 + columns, cells.count)]) }
        return WithPageScale { k in
            VStack(spacing: 0) {
                ForEach(Array(rowsOfCells.enumerated()), id: \.offset) { r, row in
                    if r > 0 { PageLine.color(skin).frame(height: 1) }
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.offset) { i, cell in
                            VStack(alignment: .leading, spacing: 3) {
                                PageText(cell.0, .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
                                PageText(cell.1, .pageFigures, size: 22, color: skin.textPrimary).lineLimit(1)
                                PageText(cell.2, .pageDetails, size: 10.5, color: skin.textTertiary)
                                    .lineLimit(1)
                            }
                            .padding(EdgeInsets(top: 13 * k, leading: 16 * k, bottom: 13 * k, trailing: 16 * k))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(PageLine.color(skin).opacity(i > 0 ? 1 : 0).frame(width: 1).frame(maxWidth: .infinity, alignment: .leading))
                        }
                    }
                }
            }
            .pageGlass(skin)
        }
    }
}

/// A bar chart in one Canvas: one bar per value, the highlighted one in the accent.
struct Bars: View, Equatable {
    let values: [Int]
    let peak: Int
    let height: Double
    let gap: Double
    let highlight: Int?
    let color: Color
    let accent: Color

    var body: some View {
        let values = values, peak = Double(peak), height = height, gap = gap, highlight = highlight, color = color, accent = accent
        return Canvas { ctx, size in
            guard !values.isEmpty else { return }
            let w = max(0.5, (size.width - gap * Double(values.count - 1)) / Double(values.count))
            for (i, v) in values.enumerated() {
                let h = max(2, height * Double(v) / peak)
                let c = i == highlight ? accent : color.opacity(v == 0 ? 0.06 : 0.24)
                ctx.fill(Path(rect: Rect(x: Double(i) * (w + gap), y: size.height - h, width: w, height: h)), with: .color(c))
            }
        }
        .frame(height: height)
    }
}

/// A ranked line: number, cover, what it is, how many listens, and a thin line for its share of
/// the top entry.
struct RankRow: View {
    let rank: ProfileStats.Rank
    let number: Int
    let share: Double?
    let library: MusicLibrary
    let type: PanelType
    /// Under the pointer, in place of the listens and time.
    var help: String? = nil
    /// Its right-click menu (empty when what it points at has left the library).
    let menu: @MainActor () -> [MenuEntry]
    let onOpen: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.pageScale) private var k
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 10 * k) {
            PageText("\(number)", .pageDetails, size: 11, color: skin.textTertiary).frame(width: 16 * k, alignment: .trailing)
            CoverView(library: library, key: rank.cover, size: 32 * k, type: type)
                .frame(width: 32 * k, height: 32 * k).clipped()
                .coverRing(skin.textPrimary.opacity(0.1), size: 32 * k)
            VStack(alignment: .leading, spacing: 3 * k) {
                HStack(alignment: .bottom, spacing: 8 * k) {
                    PageText(rank.title, .pageTracks, size: 12, color: skin.textPrimary).lineLimit(1)
                    Spacer(minLength: 6)
                    PageText(Fmt.count(rank.count), .pageDetails, size: 11, color: skin.textSecondary)
                }
                PageText(rank.subtitle, .pageArtists, size: 10.5, color: skin.textTertiary).lineLimit(1)
                if let share {
                    GeometryReader { g in
                        skin.textPrimary.opacity(0.32).frame(width: max(2, g.size.width * share), height: 2)
                    }
                    .frame(height: 2)
                }
            }
        }
        .padding(EdgeInsets(top: 4 * k, leading: 4 * k, bottom: 4 * k, trailing: 4 * k))
        .box(skin.textPrimary.opacity(hovering ? 0.05 : 0))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onOpen)
        .polymerContextMenu(menu)
        .help(help ?? "\(rank.count) listen\(rank.count == 1 ? "" : "s"), \(Fmt.duration(rank.seconds))")
        .accessibilityIdentifier("rank-" + rank.id)
    }
}

/// A name, its share of the whole, and a line for its share of the largest.
private struct ShareRow: View {
    let name: String
    let value: String
    let share: Double
    @Environment(\.pageScale) private var k
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 3 * k) {
            HStack(spacing: 8 * k) {
                PageText(name, .pageTracks, size: 11.5, color: skin.textPrimary).lineLimit(1)
                Spacer(minLength: 6)
                PageText(value, .pageDetails, size: 10.5, color: skin.textTertiary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    skin.textPrimary.opacity(0.07)
                    skin.textPrimary.opacity(0.32).frame(width: max(2, g.size.width * share))
                }
            }
            .frame(height: 2)
        }
    }
}
