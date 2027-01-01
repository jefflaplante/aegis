import AegisCore
import AegisDesign
import AegisScene
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Arrow used on the send control.
private struct SendGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.move(to: CGPoint(x: rect.maxX - rect.width * 0.4, y: rect.minY + rect.height * 0.15))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.4, y: rect.maxY - rect.height * 0.15))
        return path
    }
}

/// Plus sign used on the attach control.
private struct PlusGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.1))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.1))
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.1, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.1, y: rect.midY))
        return path
    }
}

/// Microphone outline used on the listen control.
private struct MicGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let capsule = CGRect(x: rect.midX - rect.width * 0.18, y: rect.minY, width: rect.width * 0.36, height: rect.height * 0.6)
        path.addRoundedRect(in: capsule, cornerSize: CGSize(width: capsule.width / 2, height: capsule.width / 2))
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.42))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - rect.width * 0.12, y: rect.minY + rect.height * 0.42),
            control: CGPoint(x: rect.midX, y: rect.minY + rect.height * 1.02))
        path.move(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.74))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}

/// A square control carrying a drawn glyph.
private struct GlyphButton<Glyph: Shape>: View {
    let glyph: Glyph
    let label: String
    var tint: Color = Theme.accent
    var active = false
    var enabled = true
    let action: () -> Void

    @State private var pressed = false

    init(glyph: Glyph, label: String, tint: Color = Theme.accent, active: Bool = false, enabled: Bool = true, action: @escaping () -> Void) {
        self.glyph = glyph
        self.label = label
        self.tint = tint
        self.active = active
        self.enabled = enabled
        self.action = action
    }

    var body: some View {
        glyph
            .stroke(active ? Theme.void : tint.opacity(enabled ? 1 : 0.3), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            .frame(width: 16, height: 16)
            .frame(width: max(38, Theme.minTarget), height: max(38, Theme.minTarget))
            .background(ChamferedRect(cut: 7).fill(active ? tint : tint.opacity(pressed ? 0.22 : 0.07)))
            .overlay(ChamferedRect(cut: 7).strokeBorder(tint.opacity(enabled ? 0.6 : 0.2), lineWidth: 1))
            .shadow(color: tint.opacity(active ? 0.6 : 0), radius: 9)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if enabled { pressed = true } }
                    .onEnded { _ in
                        let fire = pressed && enabled
                        pressed = false
                        if fire { action() }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { action() } }
    }
}

