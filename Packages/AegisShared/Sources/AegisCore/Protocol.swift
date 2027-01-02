import Foundation

// The Conduit WebSocket protocol, as far as this client uses it. Field
// names follow the gateway's JSON (snake_case); see docs/rich-client.md in
// the Conduit repository for the surface frames.

public enum Capability {
    public static let surfaceV1 = "surface.v1"
    /// This client keeps the gateway's saved home screen apart from the
    /// session's surface and wants ops whose scope is "home".
    public static let surfaceHomeV1 = "surface.home.v1"
    /// This client wants `session_info`: the model in use, context usage,
    /// switchable models and the slash commands, as data.
    public static let sessionInfoV1 = "session.info.v1"
}

// MARK: Client -> gateway

public struct ClientHello: Encodable, Sendable {
    public let type = "client_hello"
    public var client: String
    public var version: String
    public var capabilities: [String]
    public var sessionKey: String?
    /// Layouts this client offers as optional shortcuts.
    public var templates: [SceneTemplate]?
    /// Node types this client draws beyond the gateway's built-in ones.
    public var nodes: [ClientNode]?
    /// What the agent can do through this client (see `ClientTool`).
    public var tools: [ClientTool]?

    enum CodingKeys: String, CodingKey {
        case type, client, version, capabilities, templates, nodes, tools
        case sessionKey = "session_key"
    }

    public init(
        client: String, version: String, capabilities: [String], sessionKey: String? = nil,
        templates: [SceneTemplate]? = nil, nodes: [ClientNode]? = nil, tools: [ClientTool]? = nil
    ) {
        self.tools = tools
        self.client = client
        self.version = version
        self.capabilities = capabilities
        self.sessionKey = sessionKey
        self.templates = templates
        self.nodes = nodes
    }
}

public struct ChatMessageOut: Encodable, Sendable {
    public let type = "chat_message"
    public var sessionKey: String
    public var requestID: String
    public var text: String
    /// Ids of images uploaded to the gateway to go with this message.
    /// Left out of the frame when there are none.
    public var attachments: [String]?
    /// `interrupt` (threads.live.v1 only, `ChatMode`): stop the running
    /// turn first. Left out for a normal message.
    public var mode: String?

    enum CodingKeys: String, CodingKey {
        case type, text, attachments, mode
        case sessionKey = "session_key"
        case requestID = "request_id"
    }

    public init(sessionKey: String, requestID: String, text: String, attachments: [String]? = nil, mode: String? = nil) {
        self.sessionKey = sessionKey
        self.requestID = requestID
        self.text = text
        self.attachments = (attachments ?? []).isEmpty ? nil : attachments
        self.mode = (mode ?? "").isEmpty ? nil : mode
    }
}

public struct SurfaceSyncOut: Encodable, Sendable {
    public let type = "surface_sync"
    public var sessionKey: String?
    /// "home" asks for the home screen instead of a session's surface.
    public var scope: String?

    enum CodingKeys: String, CodingKey {
        case type, scope
        case sessionKey = "session_key"
    }

    public init(sessionKey: String?, scope: String? = nil) {
        self.sessionKey = sessionKey
        self.scope = scope
    }
}

public struct SurfaceEventOut: Encodable, Sendable {
    public let type = "surface_event"
    public var sessionKey: String?
    public var requestID: String
    public var actionID: String
    public var widgetID: String?
    /// The values of the button's form (ActionForm.swift), for a button of
    /// a plugin's tile that asks for one.
    public var form: [String: String]?

    enum CodingKeys: String, CodingKey {
        case type, form
        case sessionKey = "session_key"
        case requestID = "request_id"
        case actionID = "action_id"
        case widgetID = "widget_id"
    }

    public init(
        sessionKey: String?, requestID: String, actionID: String, widgetID: String?, form: [String: String]? = nil
    ) {
        self.form = form
        self.sessionKey = sessionKey
        self.requestID = requestID
        self.actionID = actionID
        self.widgetID = widgetID
    }
}

/// The user closed a home tile. The gateway removes the tile and its
/// refresh schedule at once, without an agent turn, and tells every client
/// that shows the home screen.
public struct SurfaceDismissOut: Encodable, Sendable {
    public let type = "surface_dismiss"
    public var scope = "home"
    public var widgetID: String

    enum CodingKeys: String, CodingKey {
        case type, scope
        case widgetID = "widget_id"
    }

    public init(widgetID: String) {
        self.widgetID = widgetID
    }
}

