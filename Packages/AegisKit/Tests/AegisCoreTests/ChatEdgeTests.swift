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

    func testThreeDropsFallWithinTheBurst() {
        let starts = ChatPillCue.dropStarts
        XCTAssertEqual(starts.count, 3)
        XCTAssertEqual(starts.first, 0)
        XCTAssertTrue(starts.allSatisfy { $0 < ChatPillCue.burstSeconds })
        XCTAssertEqual(ChatPillCue.tailSeconds, 3.8, accuracy: 1e-9)
    }

    func testADropRisesQuicklyThenDiesAwayToNothing() {
        XCTAssertEqual(ChatPillCue.dropAmplitude(age: -0.1), 0)
        XCTAssertEqual(ChatPillCue.dropAmplitude(age: 0), 0)
        XCTAssertEqual(ChatPillCue.dropAmplitude(age: 0.04), 0.5, accuracy: 1e-9)
        XCTAssertEqual(ChatPillCue.dropAmplitude(age: ChatPillCue.dropRise), 1, accuracy: 1e-9)
        // Falling all the way down after the rise.
        var last = 1.0
        for step in 1...30 {
            let age = ChatPillCue.dropRise + Double(step) * (ChatPillCue.dropSeconds - ChatPillCue.dropRise) / 30
            let height = ChatPillCue.dropAmplitude(age: age)
            XCTAssertLessThan(height, last)
            last = height
        }
        XCTAssertEqual(ChatPillCue.dropAmplitude(age: ChatPillCue.dropSeconds), 0)
    }

    func testTheWaterIsFlatAheadOfTheFrontAndAfterTheRipple() {
        // Half a second in, the first front has run about 145 points.
        let front = ChatPillCue.dropFront(age: 0.5)
        XCTAssertEqual(front, 380 * 0.5 / 1.45, accuracy: 1e-9)
        let ahead = ChatPillCue.surface(r: front + 60, angle: 0.3, elapsed: 0.5, seed: 2)
        XCTAssertEqual(ahead.height, 0)
        XCTAssertEqual(ahead.slope, 0)
        // Behind the front, the water moves.
        var moved = 0.0
        for r in stride(from: front - 50, to: front - 5, by: 3) {
            let s = ChatPillCue.surface(r: r, angle: 0.3, elapsed: 0.5, seed: 2)
            moved = max(moved, abs(s.height) + abs(s.slope))
        }
        XCTAssertGreaterThan(moved, 0.1)
        // Bounded, so nothing is moved further than the effect allows.
        for r in stride(from: 0.0, to: 800, by: 7) {
            for t in stride(from: 0.0, to: ChatPillCue.tailSeconds, by: 0.13) {
                let s = ChatPillCue.surface(r: r, angle: 1, elapsed: t, seed: 5)
                XCTAssertLessThanOrEqual(abs(s.height), 3)
                XCTAssertLessThanOrEqual(abs(s.slope), 3)
            }
        }
        let after = ChatPillCue.surface(r: 120, angle: 0.3, elapsed: ChatPillCue.tailSeconds, seed: 2)
        XCTAssertEqual(after.height, 0)
    }

    func testTheRippleIsStillOnceItsLastWaveHasDiedAway() {
        XCTAssertGreaterThan(ChatPillCue.drops(elapsed: 0.5).map(\.amplitude).max() ?? 0, 0)
        XCTAssertGreaterThan(ChatPillCue.drops(elapsed: 3.0).map(\.amplitude).max() ?? 0, 0)
        XCTAssertEqual(ChatPillCue.drops(elapsed: ChatPillCue.tailSeconds).map(\.amplitude).max(), 0)
        // A drop that has not fallen yet has a negative age and no height.
        let early = ChatPillCue.drops(elapsed: 0.5)
        XCTAssertLessThan(early[2].age, 0)
        XCTAssertEqual(early[2].amplitude, 0)
    }
}
