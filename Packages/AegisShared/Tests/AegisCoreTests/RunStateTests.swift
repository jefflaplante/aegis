import XCTest
@testable import AegisCore

final class RunStateTests: XCTestCase {
    func testSessionInfoCarriesTheRunAndEachSubAgents() throws {
        let frame = #"{"type":"session_info","session_key":"s","busy":true,"run":{"started_at":"2026-01-01T00:00:00Z","round":14,"max_rounds":25,"current":"Bash `go test`","step_count":21,"tasks":[{"text":"Fix it","status":"done"},{"text":"Test it","status":"doing"},{"text":"Deploy","status":"blocked","note":"no access"}],"steps":[{"tool":"Edit","summary":"path=a.go","ok":true,"at":"2026-01-01T00:01:00Z"}],"files":["a.go"],"check":"go test"},"subagents":[{"session_key":"sub","status":"running","run":{"started_at":"2026-01-01T00:00:00Z","current":"Read"}}]}"#
        guard case .sessionInfo(let info) = try WireCodec.decode(Data(frame.utf8)) else { return XCTFail("decode") }
        let run = try XCTUnwrap(info.run)
        XCTAssertEqual(run.taskCount, "2/3")
        XCTAssertEqual(run.headline, "Test it")
        XCTAssertEqual(run.started, Date(timeIntervalSince1970: 1_767_225_600))
        XCTAssertNil(run.checkOK) // a failed check: the gateway leaves false out
        XCTAssertTrue(run.worthShowing)
        let sub = try XCTUnwrap(info.subagents?.first?.run)
        XCTAssertEqual(sub.headline, "Read")
        XCTAssertNil(sub.progress)
        XCTAssertFalse(sub.worthShowing)
    }

    func testElapsed() {
        XCTAssertEqual(RunState.elapsed(45), "45s")
        XCTAssertEqual(RunState.elapsed(252), "4m 12s")
        XCTAssertEqual(RunState.elapsed(3780), "1h 03m")
        XCTAssertEqual(RunState.elapsed(-3), "0s")
    }
}