struct ChatView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var voice: VoiceController

    /// The empty message box: who it goes to and, while wake listening
    /// works, what to say instead of typing.
    private var messageHint: String {
        // A turn runs in this thread on another device: a message now
        // waits behind it.
        if model.activeBusyElsewhere, !model.activeWaitsHere { return "Working on another device. Message \(model.assistantName)" }
        let typed = "Message \(model.assistantName)"
        guard voice.wakeArmed, voice.wakeProblem == nil, let phrase = model.wakePhrase else { return typed }
        return "\(typed) or say \u{201C}\(phrase)\u{201D}"
    }
    /// Kiosk mode: the transcript without the composer.
    var readOnly = false

    @State private var draft = ""
    @FocusState private var composing: Bool
    /// Which list is open above the message box.
    private enum Menu { case commands, models, attach }
    private static let disconnectRow = "aegis:on-disconnect"
    private static let selectRow = "aegis:select-text"
    @State private var menu: Menu?
    /// The conversation as one text to select from, in place of the
    /// transcript: what it held when this was opened.
    @State private var selecting: String?
    /// Pickers for images to attach, and whether a drag is over the chat.
    @State private var pickingFiles = false
    @State private var pickingPhotos = false
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var dropTargeted = false
    /// The command waiting for a second tap before it is sent.
    @State private var confirming: String?
    /// When the row in `confirming` was first tapped.
    @State private var armedAt: Date?

    /// Whether a swipe on the conversation changes the thread.
    private var swipes: Bool {
        !readOnly && !model.showSettings && model.statusSheet == nil && !model.householdOpen
            && !model.savedViewPickerOpen
    }

    /// On a phone the household space and the canvas are chips in the
    /// session bar, beside "/": the home screen has no header for them.
    @ViewBuilder
    private var phoneBarChips: some View {
        if model.householdAvailable {
            let unread = model.relayAvailable ? model.relayInbox.unreadCount : 0
            BarIconChip(
                symbol: "person.2.fill", count: unread, tint: unread > 0 ? Theme.ok : Theme.accent,
                accessibilityName: unread > 0 ? "Household, \(unread) unread messages" : "Household"
            ) { model.toggleHousehold() }
        }
        if CanvasButton.shown(model) {
            let views = model.savedViewsAvailable
            let canvas = CanvasButton.closedCanvas(model)
            BarIconChip(
                symbol: "square.on.square", tint: Theme.accent,
                accessibilityName: canvas ? "Open canvas" : "Canvas, saved views",
                onLongPress: views ? { model.openSavedViewPicker() } : nil
            ) {
                if canvas { model.canvasPresented = true } else { model.openSavedViewPicker() }
            }
            .accessibilityAction(named: "Saved views") { model.openSavedViewPicker() }
        }
    }

    init(model: AppModel, readOnly: Bool = false) {
        self.model = model
        self.voice = model.voice
        self.readOnly = readOnly
    }

    var body: some View {
        let _ = HangTrail.shared.drawn("ChatView")
        let _ = Perf.count(.viewBodies, label: .chat)
        VStack(spacing: 10) {
            if !readOnly {
                ThreadBar(
                    threads: model.threadList, active: model.activeThreadID, canAdd: model.canAddThread,
                    onSelect: { model.selectThread($0) }, onClose: { model.closeThread($0) }, onAdd: { model.newThread() },
                    actions: ThreadChipActions(
                        synced: model.threadsSynced,
                        rename: { model.beginRename($0) },
                        keep: { model.setKeep($0, $1) },
                        move: { model.moveThread($0, by: $1) },
                        openArchived: { model.openArchivedThreads() },
                        openMenu: { model.threadMenu = $0 }))
                    .layoutPriority(1)
            }
            if !model.subagents.isEmpty {
                SubAgentStrip(subagents: model.subagents, openID: model.openSubAgent?.agent.id) { agent in
                    // A second tap on the open one goes back.
                    if model.openSubAgent?.agent.id == agent.id { model.closeSubAgent() } else { model.showSubAgent(agent) }
                } onClose: { agent in
                    model.closeSubAgent(agent)
                }
            }
            if let open = model.openSubAgent {
                SubAgentPanel(
                    transcript: open,
                    onStop: { model.stopSubAgent(open.agent) },
                    onTell: readOnly ? nil : { model.tellSubAgent(open.agent, $0) },
                    onRefresh: { model.refreshSubAgent() },
                    onClose: { model.closeSubAgent() }
                ) {
                    ForEach(open.items) { item in ChatRow(item: item).equatable() }
                }
                .swipeBack { model.closeSubAgent() }
            } else if let text = selecting {
                TranscriptSelectView(text: text) { selecting = nil }
                    // Another thread's text is another selection.
                    .onChange(of: model.activeThreadID) { selecting = nil }
            } else {
                TranscriptColumn(
                    model: model, voice: voice, transcript: model.activeTranscript,
                    canLoadEarlier: model.canLoadEarlier, loadingEarlier: model.loadingEarlier,
                    newestMissing: model.newestMissing, waiting: model.turnWait != nil
                ) { composing = false }
                    // Built again when its rows or these four change, not
                    // for everything else the model says (a tool call).
                    .equatable()
                    // A swipe sideways shows the thread beside this one.
                    // Not in kiosk mode, which has no threads to pick.
                    // Nor under something laid over the conversation.
                    .modifier(ThreadSwipeArea(
                        previous: swipes ? model.threadNeighbors.previous : nil,
                        next: swipes ? model.threadNeighbors.next : nil,
                        entered: model.swipeEntry(),
                        onSettle: { model.swipeThread(forward: $0) },
                        onEntered: { model.threadSwipeEntry = nil }))
            }
            if model.openSubAgent == nil {
                if let run = model.activeRun {
                    RunStrip(run: run)
                } else if !model.activity.isEmpty {
                    activityStrip
                }
            }
            if voice.isListening { listeningReadout }
            if !readOnly, !model.pendingAttachments.isEmpty { attachmentStrip }
            if !readOnly, let open = menuView { open }
            if !readOnly { LiveStrip(model: model, draft: draft) { deliver(interrupt: true) } }
            SessionBar(
                status: model.session, busy: model.canStop, readOnly: readOnly,
                modelsOpen: menu == .models, commandsOpen: menu == .commands || !typedMatches.isEmpty,
                onModels: { toggle(.models) }, onCommands: { toggle(.commands) }, onStop: { model.stopTapped() },
                extras: PhoneLayout.applies && !readOnly ? AnyView(phoneBarChips) : nil)
                // The bar and the message box keep their height; the
                // transcript and an open menu share what is left.
                .layoutPriority(1)
            if !readOnly { composer.layoutPriority(1) }
        }
        // Images can be dragged onto the conversation from the Finder,
        // Files, Photos or a browser.
        .overlay {
            if dropTargeted {
                ChamferedRect(cut: 10)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .background(ChamferedRect(cut: 10).fill(Theme.accent.opacity(0.08)))
                    .overlay(HUDLabel(text: "Drop images to attach", color: Theme.accent))
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: readOnly || !model.attachmentsOffered ? [] : [UTType.image, UTType.fileURL], isTargeted: $dropTargeted) { providers in
            model.attach(providers: providers)
        }
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                for url in urls { model.attach(fileAt: url) }
            }
        }
        .photosPicker(
            isPresented: $pickingPhotos, selection: $pickedPhotos,
            maxSelectionCount: AppModel.maxAttachments, matching: .images)
        .onChange(of: pickedPhotos) {
            let items = pickedPhotos
            guard !items.isEmpty else { return }
            pickedPhotos = []
            for item in items {
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        model.attach(data: data, name: nil)
                    }
                }
            }
        }
        #if os(macOS)
        // Command-V in the message box attaches an image on the clipboard.
        .modifier(ImagePasteMonitor(active: !readOnly && !model.showSettings && model.attachmentsOffered) {
            model.pasteImages(unlessText: true)
        })
        #endif
        .animation(.easeOut(duration: 0.15), value: model.pendingAttachments.count)
        .animation(.easeOut(duration: 0.15), value: menu)
        .animation(.easeOut(duration: 0.15), value: typedMatches.count)
        #if os(macOS)
        // Escape closes a menu, or stops this device's own running turn
        // (never one running on another device).
        .onExitCommand {
            if menu != nil {
                menu = nil
                confirming = nil
            } else if model.escapeStops {
                model.stop()
            }
        }
        #endif
        // The view is rebuilt when the text size changes; keep what was
        // being typed.
        .onAppear {
            if draft.isEmpty { draft = model.unsentDraft }
            // Captures: --demo-menu=commands or --demo-menu=models opens
            // that list.
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("--demo-menu=commands") { menu = .commands }
            if arguments.contains("--demo-menu=models") { menu = .models }
            // --demo-select: the conversation open as text to select.
            if arguments.contains("--demo-select") {
                selecting = TranscriptText.plain(model.items, assistant: model.assistantName)
            }
        }
        .onChange(of: draft) { model.unsentDraft = draft }
        // Text put back by the model (a refused send, a thread that left
        // the list).
        .onChange(of: model.composerRestore) {
            if let restored = model.composerRestore { draft = restored.text }
        }
        #if os(iOS)
        // Config lies over the conversation, which stays where it is: the
        // keyboard would stay up over Config with it.
        .onChange(of: model.showSettings) {
            if model.showSettings { composing = false }
        }
        #endif
    }

}

