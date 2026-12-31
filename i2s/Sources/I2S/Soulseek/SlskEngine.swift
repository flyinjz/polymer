// The Soulseek engine: one session with the server, connections to other people, downloads, and, when the
// user shares, uploads and answers to searches. All state lives on this actor; each socket has a task that reads
// it as a plain loop. What happens is told to `sink`; the store shows and remembers it (SoulseekStore.swift).
//
// Reaching somebody goes two ways at once: dial the address the server knows, and ask the server to have them
// dial us (who sits behind a router can only do that). Both failing makes them unreachable.
// Nothing anybody sends is taken on trust: a name is checked against the server's address for it before a file is accepted
// from it, long messages are read only when asked for, and addresses inside a home network are never dialed.
// Every deadline is checked in `tick`, once a second, so a check can move time by calling it.
import Polymer

/// Why somebody's file did not come.
enum SlskFailure: Equatable, Sendable {
    /// They are offline, or no connection reaches them.
    case unreachable
    /// They refused, in their program's words.
    case denied(String)
    /// The connection broke or stopped moving; what arrived is kept.
    case lost
    /// The file could not be written here.
    case disk(String)
}

enum SlskState: Equatable, Sendable {
    /// Asked for; nobody answered yet.
    case asking
    /// In their queue, at this place when they said so.
    case queued(Int?)
    /// Their turn has come; the file connection is on its way.
    case starting
    case running
    /// Where the file is now.
    case done(String)
    case failed(SlskFailure)

    var isWaiting: Bool { switch self { case .asking, .queued: true; default: false } }
}

enum SlskRefusal: Equatable, Sendable { case name, password, version, unreachable, other(String) }

enum SlskEvent: Sendable {
    /// `port`: where others reach us; nil when no port could be opened.
    case signedIn(port: UInt16?)
    case refused(SlskRefusal)
    /// The server connection ended.
    case offline
    /// Somebody signed in with the same name elsewhere.
    case replaced
    case reply(SlskReply)
    case download(id: Int, SlskState, received: UInt64, size: UInt64)
    case upload(SlskUpload)
    /// Somebody we want something from came or went.
    case presence(user: String, online: Bool)
    /// Nil: they could not be reached or sent nonsense.
    case shares(user: String, [SlskFolder]?)
    case sharesProgress(user: String, Double)
    case folder(user: String, path: String, [SlskFolder])
}

/// A file on its way from us to somebody.
struct SlskUpload: Equatable, Sendable, Identifiable {
    enum State: Equatable, Sendable { case queued, offered, running, done, failed }
    let id: Int
    let user: String
    let path: String
    let size: UInt64
    var sent: UInt64 = 0
    var state = State.queued
    var isActive: Bool { state == .offered || state == .running }
    var isOver: Bool { state == .done || state == .failed }
}

struct SlskAccount: Equatable, Sendable {
    var name: String
    var password: String
    var host = "server.slsknet.org"
    var port: UInt16 = 2242
    /// The first port tried for others to reach us.
    var listen: UInt16 = 2234
    /// Only this computer can connect (checks).
    var loopbackOnly = false
}

