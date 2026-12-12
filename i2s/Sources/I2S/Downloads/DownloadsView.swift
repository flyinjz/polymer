// Ported from meimei macOS/Views/Downloads/DownloadsView.swift: the Downloads window: Soulseek
// search, transfers, messages, sharing, and the network. Shows the setup walkthrough until setup
// is finished. The rail and the page are Customize elements (#downloadsNav, #downloadsPage, the
// log #downloadsLog); every row has an id (`dl-…`) and a right-click menu.
// Damage-only: a progress update changes one `TransferBox`; only its row, its folder's header,
// the Transfers count in the rail and the title bar's speeds read it.
//
// STATUS (wave 7a, 2026-12-11):
// Done: logic + fake network + store; window (⇧⌘D, title bar, palette; off → Settings → Sources), setup, search,
//   transfers, browse, sharing, network, messages, log, legal; screens downloads-* / window-downloads-1;
//   self-tests downloads-syntax/-store/-setup/-pages/-perf (20k results, progress damage).
// Next: compare every screen with Tests/Reference and fix spacing; settings-sources screen inside the Settings window.
// Gaps: no strikethrough text (line overlay), no caret position (completion at end), password in memory only.
import Polymer

extension SoulseekStore {
    /// A binding to one setting.
    func binding<T>(_ key: WritableKeyPath<SoulseekSettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: key] }, set: { self.settings[keyPath: key] = $0 })
    }

    /// "user\0path" for every download in the list, to mark results already requested. Reads
    /// only the list, never a transfer's progress.
    var transferKeys: Set<String> { Set(downloads.map { $0.user + "\u{0}" + $0.path }) }
}

struct DownloadsView: View {
    static let size = Size(width: 900, height: 580)
    let store: SoulseekStore
    var settings: AppSettings? = nil

    enum Section: Hashable {
        case search, transfers, messages, shares, network
        case browse(String)
    }

    @State var section: Section
    @State var logOpen: Bool
    /// Screens only: the search field's text, its key, completion and correction.
    var searchQuery: String? = nil
    var searchKey = false
    var searchAssist = false
    var searchCorrection: (String, String)? = nil
    var setupStep: SoulseekSetupView.Step = .overview
    @Environment(\.skin) private var skin

    init(store: SoulseekStore, settings: AppSettings? = nil, section: Section = .search, logOpen: Bool = false,
         searchQuery: String? = nil, searchKey: Bool = false, searchAssist: Bool = false, searchCorrection: (String, String)? = nil,
         setupStep: SoulseekSetupView.Step = .overview) {
        self.store = store
        self.settings = settings
        _section = State(initialValue: section)
        _logOpen = State(initialValue: logOpen)
        self.searchQuery = searchQuery
        self.searchKey = searchKey
        self.searchAssist = searchAssist
        self.searchCorrection = searchCorrection
        self.setupStep = setupStep
    }

    private var ready: Bool { store.settings.enabled && store.settings.setupComplete }

    var body: some View {
        let ready = self.ready
        return VStack(spacing: Corners.inset) {
            HStack(spacing: Corners.inset) {
                if ready {
                    rail
                        .frame(width: 196)
                        .frame(maxHeight: .infinity)
                        .frostedPane(skin, tint: 0.08)
                        .element(.downloadsNav)
                    page
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .clipped()
                        .frostedPane(skin, tint: 0.14)
                        .element(.downloadsPage)
                } else {
                    // Setup brings its own rail and content panes.
                    SoulseekSetupView(store: store, step: setupStep) { section = .search }
                }
            }
            .frame(maxHeight: .infinity)
            if logOpen && ready {
                LogConsole(store: store, onClose: toggleLog)
                    .element(.downloadsLog)
            }
        }
        .padding(EdgeInsets(top: TitleBand.height, leading: Corners.inset, bottom: Corners.inset, trailing: Corners.inset))
        .clipped()
        .overlay(VStack(spacing: 0) {
            WindowDragArea {
                HStack(spacing: 16) {
                    if settings?.data.systemWindowFrame != true { WindowSquares(closeOnly: true, prefix: "downloads") }
                    Spacer()
                    if ready { NetworkStats(store: store) }
                }
                .padding(EdgeInsets(top: 0, leading: TitleBand.controlsLeading, bottom: 0, trailing: TitleBand.controlsLeading))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0, opacity: 0.0001))
            }
            .frame(height: TitleBand.height)
            .accessibilityIdentifier("downloads-drag")
            Spacer()
        })
        .onKeyPress(phases: [.down]) { press in
            guard press.modifiers.contains(.command), press.key == KeyEquivalent("j") else { return .ignored }
            toggleLog()
            return .handled
        }
        .onChange(of: section, initial: true) { _, s in store.messagesVisible = s == .messages }
        .environment(\.appSettings, settings)
    }

    private func toggleLog() { logOpen.toggle() }

    // MARK: Rail

    private var rail: some View {
        VStack(alignment: .leading, spacing: 2) {
            SettingsNavRow(icon: "magnifyingglass", title: "Search", isSelected: section == .search,
                           trailingText: store.searches.isEmpty ? nil : "\(store.searches.count)", id: "dl-nav-search") { section = .search }
                .polymerContextMenu { [.action("Show Search") { section = .search }] }
            TransfersNavRow(store: store, isSelected: section == .transfers) { section = .transfers }
            SettingsNavRow(icon: "messages", title: "Messages", isSelected: section == .messages,
                           trailingText: store.unreadMessages == 0 ? nil : "\(store.unreadMessages)",
                           trailingIsOn: store.unreadMessages > 0, id: "dl-nav-messages") { section = .messages }
                .polymerContextMenu { [.action("Show Messages") { section = .messages }] }
            SettingsNavRow(icon: "folder.badge.plus", title: "Sharing", isSelected: section == .shares,
                           trailingText: store.settings.sharesNothing ? "none" : DLTime.count(store.sharedFiles),
                           trailingIsOn: store.settings.sharesNothing, id: "dl-nav-sharing") { section = .shares }
                .polymerContextMenu { [.action("Show Sharing") { section = .shares }] }
            SettingsNavRow(icon: "network", title: "Network", isSelected: section == .network, id: "dl-nav-network") { section = .network }
                .polymerContextMenu { [.action("Show Network") { section = .network }] }
            if !browsedUsers.isEmpty {
                Text("browsing").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                    .padding(EdgeInsets(top: 12, leading: 8, bottom: 2, trailing: 0))
                ForEach(browsedUsers, id: \.self) { user in
                    SettingsNavRow(icon: "person.fill", title: user, isSelected: section == .browse(user), id: "dl-nav-browse-\(user)") {
                        section = .browse(user)
                    }
                    .polymerContextMenu { userMenu(user) }
                }
            }
            if !store.settings.starredUsers.isEmpty {
                Text("starred").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                    .padding(EdgeInsets(top: 12, leading: 8, bottom: 2, trailing: 0))
                ForEach(Array(store.settings.starredUsers.prefix(12)), id: \.self) { user in
                    SettingsNavRow(icon: "star.fill", title: user, isSelected: section == .browse(user), id: "dl-nav-starred-\(user)") {
                        browse(user)
                    }
                    .polymerContextMenu { userMenu(user) }
                }
            }
            Spacer()
            RailNotice(store: store) { section = .messages }
            ConnectionStatus(store: store, logOpen: logOpen, onToggle: toggleLog)
        }
        .padding(10)
    }

    private func userMenu(_ user: String) -> [MenuEntry] {
        [.header(user),
         .action("Browse Their Files") { browse(user) },
         .action("Message") { store.startConversation(with: user); section = .messages },
         .action(store.isStarred(user) ? "Unstar User" : "Star User") { store.toggleStar(user) }]
    }

    private var browsedUsers: [String] { store.browsing.keys.filter { !store.isStarred($0) }.sorted() }

    private func browse(_ user: String) {
        store.browse(user)
        section = .browse(user)
    }

    @ViewBuilder
    private var page: some View {
        switch section {
        case .search:
            SearchPage(store: store, query: searchQuery, keyOpen: searchKey, showsAssist: searchAssist,
                       correction: searchCorrection, onBrowse: browse)
        case .transfers: TransfersPage(store: store) { section = .shares }
        case .messages: MessagesPage(store: store, onBrowse: browse)
        case .shares: scroll { SharingPage(store: store) }
        case .network: scroll { NetworkPage(store: store) }
        case .browse(let user):
            BrowsePage(store: store, user: user) {
                store.startConversation(with: user)
                section = .messages
            }
        }
    }

    private func scroll<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView { content().padding(20).frame(maxWidth: .infinity, alignment: .leading) }.clipped()
    }
}

