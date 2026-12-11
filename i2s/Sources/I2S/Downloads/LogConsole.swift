// Ported from meimei macOS/Views/Downloads/LogConsole.swift: the connection's state at the foot
// of the Downloads rail, the notice above it, and the log panel it opens under the panes (⌘J).
// The log list is virtualised (LazyVStack); it follows new lines while "Following".
import Polymer

/// The network glyph for a connection state: connected, connecting (pulses), disconnected.
struct NetworkGlyph: View {
    enum State: Equatable { case online, connecting, offline, off }

    var state: State
    var size = 18.0
    @Environment(\.skin) private var skin

    var body: some View {
        Group {
            if state == .connecting {
                TimelineView(.periodic(by: 0.7)) { ctx in
                    DLGlyph(name, size: size).foregroundStyle(color).opacity(Int(ctx.time / 0.7) % 2 == 0 ? 1 : 0.3)
                }
            } else {
                DLGlyph(name, size: size).foregroundStyle(color)
            }
        }
    }

    private var name: String {
        switch state {
        case .online: return "network.online"
        case .connecting: return "network.connecting"
        case .offline, .off: return "network.offline"
        }
    }

    private var color: Color {
        switch state {
        case .online: return skin.accent
        case .connecting: return skin.textSecondary
        case .offline: return skin.textPrimary
        case .off: return skin.textTertiary
        }
    }
}

extension SoulseekStore {
    var glyphState: NetworkGlyph.State {
        switch status {
        case .online: return .online
        case .connecting: return .connecting
        case .offline: return .offline
        case .off: return .off
        }
    }
}

/// The account and connection state; click to show or hide the log.
struct ConnectionStatus: View {
    let store: SoulseekStore
    var logOpen: Bool
    var onToggle: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: onToggle) {
                HStack(spacing: 8) {
                    NetworkGlyph(state: store.glyphState, size: 17)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.settings.username.isEmpty ? "Not signed in" : store.settings.username)
                            .styledFont(TypeScale.strong).foregroundStyle(skin.textPrimary).lineLimit(1)
                        Text(detail).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    DLGlyph(logOpen ? "chevron.down" : "chevron.up", size: 8)
                        .foregroundStyle(hovering || logOpen ? skin.textSecondary : skin.textTertiary)
                }
                .padding(8)
                .background(skin.textPrimary.opacity(logOpen ? 0.08 : hovering ? 0.05 : 0))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(logOpen ? "Hide the log (⌘J)" : "Show the log (⌘J)")
            .accessibilityIdentifier("dl-connection")
            .polymerContextMenu {
                [.header(store.settings.username.isEmpty ? "Soulseek" : store.settings.username),
                 store.status == .online || store.status == .connecting
                    ? .action("Disconnect") { store.disconnect() }
                    : .action("Connect") { store.connect() },
                 .action(logOpen ? "Hide Log" : "Show Log", shortcut: "⌘J", onToggle)]
            }
            if store.status != .online && store.status != .connecting {
                TextAction(title: "Connect", id: "connect-rail") { store.connect() }
                    .padding(EdgeInsets(top: 0, leading: 36, bottom: 4, trailing: 0))
            }
        }
    }

    private var detail: String {
        switch store.status {
        case .online: return "Online" + (store.settings.routeMode == .direct ? "" : " · " + routeName)
        case .connecting: return "Connecting to \(store.serverAddress)"
        case .off: return "Not connected"
        case .offline(let why): return why
        }
    }

    private var routeName: String {
        switch store.settings.routeMode {
        case .direct: return "default route"
        case .tunnel: return "Raven Tunnel"
        case .socks5: return "SOCKS5"
        }
    }
}

/// A short notice above the account at the foot of the rail, only when something happens: a
/// message, someone browsing your files, a transfer finishing, or the connection dropping. It
/// leaves on its own after a few seconds (not while the pointer is on it).
struct RailNotice: View {
    let store: SoulseekStore
    /// Shows the Messages page (for message notices).
    var onMessage: @MainActor () -> Void
    /// Screens only: a notice to show from the start.
    var sample: (text: String, warning: Bool)? = nil

