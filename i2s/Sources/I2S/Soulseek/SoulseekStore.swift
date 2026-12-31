// What the Find Music page shows and what outlives a launch: the account, searches, and everything asked for.
// `<data>/Soulseek/state.json` holds it; the password is in the Keychain; unfinished files are in
// `<data>/Soulseek/Incoming`, so the music folder only ever sees whole ones.
//
// The engine (SlskEngine) lives off the main actor. Orders go to it one after another through `orders`;
// what happened comes back through `events`, which `drain` applies here. Answers to a search go past the main actor to
// `sort`, which hands over finished lists.
//
// Nobody is told more than they need: i2s is online only while Find Music is open, something is on its way or the listener
// shares (`launch`, `visit`, `rest`).
import Polymer

@MainActor @Observable
final class SoulseekStore {
    enum Connection: Equatable {
        case off, connecting, on
        /// Tries again by itself at this time (`Platform.clock.uptime`, seconds).
        case waiting(until: Double)
        /// Needs the listener: the words say why.
        case refused(String)
    }

    /// What is kept between launches.
    struct Saved: Codable, Equatable, Sendable {
        var name = ""
        /// The first setup was gone through to its end.
        var ready = false
        /// Where finished music goes; nil: "Downloads" in the music folder.
        var folder: String?
        var sharing = false
        var slots = 2
        var quality = FoundQuality.any
        var freeOnly = false
        var order = FoundOrder.best
        var recent: [String] = []
        var batches: [SavedBatch] = []
        var nextID = 1
        // Optional: files from before them have none.
        /// The listener went offline and means to stay so.
        var offline: Bool?
        /// Searches are not written down.
        var forgetful: Bool?
        var blocked: [String]?
    }
    struct SavedBatch: Codable, Equatable, Sendable { var id: Int; var title: String; var artist: String; var added: Double; var items: [SavedItem] }
    struct SavedItem: Codable, Equatable, Sendable {
        var id: Int; var file: SlskFile; var sources: [Source]; var source: Int
        /// Where it belongs, or where it is once `done`.
        var target: String
        var done = false, paused = false, failed: String?
        var received: UInt64 = 0
    }
    struct Source: Codable, Equatable, Hashable, Sendable { var user: String; var path: SlskPath }

    enum ItemState: Equatable {
        /// To be asked for, not before this time.
        case waiting(Double)
        case asking, queued(Int?), starting, running, paused, done
        case failed(String)
        var isOver: Bool { switch self { case .done, .failed: true; default: false } }
        var isMoving: Bool { self == .running || self == .starting }
    }

    /// One file on its way here.
    @MainActor @Observable
    final class Item: Identifiable {
        let id: Int
        let file: SlskFile
        @ObservationIgnored var sources: [Source]
        @ObservationIgnored var refused: Set<Int> = []
        @ObservationIgnored var tries = 0
        /// Seconds in a row it waited in line, or hardly moved.
        @ObservationIgnored var stuck = 0
        @ObservationIgnored var before: UInt64 = 0
        fileprivate(set) var source: Int
        fileprivate(set) var target: String
        fileprivate(set) var state: ItemState
        fileprivate(set) var received: UInt64
        fileprivate(set) var size: UInt64
        /// Bytes a second, evened out.
        fileprivate(set) var speed = 0.0

        init(_ s: SavedItem) {
            id = s.id; file = s.file; sources = s.sources; source = min(s.source, max(0, s.sources.count - 1)); target = s.target
            state = s.done ? .done : s.paused ? .paused : s.failed.map { .failed($0) } ?? .waiting(0)
            size = s.file.size; received = s.done ? s.file.size : s.received
        }
        var user: String { sources[source].user }
        var name: FoundName { FoundName(file: file) }
        var fraction: Double { size == 0 ? 0 : min(1, Double(received) / Double(size)) }
        fileprivate var saved: SavedItem {
            var s = SavedItem(id: id, file: file, sources: sources, source: source, target: target, received: received)
            switch state { case .done: s.done = true; case .paused: s.paused = true; case .failed(let why): s.failed = why; default: break }
            return s
        }
    }

