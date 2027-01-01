import AegisCore
import AegisDesign
import AegisScene
import AegisTraining
import SwiftUI

/// Training as the app shows it: the owner's pane, and with the trainer
/// tools on the clients and programs beside it.
struct TrainingDesk: View {
    @ObservedObject var model: AppModel
    var bleed: CGFloat?
    @AppStorage(TrainerTools.key) private var trains = false

    var body: some View {
        if trains, let desk = model.trainer() {
            WithClients(model: model, desk: desk, bleed: bleed)
        } else {
            TrainerDesk(model: model.training(), trainer: model.trainer) { TrainingPane(model: model.training(), bleed: bleed) }
        }
    }

    private struct Asked: Identifiable { let id: String }

    private struct WithClients: View {
        let model: AppModel
        @ObservedObject var desk: TrainerModel
        let bleed: CGFloat?
        @AppStorage(TrainerTools.coachKey) private var talks = false
        @State private var asking: Asked?

        var body: some View {
            TrainerDesk(model: model.training(), trainer: { desk }, notice: notice) { TrainingPane(model: model.training(), bleed: bleed) }
                .environment(\.clientCoach, desk.server.isOn && desk.server.offer?.talks == true && talks
                    ? ClientCoachAction(title: "Ask the assistant") { asking = Asked(id: $0) } : nil)
                .sheet(item: $asking) { asked in
                    ClientChatSheet(ClientChat(asked.id, desk: desk, server: GatewayTrainer(person: model.records ?? .original)), desk: desk) { asking = nil }
                }
        }

        private var notice: TrainerNotice? {
            guard desk.server.wasRemoved else { return notBackedUp }
            return TrainerNotice(
                text: "Your clients are no longer on the server: another device removed them, or it is a new server. They are still on this \(HostApp.device).",
                button: "Settings") { model.showSettings = true }
        }

        /// Clients on this device alone, and no file of the last week.
        private var notBackedUp: TrainerNotice? {
            guard !desk.isDemo, desk.server.offer != nil, !desk.server.isOn, !desk.clients.isEmpty else { return nil }
            let days = model.clientBackup(desk).made.map { Int(Date().timeIntervalSince($0) / 86_400) }
            guard days ?? .max > 7 else { return nil }
            return TrainerNotice(
                text: "\(days.map { "Last backup \($0) days ago." } ?? "There is no backup yet.") Without one, a lost \(HostApp.device) loses your clients.",
                button: "Settings") { model.showSettings = true }
        }
    }
}

/// The conversation about one client. Blue, like everything of a client's,
/// so that it is not taken for the owner's own.
struct ClientChatSheet: View {
    @StateObject private var chat: ClientChat
    @ObservedObject private var desk: TrainerModel
    private let onClose: () -> Void
    @State private var draft = ""
    @State private var listing = false
    @FocusState private var typing: Bool

    static let opening = "Look at the client's training since the program began: sessions done against the plan, lifts that move and lifts that are stuck, and effort. What stands out, and what would you change?"

    init(_ chat: @autoclosure @escaping () -> ClientChat, desk: TrainerModel, onClose: @escaping () -> Void) {
        _chat = StateObject(wrappedValue: chat())
        (self.desk, self.onClose) = (desk, onClose)
    }