/// The rail's Transfers row: the only part of the rail that follows transfers' states.
private struct TransfersNavRow: View {
    let store: SoulseekStore
    var isSelected: Bool
    var action: @MainActor () -> Void

    var body: some View {
        let states = store.downloads.map(\.value.state)
        let active = states.filter { !$0.isFinished }.count
        let failed = states.contains { if case .failed = $0 { return true } else { return false } }
        return SettingsNavRow(icon: "downloads", title: "Transfers", isSelected: isSelected,
                              trailingText: active == 0 ? nil : "\(active)", trailingIsOn: failed, id: "dl-nav-transfers", action: action)
            .polymerContextMenu { [.action("Show Transfers", action),
                                   .action("Retry Failed", enabled: failed) { store.retryAllFailed() },
                                   .action("Clear Finished") { store.clearFinished() }] }
    }
}

// MARK: - Transfers

private struct TransfersPage: View {
    let store: SoulseekStore
    var onShowSharing: @MainActor () -> Void
    @State private var showUploads = false
    /// Folders whose open/closed state the user flipped from the default
    /// (open while anything in them is unfinished, closed once all are done).
    @State private var flipped: Set<String> = []
    @Environment(\.skin) private var skin

    var body: some View {
        let boxes = showUploads ? store.uploads : store.downloads
        let groups = TransferGroupBoxes.make(boxes)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Transfers").styledFont(DialogType.font(17, bold: true)).foregroundStyle(skin.textPrimary)
                    TransfersSummary(store: store)
                }
                Spacer(minLength: 12)
                HStack(spacing: 6) {
                    RetryFailedButton(store: store)
                    PillButton(title: "Clear Finished", compact: true, id: "dl-clear-finished") { store.clearFinished() }
                    PillButton(title: "Open Folder", compact: true, id: "dl-open-folder") {
                        try? store.files.createDirectory(store.settings.downloadFolder)
                        Platform.workspace.open(store.settings.downloadFolder)
                    }
                }
            }
            .padding(EdgeInsets(top: 0, leading: 0, bottom: 2, trailing: 0))
            ChoiceChips(options: [("Downloads", store.downloads.count), ("Uploads", store.uploads.count)],
                        selected: showUploads ? 1 : 0, id: "dl-transfers-kind") { showUploads = $0 == 1 }
            if groups.isEmpty {
                VStack(spacing: 8) {
                    DLGlyph(showUploads ? "transfer.up" : "transfer.down", size: 22).foregroundStyle(skin.textTertiary.opacity(0.6))
                    Text(showUploads ? "Nothing sent yet" : "Nothing downloaded yet")
                        .styledFont(TypeScale.strong).foregroundStyle(skin.textSecondary)
                    Text(showUploads ? "Files other users take from your shares appear here."
                                     : "Pick files or folders in Search or a user's files to download them.")
                        .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("dl-transfers-empty")
            } else {
                VStack(spacing: 0) {
                    TransferColumnsHeader()
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(Array(groups.prefix(1000))) { group in
                                TransferGroupView(group: group, upload: showUploads, flipped: flipped.contains(group.id),
                                                  store: store, onShowSharing: onShowSharing) {
                                    if flipped.contains(group.id) { flipped.remove(group.id) } else { flipped.insert(group.id) }
                                }
                            }
                        }
                        .padding(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
                    }
                    .clipped()
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct RetryFailedButton: View {
    let store: SoulseekStore
    var body: some View {
        let failed = store.downloads.contains { if case .failed = $0.value.state { return true } else { return false } }
        return PillButton(title: "Retry Failed", compact: true, enabled: failed, id: "dl-retry-failed") { store.retryAllFailed() }
    }
}

/// "Saving to …", or what's moving and how fast.
private struct TransfersSummary: View {
    let store: SoulseekStore
    @Environment(\.skin) private var skin
    var body: some View {
        let active = store.downloads.map(\.value).filter { !$0.state.isFinished }
        let speed = active.reduce(0) { $0 + $1.speed }
        let text = active.isEmpty ? "Saving to " + DLTime.tilde(store.settings.downloadFolder) : "\(active.count) in progress · \(Format.speed(speed))"
        return Text(text).styledFont(DialogType.font(11)).foregroundStyle(skin.textTertiary).accessibilityIdentifier("dl-transfers-summary")
    }
}

/// The files of one remote folder, from one user.
struct TransferGroup: Identifiable {
    let user: String
    /// The remote folder's full path.
    let path: String
    var transfers: [SoulseekStore.Transfer]

    var id: String { user + "|" + path }
    var name: String { path.split(separator: "\\").last.map(String.init) ?? path }
    /// Where the folder sits on their side, without the folder itself.
    var parent: String { path.split(separator: "\\").dropLast().joined(separator: "\\") }

    var size: UInt64 { transfers.reduce(0) { $0 + $1.size } }
    var bytes: UInt64 { transfers.reduce(0) { $0 + ($1.localPath != nil ? $1.size : $1.bytes) } }
    var progress: Double { size == 0 ? 0 : min(1, Double(bytes) / Double(size)) }
    var speed: Double { transfers.reduce(0) { $0 + ($1.state == .downloading ? $1.speed : 0) } }
    var done: Int { transfers.filter { $0.localPath != nil }.count }
    var failed: [SoulseekStore.Transfer] { transfers.filter { if case .failed = $0.state { return true } else { return false } } }
    var moving: Bool { transfers.contains { $0.state == .downloading } }
    var allFinished: Bool { transfers.allSatisfy(\.state.isFinished) }
    var allDone: Bool { done == transfers.count }
    var unfinished: [SoulseekStore.Transfer] { transfers.filter { !$0.state.isFinished } }

    /// Groups a transfer list by user and folder, newest folder first, files in name order.
    static func make(_ list: [SoulseekStore.Transfer]) -> [TransferGroup] {
        TransferGroupBoxes.order(list, user: \.user, path: \.path).map { key, items in
            TransferGroup(user: key.user, path: key.path, transfers: items)
        }
    }
}

/// `TransferGroup` over boxes: the grouping reads only who and what, never progress.
struct TransferGroupBoxes: Identifiable {
    let user: String
    let path: String
    let boxes: [TransferBox]
    var id: String { user + "|" + path }

    @MainActor static func make(_ list: [TransferBox]) -> [TransferGroupBoxes] {
        order(list, user: \.user, path: \.path).map { TransferGroupBoxes(user: $0.0.user, path: $0.0.path, boxes: $0.1) }
    }

    static func order<T>(_ list: [T], user: KeyPath<T, String>, path: KeyPath<T, String>) -> [((user: String, path: String), [T])] {
        var order: [String] = []
        var groups: [String: ((user: String, path: String), [T])] = [:]
        for t in list {
            let p = t[keyPath: path]
            let folder = p.split(separator: "\\").dropLast().joined(separator: "\\")
            let key = t[keyPath: user] + "|" + folder
            if groups[key] == nil {
                order.append(key)
                groups[key] = ((t[keyPath: user], folder), [])
            }
            groups[key]!.1.append(t)
        }
        return order.map { key in
            var g = groups[key]!
            g.1.sort { Collation.compare($0[keyPath: path], $1[keyPath: path]) == .less }
            return g
        }
    }
}

private enum TransferColumns {
    static let lead = 16.0
    static let files = 52.0
    static let size = 72.0
    static let speed = 76.0
    static let status = 96.0
    static let actions = 70.0
}

private struct TransferColumnsHeader: View {
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 10) {
            Text("Folder").frame(maxWidth: .infinity, alignment: .leading)
            Text("Files").frame(width: TransferColumns.files, alignment: .trailing)
            Text("Size").frame(width: TransferColumns.size, alignment: .trailing)
            Text("Speed").frame(width: TransferColumns.speed, alignment: .trailing)
            Text("Status").frame(width: TransferColumns.status, alignment: .trailing)
            Color.clear.frame(width: TransferColumns.actions)
        }
        .styledFont(TypeScale.caption)
        .foregroundStyle(skin.textTertiary)
        .padding(EdgeInsets(top: 0, leading: 13, bottom: 6, trailing: 13))
        .accessibilityIdentifier("dl-transfer-columns")
    }
}

