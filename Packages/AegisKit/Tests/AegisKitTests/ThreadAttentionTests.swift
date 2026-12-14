import XCTest
@testable import AegisKit

final class ThreadAttentionTests: XCTestCase {
    func testAnApprovalWaitsWhetherOrNotTheThreadIsRead() {
        XCTAssertTrue(ThreadInfo.needsAttention(unread: false, asked: false, approvalWaiting: true))
        XCTAssertTrue(ThreadInfo.needsAttention(unread: true, asked: false, approvalWaiting: true))
    }

    func testOnlyAnUnreadQuestionWaits() {
        XCTAssertTrue(ThreadInfo.needsAttention(unread: true, asked: true, approvalWaiting: false))
        // A reply that only says something is news, not a wait.
        XCTAssertFalse(ThreadInfo.needsAttention(unread: true, asked: false, approvalWaiting: false))
        // Read: the question has been seen.
        XCTAssertFalse(ThreadInfo.needsAttention(unread: false, asked: true, approvalWaiting: false))
    }

    func testTheBarBringsOnlyANewWaitIntoView() {
        XCTAssertEqual(ThreadInfo.newlyWaiting(before: [], now: ["a"]), "a")
        XCTAssertEqual(ThreadInfo.newlyWaiting(before: ["a"], now: ["a", "b"]), "b")
        // One fewer, or the same in another order: nothing moves.
        XCTAssertNil(ThreadInfo.newlyWaiting(before: ["a", "b"], now: ["b"]))
        XCTAssertNil(ThreadInfo.newlyWaiting(before: ["a", "b"], now: ["b", "a"]))
    }
}
