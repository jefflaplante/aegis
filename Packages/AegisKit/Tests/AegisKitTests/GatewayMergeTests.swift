import AegisFitness
import Foundation
import XCTest
@testable import AegisKit

/// What Conduit's answers mean to a merge.
final class GatewayMergeTests: XCTestCase {
    private func failure(_ status: Int, _ body: String = "", retryAfter: TimeInterval? = nil) -> MergeFailure? {
        do {
            _ = try GatewayMergeEnd.answer(status: status, data: Data(body.utf8), retryAfter: retryAfter)
            return nil
        } catch { return error as? MergeFailure }
    }

    func testTheAddressOfACall() {
        XCTAssertEqual(GatewayMergeEnd.path(.fuel, "merge_plan"), "api/plugins/fuel/call/merge_plan")
    }

    func testAnswersAndRefusals() throws {
        XCTAssertEqual(try GatewayMergeEnd.answer(status: 200, data: Data("{}".utf8)), Data("{}".utf8))
        XCTAssertEqual(
            failure(422, #"{"error":"start again: page 2 is missing","code":"plugin_failed"}"#), .refused("start again: page 2 is missing"))
        XCTAssertEqual(failure(413), .tooLarge)
        XCTAssertEqual(failure(403, #"{"error":"owner only"}"#), .notAllowed("owner only"))
    }

    func testAFullBucketSaysHowLongToWait() {
        XCTAssertEqual(failure(429, "", retryAfter: 4), .busy(4))
        XCTAssertEqual(failure(429), .busy(1))
        XCTAssertEqual(failure(429, "", retryAfter: 9_000), .busy(30))
    }

    /// The seconds are the ones the entry has now.
    func testAPluginStoppedByItsTimeLimit() {
        let body = #"{"code":"plugin_timeout","error":"the plugin was stopped after 30 seconds, the timeout_seconds of its entry"}"#
        XCTAssertEqual(failure(504, body), .timedOut(30))
        XCTAssertEqual(failure(504, "<html>gateway timeout</html>"), .timedOut(nil))
    }

    /// An older Conduit answers with a plain 404, a newer one says what is
    /// missing.
    func testMissingTools() {
        XCTAssertEqual(failure(404, "404 page not found\n"), .missing(nil))
        XCTAssertEqual(failure(404, #"{"error":"no such plugin is loaded"}"#), .missing("no such plugin is loaded"))
    }

    /// Whether these were done is not known, so they are never a refusal.
    func testNoAnswerIsNotARefusal() {
        for status in [500, 502, 503] {
            guard case .unreachable = failure(status) else { return XCTFail("\(status)") }
        }
    }
}