/// A folder of transfers: one summary line with the folder's progress,
/// and its files under it while open.
private struct TransferGroupView: View {
    var group: TransferGroupBoxes
    var upload: Bool
    /// The user flipped it from its default.
    var flipped: Bool
    let store: SoulseekStore
    var onShowSharing: @MainActor () -> Void
    var onToggle: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        let g = TransferGroup(user: group.user, path: group.path, transfers: group.boxes.map(\.value))
        let expanded = g.allFinished == flipped
        return VStack(alignment: .leading, spacing: 0) {
            header(g, expanded: expanded)
            if expanded {
                VStack(spacing: 0) {
                    ForEach(group.boxes.prefix(5000)) { box in
                        TransferFileRow(box: box, upload: upload, store: store, onShowSharing: onShowSharing)
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
            } else if let first = g.failed.first, case .failed(let why) = first.state {
                FailureLine(text: g.failed.count == 1 ? why : "\(g.failed.count) failed. \(why)",
                            sharing: why == SlskReasons.requiresSharing, onShowSharing: onShowSharing)
                    .padding(EdgeInsets(top: 0, leading: 12 + TransferColumns.lead * 2 + 20, bottom: 9, trailing: 12))
            }
        }
        .background(Color(white: 1, opacity: expanded ? 0.035 : hovering ? 0.03 : 0.015))
        .border(Color(white: 1, opacity: expanded ? 0.12 : 0.07), width: 1)
        .clipped()
        .onHover { hovering = $0 }
        .accessibilityIdentifier("dl-transfer-group-" + group.id)
        .polymerContextMenu { menu(g, expanded: expanded) }
    }

    private func header(_ g: TransferGroup, expanded: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                DLGlyph(expanded ? "chevron.down" : "chevron.right", size: 8)
                    .foregroundStyle(hovering ? skin.textSecondary : skin.textTertiary)
                    .frame(width: TransferColumns.lead)
                DLGlyph(stateGlyph(g), size: 12)
                    .foregroundStyle(stateColor(g))
                    .frame(width: TransferColumns.lead)
                VStack(alignment: .leading, spacing: 2) {
                    Text(g.name.isEmpty ? "Top level" : g.name)
                        .styledFont(TypeScale.strong).foregroundStyle(skin.textPrimary)
                        .lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 0) {
                        Text((upload ? "to " : "from ") + g.user).foregroundStyle(skin.textSecondary).layoutPriority(1)
                        if !g.parent.isEmpty {
                            Text("  " + g.parent.replacing("\\", with: " / "))
                                .foregroundStyle(skin.textTertiary).truncationMode(.head)
                        }
                    }
                    .styledFont(TypeScale.caption).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(g.done)/\(g.transfers.count)")
                    .frame(width: TransferColumns.files, alignment: .trailing)
                    .foregroundStyle(skin.textSecondary)
                Text(Format.bytes(g.size))
                    .frame(width: TransferColumns.size, alignment: .trailing)
                    .foregroundStyle(skin.textSecondary)
                Text(g.speed > 0 ? Format.speed(g.speed) : "")
                    .frame(width: TransferColumns.speed, alignment: .trailing)
                    .foregroundStyle(skin.textSecondary)
                StatusLogButton(text: status(g), strong: g.moving, color: g.moving ? skin.textPrimary : statusColor(g),
                                title: g.name, subtitle: (upload ? "to " : "from ") + g.user,
                                ids: g.transfers.map(\.id), upload: upload, store: store, id: "dl-transfer-status-" + group.id)
                    .frame(width: TransferColumns.status, alignment: .trailing)
                actions(g).frame(width: TransferColumns.actions, alignment: .trailing)
            }
            .styledFont(TypeScale.caption)
            .monospacedDigit()
            .lineLimit(1)
            .padding(EdgeInsets(top: 9, leading: 12, bottom: 7, trailing: 12))
            let bar = !g.allFinished && g.bytes > 0
            DLProgress(fraction: g.progress)
                .frame(height: 2)
                .padding(EdgeInsets(top: 0, leading: 12 + TransferColumns.lead * 2 + 20, bottom: 7, trailing: 12 + TransferColumns.actions + 10))
                .opacity(bar ? 1 : 0)
                .frame(height: bar ? 10 : 2, alignment: .top)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
    }

