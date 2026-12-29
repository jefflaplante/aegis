import Foundation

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
        case .threadMessage(let f): return f.sessionKey
        case .approvalResolved(let f): return f.sessionKey
        case .turnWait(let f): return f.sessionKey
        case .gatewayInfo, .clientCall, .cameraEvent, .entityState, .entityResult, .surfaceViews, .surfaceViewShown, .system,
             .healthCheck, .unknown, .sharedItems, .sharedItem, .sharedResult, .sharedChanged, .relayNotice, .relayMutes,
             .threadOp, .threadAck, .threadArchived, .threadSettings, .threadHistory, .threadMessageGet, .threadMemos,
             .threadMemoGet, .surfaceItemResult, .surfaceAck, .surfaceSheet, .surfaceRefreshed, .pushResult, .pushResolved,
             .focusState, .focusResult, .houseState, .houseChanged, .houseResult, .houseEntities:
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
        case .turnWait(let f): return f.requestID
        case .sessionSwitch(let f): return f.requestID
        default: return nil
        }
    }
}

public enum WireCodec {
    /// One decoder for every frame. It is never configured after this, and
    /// decoding with it from several threads at once is safe.
    private static let decoder = JSONDecoder()

    /// A frame, read in one pass: the JSON is parsed once, `type` picks
    /// the payload, and the payload (and a turn frame's Phase 3 fields) is
    /// read from the same decoder.
    private struct Frame: Decodable {
        let inbound: Inbound

        enum CodingKeys: String, CodingKey {
            case type, content
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let type = try c.decode(String.self, forKey: .type)
            // Read for every frame, as it always was: a `content` that is
            // not text fails the frame whatever its type.
            let content = try c.decodeIfPresent(String.self, forKey: .content)
            switch type {
            case "gateway_info": inbound = .gatewayInfo(try GatewayInfo(from: decoder))
            case "stream_start": inbound = .streamStart(try timed(StreamStart.self, decoder))
            case "stream_delta": inbound = .streamDelta(try timed(StreamDelta.self, decoder))
            case "stream_end": inbound = .streamEnd(try timed(StreamEnd.self, decoder))
            case "tool_event": inbound = .toolEvent(try stamped(ToolEvent.self, decoder))
            case "command_response": inbound = .commandResponse(try stamped(CommandResponse.self, decoder))
            case "session_info": inbound = .sessionInfo(try SessionInfo(from: decoder))
            case "session_switch": inbound = .sessionSwitch(try SessionSwitchIn(from: decoder))
            case "error_response": inbound = .error(try stamped(ErrorResponse.self, decoder))
            case "surface_op": inbound = .surfaceOp(try SurfaceOp(from: decoder))
            case "client_call": inbound = .clientCall(try ClientCallIn(from: decoder))
            case "entity_state": inbound = .entityState(try EntityStateIn(from: decoder))
            case "entity_result": inbound = .entityResult(try EntityResultIn(from: decoder))
            case "surface_item_result": inbound = .surfaceItemResult(try SurfaceItemResultIn(from: decoder))
            case "surface_sheet": inbound = .surfaceSheet(try SurfaceSheetIn(from: decoder))
            case "surface_refreshed": inbound = .surfaceRefreshed(try SurfaceRefreshedIn(from: decoder))
            case "surface_ack": inbound = .surfaceAck(try SurfaceAckIn(from: decoder))
            case "surface_views": inbound = .surfaceViews(try SurfaceViewsIn(from: decoder))
            case "surface_view_shown": inbound = .surfaceViewShown(try SurfaceViewShownIn(from: decoder))
            case "shared_items": inbound = .sharedItems(try SharedItemsIn(from: decoder))
            case "shared_item": inbound = .sharedItem(try SharedItemIn(from: decoder))
            case "shared_result": inbound = .sharedResult(try SharedResultIn(from: decoder))
            case "shared_changed": inbound = .sharedChanged(try SharedChangedIn(from: decoder))
            case "relay_notice": inbound = .relayNotice(try RelayNoticeIn(from: decoder))
            case "relay_mutes": inbound = .relayMutes(try RelayMutesIn(from: decoder))
            case "thread_op": inbound = .threadOp(try ThreadOpIn(from: decoder))
            case "thread_ack": inbound = .threadAck(try ThreadAckIn(from: decoder))
            case "thread_archived": inbound = .threadArchived(try ThreadArchivedIn(from: decoder))
            case "thread_settings": inbound = .threadSettings(try ThreadSettingsIn(from: decoder))
            case "thread_history": inbound = .threadHistory(try ThreadHistoryIn(from: decoder))
            case "thread_message_get": inbound = .threadMessageGet(try ThreadMessageGetIn(from: decoder))
            case "thread_memos": inbound = .threadMemos(try ThreadMemosIn(from: decoder))
            case "thread_memo_get": inbound = .threadMemoGet(try ThreadMemoGetIn(from: decoder))
            case "thread_message": inbound = .threadMessage(try ThreadLiveMessageIn(from: decoder))
            case "approval_resolved": inbound = .approvalResolved(try ApprovalResolvedIn(from: decoder))
            case "turn_wait": inbound = .turnWait(try TurnWaitIn(from: decoder))
            case "push_result": inbound = .pushResult(try PushResultIn(from: decoder))
            case "push_resolved": inbound = .pushResolved(try PushResolvedIn(from: decoder))
            case "camera_event": inbound = .cameraEvent(try CameraEventIn(from: decoder))
            case "focus_state": inbound = .focusState(try FocusSnapshot(from: decoder))
            case "focus_result": inbound = .focusResult(try FocusResultIn(from: decoder))
            case "house_state": inbound = .houseState(try HouseStateIn(from: decoder))
            case "house_changed": inbound = .houseChanged(try HouseChangedIn(from: decoder))
            case "house_result": inbound = .houseResult(try HouseResultIn(from: decoder))
            case "house_entities_list": inbound = .houseEntities(try HouseEntitiesListIn(from: decoder))
            case "system": inbound = .system(content ?? "")
            case "health_check": inbound = .healthCheck
            default: inbound = .unknown(type)
            }
        }
    }

    public static func decode(_ data: Data) throws -> Inbound {
        try decoder.decode(Frame.self, from: data).inbound
    }

    /// A frame with the Phase 3 fields read alongside it.
    private static func stamped<T: Decodable & LiveStamped>(_ type: T.Type, _ decoder: Decoder) throws -> T {
        var frame = try T(from: decoder)
        frame.live = LiveFields.read(from: decoder)
        return frame
    }

    /// A stream frame: the Phase 3 fields and the gateway's tracing fields.
    private static func timed<T: Decodable & LiveStamped & GatewayTimed>(_ type: T.Type, _ decoder: Decoder) throws -> T {
        var frame = try stamped(type, decoder)
        frame.timing = GatewayTiming.read(from: decoder)
        return frame
    }

    public static func encode<T: Encodable>(_ message: T) throws -> Data {
        try JSONEncoder().encode(message)
    }
}