    var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 0) {
                header
                if listing {
                    kept
                } else {
                    if chat.items.isEmpty, chat.state == "idle" || chat.state == "sending" {
                        start.padding(.horizontal, 14).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    } else {
                        thread
                    }
                    if let problem = chat.problem {
                        Text(problem).font(Theme.body(12)).foregroundStyle(Theme.warn)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 6)
                    }
                    compose
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 620, minHeight: 520, idealHeight: 700)
        #endif
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .onDisappear { chat.close() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HUDLabel(text: "About \(chat.firstName)", color: Palette.info, size: 13)
                if !listing, chat.cost > 0 {
                    Text(Self.price(chat.cost)).font(Theme.mono(10)).foregroundStyle(Theme.dim)
                        .accessibilityLabel("This conversation: \(Self.price(chat.cost))")
                }
            }
            Spacer()
            HUDIconButton(symbol: "clock.arrow.circlepath", label: "Conversations", lit: listing) { listing.toggle() }
            HUDIconButton(symbol: "square.and.pencil", label: "New conversation") {
                listing = false
                Task { await chat.open() }
            }
            HUDIconButton(symbol: "xmark", label: "Close", action: onClose)
        }
        .padding(14)
    }

    static func price(_ usd: Double) -> String { usd < 0.01 ? "under $0.01" : "about $" + String(format: "%.2f", usd) }

    private var start: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ask how \(chat.firstName) is doing, or have a day of the program changed. What you ask and what is read for it go to \(TrainerServerSettings.reader(desk.server.offer)). It is told \u{201C}the client\u{201D}, never the name.")
                .font(Theme.body(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            HUDButton(title: "How is it going?", symbol: "calendar", tint: Palette.info) { Task { await chat.send(Self.opening) } }
                .disabled(chat.busy)
        }
    }

    private var thread: some View {
        ThreadScroll(follow: Moved(items: chat.items, state: chat.state), typing: typing) {
            ForEach(chat.items) { item in
                ClientItemView(item: item, chat: chat, lines: item.kind == .card ? chat.lines(item) : [])
            }
            if chat.busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Working on it").font(Theme.body(12)).foregroundStyle(Theme.dim)
                }
                .accessibilityElement(children: .combine)
            }
            if chat.state == "stuck" {
                HUDButton(title: "Try again", symbol: "arrow.clockwise") { Task { await chat.tryAgain() } }
            }
        }
    }

    private struct Moved: Equatable {
        let items: [ClientTalkView.Item]
        let state: String
    }

    private var compose: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(chat.firstName)'s training only. Not your data, not other clients.")
                .font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask about \(chat.firstName)", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Theme.body(14))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1...5)
                    .focused($typing)
                    .onSubmit(send)
                    .padding(10)
                    .frame(minHeight: Theme.minTarget)
                    .background(ChamferedRect(cut: 6).fill(Theme.void.opacity(0.6)))
                    .overlay(ChamferedRect(cut: 6).strokeBorder(typing ? Palette.info.opacity(0.85) : Theme.line, lineWidth: 1))
                if chat.state == "thinking" {
                    HUDIconButton(symbol: "stop.fill", label: "Stop", tint: Theme.warn) { Task { await chat.stop() } }
                } else {
                    HUDIconButton(symbol: "arrow.up", label: "Send", tint: Palette.info, lit: !draft.isEmpty && !chat.busy, action: send)
                        .disabled(chat.busy)
                }
            }
        }
        .padding(14)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !chat.busy else { return }
        draft = ""
        typing = false
        Task {
            guard await !chat.send(text) else { return }
            // Not sent: back in the box, with the reason above it.
            if draft.isEmpty { draft = text }
        }
    }

    private var kept: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                if chat.talks?.isEmpty == true {
                    Text("No conversations about \(chat.firstName) yet.").font(Theme.body(13)).foregroundStyle(Theme.dim)
                }
                ForEach(chat.talks ?? []) { talk in
                    KeptTalk(talk: talk, onOpen: {
                        listing = false
                        Task { await chat.open(talk.id) }
                    }, onDelete: { Task { await chat.delete(talk.id) } })
                }
                if let problem = chat.problem { Text(problem).font(Theme.body(12)).foregroundStyle(Theme.warn) }
                Text("They are kept on your Conduit server, apart from your own conversations. Search and memory do not read them.")
                    .font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
        }
        .task { await chat.loadTalks() }
    }
}

private struct KeptTalk: View {
    let talk: ClientTalk
    let onOpen: () -> Void
    let onDelete: () -> Void
    @State private var deleting = false

    var body: some View {
        HUDPanel(title: talk.when?.formatted(date: .abbreviated, time: .shortened) ?? "Conversation", trailing: talk.cost_usd.map(ClientChatSheet.price)) {
            Text(talk.title).font(Theme.body(13)).foregroundStyle(Theme.text).lineLimit(2)
            HStack(spacing: 8) {
                if deleting {
                    HUDButton(title: "Delete it", tint: Theme.warn, action: onDelete)
                    HUDButton(title: "Keep", tint: Theme.dim) { deleting = false }
                } else {
                    HUDButton(title: "Open", symbol: "text.bubble", action: onOpen)
                    HUDButton(title: "Delete", symbol: "trash", tint: Theme.dim) { deleting = true }
                }
            }
        }
    }
}

private struct ClientItemView: View {
    let item: ClientTalkView.Item
    let chat: ClientChat
    let lines: [String]

    var body: some View {
        switch item.kind {
        case .you:
            Text(item.text)
                .font(Theme.body(13)).foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .padding(10)
                .background(ChamferedRect(cut: 7).fill(Palette.info.opacity(0.14)))
                .overlay(ChamferedRect(cut: 7).strokeBorder(Palette.info.opacity(0.4), lineWidth: 1))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("You: \(item.text)")
        case .coach:
            MarkdownView(text: item.text).textSelection(.enabled)
        case .tool:
            HStack(spacing: 6) {
                Image(systemName: item.failed == true ? "xmark.circle" : "checkmark.circle").accessibilityHidden(true)
                Text(item.failed == true ? "\(item.text) (not done)" : item.text)
            }
            .font(Theme.mono(11))
            .foregroundStyle(item.failed == true ? Theme.warn : Theme.dim)
        case .card:
            HUDPanel(title: "Suggested change", trailing: said, tint: item.state == "waiting" ? Palette.info : Theme.dim) {
                Text(item.text).font(Theme.body(14)).foregroundStyle(Theme.text)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(Theme.body(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                if item.state == "waiting" {
                    if lines.isEmpty {
                        Text("The program already says this.").font(Theme.body(13)).foregroundStyle(Theme.dim)
                    }
                    HStack(spacing: 8) {
                        HUDButton(title: "Use it", symbol: "checkmark", prominent: true) { Task { await chat.decide(item, accept: true) } }
                            .disabled(lines.isEmpty)
                        HUDButton(title: "No", tint: Theme.dim) { Task { await chat.decide(item, accept: false) } }
                    }
                }
            }
        case .note:
            Text(item.text).font(Theme.body(12)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var said: String? {
        switch item.state {
        case "accepted": "used"
        case "declined": "not used"
        case "failed": "not done"
        default: nil
        }
    }
}
