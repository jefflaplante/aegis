import AegisCore
import Foundation

/// Everything that belongs to one thread: its conversation, what the agent
/// drew for it, and what its session is running on. The model's `items`,
/// `surface`, `busy` and the rest are views onto one of these.
struct Conversation: Identifiable {
    /// A message waiting for the thread's session to exist.
    struct Outgoing {
        var requestID: String
        var text: String
        var attachments: [PendingAttachment]
        /// `ChatMode.interrupt`, sent only on a live connection.
        var mode: String? = nil
    }

    /// Changes only with thread sync, when the gateway knows the thread
    /// under another id (AppModel+ThreadSync).
    var id: String
    var title: String
    var sessionKey: String?
    /// The conversation's rows, in an object of their own so that a reply
    /// streaming in redraws the chat column and nothing else
    /// (Transcript.swift). `items` reads and writes them; writing does not
    /// change the thread itself.
    let transcript = Transcript()
    @MainActor var items: [ChatItem] {
        get { transcript.items }
        nonmutating set { transcript.items = newValue }
    }
    var activity: [ToolActivity] = []
    var trace: [TraceEntry] = []
    var surface = SurfaceState()
    var session = SessionStatus()
    var busy = false
    /// What the thread's turn waits for (AppModel+TurnWait).
    var wait: TurnWaitIn?
    /// A reply arrived while the thread was not on screen.
    var unread = false
    /// The unread reply ends by asking the user something: the thread
    /// waits on them. Cleared with `unread`.
    var asked = false
    /// Whether the canvas window was open when the thread was last on
    /// screen, or the agent drew on it since.
    var canvasOpen = false
    /// The agent drew on the canvas and the drawing could not be taken (a
    /// frame was lost before it): the snapshot that brings the canvas up
    /// to date opens the window, as the drawing would have.
    var canvasDrawPending = false
    /// What was typed but not sent.
    var draft = ""
    var subagents: [SessionSubAgent] = []
    /// The work of the turn that runs in the thread, while it runs.
    var run: RunState?
    var outbox: [Outgoing] = []
    /// A session has been asked for and not yet answered.
    var awaitingSession = false
    /// The gateway has been asked for this session's history.
    var historyRequested = false
    /// The gateway stops this thread's work when the app has been
    /// disconnected for a while (AppModel+Reconnect.swift).
    var stopOnDisconnect = false
    /// Sub-agents the user closed: no longer listed.
    var dismissedSubAgents: Set<String> = []
    /// After a reconnect: the next history for this thread is merged into
    /// what is on screen, and the next session info says whether a turn is
    /// still running.
    var mergeNextHistory = false
    var adoptBusyFromInfo = false
    /// The thread is waiting on a turn it is not receiving the stream of
    /// (the app reconnected while it ran).
    var reattached = false

    // Thread sync (AppModel+ThreadSync): what the gateway's list says.
    /// A turn runs in the thread, possibly started on another device.
    var remoteBusy = false
    /// A turn of another device mirrored here (threads.live.v1): its
    /// request and the device it runs on.
    var mirrorRequestID: String?
    var mirrorBy: String?
    /// The session the gateway's list last named for the thread.
    var syncedKey: String?
    /// The title is automatic: a name from the first message may replace it.
    var titleAuto = true
    /// Exempt from archive retention.
    var keep = false
    /// Kept on this device only: the gateway did not take it.
    var localOnly = false
    /// Offered to the gateway again at the next connection.
    var localRetry = false
    var note: String?
    /// The last "kept on this device" note put in the transcript, so a
    /// fall back and resync does not say it again.
    var notedLocal: String?
    /// Images put back for this thread while it is not on screen; they go
    /// to the message box when it is shown.
    var draftAttachments: [PendingAttachment] = []
    /// The id the thread had on this device before the gateway's list
    /// gave it another (an adopt answer names threads by their old id).
    var origin: String?
    /// When this device last finished receiving a reply in the thread.
    var lastStreamEnd: Date?
    /// The transcript was read to its end while a turn of this device ran
    /// (`historyReadToEnd`); cleared at the turn's end.
    var readMidTurn = false
    /// Paged history (AppModel+ThreadHistory): where this thread's
    /// transcript stands against the gateway's.
    var history = HistoryPager()

    init(id: String, title: String, sessionKey: String? = nil) {
        self.id = id
        self.title = title
        self.sessionKey = sessionKey
    }
}

/// A sub-agent's own conversation, opened from the thread that spawned it.
public struct SubAgentTranscript: Equatable {
    public var agent: SessionSubAgent
    public var items: [ChatItem]
    /// The gateway has been asked and has not answered yet.
    public var loading: Bool
}

/// A thread as the interface lists it.
public struct ThreadInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var busy: Bool
    public var unread: Bool
    public var isMain: Bool
    /// Sub-agents of the thread that are still running.
    public var runningSubAgents: Int
    /// Exempt from archive retention (thread sync).
    public var keep: Bool = false
    /// Kept on this device only: the gateway did not take it (thread sync).
    public var localOnly: Bool = false
    /// The thread waits on the user: an approval to answer, or an unread
    /// reply that ends with a question.
    public var needsAttention: Bool = false
    /// What its turn waits for, in words, while it waits.
    public var waiting: String?

    /// Whether a thread waits on the user. A reply that only says
    /// something is news (the unread dot), not a wait; an approval waits
    /// whether or not the thread is on screen.
    static func needsAttention(unread: Bool, asked: Bool, approvalWaiting: Bool) -> Bool {
        approvalWaiting || (unread && asked)
    }

    /// The first thread that waits on the user now and did not before, if
    /// any: the one whose chip the bar brings into view.
    static func newlyWaiting(before: [String], now: [String]) -> String? {
        now.first { !before.contains($0) }
    }
}
