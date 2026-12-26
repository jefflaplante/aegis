import XCTest
@testable import AegisCore

/// Saved views, client side (contract part B as built). All names here are
/// invented.
final class SavedViewsTests: XCTestCase {
    private func views(_ json: String) throws -> SurfaceViewsIn {
        guard case .surfaceViews(let frame) = try WireCodec.decode(Data(json.utf8)) else {
            XCTFail("not surface_views")
            return SurfaceViewsIn(views: [])
        }
        return frame
    }

    private let contractFrame = #"""
    {"type":"surface_views","id":"sv_1","timestamp":"2026-01-01T00:00:00Z",
     "views":[{"name":"energy","kind":"canvas","description":"Power and flow now"},
              {"name":"water","kind":"tile","description":""}]}
    """#

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func canvasList(_ names: [String]) -> SavedViewList {
        var list = SavedViewList()
        list.replace(with: names.map { SavedView(name: $0, kind: "canvas") })
        return list
    }

    private func error(_ code: String, _ message: String = "", id: String?, session: String? = "s1") -> ErrorResponse {
        ErrorResponse(sessionKey: session, code: code, message: message, requestID: id)
    }

    // MARK: Capability and wire

    func testHelloDeclaresViews() throws {
        XCTAssertEqual(Capability.surfaceViewsV1, "surface.views.v1")
        XCTAssertTrue(Capability.declared.contains("surface.views.v1"))
        // The surface capability it depends on is declared too.
        XCTAssertTrue(Capability.declared.contains(Capability.surfaceV1))
        let hello = try XCTUnwrap(String(
            data: JSONEncoder().encode(ClientHello(client: "t", version: "1", capabilities: Capability.declared)),
            encoding: .utf8))
        XCTAssertTrue(hello.contains("surface.views.v1"))
    }

    func testDecodesTheContractFrame() throws {
        let frame = try views(contractFrame)
        XCTAssertEqual(frame.views, [
            SavedView(name: "energy", kind: "canvas", description: "Power and flow now"),
            SavedView(name: "water", kind: "tile", description: ""),
        ])
        XCTAssertNil(Inbound.surfaceViews(frame).sessionKey, "the list belongs to no session")
        var list = SavedViewList()
        list.replace(with: frame.views)
        XCTAssertEqual(list.canvas.map(\.name), ["energy"], "only canvas views are offered")
    }

    func testDecodingIsLenient() throws {
        let frame = try views(#"""
        {"type":"surface_views","views":[
          {"name":"alpha","kind":"canvas"},
          {"name":"Bad Name","kind":"canvas","description":"refused by the gateway"},
          {"name":"beta","description":"no kind"},
          {"name":"alpha","kind":"canvas","description":"repeated"},
          {"name":"gamma","kind":"page","description":"  spaced  ","extra":1},
          "not an object",
          {"name":"delta","kind":"canvas","description":7}
        ]}
        """#)
        XCTAssertEqual(frame.views.map(\.name), ["alpha", "gamma", "delta"])
        XCTAssertEqual(frame.views[0].description, "")
        XCTAssertEqual(frame.views[1].description, "spaced")
        XCTAssertEqual(frame.views[2].description, "")
        // A missing or null list is an empty one, never a failed frame.
        XCTAssertEqual(try views(#"{"type":"surface_views"}"#).views, [])
        XCTAssertEqual(try views(#"{"type":"surface_views","views":null}"#).views, [])
    }

    func testNameRule() {
        for good in ["a", "energy", "0-day", "x_y-z", String(repeating: "a", count: 40)] {
            XCTAssertTrue(SavedViews.isValidName(good), good)
        }
        for bad in ["", "-a", "_a", "Energy", "a b", "a.b", String(repeating: "a", count: 41)] {
            XCTAssertFalse(SavedViews.isValidName(bad), bad)
        }
    }


    func testShowFrameEncoding() throws {
        let data = try WireCodec.encode(SurfaceViewShowOut(requestID: "vs_1", name: "energy", sessionKey: "tui_example"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["type"] as? String, "surface_view_show")
        XCTAssertEqual(object["request_id"] as? String, "vs_1")
        XCTAssertEqual(object["name"] as? String, "energy")
        XCTAssertEqual(object["session_key"] as? String, "tui_example")
        XCTAssertEqual(object.count, 4)
        let id = SavedViews.newRequestID()
        XCTAssertTrue(id.hasPrefix("vs_"))
        XCTAssertLessThanOrEqual(id.count, 64)
        XCTAssertNotEqual(id, SavedViews.newRequestID())
    }

    func testDecodesTheAnswers() throws {
        guard case .surfaceViewShown(let shown) = try WireCodec.decode(Data(#"""
        {"type":"surface_view_shown","request_id":"vs_1","name":"energy","session_key":"tui_example"}
        """#.utf8)) else { return XCTFail("not surface_view_shown") }
        XCTAssertEqual(shown, SurfaceViewShownIn(requestID: "vs_1", name: "energy", sessionKey: "tui_example"))
        XCTAssertNil(Inbound.surfaceViewShown(shown).sessionKey, "handled before routing, not by a thread")
        guard case .error(let refusal) = try WireCodec.decode(Data(#"""
        {"type":"error_response","request_id":"vs_2","session_key":"tui_example","code":"view_not_found","message":"No such view"}
        """#.utf8)) else { return XCTFail("not error_response") }
        XCTAssertEqual(refusal.requestID, "vs_2")
        XCTAssertEqual(refusal.code, "view_not_found")
        // An error without an id decodes as before.
        guard case .error(let plain) = try WireCodec.decode(Data(#"{"type":"error_response","code":"x","message":"y"}"#.utf8))
        else { return XCTFail("not error_response") }
        XCTAssertNil(plain.requestID)
    }

    func testMenuTitle() {
        XCTAssertEqual(SavedView(name: "energy", kind: "canvas").menuTitle, "energy")
        XCTAssertEqual(
            SavedView(name: "energy", kind: "canvas", description: "Power and flow now").menuTitle,
            "energy \u{2014} Power and flow now")
        let long = SavedView(name: "x", kind: "canvas", description: String(repeating: "word ", count: 30)).menuTitle
        XCTAssertTrue(long.hasSuffix("\u{2026}"))
        XCTAssertLessThanOrEqual(long.count, "x \u{2014} ".count + SavedViews.menuDescriptionLimit)
    }

    func testEmptyText() {
        XCTAssertEqual(
            SavedViewList(all: []).emptyText(assistant: "Aegis"),
            "No saved views yet. Ask Aegis to save a canvas as a view.")
        let tilesOnly = SavedViewList(all: [SavedView(name: "water", kind: "tile")]).emptyText(assistant: "Aegis")
        XCTAssertEqual(
            tilesOnly,
            "The saved views are home tiles or pages, which Aegis puts on the home screen. Ask Aegis to save a canvas as a view to open one here.")
        XCTAssertNil(canvasList(["alpha"]).emptyText(assistant: "Aegis"))
    }

    // MARK: The list

    func testNoListMeansNoFeature() {
        let list = SavedViewList()
        XCTAssertFalse(list.supported)
        XCTAssertEqual(list.canvas, [])
        XCTAssertNil(list.canvas(number: 1))
    }

    func testANewFrameReplacesTheList() {
        var list = canvasList(["alpha", "beta", "gamma"])
        list.replace(with: [SavedView(name: "beta", kind: "canvas"), SavedView(name: "delta", kind: "canvas")])
        XCTAssertEqual(list.canvas.map(\.name), ["beta", "delta"])
        list.replace(with: [])
        XCTAssertEqual(list.canvas, [])
        XCTAssertTrue(list.supported, "an empty list still means the gateway has saved views")
    }

    func testNumbersFollowTheCanvasOrder() {
        let list = SavedViewList(all: [
            SavedView(name: "alpha", kind: "canvas"),
            SavedView(name: "beta", kind: "tile"),
            SavedView(name: "gamma", kind: "canvas"),
        ])
        XCTAssertEqual(list.canvas(number: 1)?.name, "alpha")
        XCTAssertEqual(list.canvas(number: 2)?.name, "gamma", "a tile view takes no number")
        XCTAssertNil(list.canvas(number: 3))
        XCTAssertNil(list.canvas(number: 0))
    }

    func testResetForgetsEverything() {
        var list = canvasList(["alpha"])
        list.begin("alpha", sessionKey: "s1", requestID: "vs_1")
        list.wait(thread: "t2", for: "alpha")
        list.reset()
        XCTAssertFalse(list.supported)
        XCTAssertTrue(list.pending.isEmpty)
        XCTAssertTrue(list.waiting.isEmpty)
    }

    // MARK: Reconnect

    func testReconnectToAGatewayThatSendsNoListHidesTheFeature() {
        var list = canvasList(["alpha"])
        list.connected()
        XCTAssertTrue(list.supported, "the old list stays until the new connection answers")
        XCTAssertTrue(list.helloAnswered(now: t0), "the home snapshot or session info starts the wait")
        XCTAssertFalse(list.helloAnswered(now: t0), "once per connection")
        list.listOverdue()
        XCTAssertFalse(list.supported)
        XCTAssertEqual(list.canvas, [])
    }

    func testReconnectWithAListKeepsTheFeature() {
        var list = canvasList(["alpha"])
        list.connected()
        XCTAssertTrue(list.helloAnswered(now: t0))
        list.replace(with: [SavedView(name: "beta", kind: "canvas")])
        list.listOverdue()
        XCTAssertEqual(list.canvas.map(\.name), ["beta"])
        // The list may come before the hello's other answers.
        list.connected()
        list.replace(with: [])
        XCTAssertFalse(list.helloAnswered(now: t0), "already confirmed")
        list.listOverdue()
        XCTAssertTrue(list.supported)
    }

    func testOverdueWithoutHelloAnswerDoesNothing() {
        var list = canvasList(["alpha"])
        list.connected()
        list.listOverdue()
        XCTAssertTrue(list.supported)
        // A later frame that is not the hello's answer while confirmed.
        var confirmed = canvasList(["alpha"])
        XCTAssertFalse(confirmed.helloAnswered(now: t0), "not connecting: nothing to wait for")
    }

    func testConnectionLostEndsOpensAndReportsWaitingOnes() {
        var list = canvasList(["alpha", "beta"])
        list.begin("alpha", sessionKey: "s1", requestID: "vs_1")
        list.wait(thread: "t2", for: "beta")
        XCTAssertEqual(list.connectionLost(), ["beta"])
        XCTAssertTrue(list.pending.isEmpty)
        XCTAssertTrue(list.waiting.isEmpty)
        XCTAssertEqual(list.canvas.map(\.name), ["alpha", "beta"], "kept until the gateway sends it again")
    }

    // MARK: Which session

    func testSessionKeyChoice() {
        // The thread on screen has a session: that one, never empty.
        XCTAssertEqual(SavedViews.target(sessionKey: "s1", isMain: false, online: true), .session("s1"))
        XCTAssertEqual(SavedViews.target(sessionKey: "s0", isMain: true, online: true), .session("s0"))
        // A new thread: no session yet, so one is made first.
        XCTAssertEqual(SavedViews.target(sessionKey: nil, isMain: false, online: true), .needsSession)
        XCTAssertEqual(SavedViews.target(sessionKey: "", isMain: false, online: true), .needsSession)
        // Main on first launch or after a token reset: its home session is
        // resolved only by a chat message, so nothing is sent or created.
        XCTAssertEqual(SavedViews.target(sessionKey: nil, isMain: true, online: true), .mainNeedsMessage)
        XCTAssertEqual(SavedViews.target(sessionKey: "", isMain: true, online: true), .mainNeedsMessage)
        // Offline first, whatever the thread.
        XCTAssertEqual(SavedViews.target(sessionKey: "s1", isMain: false, online: false), .offline)
        XCTAssertEqual(SavedViews.target(sessionKey: nil, isMain: true, online: false), .offline)
        XCTAssertEqual(SavedViews.target(sessionKey: nil, isMain: false, online: false), .offline)
    }

    func testAnEmptySessionKeyIsNeverSent() {
        var list = canvasList(["alpha"])
        XCTAssertFalse(list.begin("alpha", sessionKey: "", requestID: "vs_1"))
        XCTAssertTrue(list.pending.isEmpty)
    }

    func testOpenWaitsForTheThreadsSession() {
        var list = canvasList(["alpha", "beta"])
        // Main never waits for a created session.
        list.wait(thread: Threads.mainID, for: "alpha")
        XCTAssertTrue(list.waiting.isEmpty)
        list.wait(thread: "t2", for: "alpha")
        list.wait(thread: "t2", for: "beta")
        list.wait(thread: "t4", for: "alpha")
        XCTAssertNil(list.sessionCreated(thread: "t3"))
        XCTAssertNil(list.sessionCreated(thread: Threads.mainID))
        XCTAssertEqual(list.sessionCreated(thread: "t2"), "beta", "the latest open per thread")
        XCTAssertEqual(list.sessionCreated(thread: "t4"), "alpha")
        XCTAssertNil(list.sessionCreated(thread: "t4"), "sent once")
        // No session in time: the notice is for the open still waiting.
        list.wait(thread: "t2", for: "alpha")
        XCTAssertFalse(list.sessionOverdue(thread: "t2", name: "beta"))
        XCTAssertTrue(list.sessionOverdue(thread: "t2", name: "alpha"))
        XCTAssertNil(list.sessionCreated(thread: "t2"))
        // Only views on the list wait.
        list.wait(thread: "t2", for: "gone")
        XCTAssertTrue(list.waiting.isEmpty)
    }

    // MARK: Answers

    func testOnlyAHeldCanvasViewCanBeOpened() {
        var list = SavedViewList(all: [SavedView(name: "alpha", kind: "canvas"), SavedView(name: "beta", kind: "tile")])
        XCTAssertFalse(list.begin("beta", sessionKey: "s1", requestID: "vs_1"))
        XCTAssertFalse(list.begin("gone", sessionKey: "s1", requestID: "vs_2"))
        XCTAssertTrue(list.pending.isEmpty)
        XCTAssertTrue(list.begin("alpha", sessionKey: "s1", requestID: "vs_3"))
        XCTAssertEqual(list.pending["vs_3"], SavedViewList.Pending(name: "alpha", sessionKey: "s1"))
    }

    func testTwoOpensRepliesInEitherOrder() {
        for successFirst in [true, false] {
            var list = canvasList(["alpha", "beta"])
            list.begin("alpha", sessionKey: "s1", requestID: "vs_a")
            list.begin("beta", sessionKey: "s2", requestID: "vs_b")
            let success = { (list: inout SavedViewList) in
                XCTAssertTrue(list.shown(SurfaceViewShownIn(requestID: "vs_b", name: "beta", sessionKey: "s2")))
            }
            let failure = { (list: inout SavedViewList) in
                let result = list.failed(self.error("view_not_shown", id: "vs_a"))
                XCTAssertEqual(result?.name, "alpha", "matched by id, not by order")
            }
            if successFirst {
                success(&list)
                XCTAssertNotNil(list.pending["vs_a"])
                failure(&list)
            } else {
                failure(&list)
                XCTAssertNotNil(list.pending["vs_b"])
                success(&list)
            }
            XCTAssertTrue(list.pending.isEmpty)
            XCTAssertEqual(list.canvas.map(\.name), ["alpha", "beta"], "view_not_shown keeps the entry")
            XCTAssertFalse(list.shown(SurfaceViewShownIn(requestID: "vs_b")), "answered once")
        }
    }

    func testUnrelatedErrorsPassThroughUntouched() {
        var list = canvasList(["alpha"])
        list.begin("alpha", sessionKey: "s1", requestID: "vs_1")
        let before = list
        // No id (a chat error), another id, or one of ours that has expired:
        // not ours, whatever the wording.
        XCTAssertNil(list.failed(error("invalid_request", "That view cannot be shown", id: nil)))
        XCTAssertNil(list.failed(error("view_not_found", id: "req_123")))
        XCTAssertNil(list.failed(error("view_not_found", id: "")))
        XCTAssertEqual(list, before)
        list.expire(requestID: "vs_1")
        XCTAssertNil(list.failed(error("view_not_found", id: "vs_1")))
        XCTAssertEqual(list.canvas.map(\.name), ["alpha"])
    }

    func testEachCodesEffect() {
        let expected: [(code: String, removes: Bool, hides: Bool, notice: String)] = [
            ("view_not_found", true, false, "\u{201C}alpha\u{201D} is no longer a saved canvas view, so it was not opened."),
            ("view_not_shown", false, false, "\u{201C}alpha\u{201D} is saved but the gateway could not put it on the canvas."),
            ("no_session", false, false, "The gateway had no session to open \u{201C}alpha\u{201D} in."),
            ("forbidden", false, false, "This device may not use this thread's session, so \u{201C}alpha\u{201D} was not opened."),
            ("invalid_request", false, false, "The gateway refused the request to open \u{201C}alpha\u{201D}."),
            ("views_not_allowed", false, true, "This connection may not open saved views."),
            ("something_new", false, false, "\u{201C}alpha\u{201D} was not opened: Try later"),
        ]
        for case_ in expected {
            var list = canvasList(["alpha", "beta"])
            list.begin("alpha", sessionKey: "s1", requestID: "vs_1")
            list.begin("beta", sessionKey: "s1", requestID: "vs_2")
            let failure = list.failed(error(case_.code, "Try later", id: "vs_1"))
            XCTAssertEqual(failure?.notice, case_.notice, case_.code)
            XCTAssertEqual(failure?.removesEntry, case_.removes, case_.code)
            XCTAssertEqual(failure?.hidesFeature, case_.hides, case_.code)
            XCTAssertNil(list.pending["vs_1"], case_.code)
            if case_.hides {
                XCTAssertFalse(list.supported, case_.code)
                XCTAssertTrue(list.pending.isEmpty, case_.code)
            } else {
                XCTAssertTrue(list.supported, case_.code)
                XCTAssertEqual(list.canvas.map(\.name), case_.removes ? ["beta"] : ["alpha", "beta"], case_.code)
                XCTAssertNotNil(list.pending["vs_2"], "\(case_.code): the other open is untouched")
            }
        }
    }

    func testNotFoundThenTheFreshListWins() throws {
        var list = canvasList(["alpha", "beta"])
        list.begin("alpha", sessionKey: "s1", requestID: "vs_1")
        XCTAssertEqual(list.failed(error("view_not_found", id: "vs_1"))?.removesEntry, true)
        XCTAssertEqual(list.canvas.map(\.name), ["beta"])
        list.replace(with: try views(#"{"type":"surface_views","views":[{"name":"alpha","kind":"canvas"},{"name":"beta","kind":"canvas"}]}"#).views)
        XCTAssertEqual(list.canvas.map(\.name), ["alpha", "beta"], "the gateway's list is the truth")
    }

    func testExpiryForgetsOnlyItsId() {
        var list = canvasList(["alpha", "beta"])
        list.begin("alpha", sessionKey: "s1", requestID: "vs_1")
        list.begin("beta", sessionKey: "s1", requestID: "vs_2")
        list.expire(requestID: "vs_1")
        XCTAssertNil(list.pending["vs_1"])
        XCTAssertNotNil(list.pending["vs_2"])
        XCTAssertEqual(list.canvas.map(\.name), ["alpha", "beta"])
    }

    // MARK: Demo

    func testDemoViews() throws {
        var list = SavedViewList(all: SavedViewsDemo.views)
        XCTAssertTrue(list.supported)
        XCTAssertGreaterThanOrEqual(list.canvas.count, 2)
        XCTAssertLessThanOrEqual(list.canvas.count, 3)
        XCTAssertTrue(SavedViewsDemo.views.contains { !$0.isCanvas }, "a non-canvas view shows the filter")
        XCTAssertEqual(SavedViewsDemo.views.map(\.name), SavedViewsDemo.views.map(\.name).sorted(), "sorted, as the gateway sends")
        for view in SavedViewsDemo.views {
            XCTAssertTrue(SavedViews.isValidName(view.name), view.name)
            XCTAssertFalse(view.description.isEmpty, view.name)
        }
        for view in list.canvas {
            let canvas = try XCTUnwrap(SavedViewsDemo.canvas(for: view.name), view.name)
            XCTAssertNotNil(canvas.title, view.name)
            XCTAssertNotNil(SceneNode(canvas.root), "\(view.name) draws")
            // Opening it is an ordinary canvas.set.
            var surface = SurfaceState()
            XCTAssertEqual(surface.apply(SurfaceOp(op: "canvas.set", rev: surface.rev &+ 1, canvas: canvas)), .applied)
            XCTAssertEqual(surface.canvas, canvas)
            XCTAssertTrue(list.canOpen(view.name))
        }
        XCTAssertNil(SavedViewsDemo.canvas(for: "water"), "the tile view has no canvas")
    }
}