actor SlskEngine {
    private let sockets: any Sockets
    private let files: any FileSystem
    private let sink: @Sendable (SlskEvent) -> Void

    init(sockets: any Sockets = Platform.sockets, files: any FileSystem = Platform.files, sink: @escaping @Sendable (SlskEvent) -> Void) {
        self.sockets = sockets; self.files = files; self.sink = sink
    }

    /// A connection that carries messages. Sends go through `out`, in order, so nobody waits on a slow one.
    private final class Line {
        let user: String
        let socket: any Socket
        let out = AsyncInbox<[UInt8]>()
        var used: Double
        /// Whether it is them: we dialed them, or they answered what the server passed on. Else only their word.
        var isSure: Bool
        /// When our list last went out on it.
        var listed = -1000.0
        init(user: String, socket: any Socket, used: Double, isSure: Bool = true) { self.user = user; self.socket = socket; self.used = used; self.isSure = isSure }
    }

    /// Reaching somebody: what to say once connected, and how many of the two ways are still open.
    private struct Reaching { var pending: [[UInt8]]; var ways: Int; var token: UInt32; var until: Double }

    private final class Download {
        /// `part` grows until the file is whole, then moves to `target`.
        let id: Int, user: String, path: SlskPath, target: String, part: String
        var size: UInt64
        var received: UInt64 = 0
        var state = SlskState.asking
        var token: UInt32?
        var socket: (any Socket)?
        /// When it last moved, and when its place was last asked for.
        var moved: Double, asked: Double
        init(id: Int, user: String, path: SlskPath, size: UInt64, target: String, part: String, now: Double) {
            self.id = id; self.user = user; self.path = path; self.size = size; self.target = target; self.part = part
            moved = now; asked = now
        }
    }

    private final class Upload {
        var info: SlskUpload
        let path: SlskPath, file: String
        var token: UInt32?
        var socket: (any Socket)?
        var moved: Double
        var began = 0.0
        init(_ info: SlskUpload, path: SlskPath, file: String, now: Double) { self.info = info; self.path = path; self.file = file; moved = now }
    }

    private enum Expected { case peer(String), upload(Int) }

    private var account: SlskAccount?
    private var session: Task<Void, Never>?
    private var server: Line?
    private var signedIn = false
    private var listener: (any SocketListener)?
    private var ticking: Task<Void, Never>?
    private var pinged = 0.0

    private var lines: [ObjectIdentifier: Line] = [:]
    /// The line used to talk to each person (their newest).
    private var current: [String: Line] = [:]
    private var reaching: [String: Reaching] = [:]
    /// Tokens the server passed on for us, until that person dials in.
    private var expected: [UInt32: (Expected, until: Double)] = [:]
    /// Sockets that have not said who they are.
    private var strangers: [ObjectIdentifier: (socket: any Socket, until: Double)] = [:]
    private var dialingBack = 0

    private var addresses: [String: (host: String, port: UInt16, at: Double)] = [:]
    private var askingAddress: [String: (until: Double, waiters: [CheckedContinuation<(String, UInt16)?, Never>])] = [:]

    private var downloads: [Int: Download] = [:]
    private var watched: Set<String> = []
    /// Whose lists we wait for, and when each last moved.
    private var browsing: [String: Double] = [:]
    private var foldersAsked: Set<String> = []
    private var blocked: Set<String> = []
    /// The search whose answers are wanted.
    private var searching: UInt32?

    private var shares = SlskShares.none
    private var slots = 2
    private var uploads: [Upload] = []
    private var excluded: [String] = []
    private var parent: Line?
    private var parents: [ObjectIdentifier: Line] = [:]
    private var branch = (level: 0, root: "")
    private var branchSent = (level: -1, root: "")

    private var lastToken = UInt32.random(in: 1_000_000...900_000_000)
    private var lastUpload = 0

    private var now: Double { Platform.clock.uptime / .seconds(1) }
    private func token() -> UInt32 { lastToken &+= 1; return lastToken }

    // MARK: Session

    /// Signs in, or signs in again after the server was lost: then what is moving between people carries on.
    func signIn(_ account: SlskAccount) {
        if account == self.account { session?.cancel(); closeServer() } else { signOut() }
        self.account = account
        session = Task { await run(account) }
        if ticking == nil {
            ticking = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Platform.clock.sleep(for: .seconds(1))
                    await self?.tick()
                }
            }
        }
    }

    /// Ends the session and every connection.
    func signOut() {
        session?.cancel(); session = nil
        ticking?.cancel(); ticking = nil
        closeServer()
        listener?.close(); listener = nil
        for l in lines.values { l.socket.close(); l.out.end() }
        for s in strangers.values { s.socket.close() }
        lines = [:]; current = [:]; reaching = [:]; expected = [:]; strangers = [:]; addresses = [:]
        for d in downloads.values { d.socket?.close() }
        downloads = [:]
        for u in uploads { u.socket?.close() }
        uploads = []; watched = []; browsing = [:]; foldersAsked = []; searching = nil
        parent = nil; parents = [:]
        account = nil
    }

    private func closeServer() {
        server?.socket.close(); server?.out.end(); server = nil
        signedIn = false
        branchSent = (-1, "")
        let waiting = askingAddress.values.flatMap(\.waiters)
        askingAddress = [:]
        for w in waiting { w.resume(returning: nil) }
    }

    private func run(_ account: SlskAccount) async {
        let socket: any Socket
        do { socket = try await sockets.connect(host: account.host, port: account.port, timeout: 15) } catch {
            if !Task.isCancelled { sink(.refused(.unreachable)) }
            return
        }
        guard !Task.isCancelled else { socket.close(); return }
        await listen(account)
        let line = Line(user: "", socket: socket, used: now)
        server = line
        write(line)
        line.out.put(SlskServer.login(account.name, account.password))
        var stream = SlskStream(socket)
        while let message = try? await stream.message(limit: 32 << 20) {
            guard server === line else { return }
            fromServer(message)
        }
        guard server === line, !Task.isCancelled else { return }
        let was = signedIn
        closeServer()
        sink(was ? .offline : .refused(.unreachable))
    }

    private func listen(_ account: SlskAccount) async {
        guard listener == nil else { return }
        for port in account.listen..<account.listen + 10 {
            guard let l = try? await sockets.listen(port: port, loopbackOnly: account.loopbackOnly) else { continue }
            guard self.account == account, listener == nil else { l.close(); return }
            listener = l
            Task { [weak self] in
                while let s = try? await l.accept() { await self?.meet(s) }
            }
            return
        }
    }

    private func toServer(_ bytes: [UInt8]) { server?.out.put(bytes) }

    /// Sends what is put in the line's `out`, one after another.
    private func write(_ line: Line) {
        let out = line.out, socket = line.socket
        Task.detached {
            while let bytes = await out.take() {
                do { try await socket.send(bytes) } catch { socket.close(); return }
            }
        }
    }

    private func fromServer(_ message: [UInt8]) {
        var r = SlskReader(message)
        guard let code = try? r.u32() else { return }
        do { try fromServer(code, &r) } catch {}       // a message we can't read is skipped
    }

    private func fromServer(_ code: UInt32, _ r: inout SlskReader) throws(SlskError) {
        switch code {
        case SlskServer.login:
            guard try r.bool() else {
                let reason = try r.string()
                closeServer()
                let refusal: SlskRefusal = switch reason {
                case "INVALIDUSERNAME": .name
                case "INVALIDPASS": .password
                case "INVALIDVERSION": .version
                default: .other(reason)
                }
                sink(.refused(refusal))
                return
            }
            signedIn = true
            pinged = now
            if let listener { toServer(SlskServer.number(SlskServer.setWaitPort, Int(listener.port))) }
            toServer(SlskServer.number(SlskServer.setStatus, 2))
            toServer(SlskServer.counts(folders: shares.folders.count, files: shares.count))
            toServer(SlskServer.flag(SlskServer.acceptChildren, false))
            seekParent()
            for u in watched { toServer(SlskServer.text(SlskServer.watchUser, u)) }
            sink(.signedIn(port: listener?.port))
        case SlskServer.getPeerAddress:
            let user = try r.string(), host = try r.address(), port = UInt16(truncatingIfNeeded: try r.u32())
            let real = host != "0.0.0.0" && mayDial(host)
            addresses[user] = real ? (host, port, now) : nil
            for w in askingAddress.removeValue(forKey: user)?.waiters ?? [] { w.resume(returning: real && port > 0 ? (host, port) : nil) }
        case SlskServer.watchUser:
            let user = try r.string()
            sink(.presence(user: user, online: try r.bool() ? try r.u32() > 0 : false))
        case SlskServer.userStatus:
            let user = try r.string(), online = try r.u32() > 0
            if !online { addresses[user] = nil }
            sink(.presence(user: user, online: online))
        case SlskServer.connectToPeer:
            let user = try r.string(), type = try r.string(), host = try r.address(), port = UInt16(truncatingIfNeeded: try r.u32()), token = try r.u32()
            dialBack(user, type, host, port, token)
        case SlskServer.cantConnect:
            let t = try r.u32()
            if case .peer(let user)? = expected.removeValue(forKey: t)?.0 { wayFailed(user, t) }
        case SlskServer.relogged:
            closeServer()
            sink(.replaced)
        case SlskServer.excludedPhrases:
            excluded = []
            for _ in 0..<min(try r.int(), 1000) { excluded.append(try r.string().lowercased()) }
        case SlskServer.possibleParents:
            guard shares.count > 0, parent == nil else { return }
            for _ in 0..<min(try r.int(), 10) {
                let user = try r.string(), host = try r.address(), port = UInt16(truncatingIfNeeded: try r.u32())
                follow(user, host, port)
            }
        case SlskServer.embedded:
            guard try r.u8() == 3 else { return }
            _ = try r.u32()
            answer(user: try r.string(), token: try r.u32(), query: try r.string())
        case SlskServer.fileSearch:
            answer(user: try r.string(), token: try r.u32(), query: try r.string())
        default: break
        }
    }

    // MARK: People

    /// Sends a message to somebody, connecting first when needed.
    private func send(_ user: String, _ bytes: [UInt8]) {
        if let line = current[user] {
            // Somebody who asks and asks without reading the answers.
            if line.out.count > 4000 { return close(line) }
            if line.out.put(bytes) { line.used = now; return }
        }
        if reaching[user] != nil { reaching[user]!.pending.append(bytes); return }
        guard let me = account?.name else { return }
        let t = token()
        reaching[user] = Reaching(pending: [bytes], ways: signedIn ? 2 : 1, token: t, until: now + 25)
        if signedIn {
            expected[t] = (.peer(user), now + 25)
            toServer(SlskServer.reach(user, "P", token: t))
        }
        Task {
            guard let (host, port) = await address(of: user),
                  let socket = try? await sockets.connect(host: host, port: port, timeout: 10) else { return wayFailed(user, t) }
            guard reaching[user]?.token == t else { return socket.close() }
            do { try await socket.send(SlskPeer.hello(me, "P")) } catch { return wayFailed(user, t) }
            open(user, SlskStream(socket))
        }
    }

    private func wayFailed(_ user: String, _ t: UInt32) {
        guard reaching[user]?.token == t else { return }
        reaching[user]!.ways -= 1
        if reaching[user]!.ways <= 0 { unreachable(user) }
    }

    private func unreachable(_ user: String) {
        if let r = reaching.removeValue(forKey: user) { expected[r.token] = nil }
        addresses[user] = nil
        foldersAsked.remove(user)
        if browsing.removeValue(forKey: user) != nil { sink(.shares(user: user, nil)) }
        for d in downloads.values where d.user == user && d.state.isWaiting { fail(d, .unreachable) }
        for u in uploads where u.info.user == user && u.info.state == .offered { end(u, .failed) }
        pump()
    }

    private func address(of user: String) async -> (String, UInt16)? {
        if let a = addresses[user], now - a.at < 300 { return a.port > 0 ? (a.host, a.port) : nil }
        guard signedIn else { return nil }
        return await withCheckedContinuation { c in
            if askingAddress[user] == nil {
                askingAddress[user] = (now + 15, [])
                toServer(SlskServer.text(SlskServer.getPeerAddress, user))
            }
            askingAddress[user]!.waiters.append(c)
        }
    }

    /// Addresses of this computer, the home network and the like: nobody of the network is there, but a router, a printer or a
    /// program that trusts its neighbours may be.
    static func isPublic(_ host: String) -> Bool {
        let n = host.split(separator: ".").compactMap { UInt8($0) }
        guard n.count == 4 else { return false }
        switch (n[0], n[1]) {
        case (0, _), (10, _), (127, _), (224..., _), (169, 254), (192, 168), (172, 16...31), (100, 64...127): return false
        default: return true
        }
    }
    private func mayDial(_ host: String) -> Bool { account?.loopbackOnly == true || Self.isPublic(host) }

    /// Whether a connection that says it is `user` comes from where the server knows them to be. When it doesn't, closing it costs
    /// an honest program nothing: it goes through the server next, and we dial it.
    private func isReally(_ user: String, _ socket: any Socket) async -> Bool {
        guard let host = socket.remoteHost, signedIn else { return true }
        _ = await address(of: user)
        return addresses[user]?.host == host
    }

    /// Somebody dialed in: they say who they are, or give the token we had the server pass on.
    private func meet(_ socket: any Socket) async {
        guard strangers.count < 100, lines.count < 400 else { return socket.close() }
        let key = ObjectIdentifier(socket)
        strangers[key] = (socket, now + 15)
        Task {
            var stream = SlskStream(socket)
            let first = try? await stream.message(limit: 4096)
            guard strangers.removeValue(forKey: key) != nil, let first else { return socket.close() }
            var r = SlskReader(first)
            switch try? r.u8() {
            case SlskPeer.hello:
                guard let user = try? r.string(), let type = try? r.string(), !user.isEmpty, user.utf8.count <= 100,
                      !user.unicodeScalars.contains(where: SlskPath.isHidden), !blocked.contains(user) else { return socket.close() }
                greet(user, type, stream, isSure: false)
            case SlskPeer.pierce:
                guard let t = try? r.u32(), let (who, _) = expected.removeValue(forKey: t) else { return socket.close() }
                switch who {
                case .peer(let user): open(user, stream)
                case .upload(let id): if let u = uploads.first(where: { $0.info.id == id }) { sendFile(u, stream) } else { socket.close() }
                }
            default: socket.close()
            }
        }
    }

    private func greet(_ user: String, _ type: String, _ stream: SlskStream, isSure: Bool = true) {
        switch type {
        case "P": open(user, stream, isSure: isSure)
        case "F": receive(user, stream)
        default: stream.socket.close()
        }
    }

    /// The server passing on somebody's wish that we dial them.
    private func dialBack(_ user: String, _ type: String, _ host: String, _ port: UInt16, _ t: UInt32) {
        guard port > 0, type == "P" || type == "F", dialingBack < 60, mayDial(host), !blocked.contains(user) else { return toServer(SlskServer.cantReach(user, token: t)) }
        dialingBack += 1
        Task {
            let socket = try? await sockets.connect(host: host, port: port, timeout: 10)
            dialingBack -= 1
            guard account != nil, let socket else { socket?.close(); return toServer(SlskServer.cantReach(user, token: t)) }
            do { try await socket.send(SlskPeer.pierce(t)) } catch { return }
            greet(user, type, SlskStream(socket))
        }
    }

    /// A line to somebody is up: say what was waiting, then read.
    private func open(_ user: String, _ stream: SlskStream, isSure: Bool = true) {
        guard account != nil, !blocked.contains(user) else { return stream.socket.close() }
        let line = Line(user: user, socket: stream.socket, used: now, isSure: isSure)
        lines[ObjectIdentifier(line)] = line
        current[user] = line
        write(line)
        // When both ways work the second line stays too: they may already be talking on it.
        if let r = reaching.removeValue(forKey: user) {
            for b in r.pending { line.out.put(b) }
        }
        Task {
            var stream = stream
            let sink = sink
            var told = 0.0
            while let message = try? await stream.message(allow: { code in self.allowed(code, from: user) }, onPart: { code, have, of in
                line.used = self.now
                guard code == SlskPeer.shares, self.browsing[user] != nil else { return }
                self.browsing[user] = self.now
                let f = Double(have) / Double(of)
                if f - told > 0.01 { told = f; sink(.sharesProgress(user: user, f)) }
            }) {
                line.used = now
                await fromPeer(line, message)
            }
            close(line)
        }
    }

    private func close(_ line: Line) {
        line.socket.close(); line.out.end()
        lines[ObjectIdentifier(line)] = nil
        guard current[line.user] === line else { return }
        current[line.user] = nil
        foldersAsked.remove(line.user)
        if browsing.removeValue(forKey: line.user) != nil { sink(.shares(user: line.user, nil)) }
    }

    /// How long a message may be: lists only from whom we asked for one, the rest is short.
    private func allowed(_ code: UInt32, from user: String) -> Int {
        switch code {
        case SlskPeer.shares: browsing[user] == nil ? 0 : 64 << 20
        case SlskPeer.folder: foldersAsked.contains(user) ? 4 << 20 : 0
        case SlskPeer.reply: 2 << 20
        default: 64 << 10
        }
    }

    /// Unpacks lists off this actor, several people's at once.
    private func fromPeer(_ line: Line, _ message: [UInt8]) async {
        let user = line.user
        var r = SlskReader(message)
        guard !blocked.contains(user), let code = try? r.u32() else { return }
        switch code {
        case SlskPeer.reply:
            guard let searching, var reply = await Self.unpack(r.rest(), SlskIn.reply), reply.token == searching else { return }
            reply.user = user
            sink(.reply(reply))
        case SlskPeer.shares:
            browsing[user] = .infinity           // here; unpacking takes as long as it takes
            let list = await Self.unpack(r.rest(), SlskIn.shares)
            if browsing.removeValue(forKey: user) != nil { sink(.shares(user: user, list)) }
        case SlskPeer.folder:
            guard foldersAsked.remove(user) != nil, let f = await Self.unpack(r.rest(), SlskIn.folder) else { return }
            sink(.folder(user: user, path: f.folder, f.contents))
        case SlskPeer.transferRequest where !line.isSure:
            guard await isReally(user, line.socket) else { return close(line) }
            line.isSure = true
            try? fromPeer(line, code, &r)
        default: try? fromPeer(line, code, &r)
        }
    }

    @concurrent private static func unpack<T: Sendable>(_ bytes: [UInt8], _ read: @Sendable ([UInt8]) throws -> T) async -> T? { try? read(bytes) }

    private func fromPeer(_ line: Line, _ code: UInt32, _ r: inout SlskReader) throws {
        let user = line.user
        switch code {
        case SlskPeer.sharesRequest:
            guard now - line.listed > 60 else { return }
            line.listed = now
            send(user, shares.list)
        case SlskPeer.folderRequest:
            let t = try r.u32(), path = try r.path()
            send(user, SlskPeer.folder(path, token: t, shares.folders.filter { $0.path.text == path.text }))
        case SlskPeer.infoRequest:
            send(user, SlskPeer.info(slots: slots, queue: uploads.count { $0.info.state == .queued }, free: uploads.count { $0.info.isActive } < slots))
        case SlskPeer.transferRequest:
            let direction = try r.u32(), t = try r.u32(), path = try r.path()
            if direction == 1 { offered(user, t, path, size: try r.u64()) } else {
                // Old programs ask this way; they are told to wait their turn like the rest.
                send(user, SlskPeer.answer(token: t, refused: shares.find(path.text) == nil ? "File not shared." : "Queued"))
                wanted(user, path)
            }
        case SlskPeer.transferResponse:
            let t = try r.u32()
            answered(t, try r.bool())
        case SlskPeer.queueUpload: wanted(user, try r.path())
        case SlskPeer.placeRequest:
            let path = try r.path()
            let waiting = uploads.filter { $0.info.state == .queued }
            if let i = waiting.firstIndex(where: { $0.info.user == user && $0.path.text == path.text }) { send(user, SlskPeer.place(path, i + 1)) }
        case SlskPeer.place:
            guard let d = download(user, try r.path()), d.state.isWaiting else { return }
            set(d, .queued(try r.int()))
        case SlskPeer.uploadDenied:
            guard let d = download(user, try r.path()) else { return }
            let reason = (try? r.string()) ?? ""
            if reason != "Queued" { fail(d, .denied(reason)) }
        case SlskPeer.uploadFailed:
            if let d = download(user, try r.path()) { fail(d, .lost) }
        default: break
        }
    }

    // MARK: Search and browse

    func search(_ query: String, token: UInt32) {
        searching = token
        toServer(SlskServer.search(query, token: token))
    }

    /// Answers that still come are left unread.
    func endSearch() { searching = nil }

    func browse(_ user: String) {
        browsing[user] = now
        send(user, SlskWriter.message(SlskPeer.sharesRequest))
    }

    func folder(_ user: String, _ path: SlskPath) {
        foldersAsked.insert(user)
        send(user, SlskPeer.folder(path, token: token()))
    }

    /// Nothing comes from these people or goes to them.
    func block(_ users: Set<String>) {
        blocked = users
        for l in lines.values.filter({ users.contains($0.user) }) { close(l) }
        for u in uploads.filter({ users.contains($0.info.user) }) { end(u, .failed) }
        for d in downloads.values.filter({ users.contains($0.user) }) { fail(d, .denied("Blocked")) }
        pump()
    }

    func watch(_ user: String) {
        guard watched.insert(user).inserted, signedIn else { return }
        toServer(SlskServer.text(SlskServer.watchUser, user))
    }

    /// The server needn't tell us any more when they come and go.
    private func unwatch(_ user: String) {
        guard !downloads.values.contains(where: { $0.user == user }), watched.remove(user) != nil else { return }
        toServer(SlskServer.text(SlskServer.unwatchUser, user))
    }

    // MARK: Downloads

    /// Asks for a file, or asks again. What is already here of it is kept and the rest fetched.
    func download(_ id: Int, _ user: String, _ path: SlskPath, size: UInt64, to target: String, part: String) {
        if let d = downloads[id] {
            if d.state == .running || d.state == .starting { return }
            downloads[id] = nil
        }
        let d = Download(id: id, user: user, path: path, size: size, target: target, part: part, now: now)
        d.received = min(size, ((try? files.info(d.part))?.size).map { UInt64(max(0, $0)) } ?? 0)
        d.asked = now - 110                      // its place in 10 s, then every 120
        downloads[id] = d
        if blocked.contains(user) { return fail(d, .denied("Blocked")) }
        set(d, .asking)
        watch(user)
        send(user, SlskPeer.file(SlskPeer.queueUpload, path))
    }

    /// Stops it; `keep` leaves what arrived for the next time.
    func cancel(_ id: Int, part: String, keep: Bool) {
        if let d = downloads.removeValue(forKey: id) {
            d.socket?.close()
            if let t = d.token, !keep { send(d.user, SlskPeer.answer(token: t, refused: "Cancelled")) }
            unwatch(d.user)
        }
        if !keep { try? files.remove(part) }
    }

    private func download(_ user: String, _ path: SlskPath) -> Download? {
        downloads.values.first { $0.user == user && $0.path.text == path.text && $0.state != .running }
    }

    private func set(_ d: Download, _ state: SlskState) {
        d.state = state
        d.moved = now
        sink(.download(id: d.id, state, received: d.received, size: d.size))
    }

    private func fail(_ d: Download, _ why: SlskFailure) {
        d.socket?.close(); d.socket = nil
        downloads[d.id] = nil
        set(d, .failed(why))
    }

    /// Our turn: say yes, then wait for their file connection.
    private func offered(_ user: String, _ t: UInt32, _ path: SlskPath, size: UInt64) {
        guard let d = download(user, path) else { return send(user, SlskPeer.answer(token: t, refused: "Cancelled")) }
        // A changed tag moves the size a little. Nothing at all, or a flood for the disk, is not the file that was listed.
        guard size > 0, size <= d.size + d.size / 4 + (64 << 20) else {
            send(user, SlskPeer.answer(token: t, refused: "Cancelled"))
            return fail(d, .denied("Not the file they listed"))
        }
        d.token = t
        if size != d.size, d.received > 0 {      // another file now: what we have belongs to the old one
            try? files.remove(d.part)
            d.received = 0
        }
        d.size = size
        set(d, .starting)
        send(user, SlskPeer.answer(token: t))
    }

    /// A file connection: their token, our offset, then the file.
    private func receive(_ user: String, _ stream: SlskStream) {
        Task {
            var stream = stream
            let socket = stream.socket
            let key = ObjectIdentifier(socket)
            strangers[key] = (socket, now + 30)
            let head = try? await stream.exactly(4)
            guard strangers.removeValue(forKey: key) != nil, let head else { return socket.close() }
            var r = SlskReader(head)
            guard let t = try? r.u32(), let d = downloads.values.first(where: { $0.token == t && $0.user == user }), d.socket == nil else { return socket.close() }
            d.socket = socket
            do {
                try files.createDirectory(Path.parent(d.part))
                d.received = min(d.size, ((try? files.info(d.part))?.size).map { UInt64(max(0, $0)) } ?? 0)
                if d.received == 0 { try files.write([], to: d.part) }
            } catch { return fail(d, .disk("\(error)")) }
            var w = SlskWriter()
            w.u64(d.received)
            do { try await socket.send(w.bytes) } catch { return lose(d, socket) }
            guard downloads[d.id] === d else { return socket.close() }
            set(d, .running)
            var held: [UInt8] = [], told = now
            while d.received < d.size {
                guard let more = try? await stream.some(256 << 10), !more.isEmpty, downloads[d.id] === d else { break }
                held += more.prefix(Int(clamping: d.size - d.received))
                d.received = min(d.size, d.received + UInt64(more.count))
                d.moved = now
                if held.count >= 512 << 10 || d.received == d.size {
                    if let error = await Self.append(held, to: d.part, files) { return fail(d, .disk(error)) }
                    held = []
                }
                if now - told > 0.15 { told = now; sink(.download(id: d.id, .running, received: d.received, size: d.size)) }
            }
            if !held.isEmpty { _ = await Self.append(held, to: d.part, files) }
            guard downloads[d.id] === d else { return socket.close() }
            guard d.received >= d.size else { return lose(d, socket) }
            socket.close()
            let target = free(d.target)
            switch await Self.settle(d.part, at: target, files) {
            case .success(true):
                guard downloads[d.id] === d else { return }
                downloads[d.id] = nil
                set(d, .done(target))
                unwatch(user)
            case .success(false):
                d.received = 0
                fail(d, .denied("Not the file they listed"))
            case .failure(let e): fail(d, .disk("\(e)"))
            }
        }
    }

    /// Moves a whole file to its place (to another disk that is a copy, so not on this actor), unless it is plainly no music: then
    /// it is thrown away, and the answer is false.
    @concurrent private static func settle(_ part: String, at target: String, _ files: any FileSystem) async -> Result<Bool, FileError> {
        do throws(FileError) {
            if SlskFile.isDisguised(try files.read(part, offset: 0, count: 16)) { try files.remove(part); return .success(false) }
            try files.createDirectory(Path.parent(target))
            try files.move(part, to: target)
            return .success(true)
        } catch { return .failure(error) }
    }

    /// Writes off this actor, so a slow disk holds nobody else up. The error, or nil.
    @concurrent private static func append(_ bytes: [UInt8], to path: String, _ files: any FileSystem) async -> String? {
        do { try files.append(bytes, to: path); return nil } catch { return "\(error)" }
    }

    private func lose(_ d: Download, _ socket: any Socket) {
        socket.close()
        if downloads[d.id] === d { fail(d, .lost) }
    }

    /// `path`, or "name (2)" and so on when it is taken.
    private func free(_ path: String) -> String {
        guard files.exists(path) else { return path }
        let folder = Path.parent(path), stem = Path.stem(path), kind = Path.fileName(path).dropFirst(stem.count)
        return (2...).lazy.map { Path.join(folder, "\(stem) (\($0))\(kind)") }.first { !self.files.exists($0) } ?? path
    }

    // MARK: Uploads

    /// What others may have; `slots` files go out at a time.
    func share(_ shares: SlskShares, slots: Int) {
        self.shares = shares
        self.slots = max(1, slots)
        for u in uploads where shares.find(u.path.text) == nil { end(u, .failed) }
        guard signedIn else { return }
        toServer(SlskServer.counts(folders: shares.folders.count, files: shares.count))
        seekParent()
        pump()
    }

    func stopUpload(_ id: Int) {
        guard let u = uploads.first(where: { $0.info.id == id }) else { return }
        send(u.info.user, SlskPeer.denied(u.path, "Cancelled"))
        end(u, .failed)
        pump()
    }

    private func wanted(_ user: String, _ path: SlskPath) {
        guard let file = shares.find(path.text) else { return send(user, SlskPeer.denied(path, "File not shared.")) }
        guard !uploads.contains(where: { $0.info.user == user && $0.path.text == path.text }) else { return }
        guard uploads.count < 2000, uploads.count(where: { $0.info.user == user }) < 200 else { return send(user, SlskPeer.denied(path, "Too many files")) }
        lastUpload += 1
        let u = Upload(SlskUpload(id: lastUpload, user: user, path: path.text, size: file.size), path: path, file: file.local, now: now)
        uploads.append(u)
        sink(.upload(u.info))
        pump()
    }

    /// Offers the next files while there is a slot: whoever waits longest, one file at a time each.
    private func pump() {
        while uploads.count(where: { $0.info.isActive }) < slots {
            let busy = Set(uploads.filter { $0.info.isActive }.map(\.info.user))
            guard let u = uploads.first(where: { $0.info.state == .queued && !busy.contains($0.info.user) }) else { return }
            u.token = token()
            u.info.state = .offered
            u.moved = now
            sink(.upload(u.info))
            send(u.info.user, SlskPeer.offer(u.path, size: u.info.size, token: u.token!))
        }
    }

    private func end(_ u: Upload, _ state: SlskUpload.State) {
        u.info.state = state
        u.socket?.close()
        uploads.removeAll { $0 === u }
        sink(.upload(u.info))
    }

    private func answered(_ t: UInt32, _ yes: Bool) {
        guard let u = uploads.first(where: { $0.token == t && $0.info.state == .offered }), let me = account?.name else { return }
        guard yes else { end(u, .failed); return pump() }
        u.moved = now
        let user = u.info.user
        Task {
            if let (host, port) = await address(of: user), let socket = try? await sockets.connect(host: host, port: port, timeout: 10),
               (try? await socket.send(SlskPeer.hello(me, "F"))) != nil {
                return sendFile(u, SlskStream(socket))
            }
            guard u.info.state == .offered else { return }
            let t = token()
            expected[t] = (.upload(u.info.id), now + 30)
            toServer(SlskServer.reach(user, "F", token: t))
        }
    }

    /// Our side of a file connection: the token, their offset, then the file.
    private func sendFile(_ u: Upload, _ stream: SlskStream) {
        let socket = stream.socket
        guard u.info.state == .offered, u.socket == nil, let t = u.token else { return socket.close() }
        u.socket = socket
        Task {
            var stream = stream
            var w = SlskWriter()
            w.u32(t)
            do {
                try await socket.send(w.bytes)
                var r = SlskReader(try await stream.exactly(8))
                u.info.sent = min(try r.u64(), u.info.size)
                let reader = try files.openForReading(u.file)
                defer { reader.close() }
                u.info.state = .running
                u.began = now
                let from = u.info.sent
                var told = 0.0
                while u.info.sent < u.info.size {
                    let part = try reader.read(at: Int(u.info.sent), count: 128 << 10)
                    guard !part.isEmpty else { throw SocketError.closed }
                    try await socket.send(part)
                    guard u.info.state == .running else { return }
                    u.info.sent += UInt64(part.count)
                    u.moved = now
                    if now - told > 0.25 { told = now; sink(.upload(u.info)) }
                }
                toServer(SlskServer.number(SlskServer.uploadSpeed, Int(Double(u.info.sent - from) / max(0.05, now - u.began))))
                // They close once they have it all; `tick` does if they never do.
                _ = try? await stream.some(1)
                if !u.info.isOver { end(u, .done) }
            } catch {
                if !u.info.isOver {
                    if !(error is SocketError) { send(u.info.user, SlskPeer.file(SlskPeer.uploadFailed, u.path)) }
                    end(u, .failed)
                }
            }
            pump()
        }
    }

    // MARK: Others' searches

    /// Searches travel down a tree of people; somebody in it passes them on to us.
    private func seekParent() {
        let level = parent == nil ? 0 : branch.level + 1
        toServer(SlskServer.flag(SlskServer.haveNoParent, shares.count > 0 && parent == nil))
        guard parent != nil, branchSent != (level, branch.root) else { return }
        branchSent = (level, branch.root)
        toServer(SlskServer.number(SlskServer.branchLevel, level))
        toServer(SlskServer.text(SlskServer.branchRoot, branch.root))
    }

    private func follow(_ user: String, _ host: String, _ port: UInt16) {
        guard port > 0, mayDial(host), parents.count < 5, !parents.values.contains(where: { $0.user == user }), let me = account?.name else { return }
        Task {
            guard let socket = try? await sockets.connect(host: host, port: port, timeout: 8) else { return }
            guard account != nil, parent == nil, (try? await socket.send(SlskPeer.hello(me, "D"))) != nil else { return socket.close() }
            let line = Line(user: user, socket: socket, used: now)
            parents[ObjectIdentifier(line)] = line
            var stream = SlskStream(socket)
            while let message = try? await stream.message(limit: 1 << 20) {
                guard parent == nil || parent === line else { break }
                line.used = now
                try? fromParent(line, message)
            }
            socket.close()
            parents[ObjectIdentifier(line)] = nil
            if parent === line { parent = nil; seekParent() }
        }
    }

    private func fromParent(_ line: Line, _ message: [UInt8]) throws {
        var r = SlskReader(message)
        switch try r.u8() {
        case 4:
            branch.level = try r.int()
            if parent == nil {
                parent = line
                if branch.level == 0 { branch.root = line.user }
                for other in parents.values where other !== line { other.socket.close() }
            }
            seekParent()
        case 5:
            branch.root = try r.string()
            if parent === line { seekParent() }
        case 3:
            _ = try r.u32()
            answer(user: try r.string(), token: try r.u32(), query: try r.string())
        default: break
        }
    }

    private func answer(user: String, token t: UInt32, query: String) {
        guard let me = account?.name, user != me, shares.count > 0, reaching.count < 40, !blocked.contains(user) else { return }
        let found = shares.search(query, excluding: excluded)
        guard !found.isEmpty else { return }
        let active = uploads.count { $0.info.isActive }
        send(user, SlskPeer.reply(SlskReply(user: me, token: t, files: found, free: active < slots, speed: 0, queue: uploads.count - active)))
    }

    // MARK: Time

    private func tick() { tick(at: now) }

    /// Everything that has waited long enough. `at` lets a check move time.
    func tick(at t: Double) {
        if signedIn, t - pinged > 240 { pinged = t; toServer(SlskWriter.message(SlskServer.ping)) }
        for (key, s) in strangers where t > s.until { strangers[key] = nil; s.socket.close() }
        for (user, r) in reaching where t > r.until { unreachable(user) }
        for (key, e) in expected where t > e.until {
            expected[key] = nil
            if case .upload(let id) = e.0, let u = uploads.first(where: { $0.info.id == id }), u.info.state == .offered { end(u, .failed); pump() }
        }
        for (user, a) in askingAddress where t > a.until {
            askingAddress[user] = nil
            for w in a.waiters { w.resume(returning: nil) }
        }
        for d in downloads.values {
            switch d.state {
            case .running, .starting: if t - d.moved > 60 { fail(d, .lost) }
            default: break
            }
        }
        // Everybody's place in line, from the first file waiting with them.
        var asked: Set<String> = []
        for d in downloads.values.filter({ $0.state.isWaiting }).sorted(by: { $0.id < $1.id }) where asked.insert(d.user).inserted {
            if t - d.asked > 120 { d.asked = t; send(d.user, SlskPeer.file(SlskPeer.placeRequest, d.path)) }
        }
        for u in uploads where u.info.isActive && t - u.moved > 60 { end(u, u.info.sent >= u.info.size && u.info.state == .running ? .done : .failed) }
        // Picked first, then closed: Swift 6.2 refuses `close(l)` inside a `where` that reads `browsing`.
        for (user, moved) in browsing where t - moved > 60 {
            browsing[user] = nil
            sink(.shares(user: user, nil))
        }
        let idle = lines.values.filter { t - $0.used > 120 && browsing[$0.user] == nil }
        for l in idle { close(l) }
        for l in parents.values where t - l.used > 180 { l.socket.close() }
        pump()
    }
}
