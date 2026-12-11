// Ported from meimei macOS/Views/Downloads/MessagesPage.swift: private messages in the Downloads
// window: a notice to read first, then conversations on the left and the open one on the right.
// Conversations live in memory only (the store). The Downloads view tells the store when this
// page shows (`messagesVisible`), so messages to the open conversation arrive read.
import Polymer

struct MessagesPage: View {
    let store: SoulseekStore
    var onBrowse: @MainActor (String) -> Void
    @State private var newUser = ""
    @State private var readingNotice = false
    @Environment(\.skin) private var skin

    var body: some View {
        Group {
            if !store.settings.messagesAcknowledged || readingNotice {
                ScrollView {
                    MessagesNotice(accepted: store.settings.messagesAcknowledged) {
                        store.settings.messagesAcknowledged = true
                        readingNotice = false
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .clipped()
            } else {
                HStack(spacing: 0) {
                    list.frame(width: 232).frame(maxHeight: .infinity)
                        .background(skin.textPrimary.opacity(0.025))
                    thread.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: 0, initial: true) { _, _ in
            if store.openConversation == nil { store.openConversation = store.conversations.first?.user }
            if let u = store.openConversation { store.markRead(u) }
        }
        .onChange(of: store.openConversation) { _, u in if let u { store.markRead(u) } }
        .onChange(of: store.unreadMessages) { _, _ in if let u = store.openConversation { store.markRead(u) } }
    }

    // MARK: Conversations

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Messages").styledFont(SettingsType.font(15, bold: true)).foregroundStyle(skin.textPrimary)
                Text(subtitle).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
            }
            .padding(EdgeInsets(top: 16, leading: 14, bottom: 0, trailing: 14))
            NewConversationField(text: $newUser) {
                store.startConversation(with: newUser)
                newUser = ""
            }
            .padding(EdgeInsets(top: 12, leading: 10, bottom: 8, trailing: 10))
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(store.conversations) { c in
                        ConversationRow(conversation: c, selected: c.user == store.openConversation,
                                        starred: store.isStarred(c.user), ignored: store.isIgnored(c.user)) {
                            store.openConversation = c.user
                        }
                        .polymerContextMenu { menu(for: c.user) }
                    }
                }
            }
            .clipped()
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                DLGlyph("shield.alert", size: 10)
                Text("Not encrypted").lineLimit(1)
                Spacer(minLength: 4)
                TextAction(title: "Notice", id: "messages-notice") { readingNotice = true }
            }
            .styledFont(TypeScale.caption)
            .foregroundStyle(skin.textTertiary)
            .padding(horizontal: 14)
            .frame(height: 34)
        }
    }

    private var subtitle: String {
        let n = store.conversations.count
        let unread = store.unreadMessages
        if n == 0 { return "No conversations" }
        return "\(n) conversation\(n == 1 ? "" : "s")" + (unread > 0 ? " · \(unread) unread" : "")
    }

    private func menu(for user: String) -> [MenuEntry] {
        [.header(user),
         .action("Browse Their Files") { onBrowse(user) },
         .action(store.isStarred(user) ? "Unstar User" : "Star User") { store.toggleStar(user) },
         .action(store.isIgnored(user) ? "Stop Ignoring" : "Ignore User") { store.toggleIgnore(user) },
         .action("Close Conversation") { store.closeConversation(user) }]
    }

    // MARK: Thread

    @ViewBuilder
    private var thread: some View {
        if let user = store.openConversation, let c = store.conversations.first(where: { $0.user == user }) {
            ThreadView(store: store, conversation: c, onBrowse: { onBrowse(user) })
                .id(user)
        } else {
            VStack(spacing: 8) {
                DLGlyph("messages", size: 22).foregroundStyle(skin.textTertiary)
                Text("No conversation open").styledFont(TypeScale.strong).foregroundStyle(skin.textSecondary)
                Text("Messages other users send you appear on the left. To write to someone, type their username there.")
                    .styledFont(TypeScale.body).foregroundStyle(skin.textTertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("dl-messages-empty")
        }
    }
}

// MARK: - Notice

/// What to know before using private messages. Shown until accepted, and again from the footer.
struct MessagesNotice: View {
    var accepted: Bool
    var onAccept: @MainActor () -> Void
    @Environment(\.skin) private var skin

    private let points: [(glyph: String, title: String, text: String)] = [
        ("notice.unlocked", "Not private",
         "Messages reach the other person through the Soulseek server in plain text. Its operators can read them."),
        ("notice.identity", "Names prove nothing",
         "Anyone can take any username. Someone may pose as a friend, an artist or staff."),
        ("notice.links", "Guard your details",
         "Never share passwords, payment or personal information. i2s never opens links."),
        ("notice.sent", "No unsend",
         "A sent message can't be recalled. If they're offline, they get it when they return."),
        ("notice.ephemeral", "Gone when you quit",
         "Conversations live in memory only. Ignore anyone to drop their messages quietly."),
        ("notice.responsibility", "Yours to answer for",
         "What you send, and what you agree to share, is on you, including the law where you live."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Before you message anyone")
                    .styledFont(SettingsType.font(20, bold: true))
                    .foregroundStyle(skin.textPrimary)
                Text("Messages put you in touch with real people. That is the point, and it is also the risk. Please take a minute with these first.")
                    .styledFont(TypeScale.body).foregroundStyle(skin.textSecondary)
            }
            VStack(alignment: .leading, spacing: 18) {
                ForEach(0..<(points.count + 1) / 2) { row in
                    HStack(alignment: .top, spacing: 28) {
                        point(points[row * 2])
                        if row * 2 + 1 < points.count { point(points[row * 2 + 1]) }
                    }
                }
            }
            HStack(spacing: 16) {
                PillButton(title: accepted ? "Back to Messages" : "Continue", prominent: true, compact: true, id: "dl-messages-accept", action: onAccept)
                LegalLink()
            }
        }
        .frame(maxWidth: 620, alignment: .leading)
        .accessibilityIdentifier("dl-messages-notice")
        .polymerContextMenu { [.action(accepted ? "Back to Messages" : "Continue", onAccept)] }
    }

    private func point(_ p: (glyph: String, title: String, text: String)) -> some View {
        HStack(alignment: .top, spacing: 12) {
            DLGlyph(p.glyph, size: 16).foregroundStyle(skin.textSecondary)
                .frame(width: 18)
                .padding(EdgeInsets(top: 1, leading: 0, bottom: 0, trailing: 0))
            VStack(alignment: .leading, spacing: 3) {
                Text(p.title).styledFont(TypeScale.strong).foregroundStyle(skin.textPrimary)
                Text(p.text).styledFont(TypeScale.caption).foregroundStyle(skin.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Pieces

private struct NewConversationField: View {
    @Binding var text: String
    var onSubmit: @MainActor () -> Void
    @FocusState private var focused: Bool
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 8) {
            DLGlyph("message.plus", size: 11).foregroundStyle(focused ? skin.textPrimary : skin.textTertiary)
            TextField("Message a user", text: $text, onSubmit: { if !text.trimmingWhitespace.isEmpty { onSubmit() } })
                .styledFont(TypeScale.body)
                .foregroundStyle(skin.textPrimary)
                .focused($focused)
                .accessibilityIdentifier("dl-messages-new")
        }
        .padding(horizontal: 9)
        .frame(height: 28)
        .background(skin.textPrimary.opacity(focused ? 0.07 : 0.04))
        .border(focused ? skin.accent.opacity(0.8) : skin.textPrimary.opacity(0.1), width: 1)
        .help("Type a username and press Return")
    }
}

private struct ConversationRow: View {
    var conversation: SoulseekStore.Conversation
    var selected: Bool
    var starred: Bool
    var ignored: Bool
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if starred { DLGlyph("star.fill", size: 8).foregroundStyle(skin.textSecondary) }
                        Text(conversation.user)
                            .styledFont(conversation.unread > 0 || selected ? TypeScale.strong : TypeScale.body)
                            .foregroundStyle(ignored ? skin.textTertiary : skin.textPrimary)
                            .lineLimit(1)
                            .overlay(ignored ? skin.textTertiary.frame(height: 1) : Color.clear.frame(height: 1))
                        Spacer(minLength: 4)
                        Text(MessageTime.short(conversation.last)).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                    }
                    Text(preview).styledFont(TypeScale.caption)
                        .foregroundStyle(conversation.unread > 0 ? skin.textSecondary : skin.textTertiary)
                        .lineLimit(1)
                }
                if conversation.unread > 0 {
                    Text("\(conversation.unread)").styledFont(SettingsType.font(10.5, bold: true)).foregroundStyle(skin.accent)
                }
            }
            .padding(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(skin.textPrimary.opacity(selected ? 0.09 : hovering ? 0.04 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("dl-conversation-" + conversation.user)
    }

    private var preview: String {
        guard let m = conversation.messages.last else { return "No messages yet" }
        return (m.incoming ? "" : "You: ") + m.text.replacing("\n", with: " ")
    }
}

/// One conversation: who, the messages, and a field to reply.
private struct ThreadView: View {
    let store: SoulseekStore
    var conversation: SoulseekStore.Conversation
    var onBrowse: @MainActor () -> Void
    @State private var draft = ""
    @State private var problem: String?
    @FocusState private var focused: Bool
    @Environment(\.skin) private var skin

    private var user: String { conversation.user }
    private var ignored: Bool { store.isIgnored(user) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            transcript
            composer
        }
        .onChange(of: 0, initial: true) { _, _ in focused = true }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(user).styledFont(SettingsType.font(15, bold: true)).foregroundStyle(skin.textPrimary).lineLimit(1)
                Text(ignored ? "Ignored. Their messages are dropped." : "\(conversation.messages.count) message\(conversation.messages.count == 1 ? "" : "s")")
                    .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary).lineLimit(1)
            }
            Spacer(minLength: 8)
            TextAction(title: "Browse Files", id: "thread-browse", action: onBrowse)
            TextAction(title: store.isStarred(user) ? "Unstar" : "Star", id: "thread-star") { store.toggleStar(user) }
            TextAction(title: ignored ? "Stop Ignoring" : "Ignore", id: "thread-ignore") { store.toggleIgnore(user) }
            TextAction(title: "Close", id: "thread-close") { store.closeConversation(user) }
        }
        .padding(EdgeInsets(top: 16, leading: 18, bottom: 10, trailing: 18))
    }

    private var blocks: [[SoulseekStore.Message]] {
        // Consecutive messages from one side, a few minutes apart, read as one block.
        var out: [[SoulseekStore.Message]] = []
        for m in conversation.messages {
            if let last = out.last?.last, last.incoming == m.incoming, m.time.timeIntervalSince(last.time) < 300 {
                out[out.count - 1].append(m)
            } else {
                out.append([m])
            }
        }
        return out
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if conversation.messages.isEmpty {
                        Text("No messages yet. Anything you send goes to \(user) through the Soulseek server, in plain text.")
                            .styledFont(TypeScale.body).foregroundStyle(skin.textTertiary)
                    }
                    ForEach(blocks, id: \.first!.id) { block in
                        MessageBlock(messages: block, user: user)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(EdgeInsets(top: 8, leading: 18, bottom: 8, trailing: 18))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .clipped()
            .onChange(of: conversation.messages.count, initial: true) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        }
        .frame(maxHeight: .infinity)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if ignored {
                HStack {
                    Text("You are ignoring \(user).").styledFont(TypeScale.body).foregroundStyle(skin.textSecondary)
                    TextAction(title: "Stop Ignoring", id: "composer-unignore") { store.toggleIgnore(user) }
                }
                .frame(height: 34)
            } else {
                HStack(spacing: 10) {
                    TextField("Message \(user)", text: $draft, onSubmit: send)
                        .styledFont(TypeScale.body)
                        .foregroundStyle(skin.textPrimary)
                        .focused($focused)
                        .accessibilityIdentifier("dl-message-draft")
                    Button(action: send) {
                        DLGlyph("send", size: 12).frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(draft.trimmingWhitespace.isEmpty ? skin.textTertiary : skin.textPrimary)
                    .help("Send")
                    .accessibilityIdentifier("dl-message-send")
                }
                .padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 4))
                .frame(height: 36)
                .background(skin.textPrimary.opacity(focused ? 0.07 : 0.045))
                .border(focused ? skin.accent.opacity(0.8) : skin.textPrimary.opacity(0.12), width: 1)
            }
            Text(problem ?? (store.status == .online ? "Plain text, through the Soulseek server. Return to send." : "Not connected. Messages can't be sent."))
                .styledFont(TypeScale.caption)
                .foregroundStyle(problem == nil ? skin.textTertiary : skin.textPrimary)
        }
        .padding(EdgeInsets(top: 6, leading: 18, bottom: 14, trailing: 18))
    }

    private func send() {
        if let p = store.sendMessage(draft, to: user) {
            problem = p.isEmpty ? nil : p
            return
        }
        draft = ""
        problem = nil
    }
}