/// The user moved a home tile to another page. The gateway stores it at
/// once, without an agent turn, puts the tile at the end of that page and
/// sends the tile to every client that shows the home screen. Works for a
/// built-in tile the gateway holds nothing for.
///
/// To a gateway with `surface.layout.v1` it also carries a drag within the
/// page: `orderIDs` are the page's tiles in their new order, and `column`
/// the column of a page in columns the tile was dropped into. The gateway
/// keeps both as the user's own placement, which its rules do not move
/// (`overridden`). Neither is sent when not set, so the frame is as before.
public struct SurfacePlaceOut: Encodable, Sendable {
    public let type = "surface_place"
    public var scope = "home"
    public var widgetID: String
    /// The page's id.
    public var page: String
    public var orderIDs: [String]?
    /// 1 to 4.
    public var column: Int?

    enum CodingKeys: String, CodingKey {
        case type, scope, page, column
        case widgetID = "widget_id"
        case orderIDs = "order_ids"
    }

    public init(widgetID: String, page: String, orderIDs: [String]? = nil, column: Int? = nil) {
        self.widgetID = widgetID
        self.page = page
        self.orderIDs = orderIDs
        self.column = column
    }
}

/// Gives a tile's placement, or that of every tile on a page, back to the
/// gateway's rules: what the user set by hand is dropped (`surface.layout.v1`).
/// Answered with the tiles that moved, or the home screen when none did.
public struct SurfaceResetOut: Encodable, Equatable, Sendable {
    public let type = "surface_reset"
    public var scope = "home"
    public var widgetID: String?
    public var page: String?

    enum CodingKeys: String, CodingKey {
        case type, scope, page
        case widgetID = "widget_id"
    }

    public init(widgetID: String) {
        self.widgetID = widgetID
    }

    public init(page: String) {
        self.page = page
    }
}

/// The user ticked or unticked an item of a checklist on a home tile. The
/// gateway stores it at once, without an agent turn.
public struct SurfaceCheckOut: Encodable, Sendable {
    public let type = "surface_check"
    public var scope = "home"
    public var widgetID: String
    public var itemID: String
    public var done: Bool

    enum CodingKeys: String, CodingKey {
        case type, scope, done
        case widgetID = "widget_id"
        case itemID = "item_id"
    }

    public init(widgetID: String, itemID: String, done: Bool) {
        self.widgetID = widgetID
        self.itemID = itemID
        self.done = done
    }
}

public struct HealthCheckOut: Encodable, Sendable {
    public let type = "health_check"
    public init() {}
}

// MARK: Gateway -> client

public struct GatewayInfo: Decodable, Equatable, Sendable {
    public var assistantName: String
    public var version: String?
    public var toolCount: Int?
    public var skillCount: Int?
    /// Who the connection acts for (Members.swift). Nil from an older
    /// gateway and from an install without members: the owner.
    public var principal: PrincipalInfo?
    /// What a member's connection may use. Sent to members only.
    public var features: GatewayFeatures?
    /// The plugins whose data endpoints a member's connection may use
    /// (`reps`, ...). Sent to members only; missing means none.
    public var plugins: [String]?
    /// Protocols the gateway honours for this connection's principal
    /// (`threads.v1`, ...). Nil from a gateway that does not say.
    public var supports: [String]?
    /// The gateway's name for itself: the same at every address and for
    /// everyone on it. Nil from an older one.
    public var gatewayID: String?
    /// Its addresses on the local network. Nil from an older one, and from
    /// one that offers none.
    public var lan: LANOffer?

    enum CodingKeys: String, CodingKey {
        case lan
        case gatewayID = "gateway_id"
        case assistantName = "assistant_name"
        case version
        case toolCount = "tool_count"
        case skillCount = "skill_count"
        case principal, features, plugins, supports
    }

    public init(
        assistantName: String, version: String? = nil, toolCount: Int? = nil, skillCount: Int? = nil,
        principal: PrincipalInfo? = nil, features: GatewayFeatures? = nil, plugins: [String]? = nil,
        gatewayID: String? = nil, lan: LANOffer? = nil
    ) {
        self.gatewayID = gatewayID
        self.lan = lan
        self.assistantName = assistantName
        self.version = version
        self.toolCount = toolCount
        self.skillCount = skillCount
        self.principal = principal
        self.features = features
        self.plugins = plugins
    }