    private struct Notice: Equatable {
        let id = UUID()
        let glyph: String
        let text: String
        let warning: Bool
        let message: Bool
    }

    @State private var notice: Notice?
    @State private var hovering = false
    @State private var hide: Task<Void, Never>?
    @State private var lastActivity: UUID?
    @Environment(\.skin) private var skin

    var body: some View {
        ZStack(alignment: .bottom) {
            if let notice { card(notice) }
        }
        .frame(maxWidth: .infinity)
        .onChange(of: store.activity.first?.id, initial: true) { old, id in
            if lastActivity == nil && notice == nil, let sample {
                notice = Notice(glyph: sample.warning ? "network.offline" : "messages", text: sample.text,
                                warning: sample.warning, message: !sample.warning)
            }
            guard let id, old != nil || lastActivity != nil, id != lastActivity, let latest = store.activity.first else {
                lastActivity = id
                return
            }
            lastActivity = id
            let message = latest.text.hasPrefix("Message from")
            show(Notice(glyph: message ? "messages" : latest.text.contains("browsing") ? "folder.open" : "downloads",
                        text: latest.text, warning: false, message: message))
        }
        .onChange(of: store.status) { _, status in
            if case .offline(let why) = status {
                show(Notice(glyph: "network.offline", text: "Disconnected. " + why, warning: true, message: false))
            }
        }
    }

    private func card(_ n: Notice) -> some View {
        HStack(alignment: .top, spacing: 8) {
            DLGlyph(n.glyph, size: 11)
                .foregroundStyle(n.warning ? skin.accent : skin.textSecondary)
                .padding(EdgeInsets(top: 1, leading: 0, bottom: 0, trailing: 0))
            Text(n.text)
                .styledFont(TypeScale.caption)
                .foregroundStyle(skin.textPrimary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { notice = nil } label: {
                DLGlyph("xmark.circle.fill", size: 9).foregroundStyle(skin.textTertiary)
                    .frame(width: 14, height: 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovering ? 1 : 0)
            .accessibilityIdentifier("dl-notice-close")
        }
        .padding(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
        .background(Color(white: 0, opacity: 0.42))
        .border(n.warning ? skin.accent.opacity(0.5) : Color(white: 1, opacity: 0.12), width: 1)
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            if inside { hide?.cancel() } else { scheduleHide() }
        }
        .onTapGesture { if n.message { onMessage(); notice = nil } }
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
        .accessibilityIdentifier("dl-notice")
        .polymerContextMenu { (n.message ? [MenuEntry.action("Show Messages") { onMessage(); notice = nil }] : []) + [.action("Dismiss") { notice = nil }] }
    }

    private func show(_ n: Notice) {
        notice = n
        scheduleHide()
    }

    private func scheduleHide() {
        hide?.cancel()
        hide = Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, !hovering else { return }
            notice = nil
        }
    }
}

// MARK: - Log panel

/// Everything Raven logged, newest last, in a terminal-style panel: the server session, peers,
/// searches, transfers, sharing and messages.
struct LogConsole: View {
    let store: SoulseekStore
    var onClose: @MainActor () -> Void

    @State private var topic: SoulseekStore.LogLine.Topic?
    @State private var filter = ""
    @State private var follow = true
    @Environment(\.skin) private var skin

    /// One line of log text, and the panel's lines area: five and a half lines, so a cut-off line
    /// at the top shows there's more above.
    static let rowHeight = 16.0
    static let headerHeight = 30.0
    static let bottomInset = 4.0
    static let height = headerHeight + rowHeight * 5.5 + bottomInset

