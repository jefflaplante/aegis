import XCTest
@testable import AegisKit

/// On connecting, the app asks about each session it remembers. The
/// gateway's "Session not found" for one it no longer has is not a fault
/// to show.
@MainActor
final class StaleSessionAnswerTests: XCTestCase {
    func testAnAnswerNamingNoRequestAndNoSessionIsQuiet() {
        XCTAssertTrue(AppModel.answersARememberedSessionThatIsGone(
            code: "session_error", requestID: nil, sessionKey: "", message: "Session not found"))
        XCTAssertTrue(AppModel.answersARememberedSessionThatIsGone(
            code: "session_error", requestID: "", sessionKey: nil, message: "Session not found: no such key"))
    }

    func testAnythingTheUserDidStillShows() {
        // A send is answered by its request id.
        XCTAssertFalse(AppModel.answersARememberedSessionThatIsGone(
            code: "session_error", requestID: "req-1", sessionKey: nil, message: "Session not found"))
        // Another failure of the session, or another code.
        XCTAssertFalse(AppModel.answersARememberedSessionThatIsGone(
            code: "session_error", requestID: nil, sessionKey: nil, message: "Session is busy"))
        XCTAssertFalse(AppModel.answersARememberedSessionThatIsGone(
            code: "forbidden", requestID: nil, sessionKey: nil, message: "Session not found"))
        XCTAssertFalse(AppModel.answersARememberedSessionThatIsGone(
            code: "session_error", requestID: nil, sessionKey: "s-1", message: "Session not found"))
    }
}
