import AegisCore
import AegisDesign
import AegisScene
import SwiftUI

/// What opens the chat: a kept conversation, or a question for a new one.
struct CoachStart: Identifiable {
    let id = UUID()
    var talk = ""
    var question: String?
    /// Goes with the question, once the owner sends them.
    var photo: Data?

    static let week = "Look at my last seven days: training, food against my target, weight trend, and the health figures you may read. What stands out, and what would you change next week?"
    static let client = "Look at the client's training since the program began: sessions done against the plan, lifts that move and lifts that are stuck, and effort. What stands out, and what would you change?"
    static let target = "Why did my target change? Say what it was, what it is now, and which figures moved it."
}

/// Asks about the week when it is tapped, and never by itself.
struct CoachWeekCard: View {
    @ObservedObject var coach: Coach
    let ask: () -> Void

    var body: some View {
        if coach.isOn {
            HUDPanel(title: "Coach") {
                Text("Your training, food and weight of the last seven days, looked at together.")
                    .font(Theme.body(12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                HUDButton(title: "Ask the coach about this week", symbol: "text.bubble", action: ask)
            }
        }
    }
}

/// The chat.
struct CoachSheet: View {
    @ObservedObject var coach: Coach
    let start: CoachStart
    /// A column beside the page, not a sheet over it.
    let beside: Bool
    let onClose: () -> Void

    @StateObject private var chat: CoachChat
    @State private var draft = ""
    @State private var photo: Data?
    @State private var listing = false
    @State private var access = false
    @FocusState private var typing: Bool

    /// `client`: a trainer's conversation about them, and not the owner's.
    init(coach: Coach, client: CoachClient? = nil, start: CoachStart, beside: Bool = false, onClose: @escaping () -> Void) {
        self.coach = coach
        self.start = start
        self.beside = beside
        self.onClose = onClose
        _chat = StateObject(wrappedValue: CoachChat(coach: coach, client: client))
    }

    private var client: CoachClient? { chat.client }

    var body: some View {
        ZStack {
            if !beside { Backdrop() }
            VStack(spacing: 0) {
                header
                if listing {
                    CoachTalksView(
                        chat: chat,
                        onOpen: { id in
                            listing = false
                            Task { await chat.open(id) }
                        },
                        onDelete: { id in Task { await chat.delete(id) } })
                } else {
                    // Not in the scroll view: a lazy stack with so little in
                    // it can lose its place when a keyboard comes or goes.
                    if chat.items.isEmpty, chat.state == "idle" {
                        opening.padding(.horizontal, 14).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    } else {
                        thread
                    }
                    if let problem = chat.problem {
                        Text(problem).font(Theme.body(12)).foregroundStyle(Theme.warn)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 6)
                    }
                    compose
                }
            }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $access) { CoachAccess(coach: coach) { access = false } }
        .task {
            guard let given = start.photo else { return await chat.open(start.talk, ask: start.question) }
            draft = start.question ?? ""
            photo = await Task.detached { CoachPhoto.ready(given) }.value
            await chat.open(start.talk)
            if photo == nil, chat.problem == nil { chat.problem = "That photo could not be read." }
        }
        .onDisappear { Task { [chat] in await chat.close() } }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                if let client {
                    HUDLabel(text: "About \(client.name ?? "the client")", color: Palette.info, size: 13)
                } else {
                    HUDLabel(text: "Coach", color: Theme.text, size: 13)
                }
                if !listing, chat.used.tokens > 0 {
                    Text(chat.used.words).font(Theme.mono(10)).foregroundStyle(Theme.dim)
                        .accessibilityLabel("This conversation: \(chat.used.words)")
                }
            }
            Spacer()
            HUDIconButton(symbol: "clock.arrow.circlepath", label: "Conversations", lit: listing) { listing.toggle() }
            HUDIconButton(symbol: "square.and.pencil", label: "New conversation") {
                listing = false
                Task { await chat.open() }
            }
            HUDIconButton(symbol: "xmark", label: beside ? "Hide the coach" : "Close", action: onClose)
        }
        .padding(14)
    }

    private var thread: some View {
        ScrollViewReader { reader in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(chat.items) { item in
                        CoachItemView(item: item, chat: chat) { access = true }
                    }
                    if chat.state == "thinking" { CoachThinking() }
                    if chat.state == "stuck" {
                        HUDButton(title: "Try again", symbol: "arrow.clockwise") { Task { await chat.tryAgain() } }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: chat.items) { _, _ in reader.scrollTo("end", anchor: .bottom) }
            .onChange(of: chat.state) { _, _ in reader.scrollTo("end", anchor: .bottom) }
            .onChange(of: typing) { _, _ in
                // Once the keyboard has come or gone.
                Task {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    withAnimation { reader.scrollTo("end", anchor: .bottom) }
                }
            }
        }
    }

    private var opening: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let client {
                Text("Ask how \(client.firstName) is doing, or have a day of the program changed. What you ask and what the coach reads for it go to Anthropic, on your account. It is told \u{201C}the client\u{201D}, never the name.")
                    .font(Theme.body(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                HUDButton(title: "How is it going?", symbol: "calendar", tint: Palette.info) { Task { await chat.send(CoachStart.client) } }
            } else {
                Text("Ask about your training, food or weight, or have a routine changed or a meal logged. What you ask and what the coach reads for it go to Anthropic, on your account.")
                    .font(Theme.body(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                HUDButton(title: "This week", symbol: "calendar") { Task { await chat.send(CoachStart.week) } }
            }
        }
    }

    private var compose: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let photo { attached(photo) }
            if let client {
                Text("\(client.firstName)'s training only. Not your data, not other clients.")
                    .font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            composeLine
        }
        .padding(14)
    }

    /// The photo that waits to be sent, and what sending it means.
    private func attached(_ data: Data) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                CoachPhotoView(load: { data }, height: 90)
                Text("This photo goes to Anthropic with your message, on your account. It is kept in this conversation until you delete it.")
                    .font(Theme.body(12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HUDIconButton(symbol: "xmark", label: "Remove the photo") { photo = nil }
            }
            if !coach.photosAgreed {
                Text("Photos are new. When you turned the coach on, it could send only text.")
                    .font(Theme.body(12)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                HUDButton(title: "I agree to send photos", symbol: "checkmark", prominent: true) { coach.agreeToPhotos() }
            }
        }
    }

    private var composeLine: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(client.map { "Ask about \($0.firstName)" } ?? "Ask the coach", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(Theme.body(14))
                .foregroundStyle(Theme.text)
                .lineLimit(1...5)
                .focused($typing)
                .padding(10)
                .frame(minHeight: Theme.minTarget)
                .background(ChamferedRect(cut: 6).fill(Theme.void.opacity(0.6)))
                .overlay(ChamferedRect(cut: 6).strokeBorder(typing ? Theme.accent.opacity(0.85) : Theme.line, lineWidth: 1))
            if chat.state == "thinking" || chat.state == "waiting" {
                HUDIconButton(symbol: "stop.fill", label: "Stop", tint: Theme.warn) { Task { await chat.stop() } }
            } else {
                HUDIconButton(symbol: "arrow.up", label: "Send", tint: Theme.accent, lit: !draft.isEmpty && maySend, action: send)
                    .disabled(!maySend)
            }
        }
    }

    private var maySend: Bool { photo == nil || coach.photosAgreed }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !chat.busy, chat.state != "closed", maySend else { return }
        let sent = photo
        draft = ""
        photo = nil
        typing = false
        Task {
            guard await !chat.send(text, photo: sent), sent != nil else { return }
            // Not sent: back in the box, with the reason above it.
            if draft.isEmpty { draft = text }
            photo = sent
        }
    }
}

