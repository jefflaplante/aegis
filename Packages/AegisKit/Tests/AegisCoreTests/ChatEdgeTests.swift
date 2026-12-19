import AegisCore
import XCTest

final class ChatEdgeSwipeTests: XCTestCase {
    func testATouchThatHasHardlyMovedIsUndecided() {
        XCTAssertEqual(ChatEdgeSwipe.decide(dx: 6, dy: 2, opening: true), .undecided)
        XCTAssertEqual(ChatEdgeSwipe.decide(dx: 0, dy: 9, opening: true), .undecided)
    }

    func testAMostlySidewaysDragTheRightWayIsClaimed() {
        XCTAssertEqual(ChatEdgeSwipe.decide(dx: 12, dy: 3, opening: true), .claim)
        XCTAssertEqual(ChatEdgeSwipe.decide(dx: -12, dy: 3, opening: false), .claim)
    }

    func testAScrollIsLetGo() {
        XCTAssertEqual(ChatEdgeSwipe.decide(dx: 3, dy: 12, opening: true), .release)
        // Diagonal, but not sideways enough.
        XCTAssertEqual(ChatEdgeSwipe.decide(dx: 10, dy: 8, opening: true), .release)
    }

    func testTheWrongWayIsLetGo() {
        XCTAssertEqual(ChatEdgeSwipe.decide(dx: -12, dy: 0, opening: true), .release)
        XCTAssertEqual(ChatEdgeSwipe.decide(dx: 12, dy: 0, opening: false), .release)
    }

    func testRevealFollowsTheFingerAndStaysInRange() {
        XCTAssertEqual(ChatEdgeSwipe.reveal(travel: 100, width: 400, opening: true), 0.25, accuracy: 1e-9)
        XCTAssertEqual(ChatEdgeSwipe.reveal(travel: -100, width: 400, opening: false), 0.75, accuracy: 1e-9)
        XCTAssertEqual(ChatEdgeSwipe.reveal(travel: 900, width: 400, opening: true), 1)
        XCTAssertEqual(ChatEdgeSwipe.reveal(travel: -50, width: 400, opening: true), 0)
        XCTAssertEqual(ChatEdgeSwipe.reveal(travel: 10, width: 0, opening: false), 1)
    }

    func testPastAThirdCommits() {
        XCTAssertFalse(ChatEdgeSwipe.commits(travel: 120, velocity: 0, width: 400, opening: true))
        XCTAssertTrue(ChatEdgeSwipe.commits(travel: 140, velocity: 0, width: 400, opening: true))
        XCTAssertTrue(ChatEdgeSwipe.commits(travel: -140, velocity: 0, width: 400, opening: false))
    }

    func testAFlickCommitsAndAFlickBackDoesNot() {
        XCTAssertTrue(ChatEdgeSwipe.commits(travel: 40, velocity: 800, width: 400, opening: true))
        XCTAssertFalse(ChatEdgeSwipe.commits(travel: 300, velocity: -800, width: 400, opening: true))
        XCTAssertTrue(ChatEdgeSwipe.commits(travel: -30, velocity: -900, width: 400, opening: false))
    }
}

final class ChatPillCueTests: XCTestCase {
    func testStartingWorkRipples() {
        var cue = ChatPillCue()
        cue.phaseChanged(from: .idle, oldKey: "idle", to: .turn, newKey: "thinking", inChat: false, now: 10)
        XCTAssertTrue(cue.bursting(at: 10))
        XCTAssertTrue(cue.bursting(at: 12.9))
        XCTAssertFalse(cue.bursting(at: 13.1))
        XCTAssertFalse(cue.replyWaiting)
    }

    func testEveryChangeWithinATurnRipplesAgain() {
        var cue = ChatPillCue()
        cue.phaseChanged(from: .idle, oldKey: "idle", to: .turn, newKey: "thinking", inChat: false, now: 0)
        cue.phaseChanged(from: .turn, oldKey: "thinking", to: .turn, newKey: "writing", inChat: false, now: 5)
        XCTAssertEqual(cue.burstCount, 2)
        XCTAssertTrue(cue.bursting(at: 6))
    }

    func testTheSamePhaseIsNoChange() {
        var cue = ChatPillCue()
        cue.phaseChanged(from: .turn, oldKey: "working", to: .turn, newKey: "working", inChat: false, now: 0)
        XCTAssertEqual(cue.burstCount, 0)
        XCTAssertFalse(cue.bursting(at: 0))
    }

    func testAReplyFinishedAwayFromChatWaitsUntilChatOpens() {
        var cue = ChatPillCue()
        cue.phaseChanged(from: .turn, oldKey: "writing", to: .idle, newKey: "idle", inChat: false, now: 20)
        XCTAssertTrue(cue.replyWaiting)
        XCTAssertTrue(cue.bursting(at: 21), "one last ripple")
        cue.chatOpened()
        XCTAssertFalse(cue.replyWaiting)
    }

    func testAReplyFinishedInChatIsNotWaiting() {
        var cue = ChatPillCue()
        cue.phaseChanged(from: .turn, oldKey: "writing", to: .idle, newKey: "idle", inChat: true, now: 0)
        XCTAssertFalse(cue.replyWaiting)
    }

    func testListeningThatStopsIsNoReply() {
        var cue = ChatPillCue()
        cue.phaseChanged(from: .listening, oldKey: "listening", to: .idle, newKey: "idle", inChat: false, now: 0)
        XCTAssertFalse(cue.replyWaiting)
    }

    func testAFailureIsNoReplyAndConnectingDoesNotRipple() {
        var cue = ChatPillCue()
        cue.phaseChanged(from: .turn, oldKey: "working", to: .quiet, newKey: "fault", inChat: false, now: 0)
        cue.phaseChanged(from: .quiet, oldKey: "offline", to: .quiet, newKey: "connecting", inChat: false, now: 1)
        XCTAssertFalse(cue.replyWaiting)
        XCTAssertEqual(cue.burstCount, 0)
    }

    func testThreeRingsRunAtOnceForThreeSeconds() {
        let starts = ChatPillCue.ringStarts()
        XCTAssertEqual(starts.count, 5)
        XCTAssertEqual(starts.first, 0)
        XCTAssertEqual(starts.last ?? 0, 2.4, accuracy: 1e-9)
        XCTAssertEqual(ChatPillCue.tailSeconds, 4.2, accuracy: 1e-9)
    }
}