private struct MessageBlock: View {
    var messages: [SoulseekStore.Message]
    var user: String
    @Environment(\.skin) private var skin

    var body: some View {
        let incoming = messages.first?.incoming ?? true
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                Text(incoming ? user : "You").styledFont(TypeScale.strong)
                    .foregroundStyle(incoming ? skin.textPrimary : skin.textSecondary)
                Text(MessageTime.long(messages.first?.time ?? SoulseekStore.now())).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
            }
            ForEach(messages) { m in
                Text(m.text)
                    .styledFont(TypeScale.body)
                    .foregroundStyle(incoming ? skin.textPrimary : skin.textSecondary)
                    .frame(maxWidth: 560, alignment: .leading)
                    .polymerContextMenu { [.action("Copy Message") { Platform.clipboard.setString(m.text) }] }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum MessageTime {
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    private static func local(_ d: Date) -> (day: Int, text: String, clock: String) {
        let t = d.timeIntervalSince1970
        let s = Int((t + Double(Platform.clock.utcOffset(at: t))).rounded(.down))
        let days = Int((Double(s) / 86_400).rounded(.down))
        let secs = s - days * 86_400
        // Civil date from days since 1970 (Howard Hinnant's algorithm).
        let z = days + 719_468, era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097, yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1, month = mp < 10 ? mp + 3 : mp - 9
        return (days, "\(day) \(months[month - 1])", Format.pad(secs / 3600, 2) + ":" + Format.pad(secs / 60 % 60, 2))
    }

    private static func today(_ d: Date) -> Bool { local(d).day == local(SoulseekStore.now()).day }

    /// "14:02" today, else "3 Nov".
    static func short(_ d: Date) -> String {
        guard d.timeIntervalSince1970 > -1e11 else { return "" }
        let l = local(d)
        return today(d) ? l.clock : l.text
    }

    /// "14:02" today, else "3 Nov 14:02".
    static func long(_ d: Date) -> String {
        let l = local(d)
        return today(d) ? l.clock : l.text + " " + l.clock
    }
}
