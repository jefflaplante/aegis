@testable import AegisScene
import XCTest
@testable import AegisKit

final class MediaRetryTests: XCTestCase {
    func testAPictureIsAskedForAgainUnlessTheGatewayRefusedIt() {
        // Before the connection is up, and when the network fails.
        XCTAssertTrue(MediaRetry.worthwhile(after: MediaAPIError.notConnected))
        XCTAssertTrue(MediaRetry.worthwhile(after: URLError(.cannotConnectToHost)))
        XCTAssertTrue(MediaRetry.worthwhile(after: MediaAPIError.http(503)))
        XCTAssertTrue(MediaRetry.worthwhile(after: MediaAPIError.http(0)))
        // The gateway's own no stands.
        for code in [403, 404, 413, 415] {
            XCTAssertFalse(MediaRetry.worthwhile(after: MediaAPIError.http(code)), "\(code)")
        }
        XCTAssertFalse(MediaRetry.worthwhile(after: MediaAPIError.badID))
        XCTAssertFalse(MediaRetry.worthwhile(after: MediaAPIError.badEndpoint))
        XCTAssertEqual(MediaAPIError.notConnected.errorDescription, "Not connected to the gateway yet.")
        XCTAssertFalse(MediaRetry.waits.isEmpty)
    }
}