    // Written out so that a principal or feature list this build cannot
    // read is left out instead of failing the frame.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        assistantName = try c.decodeIfPresent(String.self, forKey: .assistantName) ?? ""
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        toolCount = try? c.decodeIfPresent(Int.self, forKey: .toolCount)
        skillCount = try? c.decodeIfPresent(Int.self, forKey: .skillCount)
        principal = PrincipalInfo(json: try? c.decodeIfPresent(JSONValue.self, forKey: .principal))
        features = GatewayFeatures(json: try? c.decodeIfPresent(JSONValue.self, forKey: .features))
        plugins = try? c.decodeIfPresent([String].self, forKey: .plugins)
        supports = try? c.decodeIfPresent([String].self, forKey: .supports)
        let id = (try? c.decodeIfPresent(String.self, forKey: .gatewayID)) ?? nil
        gatewayID = id.flatMap { $0.isEmpty ? nil : $0 }
        lan = (try? c.decodeIfPresent(LANOffer.self, forKey: .lan)) ?? nil
    }
}

public struct StreamStart: Decodable, Equatable, Sendable, LiveStamped, GatewayTimed {
    /// The gateway's tracing fields (StreamTimeline.swift); nil when the
    /// frame carries none.
    public var timing: GatewayTiming? = nil
    /// Thread sync Phase 3 fields (ThreadsLiveWire.swift); nil when the
    /// frame carries none.
    public var live: LiveFields? = nil
    public var sessionKey: String
    public var requestID: String
    /// The stored id of the user message this turn answers, when the
    /// gateway names it (thread sync Phase 3). Paged history then matches
    /// the line by id only.
    public var userMessageID: String?

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case requestID = "request_id"
        case userMessageID = "user_message_id"
    }
}

public struct StreamDelta: Decodable, Equatable, Sendable, LiveStamped, GatewayTimed {
    /// The gateway's tracing fields (StreamTimeline.swift); nil when the
    /// frame carries none.
    public var timing: GatewayTiming? = nil
    /// Thread sync Phase 3 fields (ThreadsLiveWire.swift); nil when the
    /// frame carries none.
    public var live: LiveFields? = nil
    public var sessionKey: String
    public var requestID: String
    public var delta: String

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case requestID = "request_id"
        case delta
    }
}

public struct StreamEnd: Decodable, Equatable, Sendable, LiveStamped, GatewayTimed {
    /// The gateway's tracing fields (StreamTimeline.swift); nil when the
    /// frame carries none.
    public var timing: GatewayTiming? = nil
    /// Thread sync Phase 3 fields (ThreadsLiveWire.swift); nil when the
    /// frame carries none.
    public var live: LiveFields? = nil
    public var sessionKey: String
    public var requestID: String
    public var content: String
    public var model: String?
    public var promptTokens: Int?
    public var completionTokens: Int?
    public var totalTokens: Int?
    public var contextWindow: Int?
    /// How much of the window the conversation occupies after this turn
    /// (cached prompt included). `promptTokens` is not that: it is the
    /// turn's uncached input, which stays small under prompt caching.
    public var contextTokens: Int?
    public var requestCost: Double?
    public var sessionCost: Double?
    /// Whether the reply ends by waiting on the user, as the assistant
    /// itself marked it. Nil when the gateway does not say (an older one,
    /// or a turn where the assistant was not asked to mark its replies).
    public var awaitingUser: Bool?
    /// The stored id of this reply, when the gateway names it (thread sync
    /// Phase 3).
    public var messageID: String?

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case requestID = "request_id"
        case awaitingUser = "awaiting_user"
        case messageID = "message_id"
        case content, model
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
        case contextWindow = "context_window"
        case contextTokens = "context_tokens"
        case requestCost = "request_cost"
        case sessionCost = "session_cost"
    }
}

public struct ToolEvent: Decodable, Equatable, Sendable, LiveStamped {
    /// Thread sync Phase 3 fields (ThreadsLiveWire.swift); nil when the
    /// frame carries none.
    public var live: LiveFields? = nil
    public var sessionKey: String
    public var requestID: String?
    public var toolName: String
    /// "start", "complete" or "error" (others are shown as notes).
    public var eventType: String
    /// The call's arguments: JSON from a current gateway.
    public var args: String?
    public var result: String?
    public var error: String?
    /// Nanoseconds (Go's time.Duration).
    public var duration: Int64?

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case requestID = "request_id"
        case toolName = "tool_name"
        case eventType = "event_type"
        case args, result, error, duration
    }
}

public struct CommandResponse: Decodable, Equatable, Sendable, LiveStamped {
    /// Thread sync Phase 3 fields (ThreadsLiveWire.swift); nil when the
    /// frame carries none.
    public var live: LiveFields? = nil
    public var sessionKey: String?
    public var requestID: String?
    public var command: String
    public var response: String
    /// Set by "/model <alias>": the model switched to.
    public var model: String?

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case requestID = "request_id"
        case command, response, model
    }
}