    private func stateGlyph(_ g: TransferGroup) -> String {
        if g.moving { return upload ? "transfer.up" : "transfer.down" }
        if g.allDone { return "transfer.done" }
        if g.allFinished { return "transfer.failed" }
        return "transfer.queued"
    }

    private func stateColor(_ g: TransferGroup) -> Color {
        if g.moving { return skin.accent }
        if g.allFinished && !g.failed.isEmpty { return skin.accent.opacity(0.85) }
        return skin.textTertiary
    }

    private func statusColor(_ g: TransferGroup) -> Color { g.allFinished && !g.failed.isEmpty ? skin.accent.opacity(0.9) : skin.textSecondary }

    private func status(_ g: TransferGroup) -> String {
        if g.moving { return upload ? "sending" : "\(Int(g.progress * 100))%" }
        if g.allDone { return "done" }
        if g.allFinished { return g.failed.count == g.transfers.count ? "failed" : "\(g.failed.count) failed" }
        let places = g.unfinished.compactMap { t -> Int? in if case .remoteQueued(let p) = t.state { return p } else { return nil } }
        if let first = places.filter({ $0 > 0 }).min() { return "their queue #\(first)" }
        if !places.isEmpty { return "their queue" }
        if g.unfinished.contains(where: { $0.state == .connecting }) { return "connecting" }
        if g.unfinished.contains(where: { $0.state == .requesting }) { return "requested" }
        return "waiting"
    }

    private func actions(_ g: TransferGroup) -> some View {
        HStack(spacing: 0) {
            if !upload && !g.failed.isEmpty {
                RowAction(glyph: "arrow.counterclockwise", help: "Retry the failed files", id: "dl-group-retry") {
                    store.retry(Set(g.failed.map(\.id)))
                }
            }
            if g.done > 0 {
                RowAction(glyph: "folder.open", help: "Show in Finder", id: "dl-group-reveal") { store.reveal(g.transfers) }
            }
            if !upload {
                RowAction(glyph: g.allFinished ? "trash" : "xmark.circle.fill",
                          help: g.allFinished ? "Remove from the list" : "Cancel the remaining files", id: "dl-group-cancel") {
                    store.cancel(Set((g.allFinished ? g.transfers : g.unfinished).map(\.id)))
                }
            }
        }
        .opacity(hovering ? 1 : 0.5)
    }

    private func menu(_ g: TransferGroup, expanded: Bool) -> [MenuEntry] {
        var entries: [MenuEntry] = [.header(g.name)]
        if !upload && !g.failed.isEmpty {
            entries.append(.action("Retry Failed") { store.retry(Set(g.failed.map(\.id))) })
        }
        if g.done > 0 {
            entries.append(.action("Show in Finder") { store.reveal(g.transfers) })
        }
        entries.append(.action(expanded ? "Fold Up" : "Show Files", onToggle))
        entries += [.divider, .header(g.user), .action("Browse Their Files") { store.browse(g.user) }]
        if !upload {
            entries.append(.divider)
            if !g.unfinished.isEmpty {
                entries.append(.action("Cancel Remaining", destructive: true) { store.cancel(Set(g.unfinished.map(\.id))) })
            }
            entries.append(.action("Remove from List", destructive: !g.allFinished) { store.cancel(Set(g.transfers.map(\.id))) })
        }
        return entries
    }
}

/// One file inside an open folder; redraws only when its own transfer changes.
private struct TransferFileRow: View, Equatable {
    let box: TransferBox
    var upload: Bool
    let store: SoulseekStore
    var onShowSharing: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    nonisolated static func == (a: Self, b: Self) -> Bool { a.box === b.box && a.upload == b.upload }

    var body: some View {
        let transfer = box.value
        let isMoving = transfer.state == .downloading
        let isFailed: Bool = { if case .failed = transfer.state { return true } else { return false } }()
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Color.clear.frame(width: TransferColumns.lead, height: 1)
                DLGlyph(glyph(transfer), size: 10)
                    .foregroundStyle(glyphColor(transfer))
                    .frame(width: TransferColumns.lead)
                Text(transfer.name)
                    .foregroundStyle(transfer.localPath != nil ? skin.textSecondary : skin.textPrimary)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(transfer.name)
                Text(Format.bytes(transfer.size))
                    .frame(width: TransferColumns.size, alignment: .trailing)
                    .foregroundStyle(skin.textTertiary)
                    .help(isMoving ? "\(Format.bytes(transfer.bytes)) of \(Format.bytes(transfer.size))" : "")
                Text(isMoving ? Format.speed(transfer.speed) : "")
                    .frame(width: TransferColumns.speed, alignment: .trailing)
                    .foregroundStyle(skin.textTertiary)
                StatusLogButton(text: tag(transfer), strong: false,
                                color: isFailed ? skin.accent.opacity(0.9) : isMoving ? skin.textPrimary : skin.textTertiary,
                                title: transfer.name, subtitle: (upload ? "to " : "from ") + transfer.user,
                                ids: [transfer.id], upload: upload, store: store, id: "dl-transfer-file-status")
                    .frame(width: TransferColumns.status, alignment: .trailing)
                actions(transfer, isFailed: isFailed).frame(width: TransferColumns.actions, alignment: .trailing)
            }
            .styledFont(TypeScale.caption)
            .monospacedDigit()
            .lineLimit(1)
            if isMoving || (transfer.bytes > 0 && !transfer.state.isFinished) {
                DLProgress(fraction: transfer.progress)
                    .frame(height: 1.5)
                    .padding(EdgeInsets(top: 0, leading: TransferColumns.lead * 2 + 20, bottom: 0, trailing: TransferColumns.actions + 10))
            }
            if case .failed(let why) = transfer.state {
                FailureLine(text: why, sharing: why == SlskReasons.requiresSharing, onShowSharing: onShowSharing)
                    .padding(EdgeInsets(top: 0, leading: TransferColumns.lead * 2 + 20, bottom: 0, trailing: 0))
            }
        }
        .padding(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
        .background(Color(white: 1, opacity: hovering ? 0.04 : 0))
        .onHover { hovering = $0 }
        .accessibilityIdentifier("dl-transfer-\(transfer.name)")
        .polymerContextMenu { menu(transfer, isFailed: isFailed) }
    }

    private func glyph(_ t: SoulseekStore.Transfer) -> String {
        switch t.state {
        case .downloading: return upload ? "transfer.up" : "transfer.down"
        case .done: return "transfer.done"
        case .failed: return "transfer.failed"
        default: return "transfer.queued"
        }
    }

    private func glyphColor(_ t: SoulseekStore.Transfer) -> Color {
        switch t.state {
        case .downloading: return skin.accent
        case .failed: return skin.accent.opacity(0.85)
        default: return skin.textTertiary
        }
    }

    private func tag(_ t: SoulseekStore.Transfer) -> String {
        switch t.state {
        case .queued: return "waiting"
        case .requesting: return "requested"
        case .remoteQueued(let place): return place > 0 ? "their queue #\(place)" : "their queue"
        case .connecting: return "connecting"
        case .downloading: return upload ? "sending" : "\(Int(t.progress * 100))%"
        case .done: return "done"
        case .failed: return "failed"
        }
    }

    private func actions(_ t: SoulseekStore.Transfer, isFailed: Bool) -> some View {
        HStack(spacing: 0) {
            if !upload, isFailed {
                RowAction(glyph: "arrow.counterclockwise", help: "Retry", id: "dl-file-retry") { store.retry(t.id) }
            }
            if t.localPath != nil {
                RowAction(glyph: "folder.open", help: "Show in Finder", id: "dl-file-reveal") { store.reveal(t) }
            }
            if !upload {
                RowAction(glyph: t.state.isFinished ? "trash" : "xmark.circle.fill",
                          help: t.state.isFinished ? "Remove from the list" : "Cancel", id: "dl-file-cancel") { store.cancel(t.id) }
            }
        }
        .opacity(hovering ? 1 : 0)
    }

    private func menu(_ t: SoulseekStore.Transfer, isFailed: Bool) -> [MenuEntry] {
        var entries: [MenuEntry] = [.header(t.name)]
        if !upload, isFailed { entries.append(.action("Retry") { store.retry(t.id) }) }
        if t.localPath != nil { entries.append(.action("Show in Finder") { store.reveal(t) }) }
        entries += [.divider, .header(t.user), .action("Browse Their Files") { store.browse(t.user) }]
        if !upload {
            entries += [.divider, .action(t.state.isFinished ? "Remove from List" : "Cancel Download", destructive: !t.state.isFinished) { store.cancel(t.id) }]
        }
        return entries
    }
}