    /// An album, or one song, asked for at once.
    @MainActor @Observable
    final class Batch: Identifiable {
        let id: Int, title: String, artist: String, added: Double
        fileprivate(set) var items: [Item]
        init(_ s: SavedBatch) { id = s.id; title = s.title; artist = s.artist; added = s.added; items = s.items.map(Item.init) }
        var music: [Item] { items.filter(\.file.isMusic) }
        var size: UInt64 { items.reduce(0) { $0 + $1.size } }
        var received: UInt64 { items.reduce(0) { $0 + $1.received } }
        var speed: Double { items.reduce(0) { $0 + $1.speed } }
        var isDone: Bool { items.allSatisfy { $0.state == .done } }
        var isOver: Bool { items.allSatisfy(\.state.isOver) }
        var isPaused: Bool { !isOver && items.allSatisfy { $0.state.isOver || $0.state == .paused } }
        var folder: String { items.first.map { Path.parent($0.target) } ?? "" }
        fileprivate var saved: SavedBatch { SavedBatch(id: id, title: title, artist: artist, added: added, items: items.map(\.saved)) }
    }

    /// One search and what has come back.
    @MainActor @Observable
    final class Search {
        let text: String, token: UInt32
        fileprivate(set) var began: Double
        fileprivate(set) var found: [FoundMusic] = []
        fileprivate(set) var people = 0
        fileprivate(set) var total = 0
        fileprivate(set) var isOver = false
        /// It waits for the connection until then.
        fileprivate(set) var isSent = false
        /// While the pointer is over the list nothing moves; new finds go to the end.
        @ObservationIgnored var held = false
        init(text: String, token: UInt32, began: Double) { self.text = text; self.token = token; self.began = began }
        fileprivate func take(_ list: [FoundMusic], people: Int, total: Int) {
            self.people = people; self.total = total
            guard held else { found = list; return }
            let place = Dictionary(uniqueKeysWithValues: found.enumerated().map { ($1.id, $0) })
            found = list.enumerated().sorted { (place[$0.element.id] ?? .max, $0.offset) < (place[$1.element.id] ?? .max, $1.offset) }.map(\.element)
        }
    }

    /// Everything one person shares.
    @MainActor @Observable
    final class Person: Identifiable {
        let name: String
        nonisolated var id: String { name }
        fileprivate(set) var folders: [SlskFolder] = []
        /// 0...1 while the list is on its way; nil once here or failed.
        fileprivate(set) var progress: Double? = 0
        fileprivate(set) var failed = false
        init(_ name: String) { self.name = name }
    }

    private(set) var connection = Connection.off
    private(set) var saved = Saved()
    private(set) var search: Search?
    /// Newest first.
    private(set) var batches: [Batch] = []
    private(set) var uploads: [SlskUpload] = []
    private(set) var people: [Person] = []
    /// Whether others can reach this computer; nil until known.
    private(set) var isReachable: Bool?
    /// The computer's password store would not take the password: only this run knows it.
    private(set) var isPasswordUnsaved = false
    /// Whether the page is on the screen.
    @ObservationIgnored var isShown: @MainActor () -> Bool = { false }

    let library: MusicLibrary
    /// Where the page was left.
    let page = FindMusicState()
    @ObservationIgnored private let folder: String?
    @ObservationIgnored private let files: any FileSystem
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let engine: SlskEngine
    @ObservationIgnored private let events = AsyncInbox<Note>()
    @ObservationIgnored private let way: Way
    @ObservationIgnored private let orders = AsyncInbox<@Sendable (SlskEngine) async -> Void>()
    @ObservationIgnored private var account: SlskAccount?
    @ObservationIgnored private var timer: ClockTimer?
    @ObservationIgnored private let sorting = AsyncInbox<Sorting>()
    @ObservationIgnored private var losses = 0
    /// When it last had a reason to be online.
    @ObservationIgnored var resting = 0.0
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private let saves = SaveQueue()
    @ObservationIgnored private var sharedRevision = -1
    @ObservationIgnored private var lastToken = UInt32.random(in: 1...900_000)
    /// The server and ports (checks use their own).
    @ObservationIgnored var makeAccount: (_ name: String, _ password: String) -> SlskAccount = { SlskAccount(name: $0, password: $1) }

    private enum Note: Sendable {
        case event(SlskEvent), password(name: String, String?), kept(Bool)
        case found([FoundMusic], token: UInt32, people: Int, total: Int)
    }
    /// What `sort` is told.
    private enum Sorting: Sendable { case begin(UInt32, Filter), filter(Filter), reply(SlskReply), without(String), show }
    private struct Filter: Sendable { var quality: FoundQuality, freeOnly: Bool, order: FoundOrder }

    /// Lets the engine's thread find the store without keeping it.
    @MainActor private final class Way { weak var store: SoulseekStore? }

