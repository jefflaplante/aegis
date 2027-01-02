import AegisCore
import AegisDesign
import AegisFood
import AegisScene
import AegisTraining
import AVFoundation
import Combine
import Foundation
import SwiftUI

public struct ChatItem: Identifiable, Equatable, Sendable {
    public enum Role: Sendable { case user, assistant, notice, fault }

    public let id: String
    public var role: Role
    public var text: String
    public var streaming: Bool
    /// Pictures sent with a user message.
    public var images: [ChatImage]
    /// Paged history (AppModel+ThreadHistory): the stored message this is,
    /// once known; `local` while it was sent or streamed here, the gateway
    /// took it, and it is not yet seen stored (a line the gateway never
    /// took is not `local`: it keeps its place and matches nothing).
    public var messageID: String?
    public var local: Bool
    /// The stored id the gateway named on a stream frame (Phase 3).
    public var expectedMessageID: String?
    /// Its stream was cut by a dropped connection; the turn goes on.
    public var interrupted: Bool
    /// What became of a message sent while a turn ran (`SteerNote`), or
    /// the device a mirrored turn ran on.
    public var note: String?
    /// A compaction summary standing for older messages.
    public var summary: Bool
    /// The text was cut by the gateway: the whole message's size in bytes.
    public var fullLength: Int?

    public init(
        id: String = UUID().uuidString, role: Role, text: String, streaming: Bool = false, images: [ChatImage] = [],
        messageID: String? = nil, local: Bool = false, summary: Bool = false, fullLength: Int? = nil,
        expectedMessageID: String? = nil, interrupted: Bool = false
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.streaming = streaming
        self.images = images
        self.messageID = messageID
        self.local = local
        self.summary = summary
        self.fullLength = fullLength
        self.expectedMessageID = expectedMessageID
        self.interrupted = interrupted
        self.note = nil
    }
}

public struct ToolActivity: Identifiable, Equatable, Sendable {
    public enum Phase: Sendable { case running, done, failed }

    public let id: String
    public var name: String
    public var phase: Phase
}

/// The session the window is showing, readable from the connection's
/// reconnect path (which runs off the main actor).
final class SessionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var key: String?

    init(_ key: String?) { self.key = key }

    var value: String? {
        get { lock.lock(); defer { lock.unlock() }; return key }
        set { lock.lock(); key = newValue; lock.unlock() }
    }
}

/// The app's single source of truth: connection, conversation, surface and
/// voice. Views read it and call its intent methods; nothing else talks to
/// the network.
@MainActor
public final class AppModel: ObservableObject {
    @Published public var settings: AppSettings
    @Published public internal(set) var connection: ConnectionState = .idle {
        didSet { connectionChanged(from: oldValue) }
    }
    @Published public private(set) var tailnet: TailnetStatus = .off {
        didSet { tailnetChanged(from: oldValue) }
    }
    @Published public private(set) var assistantName = "Aegis"
    /// The conversations the app keeps open, each with its own session on
    /// the gateway (AppModel+Threads.swift). `items`, `activity`, `trace`,
    /// `surface`, `session` and `busy` below are the state of one of them:
    /// the thread on screen, except while a frame for another thread is
    /// being handled.
    @Published var threads: [Conversation] = [Conversation(id: Threads.mainID, title: Threads.mainTitle)] {
        didSet { threadsDidChange() }
    }
    /// The thread on screen.
    @Published public internal(set) var activeThreadID = Threads.mainID
    /// The sub-agent whose transcript is open in place of the conversation.
    @Published public internal(set) var openSubAgent: SubAgentTranscript?
    /// The thread the conversation properties address right now. It equals
    /// `activeThreadID` except inside `withThread`.
    var scopeThreadID = Threads.mainID
    /// Which thread sent each request, so its answer finds its way back.
    var requestOwners: [String: String] = [:]
    var requestOrder: [String] = []

    /// Where the thread being addressed is in `threads`. Asked for with
    /// nearly every frame, so the last answer is tried before searching.
    var scopeIndex: Int {
        let all = threads
        if scopeIndexHint < all.count, all[scopeIndexHint].id == scopeThreadID { return scopeIndexHint }
        scopeIndexHint = all.firstIndex { $0.id == scopeThreadID } ?? 0
        return scopeIndexHint
    }
    private var scopeIndexHint = 0
    /// Streamed reply text not yet in its row, and the timer that puts it
    /// there (`streamed`, `flushStreamedText`).
    private var streamText = StreamCoalescer<Transcript>()
    private var streamFlush: Task<Void, Never>?
    /// True while the conversation properties address the thread on screen.
    var scopeIsActive: Bool { scopeThreadID == activeThreadID }

    /// The rows of the thread being addressed. They live in the thread's
    /// `Transcript`, not in `threads`: writing them publishes the
    /// transcript, and tells the model through `onRowsChange`.
    public internal(set) var items: [ChatItem] {
        get { threads[scopeIndex].items }
        set { threads[scopeIndex].items = newValue }
    }
    /// The transcript of the thread on screen: what the chat column watches.
    var activeTranscript: Transcript {
        (threads.first { $0.id == activeThreadID } ?? threads[scopeIndex]).transcript
    }

    /// The list of threads changed, or something in one of them other
    /// than its rows.
    private func threadsDidChange() {
        sessionLookup = nil
        threadListCache = nil
        watchTranscripts()
    }

    /// `threadList` as last worked out, until the threads or the approval
    /// cards change (AppModel+Threads).
    var threadListCache: [ThreadInfo]?

    /// The thread a swipe on the conversation last brought on screen.
    var threadSwipeEntry: ThreadSwipeEntry?

    /// Which thread has which session, for routing frames. Made when first
    /// asked for after the threads changed: text streaming into a reply
    /// does not change them, so a reply's frames share one lookup.
    var threadSessions: ThreadSessions {
        if let sessionLookup { return sessionLookup }
        let made = ThreadSessions(threads.map { ($0.id, $0.sessionKey) })
        sessionLookup = made
        return made
    }
    private var sessionLookup: ThreadSessions?