public struct ErrorResponse: Decodable, Equatable, Sendable, LiveStamped {
    /// Thread sync Phase 3 fields (ThreadsLiveWire.swift); nil when the
    /// frame carries none.
    public var live: LiveFields? = nil
    public var sessionKey: String?
    public var code: String
    public var message: String
    /// The request the error answers, when the gateway echoes one (saved
    /// views do; see SavedViews.swift).
    public var requestID: String?
    /// The home tile the error is about (`read_only` on a member's shared
    /// tile), when the gateway names one.
    public var widgetID: String?
    /// The thread a chat was refused for (`archived`), when the gateway
    /// names it.
    public var threadID: String?

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case requestID = "request_id"
        case widgetID = "widget_id"
        case threadID = "thread_id"
        case code, message
    }

    public init(
        sessionKey: String? = nil, code: String, message: String, requestID: String? = nil, widgetID: String? = nil,
        threadID: String? = nil
    ) {
        self.sessionKey = sessionKey
        self.code = code
        self.message = message
        self.requestID = requestID
        self.widgetID = widgetID
        self.threadID = threadID
    }
}

/// A decoded frame from the gateway.
public enum Inbound: Equatable, Sendable {
    case gatewayInfo(GatewayInfo)
    case streamStart(StreamStart)
    case streamDelta(StreamDelta)
    case streamEnd(StreamEnd)
    case toolEvent(ToolEvent)
    case commandResponse(CommandResponse)
    case sessionInfo(SessionInfo)
    case sessionSwitch(SessionSwitchIn)
    case error(ErrorResponse)
    case surfaceOp(SurfaceOp)
    /// The gateway asks this app to run a tool it declared.
    case clientCall(ClientCallIn)
    /// Home devices: their state (Entities.swift). Belongs to no session.
    case entityState(EntityStateIn)
    /// What a camera recognized, as it happens (CameraTimeline.swift).
    /// Belongs to no session.
    case cameraEvent(CameraEventIn)
    /// The answer to an `entity_command`. Belongs to no session.
    case entityResult(EntityResultIn)
    case surfaceItemResult(SurfaceItemResultIn)
    /// The answer to opening a row's sheet (ListSheet.swift).
    case surfaceSheet(SurfaceSheetIn)
    /// The answer to a refresh of the home tiles (TileRefresh.swift).
    case surfaceRefreshed(SurfaceRefreshedIn)
    /// A button that calls a plugin's tool was run (ListInput.swift).
    case surfaceAck(SurfaceAckIn)
    /// The saved views (SavedViews.swift). Belongs to no session.
    case surfaceViews(SurfaceViewsIn)
    /// A saved view this app asked for is on the session's canvas.
    case surfaceViewShown(SurfaceViewShownIn)
    /// The household space (Household.swift). None of these belongs to a
    /// session or a thread.
    case sharedItems(SharedItemsIn)
    case sharedItem(SharedItemIn)
    case sharedResult(SharedResultIn)
    case sharedChanged(SharedChangedIn)
    /// A message relayed by someone in the household: a notice, never a
    /// line in a conversation.
    case relayNotice(RelayNoticeIn)
    /// Every sender this person muted.
    case relayMutes(RelayMutesIn)
    /// Thread sync (ThreadSyncWire.swift). None of these belongs to a
    /// transcript: they are taken before a frame is routed to a thread.
    case threadOp(ThreadOpIn)
    case threadAck(ThreadAckIn)
    case threadArchived(ThreadArchivedIn)
    case threadSettings(ThreadSettingsIn)
    /// Paged history (ThreadHistory.swift) and memos (ThreadMemos.swift).
    case threadHistory(ThreadHistoryIn)
    case threadMessageGet(ThreadMessageGetIn)
    case threadMemos(ThreadMemosIn)
    case threadMemoGet(ThreadMemoGetIn)
    // Thread sync Phase 3 (ThreadsLiveWire.swift).
    case threadMessage(ThreadLiveMessageIn)
    case approvalResolved(ApprovalResolvedIn)
    case turnWait(TurnWaitIn)
    /// Push notifications (Push.swift): answers to a registration or a
    /// test, and what a tapped notification is about. Belong to no session.
    case pushResult(PushResultIn)
    case pushResolved(PushResolvedIn)
    /// The shared focus timer (Focus.swift). Belongs to no session.
    case focusState(FocusSnapshot)
    case focusResult(FocusResultIn)
    /// The house view (House.swift). Belongs to no session.
    case houseState(HouseStateIn)
    case houseChanged(HouseChangedIn)
    case houseResult(HouseResultIn)
    case houseEntities(HouseEntitiesListIn)
    /// Plain notices such as "Gateway is restarting".
    case system(String)
    case healthCheck
    /// A frame type this build does not handle. Ignored, never fatal.
    case unknown(String)
}