/// The conversation's rows. The only view that watches the thread's
/// `Transcript`: text streaming into a reply redraws this and nothing
/// around it. `model.items` here is that transcript's rows (the thread on
/// screen).
private struct NewestRow: Equatable {
    var id: ChatItem.ID?
    var length: Int?
    /// Rows, for earlier messages put in above the same newest one.
    var count: Int
}

private struct TranscriptColumn: View, Equatable {
    /// Not watched: what the column shows of the model is handed to it
    /// below, and its rows are the transcript's.
    let model: AppModel
    let voice: VoiceController
    let transcript: Transcript
    let canLoadEarlier: Bool
    let loadingEarlier: Bool
    let newestMissing: Bool
    /// The line that says what the turn waits for is shown below.
    let waiting: Bool
    /// Puts the keyboard away (iOS).
    let hideKeyboard: () -> Void

    nonisolated static func == (lhs: TranscriptColumn, rhs: TranscriptColumn) -> Bool {
        lhs.model === rhs.model && lhs.voice === rhs.voice && lhs.transcript === rhs.transcript
            && lhs.canLoadEarlier == rhs.canLoadEarlier && lhs.loadingEarlier == rhs.loadingEarlier
            && lhs.newestMissing == rhs.newestMissing && lhs.waiting == rhs.waiting
    }

    // Nothing is watched here. A view that is compared before it is built
    // again and also watches an object can lose what the object says: a
    // message sent tells the model and the transcript at once, the
    // comparison (made for the model's sake) finds the column the same,
    // and the rows built for the transcript's sake are dropped with it.
    // The rows are a view of their own below, which is only watched.
    var body: some View {
        TranscriptRows(
            model: model, voice: voice, transcript: transcript, canLoadEarlier: canLoadEarlier,
            loadingEarlier: loadingEarlier, newestMissing: newestMissing, waiting: waiting,
            hideKeyboard: hideKeyboard)
    }
}

/// The rows themselves: built again when the transcript or the voice says
/// something, and when `TranscriptColumn` hands it other values.
private struct TranscriptRows: View {
    let model: AppModel
    @ObservedObject var voice: VoiceController
    @ObservedObject var transcript: Transcript
    let canLoadEarlier: Bool
    let loadingEarlier: Bool
    let newestMissing: Bool
    let waiting: Bool
    let hideKeyboard: () -> Void

