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
        let requests: [WatchRequest] = [.hello, .ask(id: "w1", text: "status of service alpha?"), .cameras, .snapshot(camera: "cam-1")]
        for request in requests {
            let data = try XCTUnwrap(WatchLink.encode(request))
            XCTAssertEqual(WatchLink.decodeRequest(data), request)
        }
        let events: [WatchEvent] = [
            .cameras(list: [WatchCamera(id: "cam-1", name: "Front door", online: true)], reason: nil),
            .cameras(list: [], reason: "This gateway has no camera support."),
            .snapshot(camera: "cam-1", jpeg: Data([0xFF, 0xD8, 0xFF, 0xD9])),
            .snapshotFailed(camera: "cam-1", message: "The camera is offline."),
            .state(assistantName: "Aegis", online: true),
            .heard(id: "w1", text: "status of service alpha"),
            .reply(id: "w1", text: "Mostly healthy.", final: false),
            .reply(id: "w1", text: "Mostly healthy. One pod is restarting.", final: true),
            .failed(id: "w1", message: "Not connected"),
            .waiting(id: "w1", text: "Waiting for the model: 2 ahead of you"),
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

final class SceneLayoutTests: XCTestCase {
    private func widths(_ cells: [SceneLayoutMath.Cell]) -> [Double] { cells.map { ($0.width * 100).rounded() / 100 } }

    func testUniformGridKeepsEmptyCells() {
        let cells = SceneLayoutMath.grid(spans: [nil, nil, nil], wanted: 2, minCell: nil, cap: 6, width: 210, spacing: 10)
        XCTAssertEqual(cells.map(\.row), [0, 0, 1])
        XCTAssertEqual(widths(cells), [100, 100, 100])
        XCTAssertEqual(cells[1].x, 110)
    }

    func testSpansWrapAndFillTheRow() {
        // 12 columns, 8 + 4 on the first row, then a full-width item.
        let cells = SceneLayoutMath.grid(spans: [8, 4, 12], wanted: 12, minCell: nil, cap: 6, width: 1190, spacing: 10)
        XCTAssertEqual(cells.map(\.row), [0, 0, 1])
        XCTAssertEqual(widths(cells), [790, 390, 1190])
        XCTAssertEqual(cells[1].x, 800)
    }

    func testShortRowStretchesOnlyWhenSpansAreUsed() {
        let cells = SceneLayoutMath.grid(spans: [3, 3], wanted: 12, minCell: nil, cap: 6, width: 610, spacing: 10)
        XCTAssertEqual(widths(cells), [300, 300])
    }

    func testWideGridFoldsOnANarrowScreen() {
        // A phone shows at most two columns: the 8-wide item takes the row,
        // the 4-wide one takes half and is stretched to fill its row.
        let cells = SceneLayoutMath.grid(spans: [8, 4], wanted: 12, minCell: nil, cap: 2, width: 300, spacing: 10)
        XCTAssertEqual(cells.map(\.row), [0, 1])
        XCTAssertEqual(widths(cells), [300, 300])

        let single = SceneLayoutMath.grid(spans: [nil, nil], wanted: 3, minCell: nil, cap: 1, width: 300, spacing: 10)
        XCTAssertEqual(single.map(\.row), [0, 1])
    }

    func testMinCellFitsAsManyColumnsAsTheWidthAllows() {
        XCTAssertEqual(SceneLayoutMath.requestedColumns(wanted: nil, minCell: 160, width: 500, spacing: 10), 3)
        XCTAssertEqual(SceneLayoutMath.requestedColumns(wanted: nil, minCell: 160, width: 100, spacing: 10), 1)
        XCTAssertEqual(SceneLayoutMath.requestedColumns(wanted: 40, minCell: nil, width: 500, spacing: 10), 12)
    }

    func testRowSharesSpareWidthByWeight() {
        let widths = SceneLayoutMath.row(weights: [0, 1, 3], natural: [80, 50, 50], width: 500, spacing: 10)
        XCTAssertEqual(widths, [80, 100, 300])
        let squeezed = SceneLayoutMath.row(weights: [0, 0], natural: [300, 300], width: 310, spacing: 10)
        XCTAssertEqual(squeezed, [150, 150])
        XCTAssertEqual(SceneLayoutMath.row(weights: [], natural: [], width: 100, spacing: 10), [])
    }

    func testMeasuringWithNoOrInfiniteWidthDoesNotTrap() {
        // Containers probe a layout with an infinite width while measuring.
        let cells = SceneLayoutMath.grid(spans: [nil, 2], wanted: nil, minCell: 250, cap: 6, width: .infinity, spacing: 14)
        XCTAssertEqual(cells.count, 2)
        XCTAssertTrue(cells.allSatisfy { $0.width.isFinite && $0.x.isFinite })
        XCTAssertEqual(SceneLayoutMath.requestedColumns(wanted: nil, minCell: 250, width: .nan, spacing: 14), 2)
        let widths = SceneLayoutMath.row(weights: [1, 0], natural: [.infinity, 40], width: .infinity, spacing: 10)
        XCTAssertTrue(widths.allSatisfy(\.isFinite))
        let zero = SceneLayoutMath.grid(spans: [nil, nil], wanted: 3, minCell: nil, cap: 6, width: 0, spacing: 10)
        XCTAssertTrue(zero.allSatisfy { $0.width >= 0 })
    }

    func testHelloDeclaresClientNodesTheGatewayWillAccept() throws {
        let hello = ClientHello(
            client: "aegis-test", version: "1", capabilities: [Capability.surfaceV1], nodes: ClientNode.catalog)
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(hello), encoding: .utf8))
        XCTAssertTrue(json.contains(#""nodes":["#))
        XCTAssertTrue(json.contains(#""type":"badge""#))
        XCTAssertTrue(ClientNode.declares("badge"))
        XCTAssertFalse(ClientNode.declares("metric"))

        // The gateway's rules (conduit internal/surface/client_nodes.go): a
        // declaration that breaks one is dropped there, and the agent is
        // never told about the node.
        let builtIn: Set<String> = [
            "action", "camera", "camera_wall", "chart", "checklist", "divider", "forecast", "gauge", "graph", "grid", "html", "icon",
            "image", "kv", "link", "log", "markdown", "metric", "panel", "path", "progress", "spacer", "spark",
            "stack", "status_list", "table", "template", "text", "timeline",
        ]
        let reserved: Set<String> = ["type", "id", "tone", "href", "children", "span", "grow", "width", "height", "place", "slot"]
        func matches(_ pattern: String, _ value: String) -> Bool {
            value.range(of: pattern, options: .regularExpression) != nil
        }
        XCTAssertLessThanOrEqual(ClientNode.catalog.count, 48)
        XCTAssertEqual(Set(ClientNode.catalog.map(\.type)).count, ClientNode.catalog.count)
        for node in ClientNode.catalog {
            XCTAssertTrue(matches("^[a-z][a-z0-9_]{1,31}$", node.type), node.type)
            XCTAssertFalse(builtIn.contains(node.type), node.type)
            XCTAssertFalse(node.summary.isEmpty)
            XCTAssertLessThanOrEqual(node.summary.count, 100, node.type)
            XCTAssertLessThanOrEqual(node.notes?.count ?? 0, 600, node.type)
            XCTAssertLessThanOrEqual(node.props.count, 24)
            XCTAssertEqual(Set(node.props.map(\.name)).count, node.props.count)
            for prop in node.props {
                XCTAssertTrue(matches("^[a-z][a-z0-9_]{0,31}$", prop.name), prop.name)
                XCTAssertFalse(reserved.contains(prop.name), prop.name)
                if prop.kind == .enum {
                    XCTAssertFalse((prop.values ?? []).isEmpty, prop.name)
                    for value in prop.values ?? [] {
                        XCTAssertTrue(matches("^[A-Za-z0-9][A-Za-z0-9_.-]{0,39}$", value), value)
                    }
                }
                if prop.kind == .objects {
                    XCTAssertFalse((prop.item ?? []).isEmpty, prop.name)
                    let lists: [ClientNode.Prop.Kind] = [.strings, .numbers, .objects]
                    for field in prop.item ?? [] {
                        XCTAssertFalse(lists.contains(field.kind), field.name)
                    }
                }
            }
        }
    }

    func testClientToolsAreDeclaredAndCallsDecode() throws {
        let hello = ClientHello(client: "aegis-test", version: "1", capabilities: [Capability.surfaceV1], tools: ClientTool.catalog)
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(hello), encoding: .utf8))
        XCTAssertTrue(json.contains(#""tools":["#))
        XCTAssertTrue(json.contains(#""name":"notify""#))
        XCTAssertTrue(json.contains(#""deliver":"all""#))

        // The gateway's rules for a declared tool (conduit
        // internal/surface/client_tools.go).
        func matches(_ pattern: String, _ value: String) -> Bool {
            value.range(of: pattern, options: .regularExpression) != nil
        }
        XCTAssertLessThanOrEqual(ClientTool.catalog.count, 32)
        for tool in ClientTool.catalog {
            XCTAssertTrue(matches("^[a-z][a-z0-9_]{1,31}$", tool.name), tool.name)
            XCTAssertFalse(tool.summary.isEmpty)
            XCTAssertLessThanOrEqual(tool.summary.count, 100, tool.name)
            XCTAssertLessThanOrEqual(tool.notes?.count ?? 0, 600, tool.name)
            XCTAssertTrue(["one", "all"].contains(tool.deliver ?? "one"), tool.name)
            XCTAssertEqual(Set(tool.params.map(\.name)).count, tool.params.count)
            for param in tool.params {
                XCTAssertTrue(matches("^[a-z][a-z0-9_]{0,31}$", param.name), param.name)
            }
        }

        let frame = try WireCodec.decode(Data(#"{"type":"client_call","call_id":"cc_1","tool":"notify","args":{"title":"Disk is nearly full","level":"critical"}}"#.utf8))
        guard case .clientCall(let call) = frame else { return XCTFail("not a client call: \(frame)") }
        XCTAssertEqual(call.callID, "cc_1")
        XCTAssertEqual(call.string("title"), "Disk is nearly full")
        XCTAssertNil(call.string("body"))
        XCTAssertNil(frame.sessionKey)

        let answer = try XCTUnwrap(String(data: JSONEncoder().encode(ClientResultOut(callID: "cc_1", ok: true, text: "shown")), encoding: .utf8))
        XCTAssertTrue(answer.contains(#""type":"client_result""#))
        XCTAssertTrue(answer.contains(#""call_id":"cc_1""#))

        // A call the gateway kept while the device was away says when it
        // was sent, and the banner says how long ago.
        XCTAssertTrue(json.contains(#""queue":true"#))
        XCTAssertNil(call.queuedDate)
        let keptFrame = try WireCodec.decode(Data(#"{"type":"client_call","call_id":"cc_2","tool":"notify","args":{"title":"x"},"queued_at":"2026-01-01T10:00:00.123456789Z"}"#.utf8))
        guard case .clientCall(let late) = keptFrame else { return XCTFail("not a client call: \(keptFrame)") }
        let sent = try XCTUnwrap(late.queuedDate)
        XCTAssertEqual(sent.timeIntervalSince1970, 1_767_261_600, accuracy: 0.5)
        let whole = try WireCodec.decode(Data(#"{"type":"client_call","call_id":"cc_3","tool":"notify","queued_at":"2026-01-01T10:00:00Z"}"#.utf8))
        if case .clientCall(let plain) = whole { XCTAssertNotNil(plain.queuedDate) } else { XCTFail("not a client call") }
        let waited = AttentionItem(title: "x", body: "", level: .important, sentAt: sent)
        XCTAssertEqual(waited.lateness(now: sent.addingTimeInterval(2 * 3600))?.hasPrefix("sent "), true)
        XCTAssertNil(waited.lateness(now: sent.addingTimeInterval(20)))
        XCTAssertNil(AttentionItem(title: "x", body: "", level: .important).lateness())

        // A kept call can arrive twice under one id: the second is skipped.
        var seen = SeenCalls()
        XCTAssertTrue(seen.insert("cc_2"))
        XCTAssertFalse(seen.insert("cc_2"))
        for n in 0..<SeenCalls.limit { XCTAssertTrue(seen.insert("cc_new_\(n)")) }
        XCTAssertEqual(seen.ids.count, SeenCalls.limit)
        XCTAssertTrue(seen.insert("cc_2"), "an id pushed out by newer ones is forgotten")

        // Banners: newest first, bounded, and only info expires by itself.
        let old = AttentionItem(title: "old", body: "", level: .info, at: Date(timeIntervalSinceNow: -120))
        let kept = AttentionItem(title: "kept", body: "", level: .important, at: Date(timeIntervalSinceNow: -7200))
        let items = AttentionItem.adding(AttentionItem(title: "new", body: "", level: .critical), to: [old, kept])
        XCTAssertEqual(items.map(\.title), ["new", "old", "kept"])
        XCTAssertEqual(AttentionItem.live(items).map(\.title), ["new", "kept"])
        XCTAssertEqual(AttentionItem.adding(old, to: Array(repeating: kept, count: 30)).count, 20)
    }

    func testGatewayStatusDecodesAndReadsWell() throws {
        let json = #"""
        {"status":"degraded","time":"2026-01-01T00:00:00Z",
         "build":{"version":"v1.2.3","git_commit":"abc1234","go_version":"go1.27"},
         "tools":["tailnet"],"uptime_seconds":158400,
         "host":{"hostname":"gateway-host","os":"linux","arch":"amd64","kernel":"6.1.0","cpus":4,
                 "uptime_seconds":4000,"load1":0.04,"load5":0.1,"load15":0.09,
                 "mem_total_bytes":8589934592,"mem_available_bytes":6442450944,
                 "disk_total_bytes":107374182400,"disk_free_bytes":12884901888},
         "checks":[{"name":"disk","state":"warn","detail":"12.0 GiB of 100.0 GiB free"}],
         "process":{"memory_bytes":52428800,"goroutines":40},
         "sessions":{"active":1,"processing":0,"total":12},
         "requests":{"completed":30,"failed":1,"queue_depth":0},
         "tokens":{"hour":{"requests":14,"input_tokens":120500,"output_tokens":8200,"errors":1},"day":{"requests":90}},
         "something_new":true}
        """#
        let status = try GatewayStatus.decode(Data(json.utf8))
        XCTAssertEqual(status.status, "degraded")
        XCTAssertEqual(status.build?.version, "v1.2.3")
        XCTAssertEqual(status.tools, ["tailnet"])
        XCTAssertEqual(status.checks?.first?.state, "warn")
        XCTAssertEqual(GatewayStatus.duration(status.uptimeSeconds), "1d 20h")
        XCTAssertEqual(GatewayStatus.duration(status.host?.uptimeSeconds), "1h 6m")
        XCTAssertEqual(GatewayStatus.duration(59), "59s")
        XCTAssertEqual(GatewayStatus.duration(300), "5m")
        XCTAssertNil(GatewayStatus.duration(nil))
        XCTAssertEqual(status.loadLine, "0.04 · 0.10 · 0.09 on 4 CPUs")
        XCTAssertEqual(status.memoryLine, "6.0 GiB of 8.0 GiB available")
        XCTAssertEqual(status.diskLine, "12.0 GiB of 100.0 GiB free")
        XCTAssertEqual(status.tokensHourLine, "14 calls · 120.5k in · 8.2k out · 1 failed")
        XCTAssertEqual(GatewayStatus.bytes(52_428_800), "50.0 MiB")
        XCTAssertEqual(GatewayStatus.count(999), "999")
        XCTAssertEqual(GatewayStatus.count(3_100_000), "3.1M")

        // A gateway that is not on Linux sends little: nothing invented.
        let bare = try GatewayStatus.decode(Data(#"{"status":"healthy","host":{"os":"darwin","cpus":8},"checks":[]}"#.utf8))
        XCTAssertNil(bare.loadLine)
        XCTAssertNil(bare.memoryLine)
        XCTAssertNil(bare.diskLine)
        XCTAssertNil(bare.tokensHourLine)
    }

    func testEqualCellsFillTheWidthInEvenRows() {
        // Wide enough for all: one row, so three days span the tile.
        XCTAssertEqual(SceneLayoutMath.evenRows(count: 3, minCell: 72, width: 540, spacing: 6), [3])
        XCTAssertEqual(SceneLayoutMath.evenRows(count: 5, minCell: 72, width: 540, spacing: 6), [5])
        // Room for three across: five wrap as 3 + 2, seven as 3 + 2 + 2.
        XCTAssertEqual(SceneLayoutMath.evenRows(count: 5, minCell: 72, width: 240, spacing: 6), [3, 2])
        XCTAssertEqual(SceneLayoutMath.evenRows(count: 7, minCell: 72, width: 240, spacing: 6), [3, 2, 2])
        // Narrower than one cell still shows one per row.
        XCTAssertEqual(SceneLayoutMath.evenRows(count: 2, minCell: 72, width: 40, spacing: 6), [1, 1])
        XCTAssertEqual(SceneLayoutMath.evenRows(count: 0, minCell: 72, width: 540, spacing: 6), [])
    }

    func testHomeTilesFollowTheOrderTheUserDraggedThemInto() {
        let shown = HomeBoard.tiles(widgets: []).map(\.id)
        XCTAssertEqual(shown, ["weather", "calendar", "markets", "news", "system"])
        // Dropped on a later tile it lands after it; on an earlier one, before.
        XCTAssertEqual(
            HomeBoard.moved(shown, id: "weather", onto: "markets"), ["calendar", "markets", "weather", "news", "system"])
        XCTAssertEqual(
            HomeBoard.moved(shown, id: "system", onto: "weather"), ["system", "weather", "calendar", "markets", "news"])
        XCTAssertEqual(HomeBoard.moved(shown, id: "news", onto: "news"), shown)
        XCTAssertEqual(HomeBoard.moved(shown, id: "gone", onto: "news"), shown)
        XCTAssertEqual(HomeBoard.moved(shown, id: "news", onto: "gone"), shown)

        let tiles = HomeBoard.tiles(widgets: [])
        XCTAssertEqual(HomeBoard.arranged(tiles, order: []).map(\.id), shown)
        // A saved order names a tile that is gone and misses two that exist:
        // the named ones lead, the rest keep the gateway's order.
        XCTAssertEqual(
            HomeBoard.arranged(tiles, order: ["news", "gone", "weather", "news"]).map(\.id),
            ["news", "weather", "calendar", "markets", "system"])
    }

    func testHelloCarriesTheTemplateCatalog() throws {
        let hello = ClientHello(client: "aegis-test", version: "1", capabilities: [Capability.surfaceV1], templates: SceneTemplate.catalog)
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(hello), encoding: .utf8))
        XCTAssertTrue(json.contains(#""templates":["#))
        XCTAssertTrue(json.contains(#""name":"incident""#))
        XCTAssertNotNil(SceneTemplate.named("sidebar"))
        XCTAssertNil(SceneTemplate.named("no-such-layout"))
        // Names and slots must be ids the gateway accepts.
        let id = try NSRegularExpression(pattern: "^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$")
        for template in SceneTemplate.catalog {
            for name in [template.name] + template.slots.map(\.name) {
                XCTAssertEqual(id.numberOfMatches(in: name, range: NSRange(name.startIndex..., in: name)), 1, name)
            }
        }
    }

    func testSlotIsReadFromANode() {
        let node = SceneNode(raw: ["type": .string("text"), "slot": .string("main")])
        XCTAssertEqual(node.slot, "main")
    }
}

final class KeyValueLayoutTests: XCTestCase {
    func testKeysTakeWhatTheyNeedAndTheValueTakesTheRest() {
        let widths = SceneLayoutMath.keyValueColumns(leading: [80], width: 600, spacing: 14)
        XCTAssertEqual(widths, [80, 506])
        // With a symbol column.
        XCTAssertEqual(SceneLayoutMath.keyValueColumns(leading: [80, 16], width: 600, spacing: 14), [80, 16, 476])
    }

    func testLongKeysLeaveTheValueRoomToWrap() {
        let widths = SceneLayoutMath.keyValueColumns(leading: [900], width: 414, spacing: 14)
        XCTAssertEqual(widths.count, 2)
        XCTAssertEqual(widths[0], 180, accuracy: 0.001) // 45% of the 400 left after the gap
        XCTAssertEqual(widths[1], 220, accuracy: 0.001)
        XCTAssertEqual(widths[0] + widths[1] + 14, 414, accuracy: 0.001)
        // Nothing negative on a width too small for the gaps.
        XCTAssertEqual(SceneLayoutMath.keyValueColumns(leading: [50, 10], width: 10, spacing: 14), [0, 0, 0])
    }
}

final class WeatherIconTests: XCTestCase {
    /// The gateway's list (surface.WeatherIcons). A name it accepts and
    /// this app cannot draw would show nothing.
    private static let gatewayNames = [
        "clear-day", "clear-night", "partly-cloudy-day", "partly-cloudy-night",
        "cloudy", "fog", "haze", "smoke",
        "drizzle", "rain", "heavy-rain", "showers-day", "showers-night",
        "thunderstorm", "snow", "sleet", "hail",
        "wind", "tornado", "hurricane",
        "hot", "cold", "sunrise", "sunset",
        "humidity", "umbrella", "rainbow", "moon",
    ]

    func testEveryGatewayNameHasASymbol() {
        for name in Self.gatewayNames {
            XCTAssertNotNil(WeatherIcon.symbol(name), name)
        }
        XCTAssertEqual(Set(WeatherIcon.symbols.keys), Set(Self.gatewayNames))
        XCTAssertNil(WeatherIcon.symbol("meteor-shower"))
        XCTAssertNil(WeatherIcon.symbol(nil))
    }

    func testSizesAndSpokenNames() {
        XCTAssertLessThan(WeatherIcon.points(size: "s"), WeatherIcon.points(size: nil))
        XCTAssertLessThan(WeatherIcon.points(size: "l"), WeatherIcon.points(size: "xl"))
        XCTAssertEqual(WeatherIcon.spoken("partly-cloudy-night"), "partly cloudy night")
    }
}

final class HTMLPageTests: XCTestCase {
    func testThePolicyComesBeforeTheMarkupAndAllowsNothingFromOutside() throws {
        let markup = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src *\"><script>alert(1)</script><p>Hello</p>"
        let page = HTMLPage.document(markup: markup, textScale: 1.5)
        let policy = HTMLPage.policy(scripts: false)
        let policyAt = try XCTUnwrap(page.range(of: policy))
        let markupAt = try XCTUnwrap(page.range(of: markup))
        XCTAssertLessThan(policyAt.lowerBound, markupAt.lowerBound)
        XCTAssertTrue(page.hasPrefix("<!doctype html>"))
        // The text size follows the app's setting, and the theme is there.
        XCTAssertTrue(page.contains("font:19.5px"))
        XCTAssertTrue(page.contains("--accent:#5BE1FF"))
        // The body contains its children's margins, so its measured height
        // is the content's; a self-sized page shows no scroll bar.
        XCTAssertTrue(page.contains("body{display:flow-root"))
        XCTAssertTrue(page.contains("html{overflow:hidden}"))
        XCTAssertFalse(HTMLPage.document(markup: markup, scrolls: true).contains("html{overflow:hidden}"))
    }

    func testNothingIsFetchedWithOrWithoutScripts() {
        for scripts in [false, true] {
            let policy = HTMLPage.policy(scripts: scripts)
            XCTAssertTrue(policy.contains("default-src 'none'"))
            XCTAssertTrue(policy.contains("img-src data: media:"))
            XCTAssertTrue(policy.contains("form-action 'none'"))
            XCTAssertTrue(policy.contains("base-uri 'none'"))
            // No network source of any kind, and nothing that lets a script
            // make a request.
            XCTAssertFalse(policy.contains("http"))
            XCTAssertFalse(policy.contains("*"))
            XCTAssertFalse(policy.contains("connect-src"))
            XCTAssertFalse(policy.contains("frame-src"))
            XCTAssertFalse(policy.contains("unsafe-eval"))
        }
        // Scripts only when asked for, and then inline only.
        XCTAssertFalse(HTMLPage.policy(scripts: false).contains("script-src"))
        XCTAssertTrue(HTMLPage.policy(scripts: true).contains("script-src 'unsafe-inline'"))
        XCTAssertTrue(HTMLPage.document(markup: "<p>x</p>", scripts: true).contains("script-src 'unsafe-inline'"))
        XCTAssertFalse(HTMLPage.document(markup: "<p>x</p>").contains("script-src"))
    }

    func testMediaAddresses() {
        XCTAssertEqual(HTMLPage.imageName(from: URL(string: "media:chart")), "chart")
        XCTAssertEqual(HTMLPage.imageName(from: URL(string: "media://restarts.v2")), "restarts.v2")
        XCTAssertEqual(HTMLPage.imageName(from: URL(string: "MEDIA:a_b-c?x=1")), "a_b-c")
        XCTAssertNil(HTMLPage.imageName(from: URL(string: "https://example.com/chart")))
        XCTAssertNil(HTMLPage.imageName(from: URL(string: "media:")))
        XCTAssertNil(HTMLPage.imageName(from: URL(string: "media:../secret")))
        XCTAssertNil(HTMLPage.imageName(from: URL(string: "media:a/b")))
        XCTAssertNil(HTMLPage.imageName(from: nil))

        let ids = HTMLPage.mediaIDs(images: [
            ["name": .string("chart"), "media": .string("d0000000000000000000000000000002"), "media_type": .string("image/png")],
            ["name": .string("unstored"), "path": .string("charts/a.png")],
            ["media": .string("d0000000000000000000000000000001")],
        ])
        XCTAssertEqual(ids, ["chart": "d0000000000000000000000000000002"])
    }

    func testMeasuredHeightIsBounded() {
        XCTAssertEqual(HTMLPage.clampedHeight(240), 240)
        XCTAssertEqual(HTMLPage.clampedHeight(0), HTMLPage.minHeight)
        XCTAssertEqual(HTMLPage.clampedHeight(1e9), HTMLPage.maxHeight)
        XCTAssertEqual(HTMLPage.clampedHeight(.nan), HTMLPage.minHeight)
    }
}

final class HomeBoardTests: XCTestCase {
    private func widget(_ id: String, slot: String? = "home", order: Int? = nil, hidden: Bool? = nil, title: String? = nil) -> SurfaceWidget {
        SurfaceWidget(id: id, title: title, slot: slot, order: order, hidden: hidden, root: .object(["type": .string("divider")]))
    }

    func testDefaultsAreTheBuiltInTilesInOrder() {
        let tiles = HomeBoard.tiles(widgets: [])
        XCTAssertEqual(tiles.map(\.id), ["weather", "calendar", "markets", "news", "system"])
        XCTAssertTrue(tiles.allSatisfy { $0.widget == nil && $0.builtIn })
    }

    func testClosedTilesStayAwayUntilTheAgentFillsThem() {
        let filled = [widget("weather", title: "Forecast"), widget("briefing")]
        // Just closed: gone whatever the gateway still holds.
        XCTAssertEqual(
            HomeBoard.tiles(widgets: filled, closing: ["briefing", "weather"]).map(\.id),
            ["calendar", "markets", "news", "system"])
        // A built-in closed on this device: away while empty, back once filled.
        XCTAssertEqual(
            HomeBoard.tiles(widgets: [], dismissedBuiltIns: ["weather", "news"]).map(\.id),
            ["calendar", "markets", "system"])
        XCTAssertEqual(
            HomeBoard.tiles(widgets: filled, dismissedBuiltIns: ["weather", "news"]).map(\.id),
            ["weather", "calendar", "markets", "system", "briefing"])
        // Closed by the user and kept by the gateway for its schedule: not
        // shown, built-in or not, until the gateway sends it without the flag.
        var kept = widget("briefing")
        kept.dismissed = true
        var keptBuiltIn = widget("weather")
        keptBuiltIn.dismissed = true
        XCTAssertEqual(
            HomeBoard.tiles(widgets: [kept, keptBuiltIn]).map(\.id),
            ["calendar", "markets", "news", "system"])
        let wire = try? JSONDecoder().decode(
            SurfaceWidget.self,
            from: Data(#"{"id":"briefing","slot":"home","dismissed":true,"root":{"type":"divider"}}"#.utf8))
        XCTAssertEqual(wire?.dismissed, true)
        // The system tile cannot be closed.
        let all = HomeBoard.tiles(widgets: [], closing: ["system"], dismissedBuiltIns: ["system"])
        XCTAssertTrue(all.contains { $0.id == "system" })
        XCTAssertFalse(HomeBoard.canDismiss(all.first { $0.id == "system" }!))
        XCTAssertTrue(HomeBoard.canDismiss(all.first { $0.id == "weather" }!))
    }

    func testCheckFrame() throws {
        let frame = try XCTUnwrap(String(
            data: JSONEncoder().encode(SurfaceCheckOut(widgetID: "todo", itemID: "milk", done: true)), encoding: .utf8))
        XCTAssertTrue(frame.contains("\"type\":\"surface_check\""))
        XCTAssertTrue(frame.contains("\"scope\":\"home\""))
        XCTAssertTrue(frame.contains("\"widget_id\":\"todo\""))
        XCTAssertTrue(frame.contains("\"item_id\":\"milk\""))
        XCTAssertTrue(frame.contains("\"done\":true"))
    }

    func testDismissFrame() throws {
        let frame = try XCTUnwrap(String(data: JSONEncoder().encode(SurfaceDismissOut(widgetID: "briefing")), encoding: .utf8))
        XCTAssertTrue(frame.contains("\"type\":\"surface_dismiss\""))
        XCTAssertTrue(frame.contains("\"scope\":\"home\""))
        XCTAssertTrue(frame.contains("\"widget_id\":\"briefing\""))
    }

    func testAgentFillsHidesAddsAndReorders() {
        let tiles = HomeBoard.tiles(widgets: [
            widget("weather", title: "Forecast"),
            widget("news", hidden: true),
            widget("deploys", order: 5, title: "Deploys"),
            widget("zeta"),
            widget("markets", order: 900),
            widget("on-call", slot: nil),
        ])
        XCTAssertEqual(tiles.map(\.id), ["deploys", "weather", "calendar", "system", "markets", "zeta"])
        XCTAssertEqual(tiles[1].title, "Forecast")
        XCTAssertNotNil(tiles[1].widget)
        XCTAssertFalse(tiles[0].builtIn)
        XCTAssertEqual(tiles.last?.title, "zeta")
    }

    func testPinnedLeavesOutHomeTiles() {
        let pinned = HomeBoard.pinned(widgets: [widget("weather"), widget("b", slot: nil), widget("a", slot: "dock")])
        XCTAssertEqual(pinned.map(\.id), ["a", "b"])
    }

    func testSavedHomeTilesMergeWithSessionOnes() {
        let merged = HomeBoard.merged(
            home: [widget("weather", slot: nil, title: "Saved")],
            session: [widget("weather", title: "Session"), widget("extra"), widget("docked", slot: "dock")])
        XCTAssertEqual(merged.map(\.id), ["weather", "extra"])
        XCTAssertEqual(merged[0].title, "Saved")
        XCTAssertEqual(merged[0].slot, "home")
    }

    func testTileAge() {
        let now = ISO8601DateFormatter().date(from: "2026-01-02T12:00:00Z")!
        XCTAssertEqual(HomeBoard.age(updatedAt: "2026-01-02T11:59:30Z", now: now), "now")
        XCTAssertEqual(HomeBoard.age(updatedAt: "2026-01-02T11:48:00Z", now: now), "12m")
        XCTAssertEqual(HomeBoard.age(updatedAt: "2026-01-02T09:00:00Z", now: now), "3h")
        XCTAssertEqual(HomeBoard.age(updatedAt: "2025-12-31T12:00:00Z", now: now), "2d")
        XCTAssertEqual(HomeBoard.age(updatedAt: "2026-01-02T11:48:00.250Z", now: now), "11m") // fractional seconds parse; ages round down
        XCTAssertEqual(HomeBoard.age(updatedAt: "2026-01-02T13:00:00Z", now: now), "now") // clock skew
        XCTAssertNil(HomeBoard.age(updatedAt: nil, now: now))
        XCTAssertNil(HomeBoard.age(updatedAt: "yesterday", now: now))
    }

    func testHomeScopeOpAndSyncOnTheWire() throws {
        let op = try JSONDecoder().decode(SurfaceOp.self, from: Data(#"{"type":"surface_op","session_key":"","scope":"home","op":"widget.put","rev":4,"widget":{"id":"weather","slot":"home","updated_at":"2026-01-02T11:48:00Z","refresh":{"every":"30m","instructions":"x"},"root":{"type":"divider"}}}"#.utf8))
        XCTAssertEqual(op.scope, "home")
        XCTAssertEqual(op.widget?.refresh?.every, "30m")
        XCTAssertEqual(op.widget?.updatedAt, "2026-01-02T11:48:00Z")
        let sync = try XCTUnwrap(String(data: JSONEncoder().encode(SurfaceSyncOut(sessionKey: nil, scope: "home")), encoding: .utf8))
        XCTAssertTrue(sync.contains(#""scope":"home""#))
        // A widget survives a round trip through the on-device cache.
        let cached = try JSONDecoder().decode([SurfaceWidget].self, from: JSONEncoder().encode([try XCTUnwrap(op.widget)]))
        XCTAssertEqual(cached.first, op.widget)
    }

    func testWidgetDecodesOrderAndHidden() throws {
        let op = try JSONDecoder().decode(SurfaceOp.self, from: Data(#"{"op":"widget.put","rev":1,"widget":{"id":"news","slot":"home","order":3,"hidden":true,"root":{"type":"spacer","size":0}}}"#.utf8))
        XCTAssertEqual(op.widget?.order, 3)
        XCTAssertEqual(op.widget?.hidden, true)
    }
}

final class TextScaleTests: XCTestCase {
    func testStepsUpAndDownAndStopsAtTheEnds() {
        XCTAssertEqual(TextScale.larger(than: 1.0), 1.15)
        XCTAssertEqual(TextScale.smaller(than: 1.0), 0.85)
        XCTAssertEqual(TextScale.larger(than: 1.75), 1.75)
        XCTAssertEqual(TextScale.smaller(than: 0.85), 0.85)
        // Stepping up then down returns to where it started.
        XCTAssertEqual(TextScale.smaller(than: TextScale.larger(than: 1.3)), 1.3)
    }

    func testOddStoredValuesLandOnAStep() {
        XCTAssertEqual(TextScale.nearest(1.2), 1.15)
        XCTAssertEqual(TextScale.nearest(9), 1.75)
        XCTAssertEqual(TextScale.nearest(0), 0.85)
        XCTAssertEqual(TextScale.nearest(.nan), 1.0)
        XCTAssertTrue(TextScale.steps.contains(TextScale.standard))
    }
}

final class WakeWordTests: XCTestCase {
    func testDefaultPhraseComesFromTheAssistantName() {
        XCTAssertEqual(WakeWord.phrases(custom: "", assistantName: "Nova"), ["Hey Nova"])
        XCTAssertEqual(WakeWord.phrases(custom: "  ", assistantName: " Nova "), ["Hey Nova"])
        XCTAssertEqual(WakeWord.phrases(custom: "Computer, Hey Nova ,,", assistantName: "Nova"), ["Computer", "Hey Nova"])
        XCTAssertEqual(WakeWord.phrases(custom: "", assistantName: ""), [])
        XCTAssertEqual(WakeWord.display(custom: "", assistantName: "Nova"), "Hey Nova")
    }

    func testFindsThePhraseAndReturnsWhatFollows() {
        let phrases = ["Hey Nova"]
        XCTAssertEqual(WakeWord.command(in: "Hey Nova, what's on the calendar today?", phrases: phrases), "what's on the calendar today")
        XCTAssertEqual(WakeWord.command(in: "so anyway hey nova turn it up", phrases: phrases), "turn it up")
        XCTAssertEqual(WakeWord.command(in: "Hey Nova", phrases: phrases), "")
        XCTAssertNil(WakeWord.command(in: "what a nova that was", phrases: phrases))
        XCTAssertNil(WakeWord.command(in: "", phrases: phrases))
        XCTAssertNil(WakeWord.command(in: "hey nova", phrases: []))
    }

    func testForgivesTheWaysARecognizerSpellsIt() {
        let phrases = ["Hey Nova"]
        XCTAssertEqual(WakeWord.command(in: "Hay Nova status", phrases: phrases), "status")
        XCTAssertEqual(WakeWord.command(in: "hi nova status", phrases: phrases), "status")
        XCTAssertEqual(WakeWord.command(in: "hey novo status", phrases: phrases), "status") // one letter off
        XCTAssertNil(WakeWord.command(in: "hey november status", phrases: phrases))
        // A short name gets no slack: "hey max" must not answer to "hey mac".
        XCTAssertNil(WakeWord.command(in: "hey mac status", phrases: ["Hey Max"]))
        // Only the greeting is interchangeable, not any first word.
        XCTAssertNil(WakeWord.command(in: "hi status", phrases: ["Computer status"]))
    }

    func testLastOccurrenceWinsAndAlternatesWork() {
        XCTAssertEqual(WakeWord.command(in: "hey nova never mind hey nova what time is it", phrases: ["Hey Nova"]), "what time is it")
        XCTAssertEqual(WakeWord.command(in: "computer lights on", phrases: ["Hey Nova", "Computer"]), "lights on")
    }

    func testEditDistance() {
        XCTAssertEqual(WakeWord.editDistance("nova", "nova"), 0)
        XCTAssertEqual(WakeWord.editDistance("nova", "novo"), 1)
        XCTAssertEqual(WakeWord.editDistance("nova", "nov"), 1)
        XCTAssertEqual(WakeWord.editDistance("", "abc"), 3)
    }
}

final class SpeechFailureTests: XCTestCase {
    func testKnownCodesSayWhatToDo() {
        XCTAssertTrue(SpeechFailure.describe(domain: "kLSRErrorDomain", code: 201, message: "x").contains("Dictation"))
        XCTAssertTrue(SpeechFailure.describe(domain: "kLSRErrorDomain", code: 102, message: "x").contains("speech model"))
        XCTAssertTrue(SpeechFailure.describe(domain: "kAFAssistantErrorDomain", code: 1110, message: "x").contains("no speech"))
    }

    func testEveryMessageCarriesTheRawCode() {
        XCTAssertTrue(SpeechFailure.describe(domain: "kLSRErrorDomain", code: 201, message: "x").contains("(kLSRErrorDomain 201)"))
        let unknown = SpeechFailure.describe(domain: "SomeDomain", code: 7, message: " went wrong ")
        XCTAssertEqual(unknown, "Speech recognition failed: went wrong (SomeDomain 7)")
        XCTAssertTrue(SpeechFailure.describe(NSError(domain: "D", code: 3)).contains("(D 3)"))
    }

    func testStoppingASessionIsNotAFailure() {
        XCTAssertTrue(SpeechFailure.isCancellation(domain: "kAFAssistantErrorDomain", code: 216))
        XCTAssertTrue(SpeechFailure.isCancellation(domain: "kLSRErrorDomain", code: 301))
        XCTAssertFalse(SpeechFailure.isCancellation(domain: "kLSRErrorDomain", code: 201))
    }
}

final class CertificateFingerprintTests: XCTestCase {
    private let hex = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    private let shown = "SHA256:ba:78:16:bf:8f:01:cf:ea:41:41:40:de:5d:ae:22:23:b0:03:61:a3:96:17:7a:9c:b4:10:ff:61:f2:00:15:ad"

    func testAcceptsEveryWayAFingerprintGetsPasted() {
        XCTAssertEqual(CertificateFingerprint.normalize(shown), hex)
        XCTAssertEqual(CertificateFingerprint.normalize("  " + shown.uppercased() + "\n"), hex)
        XCTAssertEqual(CertificateFingerprint.normalize(hex), hex)
        XCTAssertEqual(CertificateFingerprint.normalize(shown.replacingOccurrences(of: ":", with: " ")), hex)
    }

    func testRejectsWhatIsNotASHA256Fingerprint() {
        XCTAssertNil(CertificateFingerprint.normalize(""))
        XCTAssertNil(CertificateFingerprint.normalize("SHA256:ba:78"))
        XCTAssertNil(CertificateFingerprint.normalize(hex + "00"))
        XCTAssertNil(CertificateFingerprint.normalize("https://example.com/" + hex))
    }

    func testDisplayMatchesWhatConduitPrints() {
        // Same value and format as Conduit's tlscert.Fingerprint test.
        XCTAssertEqual(CertificateFingerprint.display(hex), shown)
        XCTAssertTrue(CertificateFingerprint.matches(shown, hex: hex))
        XCTAssertFalse(CertificateFingerprint.matches(shown, hex: String(hex.reversed())))
    }
}

final class TraceTests: XCTestCase {
    func testMirroredTurnIsLoggedOnceAcrossCatchUps() {
        var log: [TraceEntry] = []
        Trace.mirroredRequest(&log, requestID: "r1", by: "Phone", text: "what is the load?")
        Trace.record(&log, tool: "Bash", event: "start", requestID: "r1", args: "uptime", result: nil, error: nil, duration: nil)
        Trace.record(&log, tool: "Read", event: "start", requestID: "r2", args: "a", result: nil, error: nil, duration: nil)
        XCTAssertEqual(log.first?.title, "Request on Phone")
        XCTAssertEqual(log.first?.kind, .request)

        // A reconnect: the turn comes again from its start.
        Trace.restart(&log, requestID: "r1")
        Trace.mirroredRequest(&log, requestID: "r1", by: "Phone", text: "what is the load?")
        Trace.record(&log, tool: "Bash", event: "start", requestID: "r1", args: "uptime", result: nil, error: nil, duration: nil)
        XCTAssertEqual(log.filter { $0.requestID == "r1" && $0.kind == .request }.count, 1)
        XCTAssertEqual(log.filter { $0.requestID == "r1" && $0.kind == .tool }.count, 1)
        // Another turn's entries are untouched.
        XCTAssertEqual(log.filter { $0.requestID == "r2" }.count, 1)

        var unnamed: [TraceEntry] = []
        Trace.mirroredRequest(&unnamed, requestID: "r3", by: nil, text: "hi")
        XCTAssertEqual(unnamed.first?.title, "Request on another device")
    }

    func testToolCallIsStartedThenCompleted() {
        var log: [TraceEntry] = []
        Trace.record(&log, tool: "Bash", event: "start", requestID: "r1", args: #"{"command":"ls"}"#, result: nil, error: nil, duration: nil)
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(log[0].status, .running)
        Trace.record(&log, tool: "Bash", event: "complete", requestID: "r1", args: nil, result: "a.txt", error: nil, duration: 340_000_000)
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(log[0].status, .done)
        XCTAssertEqual(log[0].output, "a.txt")
        XCTAssertEqual(log[0].detail, #"{"command":"ls"}"#)
        XCTAssertEqual(log[0].duration, 340_000_000)
    }

    func testTwoCallsOfTheSameToolAndAFailure() {
        var log: [TraceEntry] = []
        Trace.record(&log, tool: "Read", event: "start", requestID: "r1", args: "a", result: nil, error: nil, duration: nil)
        Trace.record(&log, tool: "Read", event: "start", requestID: "r1", args: "b", result: nil, error: nil, duration: nil)
        Trace.record(&log, tool: "Read", event: "error", requestID: "r1", args: nil, result: nil, error: "no such file", duration: nil)
        XCTAssertEqual(log.map(\.status), [.running, .failed])
        XCTAssertEqual(log[1].output, "no such file")
        // A completion for another turn does not close this turn's call.
        Trace.record(&log, tool: "Read", event: "complete", requestID: "r2", args: "c", result: "ok", error: nil, duration: nil)
        XCTAssertEqual(log.count, 3)
        XCTAssertEqual(log[0].status, .running)
        Trace.settle(&log, requestID: "r1")
        XCTAssertEqual(log[0].status, .failed)
    }

    func testOtherEventsBecomeNotesAndTheLogIsBounded() {
        var log: [TraceEntry] = []
        Trace.record(&log, tool: "", event: "thinking", requestID: "r1", args: nil, result: "weighing options", error: nil, duration: nil)
        XCTAssertEqual(log[0].kind, .note)
        XCTAssertEqual(log[0].detail, "weighing options")
        for index in 0..<(Trace.capacity + 20) {
            Trace.append(&log, TraceEntry(kind: .note, requestID: "r", title: "n\(index)"))
        }
        XCTAssertEqual(log.count, Trace.capacity)
        XCTAssertEqual(log.last?.title, "n\(Trace.capacity + 19)")

        var big: [TraceEntry] = []
        Trace.record(&big, tool: "Read", event: "complete", requestID: "r", args: nil, result: String(repeating: "x", count: Trace.fieldLimit + 50), error: nil, duration: nil)
        XCTAssertTrue(big[0].output.hasSuffix("(50 more characters not kept)"))
    }

    func testFormatting() {
        XCTAssertEqual(Trace.pretty(#"{"b":1,"a":"x/y"}"#), "{\n  \"a\" : \"x/y\",\n  \"b\" : 1\n}")
        XCTAssertEqual(Trace.pretty("map[action:set]"), "map[action:set]")
        XCTAssertEqual(Trace.pretty(""), "")
        XCTAssertEqual(Trace.duration(340_000_000), "340 ms")
        XCTAssertEqual(Trace.duration(1_250_000_000), "1.2 s")
        XCTAssertEqual(Trace.duration(125_000_000_000), "2 min 5 s")
        XCTAssertNil(Trace.duration(nil))
        XCTAssertEqual(Trace.count(12340), "12,340")
        XCTAssertEqual(Trace.count(999), "999")
        XCTAssertEqual(Trace.count(1_000_000), "1,000,000")
    }

    func testShownDetailFollowsTheDetailAndTheKind() {
        var log: [TraceEntry] = []
        Trace.record(&log, tool: "Bash", event: "start", requestID: "r1", args: nil, result: nil, error: nil, duration: nil)
        XCTAssertEqual(log[0].shownDetail, "")
        // The arguments only came with the completion.
        Trace.record(&log, tool: "Bash", event: "complete", requestID: "r1", args: #"{"b":1,"a":2}"#, result: "ok", error: nil, duration: nil)
        XCTAssertEqual(log[0].detail, #"{"b":1,"a":2}"#)
        XCTAssertEqual(log[0].shownDetail, "{\n  \"a\" : 2,\n  \"b\" : 1\n}")
        XCTAssertEqual(TraceEntry(kind: .tool, requestID: "r", title: "t", detail: "map[a:1]").shownDetail, "map[a:1]")

        // Only a tool's arguments are re-indented: a request that happens
        // to be JSON is shown as it was typed.
        var entry = TraceEntry(kind: .request, requestID: "r", title: "Request", detail: #"{"a":1}"#)
        XCTAssertEqual(entry.shownDetail, #"{"a":1}"#)
        entry.kind = .tool
        XCTAssertEqual(entry.shownDetail, "{\n  \"a\" : 1\n}")
        entry.detail = "[1]"
        XCTAssertEqual(entry.shownDetail, "[\n  1\n]")
    }

    func testTheFieldLimitCountsCharactersNotBytes() {
        // Twice the limit in bytes, exactly the limit in characters: kept whole.
        let wide = String(repeating: "é", count: Trace.fieldLimit)
        var log: [TraceEntry] = []
        Trace.record(&log, tool: "Read", event: "complete", requestID: "r", args: nil, result: wide, error: nil, duration: nil)
        XCTAssertEqual(log[0].output, wide)
        Trace.record(&log, tool: "Read", event: "complete", requestID: "r", args: nil, result: wide + "éé", error: nil, duration: nil)
        XCTAssertEqual(log[1].output, wide + "\n… (2 more characters not kept)")
        let short = String(repeating: "x", count: Trace.fieldLimit)
        Trace.record(&log, tool: "Read", event: "complete", requestID: "r", args: nil, result: short, error: nil, duration: nil)
        XCTAssertEqual(log[2].output, short)
    }

    func testSummaryLeavesOutWhatWasNotReported() {
        XCTAssertEqual(
            Trace.summary(model: "model-x", promptTokens: 12000, completionTokens: 340, totalTokens: 12340, contextTokens: 52_000, contextWindow: 200_000, requestCost: 0.0412, sessionCost: 1.5),
            "model-x · 12,000 in, 340 out · 26% of context · $0.0412 · session $1.50")
        // No occupancy reported: no share is claimed.
        XCTAssertEqual(
            Trace.summary(model: "model-x", promptTokens: 12, completionTokens: 340, totalTokens: 352, contextWindow: 200_000, requestCost: nil, sessionCost: nil),
            "model-x · 12 in, 340 out")
        XCTAssertEqual(Trace.summary(model: nil, promptTokens: nil, completionTokens: nil, totalTokens: 900, contextWindow: nil, requestCost: nil, sessionCost: nil), "900 tokens")
        XCTAssertEqual(Trace.summary(model: nil, promptTokens: nil, completionTokens: nil, totalTokens: nil, contextWindow: nil, requestCost: nil, sessionCost: nil), "")
    }

    func testDecodesTheDetailOnToolEventsAndStreamEnd() throws {
        let event = try WireCodec.decode(Data(#"{"type":"tool_event","session_key":"s","request_id":"r","tool_name":"Bash","event_type":"complete","args":"{\"command\":\"ls\"}","result":"a.txt","duration":340000000}"#.utf8))
        guard case .toolEvent(let tool) = event else { return XCTFail("not a tool_event") }
        XCTAssertEqual(tool.args, #"{"command":"ls"}"#)
        XCTAssertEqual(tool.result, "a.txt")
        let end = try WireCodec.decode(Data(#"{"type":"stream_end","session_key":"s","request_id":"r","content":"","prompt_tokens":10,"completion_tokens":5,"request_cost":0.01}"#.utf8))
        guard case .streamEnd(let payload) = end else { return XCTFail("not a stream_end") }
        XCTAssertEqual(payload.promptTokens, 10)
        XCTAssertEqual(payload.requestCost, 0.01)
    }
}

final class MarkdownTests: XCTestCase {
    func testHeadingsParagraphsAndRules() {
        let blocks = Markdown.blocks("# Title\n\nFirst line\nsecond line.\n\n## Sub ##\n---\nLast")
        XCTAssertEqual(blocks, [
            .heading(level: 1, text: "Title"),
            .paragraph("First line second line."),
            .heading(level: 2, text: "Sub"),
            .rule,
            .paragraph("Last"),
        ])
        // Not headings: no space after the hashes, or too many.
        XCTAssertEqual(Markdown.blocks("#tag"), [.paragraph("#tag")])
        XCTAssertEqual(Markdown.blocks("####### seven"), [.paragraph("####### seven")])
    }

    func testListsNestAndContinue() {
        let blocks = Markdown.blocks("- one\n  - nested\n- two\n  continues here\n\n1. first\n2) second")
        XCTAssertEqual(blocks, [
            .list([
                MarkdownListItem(level: 0, marker: "•", text: "one"),
                MarkdownListItem(level: 1, marker: "•", text: "nested"),
                MarkdownListItem(level: 0, marker: "•", text: "two continues here"),
            ]),
            .list([
                MarkdownListItem(level: 0, marker: "1.", text: "first"),
                MarkdownListItem(level: 0, marker: "2.", text: "second"),
            ]),
        ])
        // Emphasis at the start of a line is not a bullet.
        XCTAssertEqual(Markdown.blocks("*emphasis* here"), [.paragraph("*emphasis* here")])
        XCTAssertEqual(Markdown.blocks("2026 was long"), [.paragraph("2026 was long")])
    }

    func testCodeFencesKeepTheirTextVerbatim() {
        let blocks = Markdown.blocks("Run:\n```bash\n# not a heading\n- not a list\n\n  indented\n```\nDone")
        XCTAssertEqual(blocks, [
            .paragraph("Run:"),
            .code(language: "bash", text: "# not a heading\n- not a list\n\n  indented"),
            .paragraph("Done"),
        ])
        // An unterminated fence takes the rest instead of losing it.
        XCTAssertEqual(Markdown.blocks("```\nleft open"), [.code(language: nil, text: "left open")])
    }

    func testQuotesAndTables() {
        let blocks = Markdown.blocks("> quoted\n> twice\n\n| Name | Value |\n|---|:---:|\n| a | 1 |\n| b |\n\nafter")
        XCTAssertEqual(blocks, [
            .quote("quoted\ntwice"),
            .table(header: ["Name", "Value"], rows: [["a", "1"], ["b", ""]]),
            .paragraph("after"),
        ])
        // A pipe in prose without a separator row is just text.
        XCTAssertEqual(Markdown.blocks("a | b"), [.paragraph("a | b")])
    }

    func testHardBreaksAndNothingIsDropped() {
        XCTAssertEqual(Markdown.blocks("one  \ntwo\\\nthree"), [.paragraph("one\ntwo\nthree")])
        XCTAssertEqual(Markdown.blocks(""), [])
        XCTAssertEqual(Markdown.blocks("\n\n"), [])
        XCTAssertEqual(Markdown.blocks("plain text"), [.paragraph("plain text")])
    }
}

final class SessionTests: XCTestCase {
    func testSessionInfoDecodesAndFeedsTheStatus() throws {
        let json = """
        {"type":"session_info","id":"si_1","timestamp":"2026-01-01T00:00:00Z","session_key":"s1",
         "model":"claude-sonnet-4-6","provider":"anthropic","context_window":200000,"context_tokens":42100,
         "models":[{"alias":"default","model":"claude-haiku-4-5-20251001","provider":"anthropic"},
                   {"alias":"sonnet","model":"claude-sonnet-4-6","provider":"anthropic","current":true},
                   {"alias":"local","model":"llama3","provider":"lab","unavailable":true}],
         "commands":[{"name":"/model","args":"[alias]","description":"Show or switch the model"},
                     {"name":"/reset","description":"Clear the conversation","confirm":true}]}
        """
        guard case .sessionInfo(let info) = try WireCodec.decode(Data(json.utf8)) else {
            return XCTFail("session_info did not decode")
        }
        var status = SessionStatus()
        status.apply(info)
        XCTAssertEqual(status.modelLabel, "sonnet")
        XCTAssertEqual(status.contextLabel, "42k / 200k")
        XCTAssertEqual(status.contextFraction ?? 0, 0.2105, accuracy: 0.001)
        XCTAssertEqual(status.contextPressure, 0)
        XCTAssertEqual(status.commands.count, 2)
        XCTAssertTrue(status.commands[0].takesArguments)
        XCTAssertEqual(status.commands[1].confirm, true)

        // A finished turn on another model moves the marker and the meter.
        status.apply(turnModel: "claude-haiku-4-5-20251001", contextTokens: 185_000, contextWindow: 200_000)
        XCTAssertEqual(status.modelLabel, "default")
        XCTAssertEqual(status.contextPressure, 2)
        // A turn that reports nothing changes nothing.
        status.apply(turnModel: nil, contextTokens: nil, contextWindow: nil)
        XCTAssertEqual(status.contextTokens, 185_000)

        status.contextCleared()
        XCTAssertEqual(status.contextLabel, "0 / 200k")
    }

    func testStreamEndCarriesContextOccupancySeparatelyFromPromptTokens() throws {
        // Prompt caching: 12 uncached input tokens, 41k in the window.
        let json = #"{"type":"stream_end","session_key":"s","request_id":"r","content":"ok","prompt_tokens":12,"context_tokens":41250,"context_window":200000}"#
        guard case .streamEnd(let end) = try WireCodec.decode(Data(json.utf8)) else { return XCTFail("decode") }
        XCTAssertEqual(end.promptTokens, 12)
        XCTAssertEqual(end.contextTokens, 41250)
        var status = SessionStatus(contextTokens: 30_000, contextWindow: 200_000)
        status.apply(turnModel: end.model, contextTokens: end.contextTokens, contextWindow: end.contextWindow)
        XCTAssertEqual(status.contextLabel, "41k / 200k")

        // An older gateway sends no occupancy: the meter keeps its value
        // instead of dropping to the uncached count.
        let old = #"{"type":"stream_end","session_key":"s","request_id":"r","content":"ok","prompt_tokens":12}"#
        guard case .streamEnd(let before) = try WireCodec.decode(Data(old.utf8)) else { return XCTFail("decode") }
        status.apply(turnModel: before.model, contextTokens: before.contextTokens, contextWindow: before.contextWindow)
        XCTAssertEqual(status.contextTokens, 41250)
    }

    func testModelLabelsAndTokenCounts() {
        XCTAssertEqual(SessionStatus(model: "claude-sonnet-4-20250514").modelLabel, "claude-sonnet-4")
        XCTAssertEqual(SessionStatus(model: "lab/llama3").modelLabel, "llama3")
        XCTAssertEqual(SessionStatus().modelLabel, "model")
        // Two aliases for one model: the specific one wins over "default".
        let status = SessionStatus(model: "m1", models: [
            SessionModel(alias: "default", model: "m1"), SessionModel(alias: "fast", model: "m1"),
        ])
        XCTAssertEqual(status.modelLabel, "fast")

        XCTAssertEqual(SessionStatus.tokens(950), "950")
        XCTAssertEqual(SessionStatus.tokens(1200), "1.2k")
        XCTAssertEqual(SessionStatus.tokens(8000), "8k")
        XCTAssertEqual(SessionStatus.tokens(42_100), "42k")
        XCTAssertEqual(SessionStatus.tokens(200_000), "200k")
        XCTAssertEqual(SessionStatus.tokens(1_500_000), "1.5M")
        XCTAssertEqual(SessionStatus().contextLabel, "")
        XCTAssertNil(SessionStatus(contextTokens: 5).contextFraction)
    }

    func testSlashCommandRecognitionAndMenu() {
        XCTAssertTrue(SlashCommands.isCommand("/model sonnet"))
        XCTAssertEqual(SlashCommands.commandName(in: "  /Reset "), "/reset")
        // Paths and lone slashes are messages, not commands.
        XCTAssertFalse(SlashCommands.isCommand("/etc/hosts is missing"))
        XCTAssertFalse(SlashCommands.isCommand("/"))
        XCTAssertFalse(SlashCommands.isCommand("what does /model do"))

        let all = SlashCommands.fallback
        XCTAssertEqual(SlashCommands.matches(draft: "/", in: all).count, all.count)
        XCTAssertEqual(SlashCommands.matches(draft: "/co", in: all).map(\.name), ["/context", "/compact", "/cost"])
        XCTAssertEqual(SlashCommands.matches(draft: "/set", in: all).map(\.name), ["/reset"])
        // Once an argument is being typed, or it is not a command at all,
        // there is no menu.
        XCTAssertTrue(SlashCommands.matches(draft: "/model so", in: all).isEmpty)
        XCTAssertTrue(SlashCommands.matches(draft: "hello", in: all).isEmpty)
    }

    func testSpokenStop() {
        XCTAssertTrue(SlashCommands.isSpokenStop("Stop."))
        XCTAssertTrue(SlashCommands.isSpokenStop("never mind"))
        XCTAssertTrue(SlashCommands.isSpokenStop("Cancel that!"))
        XCTAssertFalse(SlashCommands.isSpokenStop("stop the worker deployment"))
        XCTAssertFalse(SlashCommands.isSpokenStop(""))
    }

    func testCommandResponseCarriesTheModel() throws {
        let json = #"{"type":"command_response","session_key":"s","command":"/model","response":"Switched","model":"m2"}"#
        guard case .commandResponse(let response) = try WireCodec.decode(Data(json.utf8)) else { return XCTFail("decode") }
        XCTAssertEqual(response.model, "m2")
    }
}

final class HomeLayoutTests: XCTestCase {
    private func widget(_ id: String, span: Int?) -> SurfaceWidget {
        SurfaceWidget(id: id, slot: "home", span: span, root: .object(["type": .string("divider")]))
    }

    func testTileSpanComesFromTheWidgetAndIsClamped() throws {
        let tiles = HomeBoard.tiles(widgets: [widget("markets", span: 2), widget("calendar", span: 9), widget("weather", span: 0)])
        let spans = Dictionary(uniqueKeysWithValues: tiles.map { ($0.id, $0.span) })
        XCTAssertEqual(spans["markets"], 2)
        XCTAssertEqual(spans["calendar"], HomeBoard.maxSpan)
        XCTAssertEqual(spans["weather"], 1)
        XCTAssertEqual(spans["news"], 1) // a built-in tile nobody touched

        let decoded = try JSONDecoder().decode(
            SurfaceWidget.self, from: Data(#"{"id":"m","slot":"home","span":3,"root":{"type":"divider"}}"#.utf8))
        XCTAssertEqual(decoded.span, 3)
    }

    func testBoardLayoutWrapsAndFillsEveryRow() {
        // 1400 wide: four 320-point columns fit.
        let cells = HomeBoard.layout(spans: [1, 2, 2, 1, 1], width: 1400)
        let unit = (1400.0 - 14 * 3) / 4
        XCTAssertEqual(cells.map(\.row), [0, 0, 1, 1, 1])
        // Row 0 holds three of four columns: its tiles widen to the edge,
        // two to one like their spans.
        XCTAssertEqual(cells[0].width, (1400.0 - 14) / 3, accuracy: 0.01)
        XCTAssertEqual(cells[1].width, (1400.0 - 14) * 2 / 3, accuracy: 0.01)
        XCTAssertEqual(cells[1].x + cells[1].width, 1400, accuracy: 0.01)
        // Row 1 is full: plain column widths.
        XCTAssertEqual(cells[2].width, unit * 2 + 14, accuracy: 0.01)
        XCTAssertEqual(cells[3].width, unit, accuracy: 0.01)
        XCTAssertEqual(cells[4].x + cells[4].width, 1400, accuracy: 0.01)
        // A tile alone on the last row takes the whole width.
        XCTAssertEqual(HomeBoard.layout(spans: [2, 2, 1], width: 1400).last?.width ?? 0, 1400, accuracy: 0.01)

        // A phone: one column, and a wide tile is simply full width.
        let narrow = HomeBoard.layout(spans: [1, 3], width: 380)
        XCTAssertEqual(narrow.map(\.row), [0, 1])
        XCTAssertEqual(narrow[1].width, 380, accuracy: 0.01)

        // Larger text means wider tiles, so fewer columns.
        XCTAssertEqual(Set(HomeBoard.layout(spans: [1, 1, 1, 1], width: 1400, textScale: 1.5).map(\.row)), [0, 1])
        // Measuring passes hand in infinite widths.
        XCTAssertFalse(HomeBoard.layout(spans: [1, 2], width: .infinity).isEmpty)
    }
}

final class SpeechSegmentTests: XCTestCase {
    func testFirstPieceIsShortAndTheRestGather() {
        let text = "The worker is restarting. It ran out of memory after the deploy. Rolling back fixes it right away. "
            + "Raising the limit keeps the release but needs a restart of every pod in the set."
        let pieces = SpeechSegments.split(text, first: 40, target: 120, limit: 200)
        XCTAssertEqual(pieces.first, "The worker is restarting.")
        XCTAssertEqual(pieces.joined(separator: " "), text)
        XCTAssertTrue(pieces.allSatisfy { $0.count <= 200 })
        XCTAssertLessThan(pieces.count, 4)
    }

    func testNumbersAndInitialsDoNotEndASentence() {
        XCTAssertEqual(SpeechSegments.sentences(in: "Version 2.4.1 is out. Ask J. Rivera."), ["Version 2.4.1 is out.", "Ask J. Rivera."])
        XCTAssertEqual(SpeechSegments.sentences(in: "Done? Yes! \"Really.\" ok"), ["Done?", "Yes!", "\"Really.\"", "ok"])
    }

    func testLongSentencesAreCutAndNothingIsLost() {
        let long = Array(repeating: "alpha beta gamma, delta", count: 30).joined(separator: " ")
        let pieces = SpeechSegments.split(long, first: 50, target: 100, limit: 80)
        XCTAssertTrue(pieces.allSatisfy { $0.count <= 80 })
        XCTAssertEqual(pieces.joined(separator: " ").filter { !$0.isWhitespace }, long.filter { !$0.isWhitespace })
        // One unbroken token longer than the limit still terminates.
        XCTAssertEqual(SpeechSegments.split(String(repeating: "x", count: 250), limit: 100).map(\.count), [100, 100, 50])
        XCTAssertEqual(SpeechSegments.split(""), [])
        XCTAssertEqual(SpeechSegments.split("One."), ["One."])
    }
}

final class ImageTests: XCTestCase {
    func testSniffNamesTheSupportedTypes() {
        XCTAssertEqual(ImageKind.sniff(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0])), .png)
        XCTAssertEqual(ImageKind.sniff(Data([0xFF, 0xD8, 0xFF, 0xE0])), .jpeg)
        XCTAssertEqual(ImageKind.sniff(Data("GIF89a....".utf8)), .gif)
        XCTAssertEqual(ImageKind.sniff(Data("RIFF\u{10}\u{0}\u{0}\u{0}WEBPVP8 ".utf8)), .webp)
        XCTAssertEqual(ImageKind.sniff(Data([0x49, 0x49, 0x2A, 0x00, 8, 0, 0, 0])), .tiff)
        XCTAssertEqual(ImageKind.sniff(Data([0x4D, 0x4D, 0x00, 0x2A, 0, 0, 0, 8])), .tiff)
        XCTAssertEqual(ImageKind.sniff(Data(#"<svg xmlns="http://www.w3.org/2000/svg"/>"#.utf8)), .svg)
        XCTAssertEqual(ImageKind.sniff(Data("\u{FEFF}<?xml version=\"1.0\"?>\n<!-- c -->\n<!DOCTYPE svg>\n<SVG width='4'>".utf8)), .svg)

        for other in ["<html><svg></svg></html>", "<svgx>", "hello", "%PDF-1.7", "see <svg>", "<?xml version", ""] {
            XCTAssertNil(ImageKind.sniff(Data(other.utf8)), other)
        }
        XCTAssertNil(ImageKind.sniff(Data("RIFF\u{10}\u{0}\u{0}\u{0}WAVEfmt ".utf8)))
    }

    func testMediaTypesAndIDs() {
        XCTAssertEqual(ImageKind(mediaType: "image/svg+xml; charset=utf-8"), .svg)
        XCTAssertEqual(ImageKind(mediaType: "IMAGE/JPEG"), .jpeg)
        XCTAssertNil(ImageKind(mediaType: "text/html"))
        XCTAssertEqual(ImageKind.jpeg.fileExtension, "jpg")
        XCTAssertTrue(ImageKind.png.isRaster)
        XCTAssertFalse(ImageKind.svg.isRaster)
        XCTAssertFalse(ImageKind.gif.isRaster)

        XCTAssertTrue(MediaID.isValid("0123456789abcdef0123456789abcdef"))
        for bad in ["", "0123", "0123456789ABCDEF0123456789ABCDEF", "../../etc/passwd", "0123456789abcdef0123456789abcde/", "0123456789abcdef0123456789abcdefa"] {
            XCTAssertFalse(MediaID.isValid(bad), bad)
        }
    }

    func testSizing() {
        XCTAssertTrue(ImageSizing.fitted(width: 4000, height: 3000, maxDimension: 2048) == (2048, 1536))
        XCTAssertTrue(ImageSizing.fitted(width: 300, height: 4096, maxDimension: 2048) == (150, 2048))
        // Never enlarged, never zero.
        XCTAssertTrue(ImageSizing.fitted(width: 640, height: 480, maxDimension: 2048) == (640, 480))
        XCTAssertTrue(ImageSizing.fitted(width: 10000, height: 1, maxDimension: 100) == (100, 1))
        XCTAssertTrue(ImageSizing.fitted(width: 0, height: 10, maxDimension: 100) == (0, 0))

        XCTAssertEqual(ImageSizing.aspectRatio(width: 1600, height: 900), 16.0 / 9.0, accuracy: 0.001)
        XCTAssertEqual(ImageSizing.aspectRatio(width: nil, height: 900), 4.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(ImageSizing.aspectRatio(width: 10000, height: 1), 8, accuracy: 0.001)
        XCTAssertEqual(ImageSizing.aspectRatio(width: 1, height: 10000), 0.2, accuracy: 0.001)
    }

    func testChatMessageCarriesAttachmentsOnlyWhenThereAreSome() throws {
        let plain = try WireCodec.encode(ChatMessageOut(sessionKey: "s", requestID: "r", text: "hi"))
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("attachments"))
        let empty = try WireCodec.encode(ChatMessageOut(sessionKey: "s", requestID: "r", text: "hi", attachments: []))
        XCTAssertFalse(String(decoding: empty, as: UTF8.self).contains("attachments"))
        let with = try WireCodec.encode(ChatMessageOut(sessionKey: "s", requestID: "r", text: "", attachments: ["0123456789abcdef0123456789abcdef"]))
        let object = try JSONSerialization.jsonObject(with: with) as? [String: Any]
        XCTAssertEqual(object?["attachments"] as? [String], ["0123456789abcdef0123456789abcdef"])
        XCTAssertEqual(object?["type"] as? String, "chat_message")
    }
}

final class ThreadTests: XCTestCase {
    private let threads = [
        ThreadSummary(id: Threads.mainID, title: "Main", sessionKey: "s-main"),
        ThreadSummary(id: "t2", title: "Thread 2", sessionKey: "s-two"),
        ThreadSummary(id: "t3", title: "Thread 3", sessionKey: nil),
    ]

    func testFramesFindTheirThread() {
        let owners = ["req-9": "t3", "req-gone": "closed"]
        // By session.
        XCTAssertEqual(Threads.route(sessionKey: "s-two", requestID: nil, threads: threads, requestOwners: owners, active: "main"), "t2")
        // By the request it answers, even with a session nobody knows yet:
        // that is how a thread learns its session.
        XCTAssertEqual(Threads.route(sessionKey: "s-new", requestID: "req-9", threads: threads, requestOwners: owners, active: "main"), "t3")
        // The request wins over the session (a topic switch moves a thread).
        XCTAssertEqual(Threads.route(sessionKey: "s-main", requestID: "req-9", threads: threads, requestOwners: owners, active: "main"), "t3")
        // No session at all: the thread on screen.
        XCTAssertEqual(Threads.route(sessionKey: nil, requestID: nil, threads: threads, requestOwners: owners, active: "t2"), "t2")
        XCTAssertEqual(Threads.route(sessionKey: "", requestID: "", threads: threads, requestOwners: owners, active: "t2"), "t2")
        // A session nobody has, and a request from a thread since closed.
        XCTAssertNil(Threads.route(sessionKey: "s-other", requestID: nil, threads: threads, requestOwners: owners, active: "main"))
        XCTAssertNil(Threads.route(sessionKey: "s-other", requestID: "req-gone", threads: threads, requestOwners: owners, active: "main"))

        // Before the main thread has a session, an unknown one is its.
        let fresh = [ThreadSummary(id: Threads.mainID, title: "Main"), ThreadSummary(id: "t2", title: "Thread 2", sessionKey: "s-two")]
        XCTAssertEqual(Threads.route(sessionKey: "s-first", requestID: nil, threads: fresh, requestOwners: [:], active: "t2"), Threads.mainID)
        XCTAssertEqual(Threads.route(sessionKey: "s-two", requestID: nil, threads: fresh, requestOwners: [:], active: "main"), "t2")
    }

    /// The lookup a list of threads is routed by.
    func testTheSessionLookupAnswersAsTheListDoes() {
        let sessions = ThreadSessions(threads.map { ($0.id, $0.sessionKey) })
        XCTAssertEqual(sessions.ids, [Threads.mainID, "t2", "t3"])
        XCTAssertEqual(sessions.owners, ["s-main": Threads.mainID, "s-two": "t2"])
        XCTAssertFalse(sessions.mainAwaitsSession)
        XCTAssertEqual(Threads.route(sessionKey: "s-two", requestID: nil, sessions: sessions, requestOwners: [:], active: "main"), "t2")
        XCTAssertEqual(Threads.route(sessionKey: "s-new", requestID: "req-9", sessions: sessions, requestOwners: ["req-9": "t3"], active: "main"), "t3")
        XCTAssertNil(Threads.route(sessionKey: "s-other", requestID: "req-gone", sessions: sessions, requestOwners: ["req-gone": "closed"], active: "main"))

        // Two threads with one session: the first in the list has it.
        let twice: [(id: String, sessionKey: String?)] = [("t2", "s"), ("t3", "s")]
        let shared = ThreadSessions(twice)
        XCTAssertEqual(shared.owners, ["s": "t2"])
        // No main thread: an unknown session is nobody's.
        XCTAssertFalse(shared.mainAwaitsSession)
        XCTAssertNil(Threads.route(sessionKey: "s-first", requestID: nil, sessions: shared, requestOwners: [:], active: "t2"))
        let fresh: [(id: String, sessionKey: String?)] = [(Threads.mainID, nil)]
        XCTAssertTrue(ThreadSessions(fresh).mainAwaitsSession)
    }

    func testTitles() {
        XCTAssertEqual(Threads.nextTitle(existing: ["Main"]), "Thread 2")
        XCTAssertEqual(Threads.nextTitle(existing: ["Main", "Thread 2", "Thread 4"]), "Thread 3")
        XCTAssertTrue(Threads.isPlaceholder("Thread 7"))
        XCTAssertFalse(Threads.isPlaceholder("Thread safety review"))
        XCTAssertFalse(Threads.isPlaceholder("Main"))

        XCTAssertEqual(Threads.title(fromFirstMessage: "Survey the logs"), "Survey the logs")
        XCTAssertEqual(Threads.title(fromFirstMessage: "  Survey the alpha logs for the last day\nand report"), "Survey the alpha logs for\u{2026}")
        XCTAssertEqual(Threads.title(fromFirstMessage: "Supercalifragilisticexpialidocious and more"), "Supercalifragilisticexpial\u{2026}")
        XCTAssertNil(Threads.title(fromFirstMessage: "/model sonnet"))
        XCTAssertNil(Threads.title(fromFirstMessage: "  \n "))
    }

    func testNeighborsWrap() {
        let ids = ["main", "t2", "t3"]
        XCTAssertEqual(Threads.neighbor(of: "t3", in: ids, forward: true), "main")
        XCTAssertEqual(Threads.neighbor(of: "main", in: ids, forward: false), "t3")
        XCTAssertEqual(Threads.neighbor(of: "t2", in: ids, forward: true), "t3")
        XCTAssertNil(Threads.neighbor(of: "main", in: ["main"], forward: true))
        XCTAssertNil(Threads.neighbor(of: "gone", in: ids, forward: true))
    }

    func testSessionSwitchAndSubAgentsDecode() throws {
        let created = #"{"type":"session_switch","action":"created","session_key":"s-9","request_id":"t-abc"}"#
        guard case .sessionSwitch(let change) = try WireCodec.decode(Data(created.utf8)) else { return XCTFail("decode") }
        XCTAssertEqual(change.action, "created")
        XCTAssertEqual(change.sessionKey, "s-9")
        XCTAssertEqual(change.requestID, "t-abc")

        let switched = #"{"type":"session_switch","action":"switched","session_key":"s-9","history":[{"role":"user","content":"hi","timestamp":"2026-01-01T00:00:00Z"},{"role":"assistant","content":"hello","timestamp":"2026-01-01T00:00:01Z"}]}"#
        guard case .sessionSwitch(let back) = try WireCodec.decode(Data(switched.utf8)) else { return XCTFail("decode") }
        XCTAssertEqual(back.history?.map(\.role), ["user", "assistant"])

        let info = #"{"type":"session_info","session_key":"s-9","subagents":[{"session_key":"sub-1","label":"survey","task":"Survey the alpha logs","status":"running","started_at":"2026-01-01T00:00:00Z"},{"session_key":"sub-2","task":"Compare the error rates of both builds","status":"failed"}]}"#
        guard case .sessionInfo(let state) = try WireCodec.decode(Data(info.utf8)) else { return XCTFail("decode") }
        XCTAssertEqual(state.subagents?.count, 2)
        XCTAssertEqual(state.subagents?[0].name, "survey")
        XCTAssertTrue(state.subagents?[0].isRunning ?? false)
        XCTAssertEqual(state.subagents?[1].name, "Compare the error\u{2026}")
        // An older gateway sends no list at all, which is not "none".
        guard case .sessionInfo(let old) = try WireCodec.decode(Data(#"{"type":"session_info","session_key":"s-9"}"#.utf8)) else { return XCTFail("decode") }
        XCTAssertNil(old.subagents)

        let out = try WireCodec.encode(SessionSwitchOut(action: "create", requestID: "t-abc"))
        let object = try JSONSerialization.jsonObject(with: out) as? [String: Any]
        XCTAssertEqual(object?["type"] as? String, "session_switch")
        XCTAssertEqual(object?["action"] as? String, "create")
        XCTAssertNil(object?["session_key"])
    }

    func testFramesNameTheirSessionAndRequest() throws {
        let end = try WireCodec.decode(Data(#"{"type":"stream_end","session_key":"s","request_id":"r","content":"ok"}"#.utf8))
        XCTAssertEqual(end.sessionKey, "s")
        XCTAssertEqual(end.requestID, "r")
        // A home-screen op belongs to no session.
        let home = try WireCodec.decode(Data(#"{"type":"surface_op","scope":"home","op":"snapshot","rev":1,"widgets":[]}"#.utf8))
        XCTAssertNil(home.sessionKey)
        XCTAssertNil(try WireCodec.decode(Data(#"{"type":"health_check"}"#.utf8)).sessionKey)
    }
}

final class WebLinkTests: XCTestCase {
    func testOnlyFullWebAddressesOpen() {
        XCTAssertEqual(WebLink.url("https://news.example.com/story?id=1#top")?.absoluteString, "https://news.example.com/story?id=1#top")
        XCTAssertNotNil(WebLink.url("http://example.com"))
        XCTAssertNotNil(WebLink.url("  HTTPS://Example.com/a  "))
        for bad in [
            "", "example.com", "/story", "file:///etc/passwd", "javascript:alert(1)", "myapp://open",
            "ftp://example.com/x", "https://", "https://user:pw@example.com/", "https://example.com/a b",
            "https://example.com/\"x", "mailto:a@example.com", "data:text/html,hi",
        ] {
            XCTAssertNil(WebLink.url(bad), bad)
        }
        XCTAssertNil(WebLink.url(nil))
        XCTAssertNil(WebLink.url(String(repeating: "a", count: 2100)))
    }

    func testHostForDisplay() {
        XCTAssertEqual(WebLink.host("https://www.example.org/kernel"), "example.org")
        XCTAssertEqual(WebLink.host("https://news.example.com/x"), "news.example.com")
        XCTAssertNil(WebLink.host("nope"))
    }
}

final class CatchUpTests: XCTestCase {
    private func u(_ text: String) -> CatchUp.Line { CatchUp.Line(role: "user", text: text) }
    private func a(_ text: String) -> CatchUp.Line { CatchUp.Line(role: "assistant", text: text) }

    func testAReplyThatWasNeverSeenIsAdded() {
        let result = CatchUp.merge(
            local: [u("first"), a("one"), u("check the logs")],
            history: [u("first"), a("one"), u("check the logs"), a("The logs are clean.")])
        XCTAssertEqual(result.append, [a("The logs are clean.")])
        XCTAssertTrue(result.replace.isEmpty)
    }

    func testAReplyCutOffMidwayIsCompleted() {
        let result = CatchUp.merge(
            local: [u("check the logs"), a("The logs are")],
            history: [u("check the logs"), a("The logs are clean.")])
        XCTAssertEqual(result.replace, [1: "The logs are clean."])
        XCTAssertTrue(result.append.isEmpty)
    }

    func testNothingChangesWhenUpToDateOrStillRunning() {
        let both = [u("hello"), a("hi")]
        XCTAssertTrue(CatchUp.merge(local: both, history: both).isEmpty)
        // The turn is still running: no reply stored yet.
        XCTAssertTrue(CatchUp.merge(local: [u("hello"), a("hi"), u("go")], history: [u("hello"), a("hi"), u("go")]).isEmpty)
        // Whitespace differences are not differences.
        XCTAssertTrue(CatchUp.merge(local: [u("go "), a("done\n")], history: [u("go"), a("done")]).isEmpty)
    }

    func testMessagesFromAnotherDeviceAreAdded() {
        let result = CatchUp.merge(
            local: [u("one"), a("1")],
            history: [u("one"), a("1"), u("two"), a("2")])
        XCTAssertEqual(result.append, [u("two"), a("2")])
    }

    func testACommandOnScreenDoesNotBlockTheMerge() {
        // "/model opus" is on screen but is not stored as a message.
        let result = CatchUp.merge(
            local: [u("summarize"), a("Summary"), u("/model opus"), u("now the details")],
            history: [u("summarize"), a("Summary"), u("now the details"), a("Details.")])
        XCTAssertEqual(result.append, [a("Details.")])
    }

    func testTheSameQuestionAskedTwiceLinesUpOnTheLastOne() {
        let result = CatchUp.merge(
            local: [u("status?"), a("green"), u("status?")],
            history: [u("status?"), a("green"), u("status?"), a("still green")])
        XCTAssertEqual(result.append, [a("still green")])
    }

    func testNoCommonMessageMeansNoChange() {
        XCTAssertTrue(CatchUp.merge(local: [u("alpha")], history: [u("beta"), a("b")]).isEmpty)
        XCTAssertTrue(CatchUp.merge(local: [], history: [u("x")]).isEmpty)
        XCTAssertTrue(CatchUp.merge(local: [u("x")], history: []).isEmpty)
    }
}

final class PresenceTests: XCTestCase {
    private func input(_ change: (inout Presence.Input) -> Void) -> Presence.Input {
        var value = Presence.Input()
        value.online = true
        change(&value)
        return value
    }

    func testPhaseFollowsWhatTheAgentIsDoing() {
        XCTAssertEqual(Presence.phase(input { _ in }), .idle)
        XCTAssertEqual(Presence.phase(input { $0.busy = true }), .thinking)
        XCTAssertEqual(Presence.phase(input { $0.busy = true; $0.runningTools = ["Bash"] }), .working)
        XCTAssertEqual(Presence.phase(input { $0.busy = true; $0.replyStarted = true }), .writing)
        // A tool running wins over text that has started.
        XCTAssertEqual(Presence.phase(input { $0.busy = true; $0.replyStarted = true; $0.runningTools = ["K8s"] }), .working)
    }

    func testVoiceConnectionAndFaultsComeFirst() {
        XCTAssertEqual(Presence.phase(input { $0.busy = true; $0.listening = true }), .listening)
        XCTAssertEqual(Presence.phase(input { $0.busy = true; $0.speaking = true }), .speaking)
        XCTAssertEqual(Presence.phase(input { $0.online = false; $0.busy = true }), .offline)
        XCTAssertEqual(Presence.phase(input { $0.online = false; $0.connecting = true }), .connecting)
        XCTAssertEqual(Presence.phase(input { $0.busy = true; $0.recentFault = true }), .fault)
    }

    func testStatusLineAndSatellites() {
        XCTAssertEqual(Presence.status(input { _ in }), "Ready")
        XCTAssertEqual(Presence.status(input { $0.busy = true }), "Thinking")
        XCTAssertEqual(Presence.status(input { $0.busy = true; $0.runningTools = ["google_workspace"] }), "Using Google Workspace")
        XCTAssertEqual(Presence.status(input { $0.busy = true; $0.runningTools = ["Bash", "WebFetch"] }), "Using Web Fetch and 1 more")
        XCTAssertEqual(Presence.status(input { $0.runningSubAgents = 2 }), "2 sub-agents working")
        XCTAssertEqual(Presence.status(input { $0.busyElsewhere = 1 }), "1 other thread working")
        XCTAssertEqual(Presence.status(input { $0.busy = true; $0.runningSubAgents = 1 }), "Thinking, 1 sub-agent working")
        XCTAssertEqual(Presence.status(input { $0.online = false }), "Offline")

        XCTAssertEqual(Presence.satellites(input { $0.runningSubAgents = 2; $0.busyElsewhere = 1 }), 3)
        XCTAssertEqual(Presence.satellites(input { $0.online = false; $0.runningSubAgents = 2 }), 0)
        XCTAssertEqual(Presence.toolName("k8s"), "K8s")
        XCTAssertEqual(Presence.toolName("MemorySearch"), "Memory Search")
        XCTAssertEqual(Presence.toolName(""), "a tool")
    }
}

final class DisconnectPolicyTests: XCTestCase {
    func testPolicyRequestAndSessionInfoFields() throws {
        let on = try JSONSerialization.jsonObject(with: WireCodec.encode(
            SessionSwitchOut.policy(sessionKey: "s1", stopOnDisconnect: true, graceSeconds: 60))) as? [String: Any]
        XCTAssertEqual(on?["action"] as? String, "policy")
        XCTAssertEqual(on?["session_key"] as? String, "s1")
        XCTAssertEqual(on?["stop_on_disconnect"] as? Bool, true)
        XCTAssertEqual(on?["grace_seconds"] as? Int, 60)

        let off = try JSONSerialization.jsonObject(with: WireCodec.encode(
            SessionSwitchOut.policy(sessionKey: "s1", stopOnDisconnect: false, graceSeconds: 60))) as? [String: Any]
        XCTAssertEqual(off?["stop_on_disconnect"] as? Bool, false)
        XCTAssertNil(off?["grace_seconds"])

        // Other requests do not carry the policy fields.
        let watch = try JSONSerialization.jsonObject(with: WireCodec.encode(
            SessionSwitchOut(action: "watch", sessionKey: "s1"))) as? [String: Any]
        XCTAssertNil(watch?["stop_on_disconnect"])

        guard case .sessionInfo(let info) = try WireCodec.decode(Data(
            #"{"type":"session_info","session_key":"s1","busy":true,"stop_on_disconnect":true,"disconnect_grace_seconds":60,"disconnect_stopped_at":"2026-01-01T00:00:00Z","subagents":[]}"#.utf8))
        else { return XCTFail("not session_info") }
        XCTAssertEqual(info.stopOnDisconnect, true)
        XCTAssertEqual(info.busy, true)
        XCTAssertEqual(info.disconnectStoppedAt, "2026-01-01T00:00:00Z")

        // The setting is saved with the thread, and old saves still load.
        let saved = try JSONEncoder().encode(ThreadSummary(id: "t2", title: "T", sessionKey: "s", stopOnDisconnect: true))
        XCTAssertEqual(try JSONDecoder().decode(ThreadSummary.self, from: saved).stopOnDisconnect, true)
        let old = try JSONDecoder().decode(ThreadSummary.self, from: Data(#"{"id":"t2","title":"T"}"#.utf8))
        XCTAssertNil(old.stopOnDisconnect)
    }
}

final class StoredMessageTests: XCTestCase {
    func testAMessageWithPicturesReadsAsItWasTyped() {
        let stored = "[Photo] Is this the restart graph?\n[Attached image: restarts.png, image/png, saved at uploads/2026-01-01/abc.png]"
        XCTAssertEqual(CatchUp.displayText(ofStoredUserMessage: stored), "Is this the restart graph?")
        XCTAssertEqual(CatchUp.attachmentCount(ofStoredUserMessage: stored), 1)

        let bare = "[Sent a photo]\n[Attached image: a.png, image/png]\n[Attached image: b.png, image/png]"
        XCTAssertEqual(CatchUp.displayText(ofStoredUserMessage: bare), "")
        XCTAssertEqual(CatchUp.attachmentCount(ofStoredUserMessage: bare), 2)

        // Anything else is left exactly as stored.
        XCTAssertEqual(CatchUp.displayText(ofStoredUserMessage: "plain text\nsecond line"), "plain text\nsecond line")
        XCTAssertEqual(CatchUp.displayText(ofStoredUserMessage: "[Attached image: is how I begin"), "[Attached image: is how I begin")
        XCTAssertEqual(CatchUp.attachmentCount(ofStoredUserMessage: "plain"), 0)
    }

    func testCatchUpLinesUpOnAMessageThatCameWithAPicture() {
        let stored = "[Photo] Is this the restart graph?\n[Attached image: restarts.png, image/png]"
        let history = [
            CatchUp.Line(role: "user", text: CatchUp.displayText(ofStoredUserMessage: stored)),
            CatchUp.Line(role: "assistant", text: "Yes, that is the one."),
        ]
        let result = CatchUp.merge(
            local: [CatchUp.Line(role: "user", text: "Is this the restart graph?")], history: history)
        XCTAssertEqual(result.append, [CatchUp.Line(role: "assistant", text: "Yes, that is the one.")])
        XCTAssertTrue(result.replace.isEmpty)
    }

    func testAReplyThatAsksSomethingIsToldApart() throws {
        XCTAssertEqual(ReplyCue.kind(of: "The deploy finished. All checks are green."), .reply)
        XCTAssertEqual(ReplyCue.kind(of: "Both are ready.\n\nMerge them now?"), .question)
        XCTAssertEqual(ReplyCue.kind(of: "Want me to merge it? It is green."), .question)
        XCTAssertEqual(ReplyCue.kind(of: "**Shall I go ahead?**"), .question)
        XCTAssertEqual(ReplyCue.kind(of: "Shall I go ahead? \u{1F642}"), .question)
        // A question early on, then an answer at length: nobody is waiting.
        XCTAssertEqual(ReplyCue.kind(of: "Why did it fail? The disk was full.\n\nI cleared the cache and ran it again. It passed."), .reply)
        // Code is not prose.
        XCTAssertEqual(ReplyCue.kind(of: "Here is the check:\n```\nok = x ? 1 : 0\n```"), .reply)
        XCTAssertEqual(ReplyCue.kind(of: ""), .reply)

        // The gateway's own word wins over the reading, either way.
        XCTAssertEqual(ReplyCue.kind(of: "Tell me which one you want.", awaitingUser: true), .question)
        XCTAssertEqual(ReplyCue.kind(of: "Why did it fail? The disk was full.", awaitingUser: false), .reply)
        XCTAssertEqual(ReplyCue.kind(of: "Merge them now?", awaitingUser: nil), .question)
        let ended = try WireCodec.decode(Data(#"{"type":"stream_end","session_key":"s","request_id":"r","content":"Merge?","awaiting_user":true}"#.utf8))
        guard case .streamEnd(let end) = ended else { return XCTFail("not a stream end") }
        XCTAssertEqual(end.awaitingUser, true)
        let older = try WireCodec.decode(Data(#"{"type":"stream_end","session_key":"s","request_id":"r","content":"Done."}"#.utf8))
        if case .streamEnd(let plain) = older { XCTAssertNil(plain.awaitingUser) } else { XCTFail("not a stream end") }

        // The sounds: a WAV header, and the question is the longer one.
        let reply = ReplyCue.wav(for: .reply)
        let question = ReplyCue.wav(for: .question)
        XCTAssertEqual(String(decoding: reply.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: reply[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(reply.count, 44 + Int(0.12 * 22_050) * 2)
        XCTAssertGreaterThan(question.count, reply.count)
    }
}
