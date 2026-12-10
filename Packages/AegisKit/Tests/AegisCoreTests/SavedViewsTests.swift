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

    private func error(_ code: String, _ message: String, session: String? = nil) -> ErrorResponse {
        ErrorResponse(sessionKey: session, code: code, message: message)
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
        let data = try WireCodec.encode(SurfaceViewShowOut(name: "energy", sessionKey: "tui_example"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["type"] as? String, "surface_view_show")
        XCTAssertEqual(object["name"] as? String, "energy")
        XCTAssertEqual(object["session_key"] as? String, "tui_example")
        XCTAssertEqual(object.count, 3)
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

    // MARK: The list

    func testNoListMeansNoFeature() {
        let list = SavedViewList()
        XCTAssertFalse(list.supported)
        XCTAssertEqual(list.canvas, [])
        XCTAssertNil(list.canvas(number: 1))
    }

    func testEmptyListIsSupported() {
        var list = SavedViewList()
        list.replace(with: [])
        XCTAssertTrue(list.supported, "an empty list still means the gateway has saved views")
        XCTAssertEqual(list.canvas, [])
    }

    func testANewFrameReplacesTheList() {
        var list = canvasList(["alpha", "beta", "gamma"])
        list.replace(with: [SavedView(name: "beta", kind: "canvas"), SavedView(name: "delta", kind: "canvas")])
        XCTAssertEqual(list.canvas.map(\.name), ["beta", "delta"])
        list.replace(with: [])
        XCTAssertEqual(list.canvas, [])
        XCTAssertTrue(list.supported)
    }

    func testNumbersFollowTheCanvasOrder() {
        var list = SavedViewList()
        list.replace(with: [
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
        list.begin("alpha", sessionKey: "s1", now: t0)
        list.reset()
        XCTAssertFalse(list.supported)
        XCTAssertNil(list.pending)
    }

    func testAListSurvivesAReconnect() {
        var list = canvasList(["alpha"])
        list.begin("alpha", sessionKey: "s1", now: t0)
        list.connectionLost()
        XCTAssertNil(list.pending, "no answer comes on a dropped connection")
        XCTAssertEqual(list.canvas.map(\.name), ["alpha"], "kept until the gateway sends it again")
    }

    // MARK: Opening a view

    func testOnlyAHeldCanvasViewCanBeOpened() {
        var list = SavedViewList()
        list.replace(with: [SavedView(name: "alpha", kind: "canvas"), SavedView(name: "beta", kind: "tile")])
        XCTAssertFalse(list.begin("beta", sessionKey: "s1", now: t0))
        XCTAssertFalse(list.begin("gone", sessionKey: "s1", now: t0))
        XCTAssertNil(list.pending)
        XCTAssertTrue(list.begin("alpha", sessionKey: "s1", now: t0))
        XCTAssertEqual(list.pending?.name, "alpha")
    }

    func testCanvasSetEndsTheShow() {
        var list = canvasList(["alpha"])
        list.begin("alpha", sessionKey: "s1", now: t0)
        list.canvasSet(sessionKey: "s2")
        XCTAssertNotNil(list.pending, "another session's canvas is not the answer")
        list.canvasSet(sessionKey: "s1")
        XCTAssertNil(list.pending)
        // Sent for the active session (empty key): any canvas.set answers.
        list.begin("alpha", sessionKey: "", now: t0)
        list.canvasSet(sessionKey: "s9")
        XCTAssertNil(list.pending)
    }

    func testFailureDropsTheViewAndTheFreshListWins() throws {
        var list = canvasList(["alpha", "beta"])
        list.begin("alpha", sessionKey: "s1", now: t0)
        let frame = try XCTUnwrap(try? WireCodec.decode(Data(#"""
        {"type":"error_response","session_key":"s1","code":"invalid_request","message":"That view cannot be shown"}
        """#.utf8)))
        guard case .error(let refusal) = frame else { return XCTFail("not error_response") }
        XCTAssertEqual(list.failed(refusal, now: t0.addingTimeInterval(1)), .notShown("alpha"))
        XCTAssertNil(list.pending)
        XCTAssertEqual(list.canvas.map(\.name), ["beta"], "the stale entry leaves the menu at once")
        // The gateway then sends the list again; it is the truth.
        list.replace(with: try views(#"{"type":"surface_views","views":[{"name":"beta","kind":"canvas","description":""}]}"#).views)
        XCTAssertEqual(list.canvas.map(\.name), ["beta"])
        XCTAssertEqual(
            SavedViews.failureText(.notShown("alpha")),
            "\u{201C}alpha\u{201D} could not be opened. It may have been removed or changed.")
    }

    func testMalformedNameRefusalHasNoSession() {
        var list = canvasList(["alpha"])
        list.begin("alpha", sessionKey: "s1", now: t0)
        XCTAssertEqual(list.failed(error("invalid_request", "Malformed view name"), now: t0), .notShown("alpha"))
    }

    func testForbiddenHidesTheFeature() {
        var list = canvasList(["alpha"])
        list.begin("alpha", sessionKey: "s1", now: t0)
        XCTAssertEqual(list.failed(error("forbidden", "This connection cannot open saved views", session: ""), now: t0), .notAllowed)
        XCTAssertFalse(list.supported)
        XCTAssertNil(list.pending)
    }

    func testOtherErrorsAreNotTheViewsAnswer() {
        var list = canvasList(["alpha"])
        // Nothing pending: every error goes on to the conversation.
        XCTAssertNil(list.failed(error("invalid_request", "That view cannot be shown", session: "s1"), now: t0))

        list.begin("alpha", sessionKey: "s1", now: t0)
        // An error about something else, or for another session.
        XCTAssertNil(list.failed(error("invalid_request", "Message too long", session: "s1"), now: t0))
        XCTAssertNil(list.failed(error("invalid_request", "That view cannot be shown", session: "s2"), now: t0))
        XCTAssertNil(list.failed(error("rate_limited", "Too many view requests", session: "s1"), now: t0))
        XCTAssertNotNil(list.pending)
        XCTAssertEqual(list.canvas.map(\.name), ["alpha"])

        // Too late: the show was given up on.
        let late = t0.addingTimeInterval(SavedViews.answerWindow + 1)
        XCTAssertNil(list.failed(error("invalid_request", "That view cannot be shown", session: "s1"), now: late))
        XCTAssertEqual(list.canvas.map(\.name), ["alpha"])
    }

    func testExpiryEndsOnlyItsOwnShow() {
        var list = canvasList(["alpha", "beta"])
        list.begin("alpha", sessionKey: "s1", now: t0)
        let later = t0.addingTimeInterval(2)
        list.begin("beta", sessionKey: "s1", now: later)
        list.expire(sentAt: t0)
        XCTAssertEqual(list.pending?.name, "beta", "a newer show stays")
        list.expire(sentAt: later)
        XCTAssertNil(list.pending)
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
            XCTAssertTrue(list.begin(view.name, sessionKey: "", now: t0))
        }
        XCTAssertNil(SavedViewsDemo.canvas(for: "water"), "the tile view has no canvas")
    }
}