    @State private var window = TranscriptWindow()
    /// Earlier messages were asked of the gateway while this was the oldest
    /// row: they are shown above it when they come.
    @State private var awaitingAbove: ChatItem.ID?
    /// Where to go once rows that were put in or taken away have been laid
    /// out: a jump made before that lands by the old places. Held, not
    /// watched.
    @State private var landing = Landing()

    private final class Landing {
        enum Place { case end, row(ChatItem.ID) }
        private var place: Place?
        private var until = Date.distantPast

        /// For a moment, in which the rows can be laid out more than once.
        /// A height that changes later (a message shown in full) is none of
        /// its business.
        func aim(_ place: Place) {
            self.place = place
            until = Date().addingTimeInterval(0.5)
        }

        var now: Place? { Date() < until ? place : nil }
    }

    /// More of the conversation above what is shown: rows already here
    /// first, then a page from the gateway.
    private func showEarlier(_ start: Int) {
        guard start > 0 else {
            awaitingAbove = transcript.items.first?.id
            model.loadEarlierMessages()
            return
        }
        reveal(above: transcript.items[start].id)
    }

    /// Shows a page more, with row `top` left where it was read.
    private func reveal(above top: ChatItem.ID) {
        landing.aim(.row(top))
        window.showEarlier(in: transcript.items)
    }

    var body: some View {
        let _ = HangTrail.shared.drawn("TranscriptRows")
        let items = transcript.items
        let start = window.start(in: items)
        let first = start < items.count ? items[start].id : nil
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                // Not a lazy stack, which froze the Mac: the newest rows,
                // all of them built (`TranscriptWindow`). Not every row
                // either: a few hundred, each with its paragraphs, tables
                // and code, were gone over for every line a streaming
                // reply grew by, and laid out together when a thread
                // opened.
                VStack(alignment: .leading, spacing: 14) {
                    if start > 0 || canLoadEarlier {
                        BarChip(
                            title: start == 0 && loadingEarlier ? "Loading\u{2026}" : "Earlier messages",
                            accessibilityName: "Load earlier messages") { showEarlier(start) }
                            .frame(maxWidth: .infinity)
                    }
                    if items.isEmpty {
                        HUDLabel(text: "Channel open. Say something.", color: Theme.faint)
                            .padding(.top, 8)
                    }
                    ForEach(items[start...]) { item in
                        // The row a reply streams into watches the text
                        // as it comes; the others watch nothing.
                        TranscriptRow(item: item, live: item.streaming ? transcript.live : .idle, model: model)
                            .equatable()
                            .id(item.id)
                    }
                    if newestMissing {
                        // Reading back dropped the newest lines.
                        BarChip(title: "Newest messages", accessibilityName: "Load the newest messages") {
                            model.loadNewestMessages()
                        }
                        .frame(maxWidth: .infinity)
                    }
                    if voice.isListening {
                        // Words appear in the conversation as they are
                        // recognized, whether the mic button or the wake
                        // phrase started the listen. A recording bound for
                        // the gateway has no words until it is transcribed.
                        ChatRow(item: ChatItem(
                            id: "live-speech", role: .user,
                            text: voice.partialTranscript.isEmpty ? "\u{2026}" : voice.partialTranscript,
                            streaming: true))
                            .id("live-speech")
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                // The reply growing keeps the end in view: a jump for each
                // line it grows by, not for each piece of text. A jump has
                // the whole window gone over, on a phone a good part of
                // what a streaming reply cost.
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                    switch landing.now {
                    case .row(let id): proxy.scrollTo(id, anchor: .top)
                    case .end: proxy.scrollTo("end", anchor: .bottom)
                    case nil: if items.last?.streaming == true { proxy.scrollTo("end", anchor: .bottom) }
                    }
                }
            }
            // Open at the newest message, not the oldest.
            .defaultScrollAnchor(.bottom)
            // Tool chips under the conversation, or the keyboard, take from
            // its height: the end of a reply under way stays in view.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                if items.last?.streaming == true { proxy.scrollTo("end", anchor: .bottom) }
            }
            #if os(iOS)
            // A tap on the conversation puts the keyboard away, so there
            // is room to read; so does dragging the conversation down
            // into it. Beside the rows' own gestures, never instead of
            // them: text is still selected and chips still pressed.
            .simultaneousGesture(TapGesture().onEnded { hideKeyboard() })
            .scrollDismissesKeyboard(.interactively)
            #endif
            .onAppear {
                // A transcript that already has content when it appears
                // needs one explicit jump once layout has settled.
                DispatchQueue.main.async { proxy.scrollTo("end", anchor: .bottom) }
            }
            // The newest row is another row, or another length (at the
            // row cap the count does not move). A reply streaming in is
            // followed by its height, above. The length is watched, not the
            // text: comparing the whole reply each time it is drawn costs
            // more the longer it gets.
            //
            // One jump for one change, and not an animated one: the rows
            // would be placed for every frame of it while the reply's own
            // text asks for the end as well.
            .onChange(of: NewestRow(
                id: items.last?.id, length: items.last?.text.utf8.count, count: items.count)
            ) { old, new in
                // The page asked for: read on from where the reader was,
                // not from the end.
                if let top = awaitingAbove, let index = items.firstIndex(where: { $0.id == top }), index > 0 {
                    awaitingAbove = nil
                    reveal(above: top)
                    return
                }
                if new.id != old.id {
                    awaitingAbove = nil
                    window.reset()
                }
                landing.aim(.end)
                proxy.scrollTo("end", anchor: .bottom)
            }
            .onChange(of: waiting) {
                // The line takes room from the conversation: the question
                // it is about stays in view, once that is laid out.
                guard waiting else { return }
                DispatchQueue.main.async { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: first, initial: true) { window.keep(first) }
            .onChange(of: voice.partialTranscript) {
                proxy.scrollTo("end", anchor: .bottom)
            }
            .onChange(of: voice.isListening) {
                proxy.scrollTo("end", anchor: .bottom)
            }
            .onChange(of: items.count - start, initial: true) { _, count in
                transcript.rowsShown = count
            }
        }
    }
}