/// The coach is reading or writing. Its reasoning is not shown, so this is
/// what says it is at work.
private struct CoachThinking: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Working on it").font(Theme.body(12)).foregroundStyle(Theme.dim)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One thing in the chat.
private struct CoachItemView: View {
    let item: CoachItem
    let chat: CoachChat
    let onAccess: () -> Void

    var body: some View {
        switch item.kind {
        case .you:
            VStack(alignment: .trailing, spacing: 6) {
                if item.photo != nil { CoachPhotoView(load: { chat.photo(item) }) }
                Text(item.text)
                    .font(Theme.body(13)).foregroundStyle(Theme.text)
                    .textSelection(.enabled)
            }
                .padding(10)
                .background(ChamferedRect(cut: 7).fill(Theme.accent.opacity(0.14)))
                .overlay(ChamferedRect(cut: 7).strokeBorder(Theme.accent.opacity(0.4), lineWidth: 1))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.photo == nil ? "You: \(item.text)" : "You, with a photo: \(item.text)")
        case .coach:
            MarkdownView(text: item.text)
                .textSelection(.enabled)
        case .tool:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: item.failed == true ? "xmark.circle" : "checkmark.circle")
                        .accessibilityHidden(true)
                    Text(item.failed == true ? "\(item.text) (not done)" : item.text)
                }
                .font(Theme.mono(11))
                .foregroundStyle(item.failed == true ? Theme.warn : Theme.dim)
                if item.failed == true, item.plugin == "vitals" {
                    HUDButton(title: "What the coach may read", symbol: "eye", tint: Theme.dim, action: onAccess)
                }
                if let undo = item.undo {
                    if undo.done == true {
                        Text("Undone: \(undo.name)").font(Theme.body(12)).foregroundStyle(Theme.dim)
                    } else {
                        HUDButton(title: "Undo: \(undo.name)", symbol: "arrow.uturn.backward", tint: Theme.warn) {
                            Task { await chat.undo(item) }
                        }
                    }
                }
            }
        case .card:
            CoachCardView(item: item, chat: chat)
        case .note:
            Text(item.text).font(Theme.body(12)).foregroundStyle(Theme.warn)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Something the coach proposes: what it says is what Accept does.