    private var shown: [SoulseekStore.LogLine] {
        let needle = filter.trimmingWhitespace.lowercased()
        return store.sessionLog.filter { line in
            (topic == nil || line.topic == topic) && (needle.isEmpty || line.text.lowercased().contains(needle))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            lines
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background(Color(white: 0, opacity: 0.34))
        .border(Color(white: 1, opacity: 0.12), width: 1)
        .fuiCorners(skin)
        .accessibilityIdentifier("dl-log")
    }

    private var header: some View {
        HStack(spacing: 10) {
            DLGlyph("console", size: 12).foregroundStyle(skin.textSecondary).help("Log")
            HStack(spacing: 1) {
                TextOption(title: "All", on: topic == nil, id: "dl-log-all") { topic = nil }
                ForEach(SoulseekStore.LogLine.Topic.allCases, id: \.self) { t in
                    TextOption(title: t.title, on: topic == t, id: "dl-log-\(t.rawValue)") { topic = topic == t ? nil : t }
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                DLGlyph("magnifyingglass", size: 9).foregroundStyle(skin.textTertiary)
                TextField("Filter", text: $filter)
                    .styledFont(TypeScale.caption)
                    .foregroundStyle(skin.textPrimary)
                    .frame(width: 110)
                    .accessibilityIdentifier("dl-log-filter")
            }
            .padding(horizontal: 8)
            .frame(height: 22)
            .background(skin.textPrimary.opacity(0.05))
            TextAction(title: follow ? "Following" : "Follow", id: "log-follow") { follow.toggle() }
                .help(follow ? "New lines scroll into view. Click to stop." : "Scroll to new lines as they arrive")
            TextAction(title: "Copy", id: "log-copy", action: copy)
            TextAction(title: "Clear", id: "log-clear") { store.clearLog() }
            Button(action: onClose) {
                DLGlyph("chevron.down", size: 9).frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(skin.textTertiary)
            .help("Hide the log (⌘J)")
            .accessibilityIdentifier("dl-log-close")
        }
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 6))
        .frame(height: Self.headerHeight)
        .background(Color(white: 1, opacity: 0.03))
        .polymerContextMenu { [.action("Copy Log", copy), .action("Clear Log", destructive: true) { store.clearLog() },
                               .action("Hide Log", shortcut: "⌘J", onClose)] }
    }

    @ViewBuilder
    private var lines: some View {
        let shown = self.shown
        if shown.isEmpty {
            Text(store.sessionLog.isEmpty ? "Nothing logged yet." : "No lines match.")
                .styledFont(TypeScale.mono(11)).foregroundStyle(skin.textTertiary)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(shown) { LogRow(line: $0).id($0.id) }
                        // Scrolling to this keeps the newest line clear of the edge.
                        Color.clear.frame(height: Self.bottomInset).id("end")
                    }
                    .padding(horizontal: 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .clipped()
                .onChange(of: store.sessionLog.last?.id, initial: true) { _, _ in
                    if follow { proxy.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: topic) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: filter) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    private func copy() {
        Platform.clipboard.setString(shown.map { DLTime.clock($0.time) + "  " + $0.topic.rawValue + "  " + $0.text }.joined(separator: "\n"))
    }
}

private struct LogRow: View {
    var line: SoulseekStore.LogLine
    @Environment(\.skin) private var skin

    var body: some View {
        let parts = SessionLog.split(line.text, joiner: "  ")
        return HStack(alignment: .top, spacing: 8) {
            Text(DLTime.clock(line.time)).foregroundStyle(skin.textTertiary)
                .frame(width: 54, alignment: .leading)
            Text(line.topic.rawValue).foregroundStyle(skin.textTertiary)
                .frame(width: 54, alignment: .leading)
            HStack(spacing: 0) {
                Text(parts.event).styledFont(TypeScale.mono(11, bold: true)).foregroundStyle(line.kind == .error ? skin.accent : skin.textPrimary)
                Text(parts.detail.isEmpty ? "" : " " + parts.detail).foregroundStyle(skin.textSecondary).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .styledFont(TypeScale.mono(11))
        .lineLimit(1)
        .frame(height: LogConsole.rowHeight)
        .help(line.text.replacing("  ", with: " "))
        .polymerContextMenu { [.action("Copy Line") { Platform.clipboard.setString(line.text) }] }
    }
}