    /// `folder`: the app's data folder; nil keeps everything in memory.
    init(library: MusicLibrary, folder: String?, files: any FileSystem = Platform.files, sockets: any Sockets = Platform.sockets,
         secrets: any SecretStore = Platform.secrets) {
        self.library = library; self.folder = folder.map { Path.join($0, "Soulseek") }; self.files = files; self.secrets = secrets
        let events = events, sorting = sorting, way = Way()
        self.way = way
        engine = SlskEngine(sockets: sockets, files: files) { e in
            if case .reply(let r) = e { sorting.put(.reply(r)); return }
            events.put(.event(e))
            Task { @MainActor in way.store?.drain() }
        }
        Task.detached { await Self.sort(sorting) { events.put($0); Task { @MainActor in way.store?.drain() } } }
        let engine = engine, orders = orders
        Task.detached { while let order = await orders.take() { await order(engine) } }
        way.store = self
        load()
    }

    private func order(_ work: @escaping @Sendable (SlskEngine) async -> Void) { orders.put(work) }
    private var now: Double { Platform.clock.uptime / .seconds(1) }

    // MARK: Account

    var isSetUp: Bool { saved.ready && !saved.name.isEmpty }
    func finishSetup() { saved.ready = true; save() }
    var isOn: Bool { connection == .on }

    /// What is wrong with a name, or nil.
    static func problem(name: String) -> String? {
        if name.isEmpty { return "Choose a name." }
        if name.count > 30 { return "Names have at most 30 letters." }
        if name.first == " " || name.last == " " { return "A name can't start or end with a space." }
        if !name.unicodeScalars.allSatisfy({ (32...126).contains($0.value) }) { return "Use plain letters, numbers and signs." }
        return nil
    }