/// One row of the conversation, built again when its item is another.
/// It watches nothing, for the reason `TranscriptColumn` gives: the row a
/// reply is streaming into is `LiveRow` below.
private struct TranscriptRow: View, Equatable {
    let item: ChatItem
    let live: LiveText
    let model: AppModel

    nonisolated static func == (lhs: TranscriptRow, rhs: TranscriptRow) -> Bool {
        lhs.item == rhs.item && lhs.live === rhs.live && lhs.model === rhs.model
    }

    var body: some View {
        let _ = HangTrail.shared.drawn("TranscriptRow")
        LiveRow(item: item, live: live, model: model)
    }
}

/// A row showing the text as it comes (`LiveText`); a row nothing streams
/// into watches the text that never changes, and is its item.
private struct LiveRow: View {
    let item: ChatItem
    @ObservedObject var live: LiveText
    let model: AppModel

    var body: some View {
        let _ = HangTrail.shared.drawn("LiveRow")
        ChatRow(item: live.shown(item)) { model.loadFullMessage($0) }.equatable()
    }
}

extension ChatView {
    // MARK: Commands and models

    /// Commands matching what is being typed after a slash.
    private var typedMatches: [SessionCommand] {
        SlashCommands.matches(draft: draft, in: model.commands)
    }

    private func toggle(_ which: Menu) {
        confirming = nil
        menu = menu == which ? nil : which
    }

    /// The open list, if any: models, the full command list, or the
    /// commands matching a typed slash.
    private var menuView: ChatMenu? {
        if menu == .attach {
            var rows = [
                ChatMenuRow(id: "photos", title: "Photos", detail: "Pick from the photo library"),
                ChatMenuRow(id: "files", title: "Files", detail: "Pick image files"),
            ]
            if model.clipboardHasImage {
                rows.insert(ChatMenuRow(id: "paste", title: "Paste", detail: "Attach the image on the clipboard"), at: 0)
            }
            return ChatMenu(heading: "Attach an image", rows: rows) { row in
                menu = nil
                switch row.id {
                case "paste": model.pasteImages(unlessText: false)
                case "photos": pickingPhotos = true
                default: pickingFiles = true
                }
            }
        }
        if menu == .models {
            let rows = model.session.models.map { choice in
                ChatMenuRow(
                    id: choice.alias, title: choice.alias,
                    detail: (choice.model ?? "").isEmpty ? "provider default" : SessionStatus.shortName(choice.model ?? ""),
                    note: choice.unavailable == true ? "unavailable" : (choice.alias == model.session.currentAlias ? "in use" : choice.provider),
                    selected: choice.alias == model.session.currentAlias, enabled: choice.unavailable != true)
            }
            guard !rows.isEmpty else {
                return ChatMenu(
                    heading: "Models",
                    rows: [ChatMenuRow(id: "/model", title: "/model", detail: "Ask the gateway which models it has")]
                ) { _ in
                    menu = nil
                    model.send("/model")
                }
            }
            return ChatMenu(heading: "Switch model", rows: rows) { row in
                menu = nil
                model.switchModel(to: row.id)
            }
        }
        let commands = menu == .commands ? model.commands : typedMatches
        guard !commands.isEmpty else { return nil }
        var rows = commands.map { command in
            ChatMenuRow(
                id: command.name, title: command.name, detail: command.description,
                note: command.takesArguments ? command.args : nil, destructive: command.confirm == true)
        }
        if menu == .commands {
            // Not a gateway command: this thread's own setting for what
            // happens to its work when the app goes away.
            let stops = model.stopsOnDisconnect
            rows.append(ChatMenuRow(
                id: Self.disconnectRow, title: "on disconnect",
                detail: stops
                    ? "Work stops after \(Threads.disconnectGraceSeconds) s without Aegis. Tap to keep it running."
                    : "Work keeps running without Aegis. Tap to stop it after \(Threads.disconnectGraceSeconds) s.",
                note: stops ? "stops" : "keeps running", selected: stops))
            // Not a gateway command either: the transcript selects inside
            // one paragraph at a time, this across messages.
            rows.append(ChatMenuRow(
                id: Self.selectRow, title: "select text",
                detail: "Select and copy across messages in this thread"))
        }
        return ChatMenu(heading: "Commands", rows: rows, confirming: confirming) { row in
            if row.id == Self.disconnectRow {
                menu = nil
                model.setStopsOnDisconnect(!model.stopsOnDisconnect)
                return
            }
            if row.id == Self.selectRow {
                menu = nil
                selecting = TranscriptText.plain(model.items, assistant: model.assistantName)
                return
            }
            guard let command = commands.first(where: { $0.name == row.id }) else { return }
            pick(command)
        }
    }