/// A transfer's status; click it for the history of that bar.
private struct StatusLogButton: View {
    var text: String
    var strong: Bool
    var color: Color
    var title: String
    var subtitle: String
    var ids: [UUID]
    var upload: Bool
    let store: SoulseekStore
    var id: String
    @State private var showing = false
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button { showing.toggle() } label: {
            Text(text)
                .styledFont(strong ? TypeScale.strong : TypeScale.caption)
                .monospacedDigit()
                .foregroundStyle(hovering || showing ? skin.textPrimary : color)
                .lineLimit(1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Show every update for this " + (ids.count > 1 ? "folder" : "file"))
        .accessibilityIdentifier(id)
        .polymerPopover(isPresented: $showing, minWidth: 400, maxWidth: 400, alignment: .bottom) {
            TransferHistory(title: title, subtitle: subtitle, ids: ids, upload: upload, store: store)
        }
    }
}

/// Every update a transfer's bar showed: added, requested, their queue,
/// connecting, progress every tenth, finished or failed. For a folder, all
/// of its files' updates in order, each with the file it was about.
struct TransferHistory: View {
    var title: String
    var subtitle: String
    var ids: [UUID]
    var upload: Bool
    let store: SoulseekStore
    @Environment(\.skin) private var skin

    private struct Line: Identifiable {
        let id: UUID
        let time: Date
        let event: String
        let detail: String
        let file: String?
        let bad: Bool
    }

    private var lines: [Line] {
        let wanted = Set(ids)
        let list = (upload ? store.uploads : store.downloads).filter { wanted.contains($0.id) }.map(\.value)
        let folder = ids.count > 1
        return list.flatMap { t in
            t.history.map { Line(id: $0.id, time: $0.time, event: $0.event, detail: $0.detail, file: folder ? t.name : nil, bad: $0.bad) }
        }
        .sorted { $0.time < $1.time }
    }

    private func grid(_ lines: [Line]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(lines) { line in
                HStack(alignment: .top, spacing: 12) {
                    Text(DLTime.clock(line.time)).foregroundStyle(skin.textTertiary).frame(width: 60, alignment: .leading)
                    Text(line.event).foregroundStyle(line.bad ? skin.accent : skin.textPrimary).frame(width: 84, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        if let file = line.file {
                            Text(file).foregroundStyle(skin.textSecondary).lineLimit(1).truncationMode(.middle)
                        }
                        if !line.detail.isEmpty {
                            Text(line.detail).foregroundStyle(line.file == nil ? skin.textSecondary : skin.textTertiary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .styledFont(TypeScale.mono(11))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        let lines = self.lines
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).styledFont(TypeScale.strong).foregroundStyle(skin.textPrimary).lineLimit(1).truncationMode(.middle)
                Text(subtitle + "  ·  \(lines.count) update" + (lines.count == 1 ? "" : "s"))
                    .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
            }
            .padding(EdgeInsets(top: 12, leading: 14, bottom: 10, trailing: 14))
            Color(white: 1, opacity: 0.08).frame(height: 1)
            if lines.isEmpty {
                Text("No updates yet.").styledFont(TypeScale.mono(11)).foregroundStyle(skin.textTertiary).padding(14)
            } else {
                ScrollView { grid(lines) }
                    .frame(height: min(300, lines.reduce(28.0) { $0 + ($1.file == nil ? 18 : 32) }))
                    .clipped()
            }
        }
        .frame(width: 400)
        .background(Color(white: 0, opacity: 0.35))
        .accessibilityIdentifier("dl-transfer-history")
        .polymerContextMenu {
            [.action("Copy History") {
                Platform.clipboard.setString(lines.map { DLTime.clock($0.time) + "  " + $0.event + "  " + $0.detail }.joined(separator: "\n"))
            }]
        }
    }
}

/// Why a transfer failed, with a way to the Sharing settings when that's the reason.
private struct FailureLine: View {
    var text: String
    var sharing: Bool
    var onShowSharing: @MainActor () -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(text).styledFont(TypeScale.caption).foregroundStyle(skin.accent.opacity(0.9))
            if sharing {
                TextAction(title: "Sharing Settings", action: onShowSharing)
            }
        }
        .polymerContextMenu { [.action("Copy Reason") { Platform.clipboard.setString(text) }] + (sharing ? [.action("Sharing Settings", onShowSharing)] : []) }
    }
}

// MARK: - Browse

private struct BrowsePage: View {
    let store: SoulseekStore
    var user: String
    var onMessage: @MainActor () -> Void
    @State private var expanded: Set<String> = []
    @State private var filter = ""
    /// The filter as applied: follows the field a moment after typing stops,
    /// so a long list isn't searched on every keystroke.
    @State private var applied = ""
    @State private var pending: Task<Void, Never>?
    @Environment(\.skin) private var skin

