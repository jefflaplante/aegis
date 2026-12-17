import XCTest
@testable import AegisCore

/// Refreshing the home tiles: what is sent, what is read back, and the
/// line the home screen shows. All names are invented.
final class TileRefreshTests: XCTestCase {
    private func object(_ value: some Encodable) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    func testTheRequestNamesAPageOrNone() throws {
        let page = try object(SurfaceRefreshOut(page: "energy", requestID: "r1"))
        XCTAssertEqual(page["type"] as? String, "surface_refresh")
        XCTAssertEqual(page["scope"] as? String, "home")
        XCTAssertEqual(page["page"] as? String, "energy")
        XCTAssertEqual(page["request_id"] as? String, "r1")
        // Every page: no `page` at all.
        XCTAssertNil(try object(SurfaceRefreshOut(page: nil, requestID: "r2"))["page"])
    }

    func testTheAnswerIsRead() throws {
        guard case .surfaceRefreshed(let answer) = try WireCodec.decode(Data(#"""
        {"type": "surface_refreshed", "id": "rf_1", "request_id": "r1", "ok": true,
         "drawn": 4, "fresh": 1, "failed": ["plugin.acme.broken"]}
        """#.utf8)) else { return XCTFail("not a surface_refreshed") }
        XCTAssertEqual(answer, SurfaceRefreshedIn(
            requestID: "r1", ok: true, drawn: 4, fresh: 1, failed: ["plugin.acme.broken"]))

        // A refusal carries neither count.
        guard case .surfaceRefreshed(let refused) = try WireCodec.decode(Data(#"""
        {"type": "surface_refreshed", "request_id": "r2", "ok": false, "drawn": 0,
         "code": "rate_limited", "message": "Refreshed a moment ago"}
        """#.utf8)) else { return XCTFail("not a surface_refreshed") }
        XCTAssertFalse(refused.ok)
        XCTAssertEqual(refused.code, "rate_limited")
        XCTAssertEqual(refused.failed, [])
    }

    func testOnlyAGatewayThatSaysSoIsAsked() {
        XCTAssertTrue(TileRefresh.available(supports: ["threads.v1", Capability.surfaceRefreshV1]))
        XCTAssertFalse(TileRefresh.available(supports: ["surface.sheet.v1"]))
        XCTAssertFalse(TileRefresh.available(supports: nil))
        // Nothing is declared by the app for it.
        XCTAssertFalse(Capability.declared.contains(Capability.surfaceRefreshV1))
    }

    func testOneRequestAtATimeAndOnlyItsAnswerCounts() {
        var refresh = TileRefresh()
        XCTAssertTrue(refresh.begin(requestID: "r1", allPages: false))
        XCTAssertFalse(refresh.begin(requestID: "r2", allPages: true))
        XCTAssertEqual(refresh.waiting?.requestID, "r1")

        XCTAssertFalse(refresh.finish(SurfaceRefreshedIn(requestID: "other", ok: true, drawn: 9)))
        XCTAssertNotNil(refresh.waiting)
        XCTAssertTrue(refresh.finish(SurfaceRefreshedIn(requestID: "r1", ok: true, drawn: 3, fresh: 1)))
        XCTAssertNil(refresh.waiting)
        XCTAssertEqual(refresh.outcome, TileRefresh.Outcome(text: "Refreshed 4 tiles", failed: false))

        // A late answer, and a late giving up, change nothing.
        XCTAssertFalse(refresh.finish(SurfaceRefreshedIn(requestID: "r1", ok: false)))
        XCTAssertFalse(refresh.giveUp(requestID: "r1"))
        XCTAssertEqual(refresh.outcome?.text, "Refreshed 4 tiles")

        // The outcome is taken down only if it is still the one shown.
        let shown = refresh.outcome!
        XCTAssertTrue(refresh.begin(requestID: "r3", allPages: true))
        XCTAssertNil(refresh.outcome)
        XCTAssertTrue(refresh.giveUp(requestID: "r3"))
        refresh.clear(shown)
        XCTAssertEqual(refresh.outcome?.failed, true)
        refresh.clear(refresh.outcome!)
        XCTAssertNil(refresh.outcome)
    }

    func testWhatTheHomeScreenSays() {
        func text(_ answer: SurfaceRefreshedIn, all: Bool = false) -> String {
            TileRefresh.outcome(of: answer, allPages: all).text
        }
        XCTAssertEqual(text(.init(requestID: "r", ok: true, drawn: 1)), "Refreshed 1 tile")
        XCTAssertEqual(text(.init(requestID: "r", ok: true, drawn: 2, fresh: 3)), "Refreshed 5 tiles")
        XCTAssertEqual(text(.init(requestID: "r", ok: true, fresh: 3)), "Already up to date")
        XCTAssertEqual(text(.init(requestID: "r", ok: true)), "Nothing to refresh on this page")
        XCTAssertEqual(text(.init(requestID: "r", ok: true), all: true), "Nothing to refresh")
        let failed = TileRefresh.outcome(
            of: .init(requestID: "r", ok: true, drawn: 3, failed: ["plugin.acme.a", "plugin.acme.b"]), allPages: false)
        XCTAssertEqual(failed, TileRefresh.Outcome(text: "Refreshed. 2 tiles show an error", failed: true))
        XCTAssertEqual(
            text(.init(requestID: "r", ok: false, code: "rate_limited", message: "x")),
            "Refreshed a moment ago. Try again in a few seconds")
        XCTAssertEqual(text(.init(requestID: "r", ok: false, code: "odd", message: "Rex said no")), "Rex said no")
        XCTAssertEqual(text(.init(requestID: "r", ok: false)), "The tiles could not be refreshed")
        XCTAssertEqual(TileRefresh.waitingText(allPages: false), "Refreshing this page")
        XCTAssertEqual(TileRefresh.waitingText(allPages: true), "Refreshing every page")
    }
}
