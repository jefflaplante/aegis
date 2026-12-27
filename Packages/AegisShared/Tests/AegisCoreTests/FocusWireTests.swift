import AegisCore
import XCTest

/// The frames as Conduit writes them (its docs/rich-client.md, "Focus timer").
final class FocusWireTests: XCTestCase {
    func testStateAndResultAreRead() throws {
        let state = #"{"phase":"focus","state":"running","ends_at":1767713100000,"length_ms":1500000,"span_ms":1500000,"completed":1,"day":"2026-01-06","focus_min":25,"short_break_min":5,"long_break_min":15}"#
        let wire = FocusWire(
            phase: "focus", state: "running", endsAt: 1_767_713_100_000, length: 1_500_000, span: 1_500_000, completed: 1,
            day: "2026-01-06", focusMinutes: 25, shortBreakMinutes: 5, longBreakMinutes: 15)
        let snapshot = FocusSnapshot(rev: 7, by: "install-0001", actedAt: 5, opID: "op", now: 9, state: wire)
        let fields = #""rev":7,"by":"install-0001","acted_at":5,"op_id":"op","now":9,"state":\#(state)}"#
        XCTAssertEqual(try WireCodec.decode(Data((#"{"type":"focus_state","# + fields).utf8)), .focusState(snapshot))
        XCTAssertEqual(
            try WireCodec.decode(Data((#"{"type":"focus_result","request_id":"r","ok":false,"code":"conflict","# + fields).utf8)),
            .focusResult(FocusResultIn(requestID: "r", ok: false, code: "conflict", snapshot: snapshot)))
        XCTAssertEqual(
            try WireCodec.decode(Data(#"{"type":"focus_state","rev":0,"now":9}"#.utf8)), .focusState(FocusSnapshot(rev: 0, now: 9)))
    }

    func testAnUpdateIsWrittenAsConduitReadsIt() throws {
        let wire = FocusWire(
            phase: "short_break", state: "paused", remaining: 60_000, length: 300_000, span: 300_000, completed: 2,
            day: "2026-01-06", focusMinutes: 25, shortBreakMinutes: 5, longBreakMinutes: 15)
        let data = try WireCodec.encode(FocusUpdateOut(
            requestID: "r", opID: "op", baseRev: 3, actedAt: 11, deviceID: "install-0001", state: wire))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        XCTAssertEqual(frame, [
            "type": "focus_update", "request_id": "r", "op_id": "op", "base_rev": 3, "acted_at": 11,
            "device_id": "install-0001", "count_only": false,
            "state": [
                "phase": "short_break", "state": "paused", "remaining_ms": 60_000, "length_ms": 300_000, "span_ms": 300_000,
                "completed": 2, "day": "2026-01-06", "focus_min": 25, "short_break_min": 5, "long_break_min": 15,
            ] as NSDictionary,
        ])
    }

    func testItIsDeclaredOnlyWhereOffered() {
        XCTAssertEqual(FocusNegotiation.capabilities(["a"], supports: ["focus.v1"]), ["a", "focus.v1"])
        XCTAssertEqual(FocusNegotiation.capabilities(["a"], supports: ["push.v1"]), ["a"])
        XCTAssertEqual(FocusNegotiation.capabilities(["a"], supports: nil), ["a"])
    }
}