    /// Rows drawn at most; the filter narrows the rest.
    private static let rowLimit = 5000

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LibraryHeader(title: user, subtitle: subtitle) {
                HStack(spacing: 6) {
                    PillButton(title: "Message", compact: true, id: "dl-browse-message") { onMessage() }
                    PillButton(title: store.isStarred(user) ? "Unstar" : "Star", compact: true, id: "dl-browse-star") { store.toggleStar(user) }
                    PillButton(title: "Refresh", compact: true, id: "dl-browse-refresh") { store.browse(user) }
                }
            }
            switch store.browsing[user] {
            case .loading?, nil:
                FileListRequest(store: store, user: user, failed: false)
            case .failed?:
                NoFileList(store: store, user: user, onMessage: onMessage)
            case .loaded(let list)?:
                let shown = store.browseMatches(user, list, applied)
                HStack(alignment: .top, spacing: 12) {
                    FormField(title: "Filter", text: $filter, placeholder: "")
                        .frame(maxWidth: 360)
                        .accessibilityIdentifier("dl-browse-filter")
                        .onChange(of: filter) { _, value in
                            pending?.cancel()
                            pending = Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(140))
                                guard !Task.isCancelled else { return }
                                applied = value
                            }
                        }
                    if !applied.isEmpty {
                        Text("\(shown.count) of \(list.groups.count) folders").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                    }
                    if shown.count > Self.rowLimit {
                        Text("Showing the first \(Format.grouped(Self.rowLimit)); filter to narrow")
                            .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                    }
                }
                let queued = store.transferKeys
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(shown.prefix(Self.rowLimit))) { group in
                            ResultGroupRow(group: group, expanded: expanded.contains(group.id), queued: queued, showsPeer: false,
                                           onToggle: { if expanded.contains(group.id) { expanded.remove(group.id) } else { expanded.insert(group.id) } },
                                           onDownload: { store.download($0, from: user) },
                                           onBrowse: {})
                        }
                    }
                }
                .clipped()
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var subtitle: String {
        if case .loaded(let list)? = store.browsing[user] {
            return "\(Format.grouped(list.groups.count)) folders · \(Format.grouped(list.fileCount)) files"
        }
        return "Shared files"
    }
}

// MARK: - Sharing

struct SharingPage: View {
    let store: SoulseekStore
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LibraryHeader(title: "Sharing", subtitle: subtitle) {
                if store.indexingShares { Text("indexing").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary) }
            }
            if store.settings.sharesNothing {
                LibraryGroupBox(title: "not sharing") {
                    Text("Many users upload only to peers who share files. Requests to those users will be declined.")
                        .styledFont(TypeScale.body).foregroundStyle(skin.textSecondary)
                    PillButton(title: "Share Download Folder", prominent: true, compact: true, id: "dl-share-downloads") { store.settings.shareDownloads = true }
                        .padding(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
                }
            }
            LibraryGroupBox(title: "shared folders") {
                SettingsToggleRow(title: "Download folder", subtitle: "Completed downloads.", isOn: store.binding(\.shareDownloads),
                                  id: "dl-share-download-folder")
                SettingsToggleRow(title: "Library folders", subtitle: "All folders in the i2s library.", isOn: store.binding(\.shareLibrary),
                                  id: "dl-share-library")
                ForEach(store.settings.extraShares, id: \.self) { path in
                    HStack {
                        DLGlyph("folder.badge.plus", size: 11).foregroundStyle(skin.textTertiary)
                        Text(DLTime.tilde(path)).styledFont(TypeScale.body).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        PillButton(title: "Remove", compact: true, id: "dl-share-remove") { store.settings.extraShares.removeAll { $0 == path } }
                    }
                    .padding(vertical: 4)
                    .accessibilityIdentifier("dl-share-" + path)
                    .polymerContextMenu { [.action("Stop Sharing", destructive: true) { store.settings.extraShares.removeAll { $0 == path } },
                                           .action("Show in Finder") { Platform.workspace.reveal(path) }] }
                }
                PillButton(title: "Add Folder…", compact: true, id: "dl-share-add") { Self.chooseFolder(store) }
                    .padding(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
            }
            LibraryGroupBox(title: "details") {
                SpecRow(label: "visibility", value: "Shared files can be browsed and downloaded by any Soulseek user")
                SpecRow(label: "partial files", value: "Never shared")
                SpecRow(label: "index", value: "Rebuilt when folders change and after each completed download")
            }
        }
        .frame(maxWidth: 620, alignment: .leading)
    }

    private var subtitle: String {
        store.settings.sharesNothing ? "No folders shared" : "\(DLTime.count(store.sharedFiles)) files in \(DLTime.count(store.sharedFolders)) folders"
    }

    @MainActor static func chooseFolder(_ store: SoulseekStore) {
        Platform.fileDialogs.openFolder(FileDialogOptions(title: "Share Folder")) { path in
            if let path, !store.settings.extraShares.contains(path) { store.settings.extraShares.append(path) }
        }
    }
}

// MARK: - Network

/// The account, the route Raven takes, transfer limits, and turning
/// Soulseek off. The session's log is in the panel under the window.
private struct NetworkPage: View {
    let store: SoulseekStore
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LibraryHeader(title: "Network", subtitle: statusLine) {
                HStack(spacing: 6) {
                    if store.status == .online || store.status == .connecting {
                        PillButton(title: "Disconnect", compact: true, id: "dl-disconnect") { store.disconnect() }
                    } else {
                        PillButton(title: "Connect", prominent: true, compact: true, id: "dl-connect") { store.connect() }
                    }
                }
            }
            LibraryGroupBox(title: "account") {
                HStack(spacing: 12) {
                    NetworkGlyph(state: store.glyphState, size: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.settings.username.isEmpty ? "Not signed in" : store.settings.username).styledFont(TypeScale.strong)
                        Text(accountDetail).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                    }
                    Spacer()
                    PillButton(title: "Sign Out", compact: true, id: "dl-sign-out") { store.signOut(); store.settings.setupComplete = false }
                }
                .padding(vertical: 4)
                .accessibilityIdentifier("dl-account")
                .polymerContextMenu { [.action("Copy Username") { Platform.clipboard.setString(store.settings.username) },
                                       .action("Sign Out", destructive: true) { store.signOut(); store.settings.setupComplete = false }] }
                SettingsToggleRow(title: "Connect at launch", subtitle: "Signs in when i2s opens, along the route below.",
                                  isOn: store.binding(\.connectOnLaunch), id: "dl-connect-at-launch")
            }
            NetworkForm(store: store)
            HStack {
                Spacer()
                PillButton(title: "Reconnect to Apply", compact: true, id: "dl-reconnect") { store.connect() }
            }
            LibraryGroupBox(title: "transfers") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Download folder").styledFont(TypeScale.body)
                        Text(DLTime.tilde(store.settings.downloadFolder))
                            .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    PillButton(title: "Change…", compact: true, id: "dl-change-folder") { Self.chooseDownloadFolder(store) }
                }
                .padding(vertical: 4)
                .accessibilityIdentifier("dl-download-folder")
                .polymerContextMenu { [.action("Show in Finder") { Platform.workspace.open(store.settings.downloadFolder) },
                                       .action("Change…") { Self.chooseDownloadFolder(store) }] }
                SettingsToggleRow(title: "Preserve remote folder structure", subtitle: "Each download is saved inside the folder name used by the uploader.",
                                  isOn: store.binding(\.keepFolders), id: "dl-keep-folders")
                stepper("Concurrent requests", key: \.maxActiveDownloads, range: 1...20, note: "Download requests sent at a time.")
                stepper("Upload slots", key: \.uploadSlots, range: 1...20, note: "Simultaneous uploads to other users.")
            }
            LibraryGroupBox {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Disable Soulseek").styledFont(TypeScale.body)
                        Text("Disconnects and closes Downloads. The account and downloaded files are kept.")
                            .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                    }
                    Spacer()
                    PillButton(title: "Disable", compact: true, id: "dl-disable") { store.turnOff() }
                }
            }
            LegalLink()
        }
        .frame(maxWidth: 620, alignment: .leading)
    }

    /// Downloads stay in app data unless the user picks another folder (never written into the library by i2s itself).
    @MainActor static func chooseDownloadFolder(_ store: SoulseekStore) {
        Platform.fileDialogs.openFolder(FileDialogOptions(title: "Download Folder", directory: store.settings.downloadFolder)) { path in
            if let path { store.settings.downloadFolder = path }
        }
    }

    private var statusLine: String {
        switch store.status {
        case .online: return store.greeting.isEmpty ? "Online" : "Online · " + store.greeting.prefix(120)
        case .connecting: return "Connecting"
        case .off: return "Not connected"
        case .offline(let why): return why
        }
    }

    private var accountDetail: String {
        var parts: [String] = []
        switch store.status {
        case .online: parts.append("Signed in to \(store.serverAddress)")
        case .connecting: parts.append("Connecting to \(store.serverAddress)")
        default: parts.append(store.serverAddress)
        }
        if let seen = store.seenAs, store.status == .online { parts.append("seen as \(seen)") }
        if let port = store.listeningPort { parts.append("listening on \(port)") }
        return parts.joined(separator: " · ")
    }

    private func stepper(_ title: String, key: WritableKeyPath<SoulseekSettings, Int>, range: ClosedRange<Int>, note: String) -> some View {
        let value = store.settings[keyPath: key]
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).styledFont(TypeScale.body)
                Text(note).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
            }
            Spacer()
            SegmentBar(items: [
                SegmentBar.Item(glyph: Glyph.role("minus.circle"), enabled: value > range.lowerBound) { store.settings[keyPath: key] -= 1 },
                SegmentBar.Item(title: "\(value)", enabled: false) {},
                SegmentBar.Item(glyph: Glyph.role("plus"), enabled: value < range.upperBound) { store.settings[keyPath: key] += 1 },
            ])
            .frame(width: 110)
        }
        .padding(vertical: 4)
        .accessibilityIdentifier("dl-" + settingsSlug(title))
        .polymerContextMenu { [.action("Reset to Default") { store.settings[keyPath: key] = SoulseekSettings()[keyPath: key] }] }
    }
}

