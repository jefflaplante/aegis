import XCTest

@testable import AegisKit

/// What happens to the gateway connection when the app comes back to the
/// front: the cheapest check first, and nothing torn down that still
/// works.
final class ReturnPlanTests: XCTestCase {
    private func next(
        _ connection: ConnectionState, rebuilding: Bool = false, tailnet: Bool = true, socket: Bool? = nil, proxy: Bool? = nil
    ) -> ReturnPlan.Step {
        ReturnPlan.next(connection: connection, rebuilding: rebuilding, useTailnet: tailnet, socketAlive: socket, proxyAlive: proxy)
    }

    func testAnOnlineConnectionIsAskedBeforeAnythingIsTouched() {
        XCTAssertEqual(next(.online), .probeSocket)
        XCTAssertEqual(next(.online, tailnet: false), .probeSocket)
    }

    func testAConnectionThatAnswersIsKeptHoweverLongTheAppWasAway() {
        XCTAssertEqual(next(.online, socket: true), .keep)
        XCTAssertEqual(next(.online, tailnet: false, socket: true), .keep)
    }

    func testADeadSocketOnALiveNodeIsOnlyReconnected() {
        XCTAssertEqual(next(.online, socket: false), .probeProxy)
        XCTAssertEqual(next(.online, socket: false, proxy: true), .connect)
    }

    func testOnlyANodeWhoseProxyIsDeadIsRestarted() {
        XCTAssertEqual(next(.online, socket: false, proxy: false), .restartTailnet)
        XCTAssertEqual(next(.retrying(reason: "Gateway is not answering."), proxy: false), .restartTailnet)
    }

    func testAConnectionAlreadyFoundDeadSkipsThePing() {
        for state in [ConnectionState.retrying(reason: "Connection lost."), .idle, .failed(reason: "x")] {
            XCTAssertEqual(next(state), .probeProxy)
            XCTAssertEqual(next(state, proxy: true), .connect)
        }
    }

    func testOffTheTailnetThereIsNoNodeToCheck() {
        XCTAssertEqual(next(.online, tailnet: false, socket: false), .connect)
        XCTAssertEqual(next(.retrying(reason: "Connection lost."), tailnet: false), .connect)
    }

    func testAConnectionOnItsWayUpIsLeftAlone() {
        XCTAssertEqual(next(.connecting), .keep)
        XCTAssertEqual(next(.retrying(reason: "Connection lost."), rebuilding: true), .keep)
        XCTAssertEqual(next(.online, rebuilding: true), .keep)
    }

    func testBackgroundTimeIsAskedForOnlyWithAConnectionToKeep() {
        XCTAssertTrue(ReturnPlan.holdsBackgroundTime(connection: .online, configured: true, demo: false))
        XCTAssertTrue(ReturnPlan.holdsBackgroundTime(connection: .connecting, configured: true, demo: false))
        XCTAssertTrue(ReturnPlan.holdsBackgroundTime(connection: .retrying(reason: "x"), configured: true, demo: false))
        XCTAssertFalse(ReturnPlan.holdsBackgroundTime(connection: .idle, configured: true, demo: false))
        XCTAssertFalse(ReturnPlan.holdsBackgroundTime(connection: .failed(reason: "x"), configured: true, demo: false))
        XCTAssertFalse(ReturnPlan.holdsBackgroundTime(connection: .online, configured: false, demo: false))
        XCTAssertFalse(ReturnPlan.holdsBackgroundTime(connection: .online, configured: true, demo: true))
    }

    func testTheRecordOfAReturnReadsAsOneLine() {
        var record = ReturnRecord(away: 4.2)
        record.socketProbe = 0.038
        record.online = 0.04
        XCTAssertEqual(record.summary, "away 4 s, connection kept, ping 38 ms, online after 40 ms")

        record = ReturnRecord(away: 95, path: .restartedTailnet, socketProbe: 0.002, proxyProbe: 0.001, online: nil)
        XCTAssertEqual(record.summary, "away 95 s, tailnet restarted, ping 2 ms, proxy check 1 ms, not online yet")
    }

    func testAProbeOfAPortNothingListensOnSaysSoQuickly() async {
        let began = Date()
        let alive = await TailnetManager.accepts(host: "127.0.0.1", port: 9, timeout: 0.5)
        XCTAssertFalse(alive)
        XCTAssertLessThan(Date().timeIntervalSince(began), 2)
    }
}