    /// Every thread's transcript tells the model when its rows change, so
    /// views that watch the model still hear of a message arriving. A new
    /// thread's transcript is taken up here.
    private func watchTranscripts() {
        for thread in threads where thread.transcript.onRowsChange == nil {
            thread.transcript.onRowsChange = { [weak self] in self?.objectWillChange.send() }
        }
    }
    public internal(set) var activity: [ToolActivity] {
        get { threads[scopeIndex].activity }
        set { threads[scopeIndex].activity = newValue }
    }
    /// The detailed log behind the activity chips: each request, every tool
    /// call with its arguments and result, and how each turn ended.
    public internal(set) var trace: [TraceEntry] {
        get { threads[scopeIndex].trace }
        set { threads[scopeIndex].trace = newValue }
    }
    /// Whether the activity pane is open. Saved on this device.
    @Published public var showActivity = UserDefaults.standard.bool(forKey: "aegis.showActivity.v1") {
        didSet { UserDefaults.standard.set(showActivity, forKey: "aegis.showActivity.v1") }
    }
    public internal(set) var surface: SurfaceState {
        get { threads[scopeIndex].surface }
        set {
            threads[scopeIndex].surface = newValue
            scenesChanged()
        }
    }
    /// The gateway's saved home screen. It belongs to no session, so it is
    /// kept apart from `surface` and survives session changes.
    @Published public internal(set) var home = SurfaceState() {
        didSet { scenesChanged() }
    }
    /// Home tiles the user closed (see AppModel+Home). `homeClosing` are
    /// within their undo window; `homeAwaiting` have been sent to the
    /// gateway and not confirmed yet. Neither is shown.
    @Published var homeClosing: Set<String> = []
    @Published var homeAwaiting: Set<String> = []
    /// Built-in tiles closed on this device (saved).
    @Published var homeDismissedBuiltIns: Set<String> = []
    /// Tiles of `HomeBoard.addable` the user added on this device.
    @Published var homeAddedTiles: Set<String> = []
    /// The close that can still be undone: what the bar on the home
    /// screen offers.
    @Published var homeUndo: HomeUndo?
    /// Tiles folded down to their title bar, and the order the tiles were
    /// dragged into. Both belong to this device (see AppModel+Home).
    @Published var homeCollapsed: Set<String> = []
    @Published var homeOrder: [String] = []
    /// The home page this device shows, by id (saved; see AppModel+HomePages).
    @Published var homePageID: String?
    /// Tiles moved to another page and not confirmed by the gateway yet.
    @Published var homeMoves = HomeMoves()
    /// Drags within a page sent to a `surface.layout.v1` gateway and not
    /// answered yet (see AppModel+Home).
    @Published var homeReorders = HomeReorders()
    var homePageResync = HomePageResync()
    /// The gateway's saved views and a show waiting for its answer (see
    /// AppModel+SavedViews). Nil list until the gateway sends one.
    @Published var savedViews = SavedViewList()
    /// Whether the saved-view picker is open (held Canvas button).
    @Published public internal(set) var savedViewPickerOpen = false
    /// Who this connection acts for and what it may use (Members.swift in
    /// AegisCore). The owner's until `gateway_info` says otherwise.
    @Published public internal(set) var memberAccess = MemberAccess.owner
    /// The household space and relay notices (AppModel+Household).
    @Published var household = HouseholdState()
    @Published var relayInbox = RelayInbox()
    /// Whether the Household view is open.
    @Published public internal(set) var householdOpen = false
    var householdRefreshPending = false
    /// Shared tiles a member closed on this device (AppModel+Home).
    @Published var sharedTileHides = SharedTileHides()
    /// A short note on a home tile, by tile id (a shared tile refused a
    /// change); clears itself.
    @Published var tileNotices: [String: String] = [:]
    var tileNoticeTimers: [String: Task<Void, Never>] = [:]
    /// The refresh of the home tiles the user asked for, and its outcome
    /// (AppModel+Refresh).
    @Published var tileRefresh = TileRefresh()
    /// Pulls waiting for the refresh that is out, by request id.
    var tileRefreshWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    /// The gateway address and token whose state is loaded: a digest, never
    /// the token (AppModel+Identity). Every per-identity default is kept
    /// under it.
    var identity = IdentityScope.none
    /// Whose training, food and health records are open (AppModel+Personal).
    /// Nil: the gateway has not said yet who this identity is.
    @Published var records: RecordsPerson? = .original
    /// A programme that was opened before it was known who is signed in.
    var waitingProgramme: Result<SharedProgramme, SharedProgramme.Failure>?
    /// Goes up when a received programme is there to see: the window then
    /// shows Training.
    @Published var programmesShown = 0
    /// Counts the menu's asks to show Training or put it away (RootView).
    @Published var trainingToggles = 0
    /// Training is in view, for the menu's words.
    @Published public internal(set) var trainingShown = false
    /// What the current connection's hello declared (contract item 4).
    let helloBox = HelloBox()
    var savedViewNoticeTimer: Task<Void, Never>?
    /// Thread sync (AppModel+ThreadSync, AppModel+ThreadRecall): whose list
    /// the device follows, the gateway's list, the changes waiting for an
    /// answer, and the archive and retention views.
    @Published public internal(set) var threadMode = ThreadSyncMode.local
    var threadBoard = ThreadBoard()
    var threadUpdates = ThreadUpdates()
    var threadFlags = ThreadSyncFlags()
    var threadRound = ThreadSyncRound()
    var snapshotWait: Task<Void, Never>?
    var archivedRefresh: Task<Void, Never>?
    @Published public internal(set) var archivedThreads = ArchivedThreadList()
    @Published public internal(set) var archivedOpen = false
    @Published public internal(set) var archivedTranscript: ArchivedTranscript?
    @Published public internal(set) var threadSettings: ThreadSettingsIn?
    /// "Saving…", or why the retention could not be set.
    @Published public internal(set) var threadSettingsNote: String?
    /// A thread with work running that the user asked to archive.
    @Published public internal(set) var archiveConfirmation: String?
    /// The thread whose title is being edited.
    @Published public var renamingThread: String?
    /// The thread whose menu is open (its chip was held).
    @Published public var threadMenu: String?
    var threadSyncRetry: Task<Void, Never>?
    /// Messages sent and not yet taken by the gateway, so a refusal puts
    /// them back (AppModel+ThreadList); their images by request id.
    var sentLog = SentLog()
    var sentAttachments: [String: [PendingAttachment]] = [:]
    /// Short notices shown one after another (AppModel+ThreadList).
    @Published var notices = NoticeQueue<NoticeAction>()
    var shownNotice: Int?
    /// Windows and the menu-bar conversation showing thread questions.
    @Published var chromeHosts: [ThreadChromeHost: Int] = [:]
    /// Text put back in the message box; the composer takes it.
    @Published public internal(set) var composerRestore: ComposerRestore?
    /// What was being written in threads archived here, until Undo or the
    /// offer runs out (AppModel+ThreadRecall).
    var archiveSalvage = ArchiveSalvage<PendingAttachment>()
    /// Changes to threads still waiting for the gateway's adopt answer.
    var deferredEdits = DeferredThreadEdits()
    /// When this device last asked to move Main (`/topic`, `/home`).
    var ownMainMoveAt: Date?
    /// Long messages being read whole (AppModel+ThreadHistory).
    var fullReads: [String: FullRead] = [:]
    /// History, message and memo requests waiting for an answer, and the
    /// timer that gives up on them (AppModel+HistoryRequests).
    var requestClock = RequestClock()
    var requestClockTask: Task<Void, Never>?
    /// Phase 3 (AppModel+ThreadsLive, AppModel+LiveState): its state,
    /// approval cards, and a stop of another device's turn being confirmed.
    var liveState = LiveClient()
    /// Said to every view that watches the model only when the cards
    /// really change. The one-second tick prunes them while a resolved
    /// card lingers (20 s), and a `@Published` property says it changed
    /// on every write: the whole window was drawn again each second after
    /// every approval, which is when the Mac froze (0.31.0, 565).
    public internal(set) var approvals: ApprovalCards {
        get { approvalStore }
        set {
            guard newValue != approvalStore else { return }
            objectWillChange.send()
            approvalStore = newValue
            threadListCache = nil // a waiting approval marks its thread
        }
    }
    private var approvalStore = ApprovalCards()
    @Published public internal(set) var stopConfirmation: StopConfirmation?
    /// Memos (AppModel+ThreadMemos), behind the archived threads.
    @Published public internal(set) var memoList = MemoList()
    /// The archive view shows memos rather than archived threads.
    @Published public var showingMemos = false
    /// `gateway_info.supports` on this connection (nil: not said).
    @Published var gatewaySupports: [String]?
    /// Push notifications (AppModel+Push): what this connection was told,
    /// the last answer worth showing in Settings, whether the person
    /// allows notifications, requests waiting for an answer, and the
    /// observers that report the app coming to the front.
    var pushRegistrar = PushRegistrar()
    var pushConnection: ObjectIdentifier?
    /// The connection the focus timer was tied to (AppModel+Focus).
    var focusConnection: ObjectIdentifier?
    @Published var pushStatus: String?
    @Published var pushAuthorized: Bool?
    var pushRequests: Set<String> = []
    var pushObservers: [NSObjectProtocol] = []
    /// Row actions this device sent and has not seen settled (AppModel+ListActions).
    @Published var listOutbox = ListOutbox()
    /// Buttons of plugin tiles tapped and not yet answered.
    @Published var pluginButtons = PluginButtons()
    /// The value a slider was let go at while its last one was still on
    /// its way: sent when that one is answered (AppModel+Sliders).
    var sliderQueue: [String: Double] = [:]
    /// The sheet a plugin draws over the window, while one is up
    /// (AppModel+Sheets).
    @Published var openSheet: OpenSheet?
    var pluginButtonExpiry: Task<Void, Never>?
    var listExpiry: Task<Void, Never>?
    var homeCloseTimers: [String: Task<Void, Never>] = [:]
    public internal(set) var busy: Bool {
        get { threads[scopeIndex].busy }
        set { threads[scopeIndex].busy = newValue }
    }
    /// Images picked or dropped for the message being written.
    @Published public internal(set) var pendingAttachments: [PendingAttachment] = []
    /// The model the conversation runs on, how full its context is, the
    /// models that can be switched to and the gateway's slash commands.
    public internal(set) var session: SessionStatus {
        get { threads[scopeIndex].session }
        set { threads[scopeIndex].session = newValue }
    }
    @Published public private(set) var hasToken: Bool
    @Published public var showSettings = false {
        // Config opened over Diagnostics closes it: it does not come back
        // when Config is closed.
        didSet {
            if showSettings, showDiagnostics { showDiagnostics = false }
            if showSettings, showHealthSync { showHealthSync = false }
            if showSettings, showLabEntry { showLabEntry = false }
            if showSettings, focusOpen { focusOpen = false }
        }
    }
    /// Config > Health sync (HealthSyncView), on an iPhone.
    @Published public var showHealthSync = false
    /// Config > Lab results: the form for a report typed in by hand.
    @Published public var showLabEntry = false
    /// The app's own measurements (DiagnosticsView), opened from Config.
    @Published public var showDiagnostics = false
    /// The focus timer's face (FocusHost).
    @Published public var focusOpen = false
    /// The connection details opened from a status badge, if any.
    @Published public var statusSheet: StatusSheet?
    /// What the agent asked the user to look at (see AppModel+Device),
    /// newest first.
    @Published public internal(set) var attention: [AttentionItem] = []
    /// Home devices on any scene the app shows (AppModel+Entities).
    public let entityHub = EntityHub()
    /// Cameras the gateway relays (AppModel+Cameras).
    public let cameraHub = CameraHub()
    /// The house view (AppModel+House).
    public let houseHub = HouseHub()
    var entityTicker: Task<Void, Never>?
    var entityNoticeTimers: [String: Task<Void, Never>] = [:]
    /// Failed attempts in a row since the gateway was last reached, and
    /// when the app last went to the background (AppModel+Revive).
    /// The edge of the window lighting up for the reply that just arrived,
    /// and a reply that arrived while the window was not in view
    /// (AppModel+ReplyCue).
    @Published public internal(set) var replyFlash: ReplyFlash?
    @Published public internal(set) var replyWaiting: ReplyCue.Kind?
    var cuePlayer: AVAudioPlayer?
    /// Demo only: changes the Board page's board every few seconds.
    var demoBoardTicker: Task<Void, Never>?
    /// Demo only: starts the invented track again when it ends (DemoMusic).
    var demoMusicTicker: Task<Void, Never>?
    var failedAttempts = 0
    var revivingTailnet = false
    /// Counts tailnet restarts, so one that was given up on does not
    /// connect when it finally ends (AppModel+Revive).
    var reviveGeneration = 0
    /// Since when the connection has been coming up; nil while it is not
    /// (AppModel+Revive).
    var connectingSince: Date?
    /// Stuck connections started again in a row with none coming online:
    /// each waits longer than the last (`ReturnPlan.connectingDeadline(restarts:)`).
    var stuckRestarts = 0
    var backgroundedAt: Date?
    /// The last return to the front, timed (AppModel+Revive).
    @Published public internal(set) var lastReturn: String?
    var returnRecord: ReturnRecord?
    var returnedAt: Date?
    /// The time iOS grants after the app leaves the front, held so the
    /// connection outlives a short hop to another app. 0 is none.
    var gatewayBackgroundTask = 0
    var lifecycleObservers: [NSObjectProtocol] = []
    /// Text size as a multiple of the designed size, one of
    /// `TextScale.steps`. Saved on this device.
    @Published public private(set) var textScale: Double = TextScale.standard
    /// Set when the gateway presented a TLS certificate this device does
    /// not trust; Config shows it and offers to trust it.
    @Published public private(set) var untrustedCertificate: UntrustedCertificate?