    /// Twenty letters and digits no person would guess.
    static func newPassword() -> String {
        let letters = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<20).map { _ in letters.randomElement()! })
    }

    /// Signs in with this name; a name nobody has becomes the listener's. `password` nil makes one.
    func signIn(name: String, password: String?) {
        if let problem = Self.problem(name: name) { connection = .refused(problem); return }
        // Asked again before an answer came: the password it was asked with.
        let a = makeAccount(name, password ?? (account?.name == name ? account?.password : nil) ?? Self.newPassword())
        account = a
        losses = 0
        connect()
    }

    /// At launch: signs in only for what is still on its way, or to share.
    func launch() {
        guard isSetUp, saved.offline != true, saved.sharing || active.contains(where: { !$0.isPaused }) else { return }
        start()
    }

    /// The page was opened.
    func visit() {
        guard isSetUp, saved.offline != true, connection == .off else { return }
        start()
    }

    /// Goes offline and stays so, also at the next launch.
    func stayOffline() { saved.offline = true; disconnect() }
    func toggleOnline() { if connection == .off { start() } else { stayOffline() } }

    /// Once a second: ten minutes without the page, a file on its way or sharing, and the network needn't know we are here.
    private func rest() {
        if isShown() || saved.sharing || active.contains(where: { !$0.isPaused }) || uploads.contains(where: \.isActive) { resting = now }
        else if now - resting > 600 { disconnect() }
    }

    /// Signs in with the account that was set up.
    func start() {
        if saved.offline != nil { saved.offline = nil; save() }
        guard !saved.name.isEmpty, connection == .off else { return }
        connection = .connecting
        let secrets = secrets, name = saved.name, events = events, way = way
        Task.detached {
            events.put(.password(name: name, secrets.secret("soulseek:" + name)))
            await way.store?.drain()
        }
    }

    private func resume(_ name: String, _ password: String?) {
        guard connection == .connecting, account == nil else { return }
        guard let password else { connection = .refused("Your password isn't in the Keychain any more. Enter it to sign in."); return }
        account = makeAccount(name, password)
        connect()
    }

    /// Tries now, whatever it was waiting for.
    func connectNow() {
        if account == nil { connection = .off; start() } else { losses = 0; connect() }
    }

    private func connect() {
        guard let account else { return }
        connection = .connecting
        run()
        order { await $0.signIn(account) }
    }

    /// Goes offline; what was asked for waits for the next time.
    func disconnect() {
        order { await $0.signOut() }
        connection = .off
        for i in batches.flatMap(\.items) where !i.state.isOver && i.state != .paused { i.state = .waiting(0); i.speed = 0 }
        uploads.removeAll { !$0.isOver }
        search?.isOver = true
        people.removeAll { $0.progress != nil }
        account = nil
        isPasswordUnsaved = false
        timer?.cancel(); timer = nil
        save()
    }

    /// Forgets the account on this computer, and who and what was looked for. Downloaded music stays.
    func forget() {
        let name = saved.name, secrets = secrets
        for b in batches where !b.isOver { cancel(b) }
        disconnect()
        Task.detached { secrets.setSecret("soulseek:" + name, nil) }
        saved.name = ""; saved.ready = false; saved.recent = []; saved.blocked = nil
        batches = []; uploads = []; search = nil; people = []
        let none: Set<String> = []
        order { await $0.block(none) }
        save()
    }

    /// The password for this account, to use it in another app.
    var password: String? { account?.password }

    private func run() {
        guard timer == nil else { return }
        resting = now
        timer = Platform.clock.schedule(after: .seconds(1), repeating: .seconds(1)) { [weak self] in self?.tick() }
    }

    // MARK: Events

    /// Takes what the engine has said since the last time.
    func drain() {
        for n in events.drain() {
            switch n {
            case .event(let e): apply(e)
            case .password(let name, let p): resume(name, p)
            case .kept(let kept): isPasswordUnsaved = !kept
            case .found(let list, let token, let people, let total): if let s = search, s.token == token { s.take(list, people: people, total: total) }
            }
        }
    }

    private func apply(_ event: SlskEvent) {
        switch event {
        case .signedIn(let port):
            guard let account else { return }
            connection = .on
            isReachable = port != nil
            losses = 0
            if saved.name != account.name { saved.name = account.name; search = nil }
            let secrets = secrets, events = events, way = way
            Task.detached {
                let known = secrets.secret("soulseek:" + account.name) == account.password
                events.put(.kept(known || secrets.setSecret("soulseek:" + account.name, account.password)))
                await way.store?.drain()
            }
            let blocked = Set(saved.blocked ?? [])
            order { await $0.block(blocked) }
            if let s = search, !s.isSent { send(s) }
            sharedRevision = -1
            for i in batches.flatMap(\.items) { if case .waiting = i.state { i.state = .waiting(0) } }
            save()
            tick()
        case .refused(let why):
            switch why {
            case .unreachable: wait()
            case .password: connection = .refused(isSetUp && saved.name == account?.name ? "That password is wrong." : "Somebody already has that name. Try another one, or enter its password if it is yours.")
            case .name: connection = .refused("That name isn't allowed. Try plain letters and numbers.")
            case .version: connection = .refused("The network no longer accepts this version of i2s.")
            case .other(let text): connection = .refused("The network said: \(Self.brief(text))")
            }
        case .offline: wait()
        case .replaced:
            connection = .refused("You signed in with this name somewhere else.")
        case .reply: break                       // goes to `sort`
        case .download(let id, let state, let received, let size):
            guard let (b, i) = item(id), !i.state.isOver, i.state != .paused else { return }
            if received > i.received { i.tries = 0 }
            i.received = received; i.size = size
            switch state {
            case .asking: i.state = .asking
            case .queued(let place): i.state = .queued(place)
            case .starting: i.state = .starting
            case .running: if i.state != .running { i.state = .running; i.before = received }; return
            case .done(let path):
                i.state = .done; i.target = path; i.speed = 0
                if b.isOver { finished(b) }
            case .failed(let why): failed(i, why)
            }
            dirty = true
        case .upload(let u):
            if let k = uploads.firstIndex(where: { $0.id == u.id }) { uploads[k] = u } else { uploads.insert(u, at: 0) }
            let over = uploads.filter(\.isOver)
            if over.count > 30, let last = over.last { uploads.removeAll { $0.id == last.id } }
        case .presence(let user, let online):
            guard online else { return }
            for i in batches.flatMap(\.items) where i.user == user { if case .waiting(let t) = i.state, t > now { i.state = .waiting(now) } }
        case .shares(let user, let folders):
            guard let p = people.first(where: { $0.name == user }) else { return }
            p.progress = nil
            p.failed = folders == nil
            p.folders = (folders ?? []).filter { $0.files.contains(where: \.isMusic) }
        case .sharesProgress(let user, let f): people.first { $0.name == user }?.progress = f
        case .folder(let user, let path, let folders): whole(user, path, folders)
        }
    }

    private func wait() {
        let pause = [5.0, 15, 60, 300][min(losses, 3)]
        losses += 1
        connection = .waiting(until: now + pause)
        for i in batches.flatMap(\.items) where i.state == .asking { i.state = .waiting(0) }
    }

    /// Once a second while an account is in use.
    func tick() {
        let t = now
        if case .waiting(let until) = connection, t >= until { connect() }
        if let s = search {
            if s.isSent, !s.isOver, t - s.began > 45 { s.isOver = true; order { await $0.endSearch() } }
        }
        for b in batches {
            for i in b.items {
                switch i.state {
                case .running:
                    let new = Double(i.received >= i.before ? i.received - i.before : 0)
                    i.before = i.received
                    i.speed = i.speed == 0 ? new : i.speed * 0.7 + new * 0.3
                    i.stuck = i.speed < 20_000 ? i.stuck + 1 : 0
                case .waiting(let when) where isOn && t >= when: ask(i)
                case .queued: i.stuck += 1
                default: i.stuck = 0; if i.speed != 0 { i.speed = 0 }
                }
            }
            if isOn, !b.isOver { hurry(b) }
        }
        if isOn { updateShares() }
        // Places in line move all the time; what is written down can be a few seconds old.
        if dirty, t - wrote > 5 { save() }
        rest()
    }
    @ObservationIgnored private var wrote = 0.0

    /// Who has sent everything asked of them helps with what waits elsewhere: a song in line, or one that hardly moves.
    private func hurry(_ b: Batch) {
        guard b.items.contains(where: { $0.stuck > 15 }) else { return }
        let busy = Set(batches.flatMap(\.items).filter { !$0.state.isOver && $0.state != .paused }.map(\.user))
        var free = Set(b.items.filter { $0.state == .done }.map(\.user)).subtracting(busy)
        for i in b.items where i.stuck > 15 {
            guard let next = i.sources.indices.first(where: { !i.refused.contains($0) && free.contains(i.sources[$0].user) }) else { continue }
            free.remove(i.sources[next].user)
            let id = i.id, part = part(i)
            order { await $0.cancel(id, part: part, keep: true) }
            i.source = next; i.stuck = 0; i.speed = 0
            ask(i)
        }
    }

    // MARK: Search

    func search(_ text: String) {
        let text = text.trimmingSpaces
        guard !text.isEmpty else { return }
        lastToken += 1
        let s = Search(text: text, token: lastToken, began: now)
        search = s
        sorting.put(.begin(s.token, filter))
        if saved.forgetful != true { saved.recent = [text] + saved.recent.filter { Collation.fold($0) != Collation.fold(text) }.prefix(11) }
        save()
        if isOn { send(s) } else if connection == .off { start() }
    }

    private func send(_ s: Search) {
        s.isSent = true
        s.began = now
        let text = s.text, token = s.token
        order { await $0.search(text, token: token) }
    }

    func clearSearch() { search = nil; order { await $0.endSearch() } }
    var remembersSearches: Bool {
        get { saved.forgetful != true }
        set { saved.forgetful = newValue ? nil : true; if !newValue { saved.recent = [] }; save() }
    }
    func forgetSearches() { saved.recent = []; save() }

    func setFilter(_ change: (inout Saved) -> Void) {
        change(&saved)
        save()
        search?.held = false
        sorting.put(.filter(filter))
    }
    private var filter: Filter { Filter(quality: saved.quality, freeOnly: saved.freeOnly, order: saved.order) }

    /// Turns answers into lists for as long as the store lives: the first find at once, then what is new four times a second.
    @concurrent private static func sort(_ work: AsyncInbox<Sorting>, _ tell: @Sendable (Note) -> Void) async {
        var index = FoundIndex(), token: UInt32 = 0, filter = Filter(quality: .any, freeOnly: false, order: .best), isWaiting = false
        func show() { tell(.found(index.list(filter.quality, freeOnly: filter.freeOnly, filter.order), token: token, people: index.people.count, total: index.all.count)) }
        while let w = await work.take() {
            switch w {
            case .begin(let t, let f): index = FoundIndex(); token = t; filter = f
            case .filter(let f): filter = f; show()
            case .without(let user): index.remove(user); show()
            case .show: isWaiting = false; show()
            case .reply(let r):
                guard r.token == token, index.people.count < 1500 else { continue }
                let isFirst = index.all.isEmpty
                index.add(r)
                if isFirst { show() } else if !isWaiting {
                    isWaiting = true
                    Task { try? await Task.sleep(for: .milliseconds(250)); work.put(.show) }
                }
            }
        }
    }

    // MARK: People

    var blocked: [String] { saved.blocked ?? [] }

    /// They get nothing from us, and nothing of theirs is shown or fetched.
    func block(_ user: String) {
        guard !blocked.contains(user) else { return }
        saved.blocked = (blocked + [user]).sorted { Collation.fold($0) < Collation.fold($1) }
        if page.tab == .person(user) { page.tab = .search }
        people.removeAll { $0.name == user }
        sorting.put(.without(user))
        for i in batches.flatMap(\.items) where i.user == user { if case .waiting = i.state { failed(i, .denied("Blocked")) } }   // the engine ends the rest
        tellBlocked()
    }
    func unblock(_ user: String) { saved.blocked?.removeAll { $0 == user }; tellBlocked() }
    private func tellBlocked() {
        save()
        let users = Set(blocked)
        order { await $0.block(users) }
    }

    func browse(_ user: String) {
        guard isOn else { return }
        if let p = people.first(where: { $0.name == user }) {
            guard p.failed else { return }
            p.failed = false; p.progress = 0
        } else { people.append(Person(user)) }
        order { await $0.browse(user) }
    }
    func close(_ person: Person) { people.removeAll { $0 === person } }

    // MARK: Downloads

    var downloadFolder: String { saved.folder ?? Path.join(library.musicFolder, "Downloads") }
    /// Whether music saved there shows in the library by itself.
    var folderIsInLibrary: Bool { library.roots.contains { downloadFolder == $0 || downloadFolder.hasPrefix($0 + "/") } }
    func setFolder(_ path: String?) { saved.folder = path; save() }

    var active: [Batch] { batches.filter { !$0.isOver } }
    var speed: Double { batches.reduce(0) { $0 + $1.speed } }

    /// How far a find is already on its way or here; nil when never asked for.
    func batch(for found: FoundMusic) -> Batch? {
        // Every row asks this: most are done after their sizes, which all copies have in common.
        let now = [batches.count, batches.first?.id ?? 0, saved.nextID]
        if sizes.of != now { sizes = (now, Set(batches.flatMap(\.items).map(\.file.size))) }
        guard found.copies[0].files.contains(where: { sizes.all.contains($0.size) }) else { return nil }
        let files = Set(found.copies.flatMap { c in c.files.map { Source(user: c.user, path: $0.path) } })
        return batches.first { $0.items.contains { i in i.sources.contains { files.contains($0) } } }
    }

    @ObservationIgnored private var sizes: (of: [Int], all: Set<UInt64>) = ([], [])

    @discardableResult
    func download(_ found: FoundMusic, only: Set<SlskFile>? = nil) -> Batch? {
        // Other people's copies stand in, file by file, matched by size. Several who can send right away, none much slower than
        // the first, each get a share of the songs: everybody sends one at a time, so three people are three times as fast.
        let copies = found.copies.filter { !blocked.contains($0.user) }
        guard let first = copies.first else { return nil }
        let wanted = first.files.filter { only?.contains($0) ?? true }
        let quick = first.free ? copies.prefix(12).filter { $0.free && $0.speed >= first.speed / 3 }.prefix(4).count : 1
        return add(found.name, wanted.enumerated().map { n, f in
            let turn = n % quick
            let order = turn == 0 ? copies : [copies.filter { $0.free && $0.speed >= first.speed / 3 }[turn]] + copies
            var sources: [Source] = []
            for c in order.prefix(40) {
                if let g = c.files.first(where: { $0.size == f.size && $0.kind == f.kind }), !sources.contains(where: { $0.user == c.user }) { sources.append(Source(user: c.user, path: g.path)) }
            }
            return (f, sources)
        }, album: found.isAlbum)
    }

    /// Files out of somebody's list.
    @discardableResult
    func download(_ files: [SlskFile], from user: String, folder: SlskPath) -> Batch? {
        add(files.count == 1 ? FoundName(file: files[0]) : FoundName(folder: folder.text), files.map { ($0, [Source(user: user, path: $0.path)]) }, album: files.count > 1)
    }

    /// Asks for the folder a song is in; it comes as an album.
    func downloadWhole(_ found: FoundMusic) {
        let copy = found.copies[0], path = SlskPath(copy.files[0].path.folder, latin1: copy.files[0].path.latin1)
        wanted.insert(copy.user + "\n" + path.text)
        order { await $0.folder(copy.user, path) }
    }
    @ObservationIgnored private var wanted: Set<String> = []

    private func whole(_ user: String, _ path: String, _ folders: [SlskFolder]) {
        guard wanted.remove(user + "\n" + path) != nil else { return }
        // Only what was asked for, and no more than an album could be.
        let files = folders.filter { $0.path.text == path || $0.path.text.hasPrefix(path + "\\") }.flatMap(\.files).filter { $0.size > 0 && ($0.isMusic || SlskFile.extras.contains($0.kind)) }.prefix(500).map { $0 }
        if !files.isEmpty { download(files, from: user, folder: SlskPath(path)) }
    }

    private func add(_ name: FoundName, _ files: [(SlskFile, [Source])], album: Bool) -> Batch? {
        let known = Set(batches.flatMap(\.items).filter { !$0.state.isOver }.flatMap(\.sources))
        let files = files.filter { f, s in (f.isMusic || SlskFile.extras.contains(f.kind)) && !s.isEmpty && !known.contains(s[0]) }
        guard !files.isEmpty else { return nil }
        let title = (name.artist.isEmpty ? "" : name.artist + " - ") + name.title
        let place = album ? Path.join(downloadFolder, Self.safe(title)) : downloadFolder
        var taken: Set<String> = []
        let items = files.map { f, sources in
            let disc = f.path.folder.split(separator: "\\").last.map(String.init) ?? ""
            let within = album && FoundName.isDisc(disc) ? Path.join(place, Self.safe(disc)) : place
            var target = Path.join(within, Self.safe(f.name))
            var n = 2
            while !taken.insert(target.lowercased()).inserted { target = Path.join(within, "\(n) " + Self.safe(f.name)); n += 1 }
            saved.nextID += 1
            return SavedItem(id: saved.nextID, file: f, sources: sources, source: 0, target: target)
        }
        saved.nextID += 1
        let b = Batch(SavedBatch(id: saved.nextID, title: name.title, artist: name.artist, added: Platform.clock.wallTime, items: items))
        batches.insert(b, at: 0)
        save()
        tick()
        return b
    }

    /// A file or folder name from somebody else, made harmless: one part, no hidden or special names.
    static func safe(_ name: String) -> String {
        var s = ""
        for u in name.unicodeScalars where !SlskPath.isHidden(u) {
            s.unicodeScalars.append("/\\:*?\"<>|".unicodeScalars.contains(u) ? "_" : u)
        }
        while let f = s.first, f == "." || f == " " { s.removeFirst() }
        while let l = s.last, l == "." || l == " " { s.removeLast() }
        // File systems stop at 255 bytes; the extension stays.
        if s.utf8.count > 200 {
            let kind = s.lastIndex(of: ".").map { String(s[$0...]) }.flatMap { $0.utf8.count <= 8 ? $0 : nil } ?? ""
            while s.utf8.count > 200 - kind.utf8.count { s.removeLast() }
            s += kind
        }
        let stem = s.prefix { $0 != "." }.uppercased()
        if ["CON", "PRN", "AUX", "NUL"].contains(stem) || (stem.count == 4 && (stem.hasPrefix("COM") || stem.hasPrefix("LPT")) && stem.last!.isNumber) { s = "_" + s }
        return s.isEmpty ? "Unnamed" : s
    }

    private func item(_ id: Int) -> (Batch, Item)? {
        for b in batches { if let i = b.items.first(where: { $0.id == id }) { return (b, i) } }
        return nil
    }

    private func part(_ i: Item) -> String { Path.join(folder ?? Path.join(Platform.paths.temp, "i2s"), "Incoming", "\(i.id).part") }

    private func ask(_ i: Item) {
        let id = i.id, s = i.sources[i.source], size = i.size, target = i.target, part = part(i)
        i.state = .asking
        order { await $0.download(id, s.user, s.path, size: size, to: target, part: part) }
    }

    /// The next person with the same file, the same one again later, or the reason it can't be had.
    private func failed(_ i: Item, _ why: SlskFailure) {
        i.speed = 0
        switch why {
        case .disk(let error): i.state = .failed("Couldn't save it: \(error)"); return
        case .lost where i.tries < 3:
            i.state = .waiting(now + [3, 15, 60][i.tries])
            i.tries += 1
            return
        case .denied(let reason):
            i.refused.insert(i.source)
            if let next = i.sources.indices.first(where: { !i.refused.contains($0) }) { i.source = next; i.state = .waiting(now) } else {
                i.state = .failed(Self.plain(reason))
                i.refused = []
            }
            return
        case .unreachable, .lost: break
        }
        i.tries = 0
        i.refused.insert(i.source)
        if let next = i.sources.indices.first(where: { !i.refused.contains($0) }) { i.source = next; i.state = .waiting(now) } else {
            // Nobody can be reached: ask again in a while, or as soon as they are back (`.presence`).
            i.refused = []
            i.state = .waiting(now + 300)
        }
    }

    /// A refusal, in plain words.
    static func plain(_ reason: String) -> String {
        let r = reason.lowercased()
        if r == "blocked" { return "You blocked them" }
        if r.contains("not the file") { return "It wasn't the file they listed" }
        if r.contains("banned") { return "They don't send to you" }
        if r.contains("not shared") || r.contains("not available") { return "No longer shared" }
        if r.contains("too many") { return "Too many files asked of them at once" }
        if r.contains("share") || r.contains("leech") { return "They only send to people who share" }
        if r.contains("shutdown") { return "They are going offline" }
        return reason.isEmpty || r == "cancelled" ? "They declined" : "They declined: " + brief(reason)
    }
    /// Words from somebody else, on one short line.
    private static func brief(_ s: String) -> String { let p = SlskPath.plain(s); return p.count > 80 ? p.prefix(80) + "\u{2026}" : p }

    private func finished(_ b: Batch) {
        let done = b.music.count { $0.state == .done }
        guard done > 0 else { return }
        if folderIsInLibrary { let library = library, place = b.folder; Task { await library.rescan(only: [place]) } }
        Platform.notifications.post(LocalNotification(id: "download-\(b.id)", title: b.title,
                                                      body: b.isDone ? "Ready to play" : "\(done) of \(b.music.count) songs ready"))
    }

    func pause(_ b: Batch) {
        for i in b.items where !i.state.isOver && i.state != .paused {
            i.state = .paused; i.speed = 0
            let id = i.id, part = part(i)
            order { await $0.cancel(id, part: part, keep: true) }
        }
        save()
    }

    /// Goes on with what is paused, and tries what failed again.
    func resume(_ b: Batch) {
        for i in b.items {
            switch i.state { case .paused, .failed: i.state = .waiting(0); i.tries = 0; i.refused = []; default: break }
        }
        save(); tick()
    }

    /// Stops and forgets it. Finished songs stay.
    func cancel(_ b: Batch) {
        for i in b.items where i.state != .done {
            let id = i.id, part = part(i)
            order { await $0.cancel(id, part: part, keep: false) }
        }
        batches.removeAll { $0 === b }
        save()
    }

    /// Takes finished ones off the list; the files stay.
    func clearFinished() { batches.removeAll(where: \.isDone); uploads.removeAll(where: \.isOver); save() }

    // MARK: Sharing

    func setSharing(_ on: Bool) { saved.sharing = on; sharedRevision = -1; save(); if isOn { updateShares() } }
    func setSlots(_ n: Int) { saved.slots = max(1, min(8, n)); sharedRevision = -1; save(); if isOn { updateShares() } }
    func stop(_ u: SlskUpload) { let id = u.id; order { await $0.stopUpload(id) } }

    /// Tells the engine what may be sent, again whenever the library has changed and rests.
    private func updateShares() {
        guard sharedRevision != library.tracksRevision, !library.isScanning else { return }
        sharedRevision = library.tracksRevision
        let tracks = saved.sharing ? library.tracks : [], roots = library.roots, slots = saved.slots
        order { await $0.share(await Self.shares(tracks, roots), slots: slots) }
    }

    @concurrent private static func shares(_ tracks: [MusicTrack], _ roots: [String]) async -> SlskShares { SlskShares(tracks, roots: roots) }

    // MARK: Saving

    private var kept: Saved { var s = saved; s.batches = batches.map(\.saved); return s }
    private var file: String? { folder.map { Path.join($0, "state.json") } }

    private func load() {
        guard let file, let bytes = try? files.read(file) else { return }
        do {
            saved = try JSONDecoder().decode(Saved.self, from: bytes)
            batches = saved.batches.map(Batch.init)
            saved.batches = []
        } catch { try? files.move(file, to: file + ".broken") }
    }

    private func save() {
        dirty = false
        wrote = now
        guard let file, let folder else { return }
        let saved = kept, files = files
        saves.later { Self.write(saved, file, folder, files) }
    }

    /// Before the app ends.
    func finishSaving() {
        guard let file, let folder, dirty || saves.isPending || !active.isEmpty else { return }
        let saved = kept, files = files
        saves.now { Self.write(saved, file, folder, files) }
    }

    nonisolated private static func write(_ saved: Saved, _ file: String, _ folder: String, _ files: any FileSystem) {
        guard let bytes = try? JSONEncoder().encode(saved) else { return }
        try? files.createDirectory(folder)
        try? files.writeAtomically(bytes, to: file)
    }

    // MARK: For screens

    /// Puts the page in a state without a network.
    func preview(connection: Connection, saved: Saved = Saved(), search: (text: String, replies: [SlskReply])? = nil, received: [Int: (ItemState, UInt64, Double)] = [:],
                 uploads: [SlskUpload] = [], people: [(String, [SlskFolder])] = []) {
        self.connection = connection
        self.saved = saved
        self.uploads = uploads
        isReachable = true
        batches = saved.batches.map(Batch.init)
        for i in batches.flatMap(\.items) { if let (state, bytes, speed) = received[i.id] { i.state = state; i.received = min(i.size, bytes); i.speed = speed } }
        self.people = people.map { let p = Person($0); p.folders = $1; p.progress = nil; return p }
        if let search {
            let s = Search(text: search.text, token: 0, began: now)
            var index = FoundIndex()
            for r in search.replies { index.add(r) }
            s.isSent = true
            s.take(index.list(saved.quality, freeOnly: saved.freeOnly, saved.order), people: index.people.count, total: index.all.count)
            self.search = s
        }
    }
}