// MARK: - File list request

/// While a user's file list is on its way: what Raven is doing for this
/// request, line by line as the engine reports it, how long it has taken,
/// and how much of the list has arrived once it starts coming in.
private struct FileListRequest: View {
    let store: SoulseekStore
    var user: String
    var failed: Bool
    /// Only the trace panel (the error screen's "Show Trace").
    var traceOnly = false
    @State private var open: Set<String> = []
    @Environment(\.skin) private var skin

    /// After this long without the list starting to arrive, say what that can mean.
    private static let patience = 15.0
    private static let shownFolders = 4

    private var started: Date { store.browseStarted[user] ?? store.clock() }
    private var progress: SoulseekStore.ListProgress? { store.browseProgress[user] }

    /// The engine's lines about this user since the request.
    private var steps: [(time: Date, event: String, detail: String, kind: SoulseekStore.LogLine.Kind)] {
        let prefix = user + "  "
        let since = started.addingTimeInterval(-1)
        return store.sessionLog.suffix(400).compactMap { line in
            guard line.topic == .peer, line.time >= since, line.text.hasPrefix(prefix) else { return nil }
            let parts = SessionLog.split(String(line.text.dropFirst(prefix.count)), joiner: "  ")
            let bad = parts.event == "unreachable" || parts.event == "closed" || parts.event == "no address"
            return (line.time, parts.event, parts.detail, bad ? .error : line.kind)
        }
    }

    private func row(_ time: Date, _ event: String, _ eventColor: Color, _ detail: String, cursor: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(DLTime.clock(time)).foregroundStyle(skin.textTertiary).frame(width: 60, alignment: .leading)
            Text(event).foregroundStyle(eventColor).frame(width: 110, alignment: .leading)
            HStack(spacing: 6) {
                Text(detail).foregroundStyle(skin.textSecondary).lineLimit(1).truncationMode(.middle)
                if cursor { Cursor() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var tracePanel: some View {
        let steps = self.steps
        return VStack(alignment: .leading, spacing: 0) {
            Text("Trace").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary).padding(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<steps.count) { i in
                    let step = steps[i]
                    row(step.time, step.event, step.kind == .error ? skin.accent : skin.textPrimary, step.detail,
                        cursor: i == steps.count - 1 && progress == nil && !failed)
                }
                if let progress, !failed {
                    row(store.clock(), "receiving", skin.textPrimary,
                        "\(Format.bytes(UInt64(progress.received))) of \(Format.bytes(UInt64(progress.total)))", cursor: true)
                }
                if steps.isEmpty && progress == nil && !failed {
                    row(started, "waiting", skin.textPrimary, "for the network", cursor: true)
                }
            }
            .styledFont(TypeScale.mono(11))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0, opacity: 0.22))
        .border(Color(white: 1, opacity: 0.08), width: 1)
        .accessibilityIdentifier("dl-browse-trace")
        .polymerContextMenu { [.action("Copy Trace") {
            Platform.clipboard.setString(steps.map { DLTime.clock($0.time) + "  " + $0.event + "  " + $0.detail }.joined(separator: "\n"))
        }] }
    }

    var body: some View {
        Group {
            if traceOnly { tracePanel } else { request }
        }
    }