    private func pick(_ command: SessionCommand) {
        if command.name == "/model", !model.session.models.isEmpty {
            // The model list is a better answer than a bare "/model".
            draft = ""
            confirming = nil
            menu = .models
            return
        }
        if command.confirm == true {
            // Two taps, and not a double click: the second counts only
            // once "Tap again to confirm" has had time to be read.
            guard confirming == command.name, let armedAt, ConfirmTap.confirms(armedAt: armedAt) else {
                if confirming != command.name { armedAt = Date() }
                confirming = command.name
                return
            }
        }
        confirming = nil
        menu = nil
        draft = ""
        model.send(command.name)
    }

    /// Images waiting to go with the next message. Tap one to remove it.
    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.pendingAttachments) { attachment in
                    AttachmentChip(name: attachment.name, thumbnail: attachment.thumbnail) {
                        model.removeAttachment(attachment.id)
                    }
                }
            }
        }
        .frame(height: Theme.scaled(52))
    }

    private var activityStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.activity) { entry in
                    let tint: Color = entry.phase == .failed ? Theme.crit : (entry.phase == .done ? Theme.ok : Theme.info)
                    StatusPill(label: entry.name, color: tint, pulsing: entry.phase == .running)
                }
            }
        }
        .frame(height: Theme.scaled(24))
        // The chips are the short form of the activity pane: tap them to
        // open or close the detail.
        .contentShape(Rectangle())
        .onTapGesture { model.showActivity.toggle() }
        .accessibilityHint("Shows or hides the activity pane")
    }

    /// Microphone level while listening. The words themselves are shown in
    /// the conversation.
    private var listeningReadout: some View {
        HStack(spacing: 10) {
            HUDLabel(text: "Listening", color: Theme.ok, size: 9)
            SegmentedBar(fraction: voice.level, tint: Theme.ok, cells: 40)
        }
        .padding(10)
        .background(ChamferedRect(cut: 8).fill(Theme.ok.opacity(0.06)))
        .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.ok.opacity(0.4), lineWidth: 1))
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            // Not on a connection that may not send images (a household
            // member without image uploads).
            if model.attachmentsOffered {
                GlyphButton(glyph: PlusGlyph(), label: "Attach an image", active: menu == .attach) {
                    confirming = nil
                    #if os(macOS)
                    // On the Mac, straight to the file panel. (Dragging images
                    // onto the conversation works as well.)
                    pickingFiles = true
                    #else
                    menu = menu == .attach ? nil : .attach
                    #endif
                }
            }
            ZStack(alignment: .topLeading) {
                if draft.isEmpty {
                    // A message sent while a turn runs is folded into it
                    // (or follows it), so the box stays open.
                    Text(model.busy ? "Add to this request" : messageHint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .truncationMode(.tail)
                        .font(Theme.body(14))
                        .foregroundStyle(Theme.faint)
                        .allowsHitTesting(false)
                }
                TextField("", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Theme.body(14))
                    .foregroundStyle(Theme.text)
                    .tint(Theme.accent)
                    .lineLimit(1...6)
                    .focused($composing)
                    .onSubmit(submit)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: max(38, Theme.minTarget))
            .background(ChamferedRect(cut: 8).fill(Theme.void.opacity(0.65)))
            .overlay(ChamferedRect(cut: 8).strokeBorder(composing ? Theme.accent.opacity(0.85) : Theme.line, lineWidth: 1))

            GlyphButton(
                glyph: MicGlyph(), label: voice.isListening ? "Stop and send" : "Speak",
                tint: Theme.ok, active: voice.isListening
            ) {
                model.toggleListening()
            }
            // "Interrupt and send" is in the strip above (LiveViews), away
            // from Send.
            GlyphButton(
                glyph: SendGlyph(), label: model.sendLabel,
                enabled: !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.pendingAttachments.isEmpty,
                action: submit)
        }
    }

    private func submit() { deliver(interrupt: false) }

    private func deliver(interrupt: Bool) {
        let text = draft
        draft = ""
        menu = nil
        confirming = nil
        if interrupt { model.interruptAndSend(text) } else { model.send(text) }
        #if os(iOS)
        // The iOS keyboard can put text back after the box is emptied: a
        // word it was still correcting, or a suggestion, is committed a
        // moment later, and with the send button (unlike Return) nothing
        // told the keyboard the entry was over. Empty the box again once
        // the keyboard has had its say, unless something new was typed.
        Task { @MainActor in
            for delay: UInt64 in [0, 60_000_000, 200_000_000] {
                if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
                if !draft.isEmpty, text.hasSuffix(draft) || draft == text { draft = "" }
            }
        }
        #endif
    }
}