    /// An invite link that was opened (AppModel+Invite).
    @Published var pendingInvite: PendingInvite?
    /// Wall-display mode: full screen, no controls, voice only. On when the
    /// setting is on or the app was launched with `--kiosk`.
    @Published public private(set) var kiosk = false
    /// What is typed but not sent, kept here so it survives the interface
    /// being rebuilt. Not published: only the composer reads it.
    public var unsentDraft = ""
    /// Whether the canvas window is open over the home screen. The agent
    /// opens it by drawing; the user can close and reopen it.
    @Published public var canvasPresented = false
    /// Counts display refreshes. The interface is rebuilt when it changes,
    /// which clears anything a bad render or an interrupted animation left
    /// on screen.
    @Published public private(set) var displayGeneration = 0
    /// The last thing that happened which the avatar marks with a ripple:
    /// a turn finishing, a failure, a tool starting, the agent drawing.
    @Published public internal(set) var corePulse: CorePulse?
    /// True for a few seconds after something failed (the avatar is red).
    @Published public internal(set) var faultShowing = false
    var faultClear: Task<Void, Never>?

    public let voice = VoiceController()
    /// Counts the change notices of this model and of what it keeps
    /// (`publishes_total`).
    private var publishWatch: Set<AnyCancellable> = []
    /// The demo under load (`loadDemoLoad`).
    var demoLoadTask: Task<Void, Never>?
    var demoLoadReport: Task<Void, Never>?

    /// Observers for a companion surface (the watch relay). `onReplyProgress`
    /// receives the request id, the reply text so far and whether it is
    /// final; `onTurnError` receives a failure that ends the current turn;
    /// `onRequestFailed` one request's failure (id, message).
    public var onReplyProgress: ((String, String, Bool) -> Void)?
    public var onTurnError: ((String) -> Void)?
    public var onRequestFailed: ((String, String) -> Void)?
    /// What a request waits for (id, words; "" = over), AppModel+TurnWait.
    public var onRequestWaiting: ((String, String) -> Void)?
    /// The request whose wait was said aloud, so it is said once.
    var saidWait: String?

    private let store: SettingsStore
    var gateway: GatewayConnection?
    private var httpSession: URLSession?
    /// The way the connection takes, nil while there is none
    /// (AppModel+Route).
    @Published public internal(set) var activeRoute: DialRoute?
    let routes = RouteState()
    private var connectTask: Task<Void, Never>?
    /// The gateway session of the thread being addressed. The hello frame
    /// names the session of the thread on screen (`sessionBox`).
    var sessionKey: String? {
        get { threads[scopeIndex].sessionKey }
        set {
            threads[scopeIndex].sessionKey = newValue
            if scopeIsActive { sessionBox.value = newValue }
            saveThreads()
        }
    }
    let sessionBox: SessionBox
    private var voiceCapabilities = VoiceCapabilities.none
    /// Images fetched from the gateway, by media id (AppModel+Media.swift).
    let mediaStore = MediaStore()
    /// What the model measures of itself (AppModel+Performance).
    let perf = PerfState()
    /// The gateway token of the connection in use, for its HTTP requests
    /// (`mediaAPI`, `voiceAPI`): read from the Keychain once per connect,
    /// not for every picture. Gone with the connection.
    private var connectionToken: String?
    var spokenRequests: Set<String> = []
    var lastSyncRequest = Date.distantPast
    private var lastHomeSyncRequest = Date.distantPast
    /// The cached home screen's file (AppModel+HomeCache).
    let homeCache = HomeCacheWriter()
    private var canvasAutoClose: Task<Void, Never>?
    var demoMode = false
    /// The Training pane's model, made when the pane is first opened
    /// (AppModel+Training). The demo has one of its own, in memory.
    var trainingModels: [Bool: TrainingModel] = [:]
    var trainerModels: [Bool: TrainerModel] = [:]
    /// The food log sheet, while it is asked for (AppModel+Food), and the
    /// demo's food model. The real one is `FoodBridge.shared.model`.
    @Published var foodLog: FoodLogRequest?
    var demoFoodModel: FoodModel?
    /// Tells the Training pane's sync when the network has come back.
    var trainingReachability: ReachabilityWatch?

    /// In kiosk mode nobody is there to close the canvas window, so it
    /// closes by itself this long after the agent last drew on it.
    public static let kioskCanvasLinger: TimeInterval = 300

    static let sessionDefaultsKey = "aegis.session.v1"
    static let homeCacheKey = "aegis.home.cache.v1"
    private static let maxItems = 400

    public convenience init(store: SettingsStore = .shared) {
        self.init(store: store, token: Keychain.read(.gatewayToken))
        startFood()
    }

    /// `token`: the gateway token as the Keychain holds it now. Handed in
    /// so a test makes a model without reading the Keychain.
    init(store: SettingsStore, token: String?) {
        SceneNodeDrawing.registerHome()
        self.store = store
        let loaded = store.load()
        self.settings = loaded
        FlapSound.shared.enabled = loaded.flapSound
        MainThreadWatch.shared.start()
        // A main thread that stops answering leaves its stacks behind.
        HangWatchdog.shared.start()
        self.hasToken = !(token ?? "").isEmpty
        self.sessionBox = SessionBox(nil)
        let storedScale = UserDefaults.standard.double(forKey: TextScale.defaultsKey)
        self.textScale = storedScale > 0 ? TextScale.nearest(storedScale) : TextScale.standard
        Theme.textScale = CGFloat(self.textScale)
        // Threads, the cached home screen and the last known access of
        // this gateway and token (AppModel+Identity).
        identity = Self.identityDigest(endpoint: settings.endpoint.normalizedBase, token: token)
        IdentityScope.migrateOnce(UserDefaults.standard, bases: Self.identityBases, identity: identity)
        loadIdentityState()
        self.kiosk = settings.kiosk || ProcessInfo.processInfo.arguments.contains("--kiosk")
        voice.onWakeCommand = { [weak self] text in self?.heardWakeRequest(text) }
        MainThreadWatch.shared.onHitch = { [weak self] ms, start in
            MainActor.assumeIsolated { self?.perfHitch(ms, passFrom: start) }
        }
        objectWillChange.sink {
            Perf.count(.publishes, label: .model)
            Perf.sheets.changed(now: Perf.registry.now())
        }.store(in: &publishWatch)
        entityHub.objectWillChange.sink { Perf.count(.publishes, label: .entities) }.store(in: &publishWatch)
        cameraHub.objectWillChange.sink { Perf.count(.publishes, label: .cameras) }.store(in: &publishWatch)
        voice.objectWillChange.sink { Perf.count(.publishes, label: .voice) }.store(in: &publishWatch)
        #if os(iOS)
        WatchRelay.shared.attach(self)
        PhoneWorkout.shared.prepare()
        // The Lock Screen's buttons (Log, -5, -1 rep) run in this process.
        TrainingLiveControl.handler = { [weak self] action in self?.training().live(action) }
        #endif
        // Observers do not run in the initializer: the cached home screen
        // may already bind sparks.
        scenesChanged()
        watchTranscripts()
    }

    // MARK: Wake word and kiosk

    /// The phrase the app is listening for, when wake listening is on.
    public var wakePhrase: String? {
        // Demo mode shows the hint without opening the microphone.
        guard settings.voice.wakeWordEnabled || demoMode else { return nil }
        return WakeWord.display(custom: settings.voice.wakePhrase, assistantName: assistantName)
    }

    /// Brings wake listening in line with the settings and the assistant's
    /// current name. Called at launch, when settings change and when the
    /// gateway reports its name.
    public func refreshWake() {
        guard settings.voice.wakeWordEnabled, !demoMode else {
            voice.disarmWake()
            return
        }
        voice.armWake(phrases: WakeWord.phrases(custom: settings.voice.wakePhrase, assistantName: assistantName))
    }

    private func heardWakeRequest(_ text: String) {
        // `send` reports in the transcript when the gateway is unreachable.
        send(text, spoken: true)
    }

    public func setKiosk(_ on: Bool) {
        kiosk = on
        if settings.kiosk != on {
            settings.kiosk = on
            store.save(settings)
        }
        if on {
            showSettings = false
            statusSheet = nil
        }
        scheduleCanvasAutoClose()
    }

