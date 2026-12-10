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

    enum CodingKeys: String, CodingKey {
        case type, text, attachments
        case sessionKey = "session_key"
        case requestID = "request_id"
    }

    public init(sessionKey: String, requestID: String, text: String, attachments: [String]? = nil) {
        self.sessionKey = sessionKey
        self.requestID = requestID
        self.text = text
        self.attachments = (attachments ?? []).isEmpty ? nil : attachments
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

    enum CodingKeys: String, CodingKey {
        case type
        case sessionKey = "session_key"
        case requestID = "request_id"
        case actionID = "action_id"
        case widgetID = "widget_id"
    }

    public init(sessionKey: String?, requestID: String, actionID: String, widgetID: String?) {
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
public struct SurfacePlaceOut: Encodable, Sendable {
    public let type = "surface_place"
    public var scope = "home"
    public var widgetID: String
    /// The page's id.
    public var page: String

    enum CodingKeys: String, CodingKey {
        case type, scope, page
        case widgetID = "widget_id"
    }

    public init(widgetID: String, page: String) {
        self.widgetID = widgetID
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
    /// Protocols the gateway honours for this connection's principal
    /// (`threads.v1`, ...). Nil from a gateway that does not say.
    public var supports: [String]?

    enum CodingKeys: String, CodingKey {
        case assistantName = "assistant_name"
        case version
        case toolCount = "tool_count"
        case skillCount = "skill_count"
        case principal, features, supports
    }

    public init(
        assistantName: String, version: String? = nil, toolCount: Int? = nil, skillCount: Int? = nil,
        principal: PrincipalInfo? = nil, features: GatewayFeatures? = nil
    ) {
        self.assistantName = assistantName
        self.version = version
        self.toolCount = toolCount
        self.skillCount = skillCount
        self.principal = principal
        self.features = features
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
        supports = try? c.decodeIfPresent([String].self, forKey: .supports)
    }
}

public struct StreamStart: Decodable, Equatable, Sendable {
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

public struct StreamDelta: Decodable, Equatable, Sendable {
    public var sessionKey: String
    public var requestID: String
    public var delta: String

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case requestID = "request_id"
        case delta
    }
}

public struct StreamEnd: Decodable, Equatable, Sendable {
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

public struct ToolEvent: Decodable, Equatable, Sendable {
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

public struct CommandResponse: Decodable, Equatable, Sendable {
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

public struct ErrorResponse: Decodable, Equatable, Sendable {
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
    /// The answer to an `entity_command`. Belongs to no session.
    case entityResult(EntityResultIn)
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
    /// Plain notices such as "Gateway is restarting".
    case system(String)
    case healthCheck
    /// A frame type this build does not handle. Ignored, never fatal.
    case unknown(String)
}

extension Inbound {
    /// The session the frame is about, when it names one.
    public var sessionKey: String? {
        switch self {
        case .streamStart(let f): return f.sessionKey
        case .streamDelta(let f): return f.sessionKey
        case .streamEnd(let f): return f.sessionKey
        case .toolEvent(let f): return f.sessionKey
        case .commandResponse(let f): return f.sessionKey
        case .sessionInfo(let f): return f.sessionKey
        case .sessionSwitch(let f): return f.sessionKey
        case .error(let f): return f.sessionKey
        case .surfaceOp(let f): return f.scope == nil ? f.sessionKey : nil
        case .gatewayInfo, .clientCall, .entityState, .entityResult, .surfaceViews, .surfaceViewShown, .system,
             .healthCheck, .unknown, .sharedItems, .sharedItem, .sharedResult, .sharedChanged, .relayNotice, .relayMutes,
             .threadOp, .threadAck, .threadArchived, .threadSettings, .threadHistory, .threadMessageGet, .threadMemos,
             .threadMemoGet:
            return nil
        }
    }

    /// The request the frame answers, when it names one.
    public var requestID: String? {
        switch self {
        case .streamStart(let f): return f.requestID
        case .streamDelta(let f): return f.requestID
        case .streamEnd(let f): return f.requestID
        case .toolEvent(let f): return f.requestID
        case .commandResponse(let f): return f.requestID
        case .sessionSwitch(let f): return f.requestID
        default: return nil
        }
    }
}

public enum WireCodec {
    private struct Envelope: Decodable {
        let type: String
        let content: String?
    }

    public static func decode(_ data: Data) throws -> Inbound {
        let decoder = JSONDecoder()
        let envelope = try decoder.decode(Envelope.self, from: data)
        switch envelope.type {
        case "gateway_info": return .gatewayInfo(try decoder.decode(GatewayInfo.self, from: data))
        case "stream_start": return .streamStart(try decoder.decode(StreamStart.self, from: data))
        case "stream_delta": return .streamDelta(try decoder.decode(StreamDelta.self, from: data))
        case "stream_end": return .streamEnd(try decoder.decode(StreamEnd.self, from: data))
        case "tool_event": return .toolEvent(try decoder.decode(ToolEvent.self, from: data))
        case "command_response": return .commandResponse(try decoder.decode(CommandResponse.self, from: data))
        case "session_info": return .sessionInfo(try decoder.decode(SessionInfo.self, from: data))
        case "session_switch": return .sessionSwitch(try decoder.decode(SessionSwitchIn.self, from: data))
        case "error_response": return .error(try decoder.decode(ErrorResponse.self, from: data))
        case "surface_op": return .surfaceOp(try decoder.decode(SurfaceOp.self, from: data))
        case "client_call": return .clientCall(try decoder.decode(ClientCallIn.self, from: data))
        case "entity_state": return .entityState(try decoder.decode(EntityStateIn.self, from: data))
        case "entity_result": return .entityResult(try decoder.decode(EntityResultIn.self, from: data))
        case "surface_views": return .surfaceViews(try decoder.decode(SurfaceViewsIn.self, from: data))
        case "surface_view_shown": return .surfaceViewShown(try decoder.decode(SurfaceViewShownIn.self, from: data))
        case "shared_items": return .sharedItems(try decoder.decode(SharedItemsIn.self, from: data))
        case "shared_item": return .sharedItem(try decoder.decode(SharedItemIn.self, from: data))
        case "shared_result": return .sharedResult(try decoder.decode(SharedResultIn.self, from: data))
        case "shared_changed": return .sharedChanged(try decoder.decode(SharedChangedIn.self, from: data))
        case "relay_notice": return .relayNotice(try decoder.decode(RelayNoticeIn.self, from: data))
        case "relay_mutes": return .relayMutes(try decoder.decode(RelayMutesIn.self, from: data))
        case "thread_op": return .threadOp(try decoder.decode(ThreadOpIn.self, from: data))
        case "thread_ack": return .threadAck(try decoder.decode(ThreadAckIn.self, from: data))
        case "thread_archived": return .threadArchived(try decoder.decode(ThreadArchivedIn.self, from: data))
        case "thread_settings": return .threadSettings(try decoder.decode(ThreadSettingsIn.self, from: data))
        case "thread_history": return .threadHistory(try decoder.decode(ThreadHistoryIn.self, from: data))
        case "thread_message_get": return .threadMessageGet(try decoder.decode(ThreadMessageGetIn.self, from: data))
        case "thread_memos": return .threadMemos(try decoder.decode(ThreadMemosIn.self, from: data))
        case "thread_memo_get": return .threadMemoGet(try decoder.decode(ThreadMemoGetIn.self, from: data))
        case "system": return .system(envelope.content ?? "")
        case "health_check": return .healthCheck
        default: return .unknown(envelope.type)
        }
    }

    public static func encode<T: Encodable>(_ message: T) throws -> Data {
        try JSONEncoder().encode(message)
    }
}
