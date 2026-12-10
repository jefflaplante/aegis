import XCTest
@testable import AegisCore

/// Thread sync Phase 3: the wire, seq ordering, approvals, send choice.
final class ThreadsLiveWireTests: XCTestCase {
    private func frame(_ json: String) throws -> Inbound { try WireCodec.decode(Data(json.utf8)) }

    func testDecodesAMirroredTurn() throws {
        guard case .streamStart(let start) = try frame(#"""
        {"type":"stream_start","session_key":"tui_acme_1","request_id":"req_9","seq":1,"mirror":true,"by":"aegis-mac",
         "catchup":true,"truncated":true,"user_message_id":"m-0046",
         "user_message":{"id":"m-0046","role":"user","content":"Now compare with job B","timestamp":"2026-01-01T10:05:00Z","media":[{"id":"abc"}]}}
        """#) else { return XCTFail("start") }
        XCTAssertEqual(start.userMessageID, "m-0046")
        let live = try XCTUnwrap(start.live)
        XCTAssertEqual(live.seq, 1)
        XCTAssertTrue(live.mirror)
        XCTAssertTrue(live.catchup)
        XCTAssertTrue(live.truncated)
        XCTAssertEqual(live.by, "aegis-mac")
        XCTAssertEqual(live.userMessage?.content, "Now compare with job B")
        XCTAssertEqual(live.userMessage?.media, ["abc"])
        guard case .streamDelta(let delta) = try frame(#"""
        {"type":"stream_delta","session_key":"s","request_id":"req_9","seq":2,"mirror":true,"delta":"Job B "}
        """#) else { return XCTFail("delta") }
        XCTAssertEqual(delta.live?.seq, 2)
        guard case .toolEvent(let tool) = try frame(#"""
        {"type":"tool_event","session_key":"s","request_id":"req_9","seq":3,"mirror":true,"tool_name":"WebSearch","event_type":"start"}
        """#) else { return XCTFail("tool") }
        XCTAssertEqual(tool.live?.seq, 3)
        guard case .streamEnd(let end) = try frame(#"""
        {"type":"stream_end","session_key":"s","request_id":"req_9","seq":7,"content":"","cancelled":true,"by":"aegis-iphone"}
        """#) else { return XCTFail("end") }
        XCTAssertEqual(end.live?.cancelled, true)
        XCTAssertEqual(end.live?.by, "aegis-iphone")
        XCTAssertEqual(end.live?.mirror, false, "the starter's own cancelled end")
        guard case .error(let error) = try frame(#"""
        {"type":"error_response","session_key":"s","request_id":"req_9","code":"ai_error","message":"x","seq":5,"mirror":true}
        """#) else { return XCTFail("error") }
        XCTAssertEqual(error.live?.seq, 5)
    }

    func testFramesWithoutPhaseThreeReadAsBefore() throws {
        guard case .streamStart(let start) = try frame(#"{"type":"stream_start","session_key":"s","request_id":"r"}"#),
              case .streamDelta(let delta) = try frame(#"{"type":"stream_delta","session_key":"s","request_id":"r","delta":"x"}"#),
              case .commandResponse(let queued) = try frame(#"{"type":"command_response","request_id":"r","command":"queued","response":"Queued"}"#)
        else { return XCTFail("frames") }
        XCTAssertNil(start.live)
        XCTAssertNil(delta.live)
        XCTAssertNil(queued.live)
    }

    func testApprovalsSteeringAndFoldedMessages() throws {
        guard case .commandResponse(let prompt) = try frame(#"""
        {"type":"command_response","session_key":"s","request_id":"req_9","command":"approval","response":"Approve sending mail?",
         "approval_code":"K7Q2X9","seq":4,"mirror":true,"by":"aegis-mac"}
        """#) else { return XCTFail("prompt") }
        XCTAssertEqual(prompt.live?.approvalCode, "K7Q2X9")
        guard case .commandResponse(let steered) = try frame(#"""
        {"type":"command_response","session_key":"s","request_id":"req_12","command":"steered","response":"","message_id":"m-0048"}
        """#) else { return XCTFail("steered") }
        XCTAssertEqual(steered.live?.messageID, "m-0048", "every connection gets it")
        guard case .threadMessage(let folded) = try frame(#"""
        {"type":"thread_message","session_key":"tui_acme_1","request_id":"req_12","into_request_id":"req_9",
         "steered":true,"by":"aegis-iphone","message":{"id":"m-0048","role":"user","content":"Also check job C","timestamp":"t"}}
        """#) else { return XCTFail("thread_message") }
        XCTAssertEqual(folded.intoRequestID, "req_9")
        XCTAssertEqual(folded.message?.id, "m-0048")
        XCTAssertEqual(Inbound.threadMessage(folded).sessionKey, "tui_acme_1", "routed to its thread")
        guard case .approvalResolved(let resolved) = try frame(#"""
        {"type":"approval_resolved","session_key":"tui_acme_1","approval_code":"K7Q2X9","decision":"approved","by":"aegis-iphone"}
        """#) else { return XCTFail("resolved") }
        XCTAssertEqual(resolved.decision, "approved")
        XCTAssertEqual(Inbound.approvalResolved(resolved).sessionKey, "tui_acme_1")
    }

    func testRequestsCarryTheNewFieldsOnlyWhenSet() throws {
        func object(_ value: some Encodable) throws -> [String: Any] {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] ?? [:]
        }
        XCTAssertNil(try object(ChatMessageOut(sessionKey: "s", requestID: "r", text: "hi"))["mode"])
        XCTAssertNil(try object(ChatMessageOut(sessionKey: "s", requestID: "r", text: "hi", mode: ""))["mode"])
        XCTAssertEqual(try object(ChatMessageOut(sessionKey: "s", requestID: "r", text: "hi", mode: ChatMode.interrupt))["mode"] as? String, "interrupt")
        var watch = SessionSwitchOut(action: "watch", sessionKey: "s")
        XCTAssertNil(try object(watch)["history"])
        watch.history = false
        XCTAssertEqual(try object(watch)["history"] as? Bool, false)
    }

    func testLiveIsAskedForOnlyWhereOffered() {
        let declared = [Capability.surfaceV1, Capability.threadsV1]
        let offered = [Capability.threadsV1, MemoSupport.capability, Capability.threadsLiveV1]
        XCTAssertEqual(ThreadsLive.capabilities(declared, supports: offered), declared + [Capability.threadsLiveV1])
        XCTAssertEqual(ThreadsLive.capabilities(declared, supports: [Capability.threadsV1]), declared)
        XCTAssertEqual(ThreadsLive.capabilities(declared, supports: nil), declared)
        XCTAssertEqual(ThreadsLive.capabilities([Capability.surfaceV1], supports: offered), [Capability.surfaceV1], "never without threads.v1")
        XCTAssertTrue(ThreadsLive.negotiated(declared: declared + [Capability.threadsLiveV1], supports: offered))
        XCTAssertFalse(ThreadsLive.negotiated(declared: declared, supports: offered))
    }
}

final class LiveTurnsTests: XCTestCase {
    private func live(_ seq: Int, mirror: Bool = true, catchup: Bool = false, truncated: Bool = false, by: String? = "aegis-mac") -> LiveFields {
        LiveFields(seq: seq, mirror: mirror, by: by, catchup: catchup, truncated: truncated)
    }

    func testEachFrameOnceAndInOrder() {
        var turns = LiveTurns()
        XCTAssertNotEqual(turns.admit(requestID: "r", kind: .start, live: live(1)), .drop)
        XCTAssertNotEqual(turns.admit(requestID: "r", kind: .delta, live: live(2)), .drop)
        XCTAssertEqual(turns.admit(requestID: "r", kind: .delta, live: live(2)), .drop, "a duplicate")
        XCTAssertEqual(turns.admit(requestID: "r", kind: .delta, live: live(1)), .drop, "an older one")
        guard case .apply(let turn) = turns.admit(requestID: "r", kind: .end, live: live(3)) else { return XCTFail("end") }
        XCTAssertEqual(turn?.gap, false)
        XCTAssertEqual(turn?.mirror, true)
        XCTAssertEqual(turn?.by, "aegis-mac")
        XCTAssertEqual(turns.admit(requestID: "r", kind: .delta, live: live(4)), .drop, "nothing after the end")
        XCTAssertTrue(turns.running.isEmpty)
    }

    func testCatchUpJumpsAreNotGaps() {
        var turns = LiveTurns()
        _ = turns.admit(requestID: "r", kind: .start, live: live(1, catchup: true, truncated: true))
        // Merged deltas carry the last merged seq.
        _ = turns.admit(requestID: "r", kind: .delta, live: live(9, catchup: true))
        _ = turns.admit(requestID: "r", kind: .tool, live: live(10))
        guard case .apply(let turn) = turns.admit(requestID: "r", kind: .end, live: live(11)) else { return XCTFail("end") }
        XCTAssertEqual(turn?.gap, false)
        XCTAssertEqual(turn?.truncated, true)
    }

    func testAMissingFrameIsAGap() {
        var turns = LiveTurns()
        _ = turns.admit(requestID: "r", kind: .start, live: live(1))
        _ = turns.admit(requestID: "r", kind: .delta, live: live(2))
        guard case .apply(let middle) = turns.admit(requestID: "r", kind: .delta, live: live(5)) else { return XCTFail("delta") }
        XCTAssertEqual(middle?.gap, true, "a slow connection lost deltas: read history at the end")
        var late = LiveTurns()
        guard case .apply(let joined) = late.admit(requestID: "q", kind: .delta, live: live(4)) else { return XCTFail("joined") }
        XCTAssertEqual(joined?.gap, true, "no start seen")
    }

    func testFramesWithoutSeqAreAppliedAsBefore() {
        var turns = LiveTurns()
        XCTAssertEqual(turns.admit(requestID: "r", kind: .delta, live: nil), .apply(nil))
        XCTAssertEqual(turns.admit(requestID: "r", kind: .delta, live: nil), .apply(nil))
        XCTAssertEqual(turns.admit(requestID: "", kind: .tool, live: live(3)), .apply(nil))
    }

    func testANewConnectionIsCaughtUpAgain() {
        var turns = LiveTurns()
        _ = turns.admit(requestID: "r", kind: .start, live: live(1))
        _ = turns.admit(requestID: "r", kind: .delta, live: live(2))
        _ = turns.admit(requestID: "done", kind: .start, live: live(1))
        _ = turns.admit(requestID: "done", kind: .end, live: live(2))
        turns.connectionLost()
        XCTAssertNotEqual(turns.admit(requestID: "r", kind: .start, live: live(1, catchup: true)), .drop, "the catch-up starts over")
        XCTAssertEqual(turns.admit(requestID: "done", kind: .start, live: live(1, catchup: true)), .drop, "an ended turn stays ended")
        XCTAssertEqual(turns.mirror(["r"])?.requestID, "r")
        XCTAssertNil(turns.mirror(["other"]))
    }

    func testEndedTurnsAreRememberedBounded() {
        var turns = LiveTurns()
        for n in 0...LiveTurns.rememberEnded {
            _ = turns.admit(requestID: "r\(n)", kind: .start, live: live(1))
            _ = turns.admit(requestID: "r\(n)", kind: .end, live: live(2))
        }
        XCTAssertNotEqual(turns.admit(requestID: "r0", kind: .start, live: live(1)), .drop, "forgotten past the bound")
        XCTAssertEqual(turns.admit(requestID: "r\(LiveTurns.rememberEnded)", kind: .start, live: live(1)), .drop)
    }
}

final class LiveChoicesTests: XCTestCase {
    func testInterruptIsOfferedOnlyLiveAndBusy() {
        XCTAssertTrue(SendChoice.offersInterrupt(live: true, busy: false, busyElsewhere: true))
        XCTAssertTrue(SendChoice.offersInterrupt(live: true, busy: true, busyElsewhere: false))
        XCTAssertFalse(SendChoice.offersInterrupt(live: true, busy: false, busyElsewhere: false), "nothing to interrupt")
        XCTAssertFalse(SendChoice.offersInterrupt(live: false, busy: true, busyElsewhere: true), "an old gateway")
        XCTAssertEqual(SendChoice.mode(interrupt: true, live: true), "interrupt")
        XCTAssertNil(SendChoice.mode(interrupt: true, live: false), "never sent without live")
        XCTAssertNil(SendChoice.mode(interrupt: false, live: true))
    }

    func testSteeringAndMirrorWords() {
        XCTAssertEqual(SteerNote.text(command: "queued"), "Waiting for the running turn")
        XCTAssertEqual(SteerNote.text(command: "steered"), "Added to the running turn")
        XCTAssertEqual(SteerNote.text(command: "dropped"), "Dropped: the turn was stopped")
        XCTAssertNil(SteerNote.text(command: "/stop"))
        XCTAssertEqual(MirrorText.runningOn("aegis-mac"), "Running on aegis-mac")
        XCTAssertEqual(MirrorText.runningOn("  "), "Running on another device")
        XCTAssertEqual(MirrorText.stopped(by: "aegis-ios", here: false), "Stopped on aegis-ios.")
        XCTAssertEqual(MirrorText.stopped(by: "aegis-ios", here: true), "Stopped.")
        XCTAssertEqual(MirrorText.clean(String(repeating: "x", count: 100))?.count, 64)
    }

    func testApprovalRepliesAsTheGatewayReadsThem() {
        XCTAssertEqual(ApprovalReply.parse("yes ab12cd")?.code, "AB12CD")
        XCTAssertEqual(ApprovalReply.parse("approve AB12CD")?.approve, true)
        XCTAssertEqual(ApprovalReply.parse("/no AB12CD.")?.approve, false)
        XCTAssertEqual(ApprovalReply.parse("deny: AB12CD")?.approve, false)
        XCTAssertNil(ApprovalReply.parse("yes please"), "not code shaped")
        XCTAssertNil(ApprovalReply.parse("yes ABCDEF"), "letters only")
        XCTAssertNil(ApprovalReply.parse("yes"), "a bare yes approves nothing")
        XCTAssertNil(ApprovalReply.parse("yes AB12CD and more"))
        XCTAssertEqual(ApprovalReply.text(approve: true, code: "AB12CD"), "yes AB12CD")
    }

    func testApprovalCards() {
        var cards = ApprovalCards()
        cards.prompt(code: "AB12CD", sessionKey: "s1", text: "Send the mail?", by: "aegis-mac")
        cards.prompt(code: "AB12CD", sessionKey: "s1", text: "again", by: nil)
        XCTAssertEqual(cards.cards.count, 1, "one card per code")
        XCTAssertTrue(cards.cards(in: "s2").isEmpty)
        XCTAssertEqual(cards.answer("AB12CD", approve: true), "yes AB12CD")
        XCTAssertNil(cards.answer("AB12CD", approve: false), "answered once")
        cards.answerFailed("AB12CD")
        XCTAssertTrue(cards.cards[0].isOpen, "open again when the reply could not be sent")
        cards.typed("no ab12cd")
        XCTAssertEqual(cards.cards[0].state, .answering(approve: false), "typing the reply works too")
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-ios")
        XCTAssertEqual(ApprovalCards.line(cards.cards[0]), "Approved on aegis-ios", "the first answer wins, wherever")
        XCTAssertNil(cards.answer("AB12CD", approve: true))
        cards.prompt(code: "ZZ99ZZ", sessionKey: "s1", text: "x", by: nil)
        cards.resolved(code: "ZZ99ZZ", decision: "expired", by: nil)
        XCTAssertEqual(ApprovalCards.line(cards.cards[1]), "Expired")
        cards.prompt(code: "", sessionKey: "s1", text: "no code", by: nil)
        XCTAssertEqual(cards.cards.count, 2, "no code, no card")
        for n in 0..<30 { cards.prompt(code: "C\(n)", sessionKey: "s1", text: "x", by: nil) }
        XCTAssertEqual(cards.cards.count, ApprovalCards.maxCards)
        cards.clear()
        XCTAssertTrue(cards.cards.isEmpty, "a new identity sees none")
    }
}