private struct CoachCardView: View {
    let item: CoachItem
    let chat: CoachChat

    var body: some View {
        HUDPanel(title: chat.client == nil ? "The coach proposes" : "Suggested change", trailing: said, tint: item.state == "waiting" ? Theme.accent : Theme.dim) {
            Text(item.text).font(Theme.body(14)).foregroundStyle(Theme.text)
            ForEach(Array((item.lines ?? []).enumerated()), id: \.offset) { _, line in
                Text(line).font(Theme.body(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            if item.state == "waiting" {
                HStack(spacing: 8) {
                    HUDButton(title: chat.client == nil ? "Accept" : "Use it", symbol: "checkmark", prominent: true) { Task { await chat.decide(item, accept: true) } }
                    HUDButton(title: chat.client == nil ? "Decline" : "No", tint: Theme.dim) { Task { await chat.decide(item, accept: false) } }
                }
            }
        }
    }

    private var said: String? {
        switch item.state {
        case "accepted": "accepted"
        case "declined": "not accepted"
        case "failed": "not done"
        default: nil
        }
    }
}

/// The kept conversations: open one, or delete it.
struct CoachTalksView: View {
    @ObservedObject var chat: CoachChat
    let onOpen: (String) -> Void
    let onDelete: (String) -> Void
    @State private var deleting: String?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                if chat.talks.isEmpty {
                    Text("No conversations yet.").font(Theme.body(13)).foregroundStyle(Theme.dim)
                }
                ForEach(chat.talks) { talk in
                    HUDPanel(title: talk.when?.formatted(date: .abbreviated, time: .shortened) ?? "Conversation", trailing: talk.used.cost) {
                        Text(talk.title).font(Theme.body(13)).foregroundStyle(Theme.text).lineLimit(2)
                        HStack(spacing: 8) {
                            if deleting == talk.id {
                                HUDButton(title: "Delete it", tint: Theme.warn) {
                                    deleting = nil
                                    onDelete(talk.id)
                                }
                                HUDButton(title: "Keep", tint: Theme.dim) { deleting = nil }
                            } else {
                                HUDButton(title: "Open", symbol: "text.bubble") { onOpen(talk.id) }
                                HUDButton(title: "Delete", symbol: "trash", tint: Theme.dim) { deleting = talk.id }
                            }
                        }
                    }
                }
                Text("They are kept on this \(HostApp.device) only, and are in no backup, the app's own file included.")
                    .font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
        }
        .task { await chat.loadTalks() }
    }
}