struct ChatRow: View, Equatable {
    let item: ChatItem
    /// "Show full message" for a message the gateway sent cut.
    var onShowFull: ((String) -> Void)?
    /// The text size the row was made at. Fonts read it when the row is
    /// drawn, so a row made at another size is another row; the menu bar
    /// conversation is not rebuilt when the size changes, as the window is.
    private let textScale = Theme.textScale

    /// A row is the same while its item is. The closure is made anew each
    /// time the transcript is drawn and always does the same thing, so
    /// only whether there is one counts; with `.equatable()` a reply
    /// streaming into the last row leaves the rows above it alone.
    static func == (lhs: ChatRow, rhs: ChatRow) -> Bool {
        lhs.item == rhs.item && (lhs.onShowFull == nil) == (rhs.onShowFull == nil) && lhs.textScale == rhs.textScale
    }

    var body: some View {
        let _ = HangTrail.shared.drawn("ChatRow")
        switch item.role {
        case .user:
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 6) {
                    if !item.images.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(item.images) { image in
                                Thumbnail(data: image.thumbnail, side: 72, mediaID: image.mediaID)
                                    .accessibilityLabel("Image: \(image.name)")
                            }
                        }
                    }
                    if !item.text.isEmpty {
                        Text(item.text)
                            .font(Theme.body(14))
                            .foregroundStyle(Theme.text)
                            .textSelection(.enabled)
                    }
                    showFull
                    lineNote
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(ChamferedRect(cut: 8).fill(Theme.accent.opacity(0.09)))
                .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.accent.opacity(0.4), lineWidth: 1))
            }
        case .assistant:
            HStack(alignment: .top, spacing: 10) {
                Rectangle().fill((item.summary ? Theme.dim : Theme.accent).opacity(0.7)).frame(width: 2)
                VStack(alignment: .leading, spacing: 6) {
                    if item.summary {
                        // A compaction summary stands for messages that are
                        // no longer stored.
                        HUDLabel(text: "Earlier messages were summarised", color: Theme.dim, size: 9)
                    }
                    // Replies are typeset as Markdown, the same way as on the
                    // canvas; the caret rides on the last block while streaming.
                    if RangedRead.rendersMarkdown(item.text) {
                        MarkdownView(text: item.text, size: 14, trailing: item.streaming ? " ▍" : "")
                    } else {
                        // Megabytes of Markdown would stall the layout.
                        Text(item.text)
                            .font(Theme.mono(12))
                            .foregroundStyle(Theme.text)
                            .textSelection(.enabled)
                    }
                    showFull
                    lineNote
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        case .notice:
            Text(item.text)
                .font(Theme.mono(11))
                .foregroundStyle(Theme.dim)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .fault:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HUDLabel(text: "Fault", color: Theme.crit, size: 9)
                Text(item.text).font(Theme.body(12)).foregroundStyle(Theme.crit.opacity(0.9))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension ChatRow {
    /// What became of a message sent during a turn; the device a mirrored
    /// reply ran on.
    @ViewBuilder
    fileprivate var lineNote: some View {
        if let note = item.note {
            Text(note)
                .font(Theme.mono(10))
                .foregroundStyle(Theme.dim)
        }
    }

    @ViewBuilder
    fileprivate var showFull: some View {
        if let length = item.fullLength, let onShowFull {
            BarChip(
                title: "Show full message",
                detail: ByteCountFormatter.string(fromByteCount: Int64(length), countStyle: .file),
                accessibilityName: "Show the full message") { onShowFull(item.id) }
        }
    }
}

/// A small square preview of an image. An image with no preview (an SVG)
/// shows a labelled tile instead; one known by its gateway media id (paged
/// history) is fetched when shown.
private struct Thumbnail: View {
    let data: Data?
    let side: CGFloat
    var mediaID: String?

    @Environment(\.mediaFetch) private var fetch
    @Environment(\.displayScale) private var displayScale
    @State private var fetched: Data?
    /// The preview's pixels, decoded once for the size it is drawn at (not
    /// in `body`, which runs again whenever the conversation changes).
    @State private var image: CGImage?
    /// The bytes in hand have been tried: without pixels now, there is no
    /// preview to show.
    @State private var settled = false

    /// What the pixels shown were decoded from and for.
    private struct Source: Equatable {
        var data: Data?
        var mediaID: String?
        var pixels: Int

        /// Names the decoded pixels: the media id when there is one, else
        /// the preview's own bytes.
        var key: NSString {
            // All of the bytes: previews from one camera start alike.
            let name = mediaID ?? data.map { bytes -> String in
                var hasher = Hasher()
                bytes.withUnsafeBytes { hasher.combine(bytes: $0) }
                return "\(bytes.count):\(hasher.finalize())"
            } ?? "-"
            return "\(name)@\(pixels)" as NSString
        }
    }

    private final class Pixels {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    /// Decoded previews, a few hundred small pictures at most.
    private static let decoded: NSCache<NSString, Pixels> = {
        let cache = NSCache<NSString, Pixels>()
        cache.countLimit = 300
        cache.totalCostLimit = 24 << 20
        return cache
    }()

    var body: some View {
        let size = Theme.scaled(side)
        let source = Source(data: data, mediaID: mediaID, pixels: Int((size * displayScale).rounded(.up)))
        Group {
            // The pixels a row made earlier decoded are shown at once, so
            // a thread opened again does not blink through empty tiles.
            if let image = image ?? Self.decoded.object(forKey: source.key)?.image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Theme.void.opacity(0.6)
                    // Not for the moment a preview in hand is being decoded.
                    if settled || data == nil { HUDLabel(text: "SVG", color: Theme.dim, size: 9) }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(ChamferedRect(cut: 6))
        .overlay(ChamferedRect(cut: 6).strokeBorder(Theme.line, lineWidth: 1))
        .accessibilityElement()
        .accessibilityAddTraits(.isImage)
        .task(id: source) {
            if let kept = Self.decoded.object(forKey: source.key) {
                image = kept.image
                settled = true
                return
            }
            var bytes = data ?? fetched
            if bytes == nil, let mediaID, let fetch {
                // Asked again while the row is there: for a moment around
                // a reconnect nothing can be fetched.
                var waits = MediaRetry.waits[...]
                while bytes == nil, !Task.isCancelled {
                    do {
                        fetched = try await fetch(mediaID).data
                        bytes = fetched
                    } catch {
                        guard MediaRetry.worthwhile(after: error), let wait = waits.popFirst() else { break }
                        try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    }
                }
            }
            guard let bytes, !Task.isCancelled else { return }
            let place = DisplayDecode.Place(
                width: Double(size), height: Double(size), cover: true, scale: Double(displayScale), cap: 256)
            let decoded = await DisplayDecode.decode(bytes, for: place)
            guard !Task.isCancelled else { return }
            image = decoded?.image
            settled = true
            if let pixels = decoded?.image {
                Self.decoded.setObject(Pixels(pixels), forKey: source.key, cost: pixels.bytesPerRow * pixels.height)
            }
        }
    }
}

/// An image waiting to be sent: its preview and name. Tapping removes it.
private struct AttachmentChip: View {
    let name: String
    let thumbnail: Data?
    let onRemove: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Thumbnail(data: thumbnail, side: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(Theme.body(11))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .frame(maxWidth: Theme.scaled(120), alignment: .leading)
                HUDLabel(text: "Remove", color: hovering ? Theme.warn : Theme.faint, size: 8)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(ChamferedRect(cut: 6).fill(Theme.accent.opacity(hovering ? 0.14 : 0.06)))
        .overlay(ChamferedRect(cut: 6).strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onRemove)
        .accessibilityElement()
        .accessibilityLabel("Attached image \(name). Remove")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onRemove)
    }
}

#if os(macOS)
/// Watches for Command-V while the conversation is on screen. A SwiftUI
/// text field pastes text only and gives the app no say, so the key is
/// looked at before the field sees it: when `paste` attaches an image the
/// keystroke is consumed, otherwise it goes on to the field as usual.
private struct ImagePasteMonitor: ViewModifier {
    let active: Bool
    let paste: () -> Bool

    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear { install() }
            .onDisappear { remove() }
            .onChange(of: active) { active ? install() : remove() }
    }

    private func install() {
        guard active, monitor == nil else { return }
        let paste = self.paste
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "v" else { return event }
            // Local monitors run on the main thread.
            let attached = MainActor.assumeIsolated { paste() }
            return attached ? nil : event
        }
    }

    private func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
#endif
