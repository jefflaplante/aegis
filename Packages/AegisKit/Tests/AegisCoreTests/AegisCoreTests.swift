import XCTest
@testable import AegisCore

final class WireCodecTests: XCTestCase {
    func testDecodesStreamFrames() throws {
        let delta = try WireCodec.decode(Data(#"{"type":"stream_delta","id":"sd_1","timestamp":"2026-01-01T00:00:00.123456789Z","session_key":"s","request_id":"r","delta":"hi"}"#.utf8))
        XCTAssertEqual(delta, .streamDelta(StreamDelta(sessionKey: "s", requestID: "r", delta: "hi")))

        let end = try WireCodec.decode(Data(#"{"type":"stream_end","session_key":"s","request_id":"r","content":"done","total_tokens":42}"#.utf8))
        guard case .streamEnd(let payload) = end else { return XCTFail("not a stream_end") }
        XCTAssertEqual(payload.content, "done")
        XCTAssertEqual(payload.totalTokens, 42)
        XCTAssertNil(payload.model)
    }

    func testUnknownAndSystemFramesAreNotErrors() throws {
        XCTAssertEqual(try WireCodec.decode(Data(#"{"type":"something_new","x":1}"#.utf8)), .unknown("something_new"))
        XCTAssertEqual(try WireCodec.decode(Data(#"{"type":"system","content":"restarting"}"#.utf8)), .system("restarting"))
    }

    func testDecodesSurfaceOp() throws {
        let raw = #"{"type":"surface_op","session_key":"s","op":"canvas.set","rev":3,"canvas":{"title":"T","root":{"type":"gauge","id":"g","value":5}}}"#
        guard case .surfaceOp(let op) = try WireCodec.decode(Data(raw.utf8)) else { return XCTFail("not a surface_op") }
        XCTAssertEqual(op.rev, 3)
        XCTAssertEqual(op.sessionKey, "s")
        XCTAssertEqual(SceneNode(op.canvas?.root)?.number("value"), 5)
    }

    func testEncodesOutboundWithSnakeCaseKeys() throws {
        let data = try WireCodec.encode(SurfaceEventOut(sessionKey: "s", requestID: "r", actionID: "restart", widgetID: nil))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["type"] as? String, "surface_event")
        XCTAssertEqual(object["action_id"] as? String, "restart")
        XCTAssertEqual(object["session_key"] as? String, "s")
        XCTAssertNil(object["widget_id"])
    }
}

final class SurfaceStateTests: XCTestCase {
    private func node(_ json: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }

    func testAppliesInOrderAndPatchesByID() throws {
        var state = SurfaceState()
        let root = try node(#"{"type":"stack","children":[{"type":"gauge","id":"cpu","value":10},{"type":"divider"}]}"#)
        XCTAssertEqual(state.apply(SurfaceOp(op: "canvas.set", rev: 1, canvas: SurfaceCanvas(title: "T", root: root))), .applied)

        let patch = SurfaceOp(op: "canvas.patch", rev: 2, nodeID: "cpu", node: try node(#"{"type":"gauge","value":90}"#))
        XCTAssertEqual(state.apply(patch), .applied)

        let cpu = try XCTUnwrap(SceneNode(state.canvas?.root)?.children.first)
        XCTAssertEqual(cpu.number("value"), 90)
        XCTAssertEqual(cpu.nodeID, "cpu", "a replacement without an id keeps the patched id")
        XCTAssertEqual(state.rev, 2)
    }

    func testRevisionGapAsksForSyncAndChangesNothing() throws {
        var state = SurfaceState()
        let root = try node(#"{"type":"divider"}"#)
        state.apply(SurfaceOp(op: "canvas.set", rev: 1, canvas: SurfaceCanvas(root: root)))
        let before = state
        XCTAssertEqual(state.apply(SurfaceOp(op: "canvas.clear", rev: 5)), .needsSync)
        XCTAssertEqual(state, before)
    }

    func testSnapshotReplacesEverything() throws {
        var state = SurfaceState()
        let widget = SurfaceWidget(id: "b", root: try node(#"{"type":"divider"}"#))
        let other = SurfaceWidget(id: "a", root: try node(#"{"type":"divider"}"#))
        XCTAssertEqual(state.apply(SurfaceOp(op: "snapshot", rev: 9, widgets: [widget, other])), .applied)
        XCTAssertEqual(state.rev, 9)
        XCTAssertEqual(state.widgets.map(\.id), ["a", "b"])
        XCTAssertNil(state.canvas)

        XCTAssertEqual(state.apply(SurfaceOp(op: "widget.remove", rev: 10, widgetID: "a")), .applied)
        XCTAssertEqual(state.widgets.map(\.id), ["b"])
    }

    func testPatchOfMissingNodeAsksForSync() throws {
        var state = SurfaceState()
        state.apply(SurfaceOp(op: "canvas.set", rev: 1, canvas: SurfaceCanvas(root: try node(#"{"type":"divider"}"#))))
        let patch = SurfaceOp(op: "canvas.patch", rev: 2, nodeID: "nope", node: try node(#"{"type":"divider"}"#))
        XCTAssertEqual(state.apply(patch), .needsSync)
        XCTAssertEqual(state.rev, 1)
    }

    func testUnknownOpAsksForSync() {
        var state = SurfaceState()
        XCTAssertEqual(state.apply(SurfaceOp(op: "canvas.teleport", rev: 1)), .needsSync)
    }
}

final class PathParserTests: XCTestCase {
    func testAbsoluteAndRelativeCommands() {
        XCTAssertEqual(PathParser.parse("M10 10 L20,10 l0 10 h-10 V10 Z"), [
            .move(x: 10, y: 10), .line(x: 20, y: 10), .line(x: 20, y: 20),
            .line(x: 10, y: 20), .line(x: 10, y: 10), .close,
        ])
    }

    func testImplicitLinesAfterMoveAndCurves() {
        XCTAssertEqual(PathParser.parse("M0 0 5 5 Q10 0 10 10 c1 1 2 2 3 3"), [
            .move(x: 0, y: 0), .line(x: 5, y: 5),
            .quad(cx: 10, cy: 0, x: 10, y: 10),
            .cubic(c1x: 11, c1y: 11, c2x: 12, c2y: 12, x: 13, y: 13),
        ])
    }

    func testNumbersWithSignsDecimalsAndExponents() {
        XCTAssertEqual(PathParser.parse("M-1.5,2e1L.5-3"), [.move(x: -1.5, y: 20), .line(x: 0.5, y: -3)])
    }

    func testUnsupportedOrMalformedInputKeepsThePrefix() {
        XCTAssertEqual(PathParser.parse("M0 0 L5 5 A1 1 0 0 0 9 9 L1 1"), [.move(x: 0, y: 0), .line(x: 5, y: 5)])
        XCTAssertEqual(PathParser.parse("M0 0 L5"), [.move(x: 0, y: 0)])
        XCTAssertEqual(PathParser.parse(""), [])
        XCTAssertEqual(PathParser.parse("garbage"), [])
    }
}

final class SpeechTextTests: XCTestCase {
    func testDropsCodeMarkupAndLinkTargets() {
        let reply = """
        ## Result
        The **api** pod is `healthy`. See [the runbook](https://example.com/runbook).

        ```bash
        kubectl get pods
        ```
        - 3 of 3 ready
        """
        XCTAssertEqual(
            SpeechText.speakable(reply),
            "Result The api pod is healthy. See the runbook. Code is on screen. 3 of 3 ready")
    }

    func testTruncatesAtASentence() {
        let text = String(repeating: "One sentence here. ", count: 20)
        let spoken = SpeechText.speakable(text, maxCharacters: 50)
        XCTAssertEqual(spoken, "One sentence here. One sentence here. The rest is on screen.")
    }
}

final class WatchLinkTests: XCTestCase {
    func testRequestsAndEventsRoundTrip() throws {
        let requests: [WatchRequest] = [.hello, .ask(id: "w1", text: "status of service alpha?")]
        for request in requests {
            let data = try XCTUnwrap(WatchLink.encode(request))
            XCTAssertEqual(WatchLink.decodeRequest(data), request)
        }
        let events: [WatchEvent] = [
            .state(assistantName: "Aegis", online: true),
            .heard(id: "w1", text: "status of service alpha"),
            .reply(id: "w1", text: "Mostly healthy.", final: false),
            .reply(id: "w1", text: "Mostly healthy. One pod is restarting.", final: true),
            .failed(id: "w1", message: "Not connected"),
        ]
        for event in events {
            let data = try XCTUnwrap(WatchLink.encode(event))
            XCTAssertEqual(WatchLink.decodeEvent(data), event)
        }
    }

    func testGarbageDecodesToNil() {
        XCTAssertNil(WatchLink.decodeRequest(Data("{}".utf8)))
        XCTAssertNil(WatchLink.decodeEvent(Data("not json".utf8)))
    }
}
