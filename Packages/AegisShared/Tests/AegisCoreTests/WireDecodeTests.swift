import XCTest
@testable import AegisCore

/// What `WireCodec.decode` does with a frame it cannot read, and with the
/// Phase 3 fields of a turn's frames: pinned so that reading a frame in
/// one pass changes none of it.
final class WireDecodeTests: XCTestCase {
    private func decode(_ raw: String) throws -> Inbound {
        try WireCodec.decode(Data(raw.utf8))
    }

    /// The case a frame decoded to, without its payload.
    private func name(_ frame: Inbound) -> String {
        String(String(describing: frame).prefix { $0 != "(" })
    }

    func testEveryTypeReadsAsItsOwnFrame() throws {
        // Everything a frame of each type must carry, and nothing else.
        let frames: [(type: String, fields: String, name: String)] = [
            ("gateway_info", "", "gatewayInfo"),
            ("stream_start", #","session_key":"s","request_id":"r""#, "streamStart"),
            ("stream_delta", #","session_key":"s","request_id":"r","delta":"d""#, "streamDelta"),
            ("stream_end", #","session_key":"s","request_id":"r","content":"c""#, "streamEnd"),
            ("tool_event", #","session_key":"s","tool_name":"t","event_type":"start""#, "toolEvent"),
            ("command_response", #","command":"c","response":"r""#, "commandResponse"),
            ("session_info", "", "sessionInfo"),
            ("session_switch", #","session_key":"s","action":"switch""#, "sessionSwitch"),
            ("error_response", #","code":"c","message":"m""#, "error"),
            ("surface_op", #","op":"canvas.clear","rev":1"#, "surfaceOp"),
            ("client_call", #","call_id":"c","tool":"t""#, "clientCall"),
            ("entity_state", "", "entityState"),
            ("entity_result", "", "entityResult"),
            ("surface_item_result", "", "surfaceItemResult"),
            ("surface_views", "", "surfaceViews"),
            ("surface_view_shown", "", "surfaceViewShown"),
            ("shared_items", "", "sharedItems"),
            ("shared_item", "", "sharedItem"),
            ("shared_result", "", "sharedResult"),
            ("shared_changed", #","item_id":"i","change":"put""#, "sharedChanged"),
            ("relay_notice", "", "relayNotice"),
            ("relay_mutes", "", "relayMutes"),
            ("thread_op", #","op":"put""#, "threadOp"),
            ("thread_ack", #","request_id":"r""#, "threadAck"),
            ("thread_archived", "", "threadArchived"),
            ("thread_settings", #","retention_days":30"#, "threadSettings"),
            ("thread_history", "", "threadHistory"),
            ("thread_message_get", "", "threadMessageGet"),
            ("thread_memos", "", "threadMemos"),
            ("thread_memo_get", "", "threadMemoGet"),
            ("thread_message", "", "threadMessage"),
            ("approval_resolved", "", "approvalResolved"),
            ("system", "", "system"),
            ("health_check", "", "healthCheck"),
        ]
        for frame in frames {
            XCTAssertEqual(name(try decode(#"{"type":"\#(frame.type)"\#(frame.fields)}"#)), frame.name, frame.type)
        }
    }

    func testWhatIsNotAFrameThrows() {
        for raw in ["", "nope", "[]", #""stream_delta""#, "{}", #"{"type":null}"#, #"{"type":5}"#, #"{"session_key":"s"}"#] {
            XCTAssertThrowsError(try decode(raw), raw) { XCTAssertTrue($0 is DecodingError, raw) }
        }
    }

    func testAKnownFrameThatCannotBeReadThrows() {
        // Never `.unknown`, never a frame with the field made up.
        let frames = [
            #"{"type":"stream_start"}"#,
            #"{"type":"stream_delta","session_key":"s","request_id":"r"}"#,
            #"{"type":"stream_delta","session_key":"s","request_id":"r","delta":5}"#,
            #"{"type":"stream_end","session_key":"s","request_id":"r"}"#,
            #"{"type":"stream_end","session_key":"s","request_id":"r","content":"c","total_tokens":"many"}"#,
            #"{"type":"tool_event","session_key":"s","event_type":"start"}"#,
            #"{"type":"command_response","command":"c"}"#,
            #"{"type":"error_response","message":"m"}"#,
            #"{"type":"session_switch","session_key":"s"}"#,
            #"{"type":"surface_op","rev":1}"#,
            #"{"type":"client_call"}"#,
            #"{"type":"shared_changed"}"#,
            #"{"type":"thread_op"}"#,
            #"{"type":"thread_ack"}"#,
            #"{"type":"thread_settings"}"#,
        ]
        for raw in frames {
            XCTAssertThrowsError(try decode(raw), raw) { XCTAssertTrue($0 is DecodingError, raw) }
        }
    }

    func testAContentThatIsNotTextFailsAnyFrame() throws {
        // `content` is read for every frame, whatever its type.
        for raw in [
            #"{"type":"system","content":5}"#, #"{"type":"health_check","content":5}"#,
            #"{"type":"something_new","content":{}}"#, #"{"type":"surface_views","content":[]}"#,
        ] {
            XCTAssertThrowsError(try decode(raw), raw) { XCTAssertTrue($0 is DecodingError, raw) }
        }
        XCTAssertEqual(try decode(#"{"type":"system"}"#), .system(""))
        XCTAssertEqual(try decode(#"{"type":"system","content":null}"#), .system(""))
        XCTAssertEqual(try decode(#"{"type":"something_new","content":null}"#), .unknown("something_new"))
        XCTAssertEqual(try decode(#"{"type":"health_check","content":"x"}"#), .healthCheck)
    }

    func testLiveFieldsThatCannotBeReadAreLeftOut() throws {
        let delta = #"{"type":"stream_delta","session_key":"s","request_id":"r","delta":"d""#
        let plain = StreamDelta(sessionKey: "s", requestID: "r", delta: "d")
        // None readable: the frame is read as one without Phase 3.
        XCTAssertEqual(
            try decode(delta + #","seq":"x","mirror":"yes","by":5,"catchup":1,"truncated":"no","cancelled":null,"user_message":7,"approval_code":[],"approval_expires_at":"soon","message_id":""}"#),
            .streamDelta(plain))
        XCTAssertEqual(try decode(delta + #","seq":null,"mirror":false,"by":"","catchup":false}"#), .streamDelta(plain))
        XCTAssertEqual(try decode(delta + "}"), .streamDelta(plain))
        // Some readable: those are kept, the rest left out.
        var some = plain
        some.live = LiveFields(seq: 4, catchup: true)
        XCTAssertEqual(try decode(delta + #","seq":4,"mirror":"yes","by":"","catchup":true,"user_message":"none"}"#), .streamDelta(some))
        // A number with a fraction is no `seq`.
        XCTAssertEqual(try decode(delta + #","seq":1.5}"#), .streamDelta(plain))
    }

    func testEveryTurnFrameCarriesItsLiveFields() throws {
        let live = LiveFields(seq: 3, mirror: true, by: "phone")
        let stamp = #","seq":3,"mirror":true,"by":"phone"}"#
        guard case .streamStart(let start) = try decode(#"{"type":"stream_start","session_key":"s","request_id":"r""# + stamp),
              case .streamDelta(let delta) = try decode(#"{"type":"stream_delta","session_key":"s","request_id":"r","delta":"d""# + stamp),
              case .streamEnd(let end) = try decode(#"{"type":"stream_end","session_key":"s","request_id":"r","content":"c""# + stamp),
              case .toolEvent(let tool) = try decode(#"{"type":"tool_event","session_key":"s","tool_name":"t","event_type":"start""# + stamp),
              case .commandResponse(let command) = try decode(#"{"type":"command_response","command":"c","response":"r""# + stamp),
              case .error(let error) = try decode(#"{"type":"error_response","code":"c","message":"m""# + stamp)
        else { return XCTFail("not the turn's frames") }
        XCTAssertEqual([start.live, delta.live, end.live, tool.live, command.live, error.live], Array(repeating: live, count: 6))
    }

    func testMessageIDIsReadByTheFrameAndByItsLiveFields() throws {
        // `stream_end` names its stored reply in a field of its own, and
        // the same key is one of the Phase 3 fields.
        guard case .streamEnd(let end) = try decode(#"{"type":"stream_end","session_key":"s","request_id":"r","content":"c","message_id":"m_1"}"#)
        else { return XCTFail("not a stream_end") }
        XCTAssertEqual(end.messageID, "m_1")
        XCTAssertEqual(end.live, LiveFields(messageID: "m_1"))
        // The frame's own field is strict where the live one is lenient.
        XCTAssertThrowsError(try decode(#"{"type":"stream_end","session_key":"s","request_id":"r","content":"c","message_id":5}"#))
    }

    func testReadingFromTheFramesDecoderMatchesReadingItsData() throws {
        struct Probe: Decodable {
            let live: LiveFields?
            init(from decoder: Decoder) throws { live = LiveFields.read(from: decoder) }
        }
        for raw in [
            "{}", #"{"seq":2,"mirror":true}"#, #"{"seq":"x","by":""}"#, #"{"approval_expires_at":"soon"}"#,
            #"{"approval_code":"AB12CD","approval_expires_at":"2026-01-01T10:05:00.250Z"}"#,
            #"{"user_message":{"id":"m_1","role":"user","content":"hi"},"cancelled":true,"truncated":true}"#,
        ] {
            let data = Data(raw.utf8)
            XCTAssertEqual(try JSONDecoder().decode(Probe.self, from: data).live, LiveFields.read(data), raw)
        }
    }

    func testFramesDecodeFromSeveralThreadsAtOnce() {
        // One decoder is shared by every call.
        let frame = Data(#"{"type":"stream_delta","session_key":"s","request_id":"r","delta":"d","seq":1}"#.utf8)
        var expected = StreamDelta(sessionKey: "s", requestID: "r", delta: "d")
        expected.live = LiveFields(seq: 1)
        let wrong = Counter()
        DispatchQueue.concurrentPerform(iterations: 2000) { i in
            if i.isMultiple(of: 2) {
                if (try? WireCodec.decode(frame)) != .streamDelta(expected) { wrong.add() }
            } else if (try? WireCodec.decode(Data("nope".utf8))) != nil {
                wrong.add()
            }
        }
        XCTAssertEqual(wrong.count, 0)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    func add() { lock.lock(); value += 1; lock.unlock() }
}