    private var request: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    Text(title).styledFont(TypeScale.strong).foregroundStyle(failed ? skin.accent : skin.textPrimary)
                    Spacer(minLength: 12)
                    if !failed {
                        TimelineView(.periodic(by: 1)) { _ in
                            Text(DLTime.elapsed(store.clock().timeIntervalSince(started)))
                                .styledFont(TypeScale.mono(11)).monospacedDigit().foregroundStyle(skin.textTertiary)
                        }
                    }
                }
                if failed {
                    DLProgress(fraction: 1, tint: skin.accent.opacity(0.5)).frame(height: 3)
                } else {
                    DLProgress(fraction: progress?.fraction).frame(height: 3)
                }
                if !failed && progress == nil {
                    TimelineView(.periodic(by: 1)) { _ in
                        let late = store.clock().timeIntervalSince(started) > Self.patience
                        Text(late ? Self.lateNote : caption).styledFont(TypeScale.caption)
                            .foregroundStyle(late ? skin.textSecondary : skin.textTertiary)
                    }
                } else {
                    Text(caption).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                }
            }
            tracePanel
            seenInSearches
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
        .accessibilityIdentifier("dl-browse-request")
    }

    /// Their folders already in your search results, so there's something to
    /// take while the full list is on its way.
    @ViewBuilder
    private var seenInSearches: some View {
        let groups = knownGroups
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 0) {
                    Text("In your search results").foregroundStyle(skin.textTertiary)
                    if let peer = groups.first {
                        Text("   " + [Format.speed(Double(peer.speed)), peer.freeSlot ? "free slot" : "queue \(peer.queue)"]
                            .joined(separator: " · ")).foregroundStyle(skin.textTertiary)
                    }
                    Spacer(minLength: 8)
                    if groups.count > Self.shownFolders {
                        Text("\(groups.count - Self.shownFolders) more in Search").foregroundStyle(skin.textTertiary)
                    }
                }
                .styledFont(TypeScale.caption)
                let queued = store.transferKeys
                VStack(spacing: 3) {
                    ForEach(Array(groups.prefix(Self.shownFolders))) { group in
                        ResultGroupRow(group: group, expanded: open.contains(group.id), queued: queued, showsPeer: false,
                                       onToggle: { if open.contains(group.id) { open.remove(group.id) } else { open.insert(group.id) } },
                                       onDownload: { store.download($0, from: user) }, onBrowse: {})
                    }
                }
            }
        }
    }

    private var knownGroups: [SoulseekStore.SearchGroup] {
        var seen = Set<String>()
        return store.searches.flatMap(\.groups).filter { $0.user == user && seen.insert($0.folder).inserted }
    }

    private static let lateNote = "No answer yet. Large shares take a while to send, and some users can't be reached from here at all. The request stays open; you can leave this page."

    private var title: String {
        if failed { return "File list unavailable" }
        if progress != nil { return "Receiving the file list" }
        return "Requesting the file list"
    }

    private var caption: String {
        if failed { return "\(user) didn't send a file list. They may be offline, not sharing, or unreachable from this network. Refresh asks again." }
        if let progress { return "\(Int(progress.fraction * 100))%  ·  \(Format.bytes(UInt64(progress.received))) of \(Format.bytes(UInt64(progress.total)))" }
        return "Asking \(user) for the list of everything they share."
    }

    /// A terminal block cursor, blinking on and off (no fade).
    private struct Cursor: View {
        @Environment(\.skin) private var skin
        var body: some View {
            TimelineView(.periodic(by: 0.55)) { ctx in
                skin.textPrimary.opacity(0.8)
                    .frame(width: 6, height: 11)
                    .opacity(Int(ctx.time / 0.55) % 2 == 0 ? 1 : 0)
            }
        }
    }
}

/// When a user's file list doesn't come: a question mark, what probably
/// happened, and what to do next. The trace opens in a popover, so the
/// page never changes size.
private struct NoFileList: View {
    let store: SoulseekStore
    var user: String
    var onMessage: @MainActor () -> Void
    @State private var showsTrace = false
    @Environment(\.skin) private var skin

    private var events: [String] {
        let prefix = user + "  "
        let since = (store.browseStarted[user] ?? Date(timeIntervalSinceReferenceDate: -1e12)).addingTimeInterval(-1)
        return store.sessionLog.suffix(400).compactMap { line in
            guard line.topic == .peer, line.time >= since, line.text.hasPrefix(prefix) else { return nil }
            return SessionLog.split(String(line.text.dropFirst(prefix.count)), joiner: "  ").event
        }
    }

    private var reason: (headline: String, body: String, code: String) {
        let events = self.events
        let waited = store.browseStarted[user].map { Int(store.clock().timeIntervalSince($0)) }
        let after = waited.map { " · after \($0) s" } ?? ""
        if events.contains("no address") {
            return ("Nobody's home.",
                    "The server has no address for \(user). They're offline, or their client isn't accepting connections right now.",
                    "no address" + after)
        }
        if events.contains("unreachable") {
            return ("Can't get through.",
                    "\(user) is online, but neither side could open a connection. Their router, or this network, is turning it away.",
                    "unreachable" + after)
        }
        if events.contains("closed") {
            return ("They hung up.",
                    "\(user) closed the connection before the list arrived. They may have quit, or their client gave up on a large list.",
                    "connection closed" + after)
        }
        return ("No file list.",
                "\(user) didn't send a list of their files. They may not be sharing anything, or the list couldn't be read.",
                "nothing received" + after)
    }

    var body: some View {
        let reason = self.reason
        return VStack(alignment: .center, spacing: 0) {
            Text("?")
                .styledFont(TypeScale.light(64))
                .foregroundStyle(skin.textTertiary)
                .frame(width: 112, height: 112)
                .border(Color(white: 1, opacity: 0.12), width: 1)
                .fuiCorners(skin)
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 28, trailing: 0))
            Text(reason.headline)
                .styledFont(SettingsType.font(30, bold: true))
                .foregroundStyle(skin.textPrimary)
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
            Text(reason.body)
                .styledFont(TypeScale.body).foregroundStyle(skin.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
            Text(reason.code)
                .styledFont(TypeScale.mono(11)).foregroundStyle(skin.textTertiary)
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 0))
            HStack(spacing: 8) {
                PillButton(title: "Try Again", prominent: true, id: "dl-browse-retry") { store.browse(user) }
                PillButton(title: "Leave a Message", id: "dl-browse-leave-message", action: onMessage)
                    .help("The server keeps messages for offline users until they sign in.")
                TextAction(title: "Show Trace", id: "dl-browse-show-trace") { showsTrace.toggle() }
                    .padding(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 0))
                    .polymerPopover(isPresented: $showsTrace, minWidth: 520, maxWidth: 520, alignment: .bottom) {
                        FileListRequest(store: store, user: user, failed: true, traceOnly: true)
                            .frame(width: 520)
                            .background(Color(white: 0, opacity: 0.35))
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 40, trailing: 0))
        .accessibilityIdentifier("dl-browse-failed")
        .polymerContextMenu { [.action("Try Again") { store.browse(user) }, .action("Leave a Message", onMessage),
                               .action("Show Trace") { showsTrace = true }] }
    }
}

// MARK: - Title bar

/// Download and upload speed and open peer connections.
private struct NetworkStats: View {
    let store: SoulseekStore
    @Environment(\.skin) private var skin

    var body: some View {
        let online = store.status == .online
        return HStack(spacing: 14) {
            stat("↓", online ? Format.speed(store.downloadSpeed) : "–")
            stat("↑", online ? Format.speed(store.uploadSpeed) : "–")
            stat(store.connections == 1 ? "connection" : "connections", online ? "\(store.connections)" : "–", valueFirst: true)
        }
        .help("Download speed, upload speed, open peer connections")
        .accessibilityIdentifier("dl-network-stats")
        .polymerContextMenu { [online ? .action("Disconnect") { store.disconnect() } : .action("Connect") { store.connect() }] }
    }

    private func stat(_ label: String, _ value: String, valueFirst: Bool = false) -> some View {
        HStack(spacing: 5) {
            if valueFirst {
                Text(value).foregroundStyle(skin.textSecondary)
                Text(label).foregroundStyle(skin.textTertiary)
            } else {
                Text(label).foregroundStyle(skin.textTertiary)
                Text(value).foregroundStyle(skin.textSecondary)
            }
        }
        .styledFont(TypeScale.caption)
        .lineLimit(1)
    }
}
