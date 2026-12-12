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
        case .gatewayInfo, .clientCall, .entityState, .entityResult, .surfaceViews, .surfaceViewShown, .system,
             .healthCheck, .unknown, .sharedItems, .sharedItem, .sharedResult, .sharedChanged, .relayNotice, .relayMutes,
             .threadOp, .threadAck, .threadArchived, .threadSettings, .threadHistory, .threadMessageGet, .threadMemos,
             .threadMemoGet, .surfaceItemResult:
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
        case "stream_start": return .streamStart(try stamped(StreamStart.self, data, decoder))
        case "stream_delta": return .streamDelta(try stamped(StreamDelta.self, data, decoder))
        case "stream_end": return .streamEnd(try stamped(StreamEnd.self, data, decoder))
        case "tool_event": return .toolEvent(try stamped(ToolEvent.self, data, decoder))
        case "command_response": return .commandResponse(try stamped(CommandResponse.self, data, decoder))
        case "session_info": return .sessionInfo(try decoder.decode(SessionInfo.self, from: data))
        case "session_switch": return .sessionSwitch(try decoder.decode(SessionSwitchIn.self, from: data))
        case "error_response": return .error(try stamped(ErrorResponse.self, data, decoder))
        case "surface_op": return .surfaceOp(try decoder.decode(SurfaceOp.self, from: data))
        case "client_call": return .clientCall(try decoder.decode(ClientCallIn.self, from: data))
        case "entity_state": return .entityState(try decoder.decode(EntityStateIn.self, from: data))
        case "entity_result": return .entityResult(try decoder.decode(EntityResultIn.self, from: data))
        case "surface_item_result": return .surfaceItemResult(try decoder.decode(SurfaceItemResultIn.self, from: data))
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
        case "thread_message": return .threadMessage(try decoder.decode(ThreadLiveMessageIn.self, from: data))
        case "approval_resolved": return .approvalResolved(try decoder.decode(ApprovalResolvedIn.self, from: data))
        case "system": return .system(envelope.content ?? "")
        case "health_check": return .healthCheck
        default: return .unknown(envelope.type)
        }
    }

    /// A frame with the Phase 3 fields read alongside it.
    private static func stamped<T: Decodable & LiveStamped>(_ type: T.Type, _ data: Data, _ decoder: JSONDecoder) throws -> T {
        var frame = try decoder.decode(T.self, from: data)
        frame.live = LiveFields.read(data)
        return frame
    }

    public static func encode<T: Encodable>(_ message: T) throws -> Data {
        try JSONEncoder().encode(message)
    }
}