    private func scheduleCanvasAutoClose() {
        canvasAutoClose?.cancel()
        canvasAutoClose = nil
        guard kiosk, canvasPresented else { return }
        canvasAutoClose = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.kioskCanvasLinger * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.canvasPresented = false
        }
    }

    public var isConfigured: Bool {
        hasToken && settings.endpoint.normalizedBase != nil
    }

    // MARK: Text size

    public func makeTextLarger() { setTextScale(TextScale.larger(than: textScale)) }
    public func makeTextSmaller() { setTextScale(TextScale.smaller(than: textScale)) }
    public func resetTextSize() { setTextScale(TextScale.standard) }

    /// Shows a text size without saving it (the `--demo-text` launch
    /// argument, for looking at a size in captures).
    public func previewTextScale(_ value: Double) {
        let step = TextScale.nearest(value)
        Theme.textScale = CGFloat(step)
        textScale = step
    }

    private func setTextScale(_ value: Double) {
        guard value != textScale else { return }
        // Fonts read Theme.textScale when views are built, so it is set
        // before the published value changes and the interface rebuilds.
        Theme.textScale = CGFloat(value)
        UserDefaults.standard.set(value, forKey: TextScale.defaultsKey)
        textScale = value
    }

    // MARK: Settings

    /// Trusts the certificate the gateway just presented and reconnects.
    /// From then on only that certificate is accepted from this gateway.
    public func trustPresentedCertificate() {
        guard let certificate = untrustedCertificate else { return }
        settings.endpoint.pinnedFingerprint = certificate.fingerprint
        store.save(settings)
        untrustedCertificate = nil
        connect()
    }

    /// The speaker on a board's tile: the flap sound on or off, on this
    /// device, at once.
    public func setFlapSound(_ on: Bool) {
        guard settings.flapSound != on else { return }
        settings.flapSound = on
        store.save(settings)
        FlapSound.shared.enabled = on
        if !on { FlapSound.shared.stop() }
    }

    /// `pinGiven`: the certificate in `next` came with the new address (an
    /// invite), so it is not the old gateway's left in the form.
    public func applySettings(
        _ next: AppSettings, token: String?, tailnetAuthKey: String?, pinGiven: Bool = false
    ) {
        var next = next
        // A typed fingerprint is stored as bare hex; anything else is dropped.
        next.endpoint.pinnedFingerprint = CertificateFingerprint.normalize(next.endpoint.pinnedFingerprint) ?? ""
        if !pinGiven, next.endpoint.normalizedBase != settings.endpoint.normalizedBase,
           next.endpoint.pinnedFingerprint == settings.endpoint.pinnedFingerprint {
            // A different gateway: the old one's certificate is not its.
            next.endpoint.pinnedFingerprint = ""
        }
        let endpointChanged = next.endpoint.normalizedBase != settings.endpoint.normalizedBase
        settings = next
        store.save(next)
        FlapSound.shared.enabled = next.flapSound
        kiosk = next.kiosk || ProcessInfo.processInfo.arguments.contains("--kiosk")
        refreshWake()
        if let token {
            Keychain.write(.gatewayToken, token.trimmingCharacters(in: .whitespacesAndNewlines))
            hasToken = !(Keychain.read(.gatewayToken) ?? "").isEmpty
        }
        if let tailnetAuthKey {
            Keychain.write(.tailnetAuthKey, tailnetAuthKey.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        // Another gateway or token: that identity's own state, nothing of
        // this one's (AppModel+Identity).
        if token != nil || endpointChanged { switchIdentityIfNeeded() }
        connect()
    }

    /// The tailnet node's state, from a start outside `connect`.
    func noteTailnet(_ status: TailnetStatus) { tailnet = status }

    // MARK: Demo

    /// Fills the app with sample content and no network, for screenshots and
    /// for looking at the interface without a gateway (`--demo` launch
    /// argument). Everything shown is invented.
    public func loadDemo() {
        demoMode = true
        HealthSync.shared.loadDemo()
        voice.disarmWake()
        disconnect()
        connection = .online
        tailnet = .running(address: nil)
        items = DemoContent.conversation
        activity = DemoContent.activity
        loadDemoSession()
        loadDemoThreads()
        busy = true
        var demo = SurfaceState()
        if let op = DemoContent.surface { demo.apply(op) }
        surface = demo
        trace = DemoContent.trace(now: Date())
        var demoHome = SurfaceState()
        demoHome.apply(DemoContent.home(now: Date()))
        home = demoHome
        savedViews = SavedViewList(all: SavedViewsDemo.views)
        startDemoEntities()
        startDemoBoard()
        startDemoHouse()
        startDemoMusic()
        updateCameraSupport()
        household = HouseholdState(items: HouseholdDemo.items(now: Date()))
        relayInbox = RelayInbox()
        relayInbox.receive(HouseholdDemo.notice, id: "demo-relay", now: Date().addingTimeInterval(-300))
    }

    /// The demo, started from the Config screen ("Try the demo") by someone
    /// with no gateway to connect to. It opens on the home screen and lasts
    /// until the app is quit.
    public func startDemo() {
        guard !demoMode else { return }
        loadDemo()
        canvasPresented = false
        showSettings = false
    }

    /// Demo only: swaps the canvas for a written report and the last
    /// reply for one with Markdown in it.
    public func loadDemoReport() {
        var demo = SurfaceState()
        if let op = DemoContent.report { demo.apply(op) }
        surface = demo
        busy = false
        if !items.isEmpty { items.removeLast() }
        // A message that went out with a picture, and one waiting to go.
        let preview = DemoContent.demoPNG.flatMap { try? ImagePrep.prepare($0, maxBytes: 20 << 20).thumbnail }
        items.append(ChatItem(
            role: .user, text: "Is this the restart graph you mean?",
            images: [ChatImage(id: "demo-sent", name: "restarts.png", thumbnail: preview)]))
        items.append(ChatItem(role: .assistant, text: DemoContent.reportReply))
        pendingAttachments = [PendingAttachment(
            id: "demo-pending", name: "worker-memory.png", data: Data(), mediaType: "image/png", thumbnail: preview)]
    }

    // MARK: Connection

    public func connect() {
        // Back from the local network, maybe after a suspension: the node
        // kept from before may be dead.
        let leavesLAN = activeRoute?.kind.isLAN == true
        disconnect()
        refreshWake()
        let endpoint = settings.endpoint
        guard endpoint.webSocketURL != nil else {
            connection = .failed(reason: "Set the gateway address in Settings.")
            return
        }
        guard let token = Keychain.read(.gatewayToken), !token.isEmpty else {
            connection = .failed(reason: "Add a gateway token in Settings.")
            return
        }
        guard !endpoint.isCleartextOffDevice else {
            connection = .failed(reason: "Refusing to send the token over plain HTTP outside the tailnet. Use https, or turn the tailnet on.")
            return
        }
        connection = .connecting

        untrustedCertificate = nil
        routes.began = Perf.registry.now()
        let connecting = settings
        connectTask = Task { [weak self] in
            var configuration = URLSessionConfiguration.ephemeral
            var route = DialRoute(kind: endpoint.useTailnet ? .tailnet : .direct, endpoint: endpoint)
            if let local = await RouteResolver.shared.lan(for: endpoint) {
                // The gateway is on this network and proved it: no node.
                route = local
                configuration = LANSession.configuration()
            } else if endpoint.useTailnet {
                guard !Task.isCancelled else { return }
                self?.activeRoute = route
                if leavesLAN { await TailnetManager.shared.restartIfDead() }
                await TailnetManager.shared.onStatus { [weak self] status in
                    Task { @MainActor in self?.tailnet = status }
                }
                do {
                    configuration = try await TailnetManager.configuration(for: connecting)
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.connection = .failed(reason: error.localizedDescription)
                    return
                }
            } else {
                // The switch is off: a node left from an earlier connection
                // is stopped, so the device leaves the tailnet too.
                await TailnetManager.shared.stop()
                await MainActor.run { [weak self] in self?.tailnet = .off }
            }
            guard let self, !Task.isCancelled else { return }
            guard let url = route.endpoint.webSocketURL else { return }
            // Made here, with the trust delegate, for every route: a pinned
            // certificate is checked through the tailnet as well.
            let trust = LANSession.trust(for: route)
            self.routeTaken(route)
            let session = URLSession(configuration: configuration, delegate: trust, delegateQueue: nil)

            let box = self.sessionBox
            let clientName = Self.clientName
            let clientVersion = Self.clientVersion
            let declared = self.helloBox
            declared.value = nil
            let link = GatewayConnection(url: url, token: token, session: session, route: route.kind) { info in
                // A household member's connection declares only what a
                // member may use: no owner capabilities, tools or node
                // types (the gateway would ignore them).
                let access = MemberAccess(info)
                declared.value = access.helloSignature
                // threads.live.v1 only where the gateway offers it.
                var capabilities = ThreadsLive.capabilities(access.capabilities(), supports: info?.supports)
                declared.live = capabilities.contains(Capability.threadsLiveV1)
                // push.v1 only where the gateway offers it (AppModel+Push).
                #if os(iOS) || os(macOS)
                capabilities = PushNegotiation.capabilities(capabilities, supports: info?.supports)
                #endif
                declared.push = capabilities.contains(Capability.pushV1)
                // So is focus.v1 (AppModel+Focus).
                // So is turn.wait.v1 (AppModel+TurnWait).
                capabilities = TurnWaitNegotiation.capabilities(capabilities, supports: info?.supports)
                capabilities = FocusNegotiation.capabilities(capabilities, supports: info?.supports)
                declared.focus = capabilities.contains(Capability.focusV1)
                return ClientHello(
                    client: clientName, version: clientVersion,
                    capabilities: capabilities,
                    sessionKey: box.value,
                    templates: SceneTemplate.catalog,
                    nodes: access.clientDeclarations ? ClientNode.catalog : nil,
                    tools: access.clientDeclarations ? ClientTool.catalog : nil)
            }
            self.gateway = link
            self.httpSession = session
            self.connectionToken = token
            link.start()
            for await event in link.events {
                if Task.isCancelled { break }
                if case .routeEnded(let online) = event {
                    // What was running is settled as after any drop, then
                    // on to the next way.
                    self.handle(.state(.retrying(reason: "Changing route")), endpoint: route.endpoint, token: token)
                    self.routeEnded(online: online)
                    break
                }
                if case .state(let state) = event, state != .online, state != .connecting, state != .idle,
                   let refused = trust.takeRejected() {
                    // The certificate was refused. Retrying cannot help:
                    // stop, and let the user decide whether to trust it.
                    link.stop()
                    self.gateway = nil
                    self.untrustedCertificate = refused
                    self.connection = .failed(reason: refused.replacesTrusted
                        ? "The gateway's certificate has changed."
                        : "The gateway's certificate is not trusted yet.")
                    if !self.kiosk { self.showSettings = true }
                    break
                }
                self.handle(event, endpoint: route.endpoint, token: token)
            }
        }
    }

    /// Forgets this device's tailnet identity and connects again, which
    /// registers it as a new device.
    public func resetTailnet() {
        disconnect()
        Task { [weak self] in
            try? await TailnetManager.shared.reset()
            self?.tailnet = .off
            self?.connect()
        }
    }

    public func disconnect() {
        connectTask?.cancel()
        connectTask = nil
        activeRoute = nil
        routes.watch?.cancel()
        routes.change?.cancel()
        routes.nodeStop?.cancel()
        gateway?.stop()
        gateway = nil
        // A session keeps itself, its connections and its delegate until it
        // is told to end, so each reconnect left one behind. Not at once:
        // asking an ended session for anything is a crash, and what is
        // under way with this one (several pictures being sent) may still
        // ask some minutes on.
        if let ended = httpSession {
            httpSession = nil
            Task.detached {
                try? await Task.sleep(nanoseconds: 600_000_000_000)
                ended.finishTasksAndInvalidate()
            }
        }
        flushStreamedText()
        connectionToken = nil
        busy = false
        connection = .idle
        focusWentOffline()
        entitiesWentOffline()
        houseWentOffline()
    }

    static var clientName: String {
        #if os(iOS)
        return "aegis-ios"
        #else
        return "aegis-macos"
        #endif
    }

    static var clientVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// "0.5.1 (87)": the release and the build that produced it.
    public static var versionDescription: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        guard let build, !build.isEmpty else { return clientVersion }
        return "\(clientVersion) (\(build))"
    }

    private func handle(_ event: ConnectionEvent, endpoint: Endpoint, token: String) {
        switch event {
        case .state(let state):
            // A live gateway sends a turn this device started to its next
            // connection (as a mirror; AppModel+ThreadsLive), so the turn
            // is not over for the watch when the connection drops.
            let wasLive = liveNegotiated
            // What streamed before the change is in its row before any
            // reply is closed below.
            flushStreamedText()
            connection = state
            perfConnection(state)
            noteConnectionState(state)
            if state == .online {
                routeCameOnline()
                refreshVoiceCapabilities(endpoint: endpoint, token: token)
                savedViewsCameOnline()
                householdCameOnline()
                // A gateway that keeps the thread list sends it first;
                // until then (or without one) the device's own list.
                threadSyncCameOnline()
            } else {
                focusWentOffline()
                entitiesWentOffline()
                houseWentOffline()
                // A view being opened gets no answer now.
                savedViewsWentOffline()
                pluginButtons.reset()
                sliderQueue = [:]
                tileRefreshLostConnection()
                householdWentOffline()
                threadSyncWentOffline()
                if busy, !wasLive { onTurnError?("The connection to the gateway dropped.") }
                // Whatever was running in any thread is lost with the
                // connection.
                for id in threads.map(\.id) {
                    withThread(id) {
                        busy = false
                        endTurnWait()
                        Trace.settle(&trace, requestID: nil)
                        // The turn goes on at the gateway; its reply is
                        // stored whole and may start with what is shown.
                        finishStreamingItems(.interrupted)
                    }
                }
            }
        case .frame(let frame):
            route(frame)
        case .routeEnded:
            break // taken in `connect`
        }
    }

    func handle(_ frame: Inbound) {
        // Phase 3: each turn frame once and in order; another device's
        // turn, folded messages and approvals (AppModel+ThreadsLive).
        if case .turnWait(let wait) = frame {
            turnWaits(wait)
            return
        }
        noteTurnWait(frame)
        if liveTake(frame) { return }
        switch frame {
        case .gatewayInfo(let info):
            // Before anything that may connect again.
            learnLAN(info)
            // Whether the gateway keeps the thread list (addendum A1).
            threadSyncInfo(info)
            adoptAccess(info)
            // Push registration and presence (AppModel+Push).
            pushConnected()
            focusConnected()
            houseSupportChanged()
            if !info.assistantName.isEmpty, info.assistantName != assistantName {
                assistantName = info.assistantName
                refreshWake() // the default wake phrase follows the name
            }

        case .sessionSwitch(let change):
            handle(change)

        case .streamStart(let start):
            sentLog.accepted(start.requestID)
            sentAttachments.removeValue(forKey: start.requestID)
            gatewayTook(start.requestID, userMessageID: start.userMessageID)
            adopt(sessionKey: start.sessionKey)
            busy = true
            waitEnded(start.requestID)
            append(ChatItem(id: start.requestID, role: .assistant, text: "", streaming: true, local: true))

        case .streamDelta(let delta):
            streamed(delta.delta, into: delta.requestID)

        case .streamEnd(let end):
            busy = false
            session.apply(turnModel: end.model, contextTokens: end.contextTokens, contextWindow: end.contextWindow)
            activity.removeAll { $0.phase != .running }
            closeTrace(end)
            var finalText = end.content
            if let index = items.lastIndex(where: { $0.id == end.requestID }) {
                if !end.content.isEmpty { items[index].text = end.content }
                finalText = items[index].text
                items[index].streaming = false
                items[index].expectedMessageID = end.messageID
                if items[index].text.isEmpty {
                    items.remove(at: index)
                } else if let stored = end.messageID, !stored.isEmpty {
                    confirmLine(end.requestID, as: stored)
                }
            } else if !end.content.isEmpty {
                append(ChatItem(role: .assistant, text: end.content, local: true, expectedMessageID: end.messageID))
            }
            threads[scopeIndex].lastStreamEnd = Date()
            ownTurnEnded(streamed: end)
            replyProgress(end.requestID, finalText, final: true)
            pulse(.done) // also for a background thread: something finished
            var spoken = false
            if scopeIsActive {
                spoken = speakIfWanted(requestID: end.requestID, reply: end.content)
            } else {
                // A reply in a thread that is not on screen: mark it, and
                // do not talk over whatever the user is doing.
                spokenRequests.remove(end.requestID)
                if !finalText.isEmpty {
                    threads[scopeIndex].unread = true
                    threads[scopeIndex].asked = ReplyCue.kind(of: finalText, awaitingUser: end.awaitingUser) == .question
                }
            }
            if !finalText.isEmpty { replyArrived(finalText, awaitingUser: end.awaitingUser, threadID: scopeThreadID, spoken: spoken) }

        case .toolEvent(let event):
            record(event)

        case .commandResponse(let response):
            // Answered (queued, steered, a command's reply): the gateway
            // has the message.
            if let id = response.requestID, !id.isEmpty {
                sentLog.accepted(id)
                sentAttachments.removeValue(forKey: id)
                // Queued or folded into the running turn: the gateway
                // stores it. Any other answer (a command, an approval
                // reply) stores no user message.
                if UserLineState.takenBy(command: response.command) {
                    gatewayTook(id, userMessageID: response.live?.messageID)
                }
                // Queued, folded or dropped: said on the line itself.
                if steerAnswered(id, command: response.command) { return }
            }
            handle(response)

        case .sessionInfo(let info):
            // Routed here by its session key, so it is this thread's.
            // While a turn works this comes about once a second, mostly
            // with nothing new: what did not change is not set again, so
            // it does not redraw what shows it.
            var status = session
            status.apply(info)
            if status != session { session = status }
            if threads[scopeIndex].run != info.run { threads[scopeIndex].run = info.run }
            if let subagents = info.subagents, subagents != threads[scopeIndex].subagents {
                let wereRunning = threads[scopeIndex].subagents.filter(\.isRunning).count
                threads[scopeIndex].subagents = subagents
                subAgentsChanged(subagents)
                if scopeIsActive, subagents.filter(\.isRunning).count < wereRunning { pulse(.done) }
            }
            sessionStateArrived(info)

        case .error(let error):
            // A synced thread's session is the gateway's to change; only a
            // thread this device keeps itself starts a new one.
            if error.code == "forbidden", let key = error.sessionKey, key == sessionKey,
               threadMode == .local || threads[scopeIndex].localOnly {
                // The session we tried to resume is gone or is not ours
                // (for example after the token changed). Start fresh.
                sessionKey = nil
                surface.reset()
                // A thread other than the main one needs a new session
                // made for it; the main one gets its own with its next
                // message.
                if scopeThreadID != Threads.mainID { requestSession(for: scopeThreadID) }
                return
            }
            // A gateway older than this app does not know every session
            // request the app makes; that is not the user's problem.
            if error.message.hasPrefix("Unknown session action") { return }
            // On connecting, the app asks the gateway about each session
            // it remembers (watch, history, policy). One the gateway no
            // longer has (deleted there, or this is another gateway) is
            // answered "Session not found" with no session and no request
            // named. Nothing the user did failed: it flashed "Something
            // failed" at every launch and left a fault line in whichever
            // thread was showing. A send to a missing session is answered
            // by its request id and still shows.
            if Self.answersARememberedSessionThatIsGone(
                code: error.code, requestID: error.requestID, sessionKey: error.sessionKey, message: error.message) {
                return
            }
            // An error that names a request ends that request. One for a
            // message sent while another turn runs (refused, too large)
            // leaves that turn alone: taken for the end of everything, the
            // reply still streaming stopped being drawn as it grew, and
            // showed its new text only when the window was drawn again.
            if !Self.errorLeavesTurnRunning(requestID: error.requestID, rows: items) {
                busy = false
                finishStreamingItems(.ended)
            }
            if scopeIsActive { pulse(.fault) }
            append(ChatItem(role: .fault, text: error.message))
            onTurnError?(error.message)

        case .surfaceOp(let op):
            apply(op)

        case .system(let text):
            if !text.isEmpty { append(ChatItem(role: .notice, text: text)) }

        case .clientCall(let call):
            handleClientCall(call)

        case .entityState(let frame):
            handleEntityState(frame)

        case .cameraEvent(let frame):
            handleCameraEvent(frame)

        case .entityResult(let result):
            handleEntityResult(result)

        case .surfaceItemResult(let result):
            handleSurfaceItemResult(result)

        case .surfaceSheet(let answer):
            handleSurfaceSheet(answer)

        case .surfaceRefreshed(let answer):
            handleSurfaceRefreshed(answer)

        case .surfaceAck:
            break // taken before routing (AppModel+ListActions)

        case .surfaceViews(let list):
            handleSurfaceViews(list)

        case .surfaceViewShown:
            break // matched by request id before routing (AppModel+SavedViews)

        case .sharedItems, .sharedItem, .sharedResult, .sharedChanged, .relayNotice, .relayMutes:
            break // taken before routing (AppModel+Household)

        case .threadOp, .threadAck, .threadArchived, .threadSettings, .threadHistory, .threadMessageGet, .threadMemos,
             .threadMemoGet, .threadMessage, .approvalResolved, .turnWait:
            break // taken before routing (AppModel+ThreadSync)

        case .pushResult, .pushResolved, .focusState, .focusResult, .houseState, .houseChanged, .houseResult,
             .houseEntities:
            break // taken before routing (AppModel+Push)

        case .healthCheck, .unknown:
            break
        }
    }

    /// A slash command's answer, or a notice about a message sent while a
    /// turn was running ("queued", "steered").
    private func handle(_ response: CommandResponse) {
        switch response.command {
        case "/stop":
            // The gateway sends no stream_end for a cancelled request, so
            // the stop itself is what ends the turn here.
            busy = false
            finishStreamingItems(.ended)
            activity.removeAll()
            Trace.settle(&trace, requestID: nil)
            if scopeIsActive { voice.stopSpeaking() }
        case "/reset", "/new":
            // The gateway cleared the conversation; a transcript of
            // messages the model no longer has would mislead.
            if !response.response.lowercased().contains("fail"), !response.response.lowercased().contains("no active") {
                items.removeAll()
                activity.removeAll()
                session.contextCleared()
            }
        default:
            break
        }
        if !response.response.isEmpty { append(ChatItem(role: .notice, text: response.response)) }
    }

    /// The gateway's answer to a watch, history or policy request for a
    /// session it no longer has: no request and no session named.
    static func answersARememberedSessionThatIsGone(code: String?, requestID: String?, sessionKey: String?, message: String) -> Bool {
        code == "session_error" && (requestID ?? "").isEmpty && (sessionKey ?? "").isEmpty && message.hasPrefix("Session not found")
    }

    /// Whether an error for `requestID` is about another request than the
    /// one whose reply is streaming into `rows`.
    static func errorLeavesTurnRunning(requestID: String?, rows: [ChatItem]) -> Bool {
        guard let requestID, !requestID.isEmpty else { return false }
        let streaming = rows.filter { $0.streaming && $0.role == .assistant }
        return !streaming.isEmpty && !streaming.contains { $0.id == requestID }
    }

    func append(_ item: ChatItem) {
        items.append(item)
        if items.count > Self.maxItems {
            items.removeFirst(items.count - Self.maxItems)
            // Older messages can be read again from the gateway.
            threads[scopeIndex].history.trimmed(oldestID: items.first { $0.messageID != nil }?.messageID)
        }
    }

    /// Text of a reply as it streams, this device's turn or a mirrored
    /// one, added to its row in the thread being addressed. Text for a
    /// row that is not there is dropped. Tokens arrive far faster than
    /// they need drawing, so the text is gathered (AegisCore
    /// `StreamCoalescer`) and shown a few dozen times a second.
    func streamed(_ text: String, into requestID: String) {
        let step = streamText.add(text, requestID: requestID, owner: threads[scopeIndex].transcript, now: Date())
        if !text.isEmpty { perfDeltaWaits(step) }
        switch step {
        case .flushNow:
            flushStreamedText()
        case .flush(let delay):
            streamFlush = Task { [weak self] in
                // No leeway: the default lets a timer this short run
                // several milliseconds late.
                try? await Task.sleep(for: .seconds(delay), tolerance: .zero)
                guard !Task.isCancelled else { return }
                self?.flushStreamedText()
            }
        case .wait:
            break
        }
    }

    /// Puts the streamed text that is waiting into its rows. Called when
    /// its time is up, and before anything else that reads or changes a
    /// reply: every frame that is not streamed text (`route`), a dropped
    /// connection, another thread coming on screen. So a `stream_end`, an
    /// error or a stop finds the row as far as the stream got, and the
    /// watch is sent the text so far before it is sent the last of it.
    func flushStreamedText() {
        streamFlush?.cancel()
        streamFlush = nil
        let chunks = streamText.drain(now: Date())
        guard !chunks.isEmpty else { return }
        let flush = perfFlushBegan()
        var bytes = 0
        for chunk in chunks {
            bytes += chunk.text.utf8.count
            apply(streamed: chunk.text, into: chunk.requestID, of: chunk.owner)
        }
        perfFlushEnded(flush, bytes: bytes)
    }

    /// Only the transcript is published: the chat column redraws, the rest
    /// of the interface does not. The model says so once, when the reply's
    /// first words arrive (the avatar goes from thinking to writing).
    private func apply(streamed text: String, into requestID: String, of transcript: Transcript) {
        guard let reply = transcript.appendStreamed(text, to: requestID) else { return }
        if reply.started { objectWillChange.send() }
        replyProgress(requestID, reply.text, final: false)
    }

    /// How a stream that did not reach its `stream_end` stopped.
    enum StreamStop {
        /// The connection dropped; the turn goes on at the gateway.
        case interrupted
        /// An error or a stop ended the turn: what was streamed is a line
        /// of this device only, with a fixed place.
        case ended
    }

    func finishStreamingItems(_ stop: StreamStop) {
        for index in items.indices where items[index].streaming {
            items[index].streaming = false
            // No stream_end came for it: its turn is not streaming any more.
            perfTurnDropped(items[index].id)
            switch stop {
            case .interrupted: items[index].interrupted = true
            case .ended: items[index].local = false
            }
        }
        items.removeAll { $0.role == .assistant && $0.text.isEmpty }
    }

    /// The activity log's last line of a turn (this device's or a
    /// mirrored one): nothing left running, then model, tokens and cost.
    func closeTrace(_ end: StreamEnd) {
        Trace.settle(&trace, requestID: end.requestID)
        let closing = Trace.summary(
            model: end.model, promptTokens: end.promptTokens, completionTokens: end.completionTokens,
            totalTokens: end.totalTokens, contextTokens: end.contextTokens, contextWindow: end.contextWindow,
            requestCost: end.requestCost, sessionCost: end.sessionCost)
        Trace.append(&trace, TraceEntry(
            kind: .summary, requestID: end.requestID, title: "Turn finished",
            detail: closing.isEmpty ? "The gateway reported no usage for this turn." : closing))
    }

    /// A tool event of a turn in this thread, this device's or a mirrored
    /// one: the activity log, the chips, the avatar's pulse.
    func record(_ event: ToolEvent) {
        Trace.record(
            &trace, tool: event.toolName, event: event.eventType, requestID: event.requestID ?? "",
            args: MirrorText.cut(event.args, truncated: event.live?.truncated == true),
            result: MirrorText.cut(event.result, truncated: event.live?.truncated == true),
            error: event.error, duration: event.duration)
        switch event.eventType {
        case "start":
            if scopeIsActive { pulse(.tool) }
            activity.append(ToolActivity(id: UUID().uuidString, name: event.toolName, phase: .running))
            if activity.count > 8 { activity.removeFirst(activity.count - 8) }
        case "complete", "error":
            if let index = activity.lastIndex(where: { $0.name == event.toolName && $0.phase == .running }) {
                activity[index].phase = event.eventType == "error" ? .failed : .done
            }
            if event.eventType == "error", scopeIsActive { pulse(.fault) }
        default:
            break
        }
    }

    // MARK: Session and surface

    private func adopt(sessionKey key: String) {
        guard !key.isEmpty, key != sessionKey else { return }
        sessionKey = key
        surface.reset()
        requestSurfaceSync(force: true)
    }

    /// Demo mode has no gateway to confirm a closed tile: take it away here.
    func removeHomeTileLocally(_ id: String) {
        home.apply(SurfaceOp(scope: HomeBoard.slot, op: "widget.remove", rev: home.rev &+ 1, widgetID: id))
    }

    /// Demo mode has no gateway to move a tile to another page: store the
    /// entry the gateway would (`HomePages.placement`) here.
    func putHomeTileLocally(_ widget: SurfaceWidget) {
        home.apply(SurfaceOp(scope: HomeBoard.slot, op: "widget.put", rev: home.rev &+ 1, widget: widget))
    }

    private func applyHome(_ op: SurfaceOp) {
        var next = home
        if next.apply(op) == .needsSync {
            guard Date().timeIntervalSince(lastHomeSyncRequest) > 1 else { return }
            lastHomeSyncRequest = Date()
            Task { [gateway] in try? await gateway?.send(SurfaceSyncOut(sessionKey: nil, scope: HomeBoard.slot)) }
            return
        }
        // Only a move is animated. New content in a tile where it was is
        // simply drawn: animated, a changed number had the whole home screen
        // laid out for every frame of a quarter of a second.
        if next.arrangement == home.arrangement {
            home = next
        } else {
            withAnimation(.easeInOut(duration: 0.25)) { home = next }
        }
        homeTilesChanged(by: op)
        homePagesChanged(by: op)
        listStatesChanged(by: op)
        sharedTilesChanged()
        // Kept for the next launch; written once the ops pause.
        homeCacheChanged(next)
    }

    func apply(_ op: SurfaceOp) {
        if op.scope == HomeBoard.slot {
            applyHome(op)
            return
        }
        if let key = op.sessionKey, !key.isEmpty, let current = sessionKey, key != current {
            return // an op for a session this thread does not have
        }
        // A thread that is not on screen keeps its canvas up to date and
        // remembers whether to open it; nothing on screen changes.
        guard scopeIsActive else {
            var next = surface
            if next.apply(op) == .needsSync {
                // Synced when the thread is opened; a drawing that could
                // not be taken opens the window then.
                if op.op == "canvas.set" { threads[scopeIndex].canvasDrawPending = true }
                return
            }
            surface = next
            switch CanvasWindow.after(op.op, hasCanvas: next.canvas != nil, drawPending: threads[scopeIndex].canvasDrawPending) {
            case .open: threads[scopeIndex].canvasOpen = true
            case .close: threads[scopeIndex].canvasOpen = false
            case .asIs: break
            }
            if CanvasWindow.settlesDraw(op.op) { threads[scopeIndex].canvasDrawPending = false }
            return
        }
        var next = surface
        if next.apply(op) == .needsSync {
            // The snapshot asked for stands in for this drawing.
            if op.op == "canvas.set" { threads[scopeIndex].canvasDrawPending = true }
            requestSurfaceSync(force: false)
            return
        }
        if next.arrangement == surface.arrangement {
            surface = next
        } else {
            withAnimation(.easeInOut(duration: 0.25)) { surface = next }
        }

        // Drawing on the canvas opens its window; clearing it closes it. A
        // snapshot brings the canvas back as it was left, closed (at
        // launch, on a new connection, on opening a thread), unless it
        // stands in for a drawing that could not be taken (`CanvasWindow`).
        switch CanvasWindow.after(op.op, hasCanvas: next.canvas != nil, drawPending: threads[scopeIndex].canvasDrawPending) {
        case .open:
            canvasPresented = true
            pulse(.draw)
        case .close:
            canvasPresented = false
        case .asIs:
            break
        }
        if CanvasWindow.settlesDraw(op.op) { threads[scopeIndex].canvasDrawPending = false }
        if op.op.hasPrefix("canvas.") || op.op == "snapshot" { scheduleCanvasAutoClose() }
    }

    /// Closes one thread's canvas window, on screen or not.
    func closeCanvas(of threadID: String) {
        if threadID == activeThreadID {
            canvasPresented = false
        } else if let index = threads.firstIndex(where: { $0.id == threadID }) {
            threads[index].canvasOpen = false
        }
    }

    /// Whether the agent has drawn a canvas that can be shown.
    public var hasCanvas: Bool { surface.canvas != nil }

    /// Opens or closes the canvas window. Does nothing when the agent has
    /// not drawn one.
    public func toggleCanvas() {
        guard hasCanvas else { return }
        withAnimation(.easeInOut(duration: 0.25)) { canvasPresented.toggle() }
    }

    /// The Tab key: toggles the canvas and says whether it did, so the key
    /// is left alone when there is no canvas.
    public func toggleCanvasFromKey() -> Bool {
        guard hasCanvas else { return false }
        toggleCanvas()
        return true
    }

    /// Redraws the home screen and the canvas from scratch: the views are
    /// rebuilt, images are fetched again, and the gateway is asked for
    /// fresh copies of both surfaces in case this device missed a change.
    /// Command-R does this and then asks for the tiles to be drawn again
    /// (`refreshTiles`, AppModel+Refresh).
    public func refreshDisplay() {
        mediaStore.refetch()
        displayGeneration += 1
        guard connection == .online, !demoMode else { return }
        requestSurfaceSync(force: true)
        lastHomeSyncRequest = Date()
        Task { [gateway] in try? await gateway?.send(SurfaceSyncOut(sessionKey: nil, scope: HomeBoard.slot)) }
    }

    func requestSurfaceSync(force: Bool) {
        // A burst of out-of-order ops needs one snapshot, not one each.
        guard force || Date().timeIntervalSince(lastSyncRequest) > 1 else { return }
        lastSyncRequest = Date()
        let key = sessionKey
        Task { [gateway] in try? await gateway?.send(SurfaceSyncOut(sessionKey: key)) }
    }

    /// The user activated an `action` node on the canvas or in a widget.
    /// `plugin` says the node calls a plugin's tool: the gateway answers
    /// the tap itself and the button is busy until it has.
    public func activate(actionID: String, widgetID: String?, plugin: Bool = false, form: [String: String]? = nil) {
        guard connection == .online else {
            if plugin, let widgetID {
                FormDrafts.shared.refused(PluginButtons.key(widgetID: widgetID, actionID: actionID))
                showTileNotice("Not connected. Nothing was sent", on: widgetID)
            }
            return
        }
        let requestID = "act_\(UUID().uuidString)"
        if plugin, let widgetID {
            guard pluginButtons.begin(requestID: requestID, widgetID: widgetID, actionID: actionID, now: Date())
            else { return }
            schedulePluginButtonExpiry()
        }
        own(requestID)
        let key = sessionKey
        Task { [gateway] in
            try? await gateway?.send(SurfaceEventOut(
                sessionKey: key, requestID: requestID, actionID: actionID, widgetID: widgetID, form: form))
        }
    }

    // MARK: Chat

    /// Sends a chat message. `requestID` lets a caller that needs to follow
    /// the reply (the watch relay) choose the id; returns false when the
    /// message could not be handed to the gateway.
    @discardableResult
    public func send(_ text: String, spoken: Bool = false, requestID suppliedID: String? = nil) -> Bool {
        send(text, source: spoken ? .voice : .composer, requestID: suppliedID)
    }

    /// Sends in Main, whichever thread is on screen: the watch's questions
    /// go there (owner decision 4), so a reply is found in the same place
    /// on every device. Text only: the images waiting in the message box,
    /// the speech and the reply cue on this device are left alone.
    @discardableResult
    public func sendInMain(_ text: String, requestID: String) -> Bool {
        // The watch never approves: an approval answer is refused here.
        guard ApprovalReply.parse(text) == nil else { return false }
        var sent = false
        withThread(Threads.mainID) { sent = send(text, source: .watch, requestID: requestID) }
        return sent
    }

    @discardableResult
    func send(_ text: String, source: SendSource, requestID suppliedID: String?, mode: String? = nil) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isCommand = SlashCommands.isCommand(trimmed)
        // Pictures go with what is typed, not with a command, something
        // said aloud or a question from the watch.
        let attachments = source.takesAttachments(isCommand: isCommand) ? pendingAttachments : []
        guard !trimmed.isEmpty || !attachments.isEmpty else { return false }
        // Said aloud while a turn is running, "stop" means stop.
        if source.spoken, busy, SlashCommands.isSpokenStop(trimmed) {
            stop()
            return true
        }
        let requestID = suppliedID ?? "req_\(UUID().uuidString)"
        // What was typed or said goes in the transcript first, so it is on
        // screen even when it cannot be sent. It waits for history to
        // confirm it only once the gateway took it (`gatewayTook`).
        append(ChatItem(
            id: UserLineState.lineID(requestID), role: .user, text: trimmed,
            images: attachments.map { ChatImage(id: $0.id, name: $0.name, thumbnail: $0.thumbnail) }))
        guard connection == .online, gateway != nil else {
            append(ChatItem(role: .fault, text: "Not connected to the gateway, so that was not sent."))
            return false
        }
        if !attachments.isEmpty {
            guard mediaCapable else {
                // Kept in the message box so nothing has to be picked again.
                append(ChatItem(role: .fault, text: "This gateway does not take images, so that was not sent. Update Conduit and turn the surface on."))
                return false
            }
            pendingAttachments.removeAll()
        }
        if source.touchesDeviceUI {
            voice.stopSpeaking()
            replyWaiting = nil // the user has answered, or moved on
        }
        // A slash command is sent like any message (the gateway recognizes
        // it) but starts no turn: no reply to speak, nothing to trace.
        if source.spoken, !isCommand { spokenRequests.insert(requestID) }
        if !isCommand {
            Trace.append(&trace, TraceEntry(
                kind: .request, requestID: requestID,
                title: busy ? "Sent while working" : (source.spoken ? "Spoken request" : "Request"), detail: trimmed))
        }
        own(requestID)
        nameThread(after: trimmed)
        if isCommand, scopeThreadID == Threads.mainID,
           trimmed.hasPrefix("/topic") || trimmed.hasPrefix("/home") {
            ownMainMoveAt = Date()
        }
        // A typed approval answer settles its card ("approve CODE").
        approvals.typed(trimmed, live: liveNegotiated)
        liveSent(requestID, text: trimmed, source: source, isCommand: isCommand, interrupt: mode != nil)
        let message = Conversation.Outgoing(requestID: requestID, text: trimmed, attachments: attachments, mode: mode)
        rememberSent(message)
        // A thread whose session the gateway has not created yet holds its
        // messages until it has one; sending now would land in the main
        // thread's session.
        if scopeThreadID != Threads.mainID, sessionKey == nil {
            threads[scopeIndex].outbox.append(held(message))
            requestSession(for: scopeThreadID)
            return true
        }
        // A synced thread waits for this connection's list, which says
        // whether it is still open (AegisCore `SendHold`).
        if SendHold.decide(
            synced: threadMode == .synced, snapshotThisConnection: threadRound.snapshotThisConnection,
            localOnly: threads[scopeIndex].localOnly, isMain: scopeThreadID == Threads.mainID,
            isCommand: isCommand) == .hold {
            threads[scopeIndex].outbox.append(held(message))
            if !threadRound.holdNoticed {
                threadRound.holdNoticed = true
                pushNotice("Waiting for the gateway\u{2019}s thread list; your message goes as soon as it arrives.")
            }
            return true
        }
        transmit(message, thread: scopeThreadID)
        return true
    }

    /// Keeps a sent message until the gateway takes it.
    private func rememberSent(_ message: Conversation.Outgoing) {
        sentLog.record(SentRecord(
            requestID: message.requestID, threadID: scopeThreadID, sessionKey: sessionKey ?? "",
            text: message.text, title: threads[scopeIndex].title))
        if !message.attachments.isEmpty { sentAttachments[message.requestID] = message.attachments }
        let kept = Set(sentLog.records.map(\.requestID))
        sentAttachments = sentAttachments.filter { kept.contains($0.key) }
    }

    // MARK: Commands

    /// The slash commands to offer: the gateway's list, or the built-in
    /// one for a gateway that does not send it.
    public var commands: [SessionCommand] {
        session.commands.isEmpty ? SlashCommands.fallback : session.commands
    }

    /// Stops the running turn, and anything queued behind it.
    public func stop() {
        liveState.stopSentAt[scopeThreadID] = Date()
        send("/stop")
    }

    /// Switches the conversation to another model by its alias.
    public func switchModel(to alias: String) { send("/model \(alias)") }

    /// Clears the conversation on the gateway and here.
    public func resetConversation() { send("/reset") }

    /// Summarizes older messages to free context.
    public func compactContext() { send("/compact") }

    /// Demo only: a model, a context reading and the command list.
    func loadDemoSession() {
        session = SessionStatus(
            model: "claude-sonnet-4-6", provider: "anthropic", contextTokens: 42_100, contextWindow: 200_000,
            models: [
                SessionModel(alias: "haiku", model: "claude-haiku-4-5", provider: "anthropic"),
                SessionModel(alias: "sonnet", model: "claude-sonnet-4-6", provider: "anthropic", current: true),
                SessionModel(alias: "opus", model: "claude-opus-4-6", provider: "anthropic"),
            ],
            commands: SlashCommands.fallback)
    }

    /// Connects if needed and waits until the gateway is online. Used when
    /// a request arrives while the app is in the background.
    public func ensureOnline(timeout: TimeInterval) async -> Bool {
        if connection == .online { return true }
        switch connection {
        case .idle, .failed: connect()
        default: break
        }
        // The published value says when the state changes, so nothing is
        // polled. The buffer keeps the latest state when several change
        // before this reads one; the first value is the state as it is now.
        let states = $connection.buffer(size: 1, prefetch: .keepFull, whenFull: .dropOldest).values
        let reached = await FirstDecisive.outcome(in: states, timeout: timeout) { state -> Bool? in
            switch state {
            case .online: return true
            case .failed: return false
            case .idle, .connecting, .retrying: return nil
            }
        }
        // Nil is the timeout or a cancelled caller: the answer is the state
        // as it stands.
        guard reached ?? (connection == .online) else { return false }
        // Online is said a moment before the gateway says what it supports
        // (cameras among it): on the first connection of a run the caller
        // would ask too early and be told the gateway has none.
        if gatewaySupports == nil {
            let told = $gatewaySupports.buffer(size: 1, prefetch: .keepFull, whenFull: .dropOldest).values
            _ = await FirstDecisive.outcome(in: told, timeout: min(timeout, 2)) { $0 == nil ? nil : true }
        }
        return connection == .online
    }

    /// Transcribes a recorded utterance the way Configuration asks: on this
    /// device, or on the gateway.
    public func transcribe(fileAt url: URL) async throws -> String {
        if voiceInput == .server, voiceCapabilities.stt, let api = voiceAPI {
            let audio = try Data(contentsOf: url)
            return try await api.transcribe(audio: audio, contentType: "audio/mp4")
        }
        return try await voice.transcribeFile(at: url)
    }

    // MARK: Voice

    private func refreshVoiceCapabilities(endpoint: Endpoint, token: String) {
        guard let session = httpSession else { return }
        let api = VoiceAPI(endpoint: endpoint, token: token, session: session)
        Task { [weak self] in
            let capabilities = (try? await api.capabilities()) ?? .none
            self?.voiceCapabilities = capabilities
            // Whether images can be attached depends on this answer.
            self?.objectWillChange.send()
        }
    }

    /// Requests under way beside the conversation's socket: pictures,
    /// speech, a camera being watched.
    func connectionRequests() async -> Int {
        guard let session = httpSession else { return 0 }
        return await session.allTasks.filter { !($0 is URLSessionWebSocketTask) && $0.state == .running }.count
    }

    var mediaAPI: MediaAPI? {
        guard let session = httpSession, let token = connectionToken else { return nil }
        return MediaAPI(endpoint: dialledEndpoint, token: token, session: session)
    }

    /// True when the gateway said it stores images.
    var mediaCapable: Bool { voiceCapabilities.media == true }
    /// The largest image the gateway accepts.
    var maxImageBytes: Int { voiceCapabilities.maxImageBytes ?? (20 << 20) }
    var demoActive: Bool { demoMode }

    func appendNotice(fault text: String) {
        append(ChatItem(role: .fault, text: text))
    }

    private var voiceAPI: VoiceAPI? {
        guard let session = httpSession, let token = connectionToken else { return nil }
        return VoiceAPI(endpoint: dialledEndpoint, token: token, session: session)
    }

    /// Push-to-talk: first call starts listening, second call sends.
    public func toggleListening() {
        if voice.isListening {
            Task { await finishListening() }
            return
        }
        var mode = voiceInput
        if mode == .server, !voiceCapabilities.stt {
            mode = .onDevice
            append(ChatItem(role: .notice, text: "The gateway has no speech-to-text configured; listening on this device instead."))
        }
        let chosen = mode
        Task {
            do {
                try await voice.startListening(mode: chosen)
            } catch {
                append(ChatItem(role: .fault, text: error.localizedDescription))
            }
        }
    }

    private func finishListening() async {
        guard let utterance = await voice.stopListening() else {
            // A request that came in through the wake phrase is sent by the
            // voice controller itself and needs nothing here.
            if !voice.lastListenWasWake {
                if let failure = voice.lastRecognitionFailure {
                    // The microphone worked; the recognizer said why it
                    // produced nothing.
                    append(ChatItem(role: .fault, text: failure))
                } else {
                    append(ChatItem(role: .notice, text: "The microphone was open but no words were recognized, and the recognizer gave no reason. Try speaking for a little longer before pressing the button again."))
                }
            }
            return
        }
        switch utterance {
        case .text(let text):
            send(text, spoken: true)
        case .audio(let data, let contentType):
            guard let api = voiceAPI else { return }
            // Show that the recording is being worked on until its words
            // are back from the gateway.
            let pending = ChatItem(role: .user, text: "Transcribing\u{2026}", streaming: true)
            append(pending)
            do {
                let text = try await api.transcribe(audio: data, contentType: contentType)
                items.removeAll { $0.id == pending.id }
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    append(ChatItem(role: .notice, text: "Nothing was heard in that recording."))
                } else {
                    send(text, spoken: true)
                }
            } catch {
                items.removeAll { $0.id == pending.id }
                append(ChatItem(role: .fault, text: "Transcription failed: \(error.localizedDescription)"))
            }
        }
    }

    /// Reads the reply aloud when the settings call for it. True when it
    /// is being spoken.
    @discardableResult
    func speakIfWanted(requestID: String, reply: String) -> Bool {
        let wasSpoken = spokenRequests.remove(requestID) != nil
        guard !reply.isEmpty, voiceOutput != .off else { return false }
        if settings.voice.speakOnlyVoiceTurns, !wasSpoken { return false }

        if voiceOutput == .server, voiceCapabilities.tts, let api = voiceAPI {
            let text = SpeechText.speakable(reply, maxCharacters: voiceCapabilities.maxTextChars ?? 1200)
            // One request per sentence or two: sound starts when the first
            // is ready, and the next is fetched while one plays. This also
            // works with a speech server that does not stream its audio.
            let segments = SpeechSegments.split(text)
            guard !segments.isEmpty else { return false }
            voice.speak(segments: segments, synthesize: { try await api.speak(text: $0) }) { [weak self] unspoken in
                // Gateway voice failed part-way; say the rest on-device.
                self?.voice.speakOnDevice(unspoken)
            }
        } else {
            voice.speakOnDevice(reply)
        }
        return true
    }
}
