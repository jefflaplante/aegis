import XCTest
@testable import AegisCore

/// Thread sync Phase 3: which turn answers a question from the watch or
/// said aloud, and stopping deliberately.
final class AnswerRoutesTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 2_000_000)

    func testAQuestionRunAsItsOwnTurn() {
        var routes = AnswerRoutes()
        routes.asked("watch_1", threadID: "main", kind: .watch)
        XCTAssertEqual(routes.answered(by: "watch_1").map(\.requestID), ["watch_1"])
        XCTAssertEqual(
            routes.turnEnded("watch_1", .reply("Done.")),
            [.reply(requestID: "watch_1", kind: .watch, text: "Done.")])
        XCTAssertTrue(routes.questions.isEmpty)
    }

    func testAQuestionFoldedIntoAnotherDevicesTurnIsAnsweredByIt() {
        var routes = AnswerRoutes()
        routes.asked("watch_1", threadID: "main", kind: .watch)
        routes.steered("watch_1", into: "req_mac", userMessageID: "m-7")
        XCTAssertEqual(routes.question("watch_1")?.userMessageID, "m-7")
        XCTAssertTrue(routes.answered(by: "watch_1").isEmpty)
        XCTAssertEqual(routes.answered(by: "req_mac").map(\.requestID), ["watch_1"])
        XCTAssertEqual(
            routes.turnEnded("req_mac", .reply("Job C is fine.")),
            [.reply(requestID: "watch_1", kind: .watch, text: "Job C is fine.")])
    }

    func testQueuedThenRunAsItsOwnTurnKeepsItsOwnTurn() {
        var routes = AnswerRoutes()
        routes.asked("voice_1", threadID: "t1", kind: .voice)
        // `queued` changes nothing; a `steered` without a known turn
        // neither.
        routes.steered("voice_1", into: nil)
        XCTAssertEqual(routes.question("voice_1")?.turn, "voice_1")
        XCTAssertEqual(routes.turnEnded("voice_1", .reply("x")), [.reply(requestID: "voice_1", kind: .voice, text: "x")])
    }

    func testDroppedFailsAtOnce() {
        var routes = AnswerRoutes()
        routes.asked("watch_1", threadID: "main", kind: .watch)
        XCTAssertEqual(
            routes.dropped("watch_1"),
            .failed(requestID: "watch_1", kind: .watch, message: AnswerRoutes.droppedMessage))
        XCTAssertNil(routes.dropped("watch_1"))
        XCTAssertNil(routes.dropped("not_asked"))
    }

    func testCancelledOrFailedTurnFailsItsQuestions() {
        // The own turn stopped elsewhere, or a turn a question was folded
        // into: the watch is told it stopped.
        var routes = AnswerRoutes()
        routes.asked("watch_1", threadID: "main", kind: .watch)
        routes.asked("watch_2", threadID: "main", kind: .watch)
        routes.steered("watch_2", into: "watch_1")
        let ended = routes.turnEnded("watch_1", .failed("Stopped on aegis-ios."))
        XCTAssertEqual(ended, [
            .failed(requestID: "watch_1", kind: .watch, message: "Stopped on aegis-ios."),
            .failed(requestID: "watch_2", kind: .watch, message: "Stopped on aegis-ios."),
        ])
        var empty = AnswerRoutes()
        empty.asked("w", threadID: "main", kind: .watch)
        XCTAssertEqual(empty.turnEnded("w", .reply("")), [.failed(requestID: "w", kind: .watch, message: AnswerRoutes.emptyMessage)])
        XCTAssertTrue(empty.turnEnded("nothing", .reply("x")).isEmpty)
    }

    func testAfterADroppedConnectionTheTurnComingBackAnswers() {
        var routes = AnswerRoutes()
        routes.asked("watch_1", threadID: "main", kind: .watch)
        routes.connectionLost(now: t0)
        XCTAssertTrue(routes.waitingAfterLoss)
        routes.resumed("watch_1")
        XCTAssertFalse(routes.waitingAfterLoss, "caught up: answered live")
        XCTAssertTrue(routes.due(now: t0.addingTimeInterval(100), onlineSince: t0.addingTimeInterval(1)).isEmpty)
    }

    func testAfterADroppedConnectionHistoryAnswersOrItFails() {
        var routes = AnswerRoutes()
        routes.asked("watch_1", threadID: "main", kind: .watch)
        routes.connectionLost(now: t0)
        let online = t0.addingTimeInterval(5)
        XCTAssertTrue(routes.due(now: online.addingTimeInterval(AnswerRoutes.resumeGrace - 1), onlineSince: online).isEmpty)
        XCTAssertEqual(
            routes.due(now: online.addingTimeInterval(AnswerRoutes.resumeGrace), onlineSince: online),
            [.lookUp(requestID: "watch_1", threadID: "main")])
        XCTAssertTrue(routes.due(now: online.addingTimeInterval(AnswerRoutes.resumeGrace + 1), onlineSince: online).isEmpty, "once")
        XCTAssertEqual(routes.found("watch_1", reply: "Done."), .reply(requestID: "watch_1", kind: .watch, text: "Done."))
        XCTAssertTrue(routes.questions.isEmpty)

        var none = AnswerRoutes()
        none.asked("watch_1", threadID: "main", kind: .watch)
        none.connectionLost(now: t0)
        _ = none.due(now: online.addingTimeInterval(AnswerRoutes.resumeGrace), onlineSince: online)
        let late = online.addingTimeInterval(AnswerRoutes.resumeGrace + AnswerRoutes.lookUpWait)
        XCTAssertEqual(
            none.due(now: late, onlineSince: online),
            [.deliver(.failed(requestID: "watch_1", kind: .watch, message: AnswerRoutes.noReplyMessage))])
        XCTAssertTrue(none.questions.isEmpty, "removed: the watch is told and forgets it")
        XCTAssertLessThan(late.timeIntervalSince(t0), 120, "well before the watch's own two minutes")
    }

    func testAConnectionThatDoesNotComeBackFailsInGoodTime() {
        var routes = AnswerRoutes()
        routes.asked("watch_1", threadID: "main", kind: .watch)
        routes.connectionLost(now: t0)
        XCTAssertTrue(routes.due(now: t0.addingTimeInterval(AnswerRoutes.offlineLimit - 1), onlineSince: nil).isEmpty)
        XCTAssertEqual(
            routes.due(now: t0.addingTimeInterval(AnswerRoutes.offlineLimit), onlineSince: nil),
            [.deliver(.failed(requestID: "watch_1", kind: .watch, message: AnswerRoutes.offlineMessage))])
        // An online time from before the drop does not count.
        var stale = AnswerRoutes()
        stale.asked("w", threadID: "main", kind: .watch)
        stale.connectionLost(now: t0)
        XCTAssertTrue(stale.due(now: t0.addingTimeInterval(20), onlineSince: t0.addingTimeInterval(-60)).isEmpty)
        XCTAssertNil(stale.found("other", reply: "x"))
    }

    func testFoundOnlyForAQuestionThatLostItsTurn() {
        var routes = AnswerRoutes()
        routes.asked("w", threadID: "main", kind: .watch)
        XCTAssertNil(routes.found("w", reply: "x"), "still answered live")
        routes.connectionLost(now: t0)
        XCTAssertNil(routes.found("w", reply: ""), "an empty reply is no answer")
    }

    func testQuestionsAreBounded() {
        var routes = AnswerRoutes()
        for n in 0...AnswerRoutes.capacity { routes.asked("w\(n)", threadID: "main", kind: .watch) }
        XCTAssertEqual(routes.questions.count, AnswerRoutes.capacity)
        XCTAssertNil(routes.question("w0"))
        routes.reset()
        XCTAssertTrue(routes.questions.isEmpty)
    }

    func testTheReplyAfterAQuestionInTheTranscript() {
        func line(_ id: String, _ messageID: String?, user: Bool = false, text: String = "", final: Bool = true) -> TranscriptLine {
            TranscriptLine(id: id, messageID: messageID, isUser: user, isReply: !user, text: text, final: final)
        }
        let lines = [
            line("u-old", "m-1", user: true, text: "old"),
            line("a-1", "m-2", text: "old reply"),
            line("m-3", "m-3", user: true, text: "question"),  // the history row of the question
            line("a-2", nil, text: "partial", final: false),
            line("a-3", "m-4", text: "the answer"),
            line("u-next", "m-5", user: true, text: "next"),
            line("a-4", "m-6", text: "next answer"),
        ]
        XCTAssertEqual(ReplyLookup.reply(lineID: "u-watch_1", messageID: "m-3", in: lines), "the answer")
        XCTAssertNil(ReplyLookup.reply(lineID: "u-watch_1", messageID: nil, in: lines), "no line for it")
        XCTAssertNil(ReplyLookup.reply(lineID: "u-x", messageID: "m-3", in: Array(lines.prefix(4))), "no finished reply yet")
        XCTAssertNil(
            ReplyLookup.reply(lineID: "u-old", messageID: nil, in: [line("u-old", nil, user: true), line("u-2", nil, user: true), line("a", "m", text: "x")]),
            "not past the next question")
    }
}

final class StopChoiceTests: XCTestCase {
    func testStoppingAnotherDevicesTurnIsConfirmed() {
        XCTAssertFalse(StopChoice.needsConfirmation(ownTurn: true, elsewhere: false), "this device's own turn")
        XCTAssertFalse(StopChoice.needsConfirmation(ownTurn: true, elsewhere: true))
        XCTAssertTrue(StopChoice.needsConfirmation(ownTurn: false, elsewhere: true))
        XCTAssertFalse(StopChoice.needsConfirmation(ownTurn: false, elsewhere: false))
        XCTAssertTrue(StopChoice.escapeStops(ownTurn: true))
        XCTAssertFalse(StopChoice.escapeStops(ownTurn: false), "Escape never stops another device's turn")
        XCTAssertEqual(
            StopChoice.question(device: "aegis-ios", interrupt: false),
            "Stop the turn running on aegis-ios? Its unfinished reply and pending approvals are dropped.")
        XCTAssertEqual(
            StopChoice.question(device: nil, interrupt: true),
            "Interrupt the turn running on another device and send this instead? Its unfinished reply and pending approvals are dropped.")
    }

    func testStoppedHereIsSaidOnce() {
        let now = Date(timeIntervalSince1970: 3_000_000)
        let sent = now.addingTimeInterval(-2)
        XCTAssertTrue(MirrorText.stoppedHere(by: "aegis-macos", ownName: "aegis-macos", stopSentAt: sent, now: now))
        XCTAssertTrue(MirrorText.stoppedHere(by: nil, ownName: "aegis-macos", stopSentAt: sent, now: now))
        XCTAssertFalse(MirrorText.stoppedHere(by: "aegis-ios", ownName: "aegis-macos", stopSentAt: sent, now: now), "another app stopped it")
        XCTAssertFalse(MirrorText.stoppedHere(by: "aegis-macos", ownName: "aegis-macos", stopSentAt: nil, now: now), "no stop from this thread")
        XCTAssertFalse(MirrorText.stoppedHere(
            by: nil, ownName: "aegis-macos", stopSentAt: now.addingTimeInterval(-MirrorText.stopWindow), now: now))
        XCTAssertNil(MirrorText.stopNotice(by: "aegis-macos", here: true), "the stop's own answer says it")
        XCTAssertEqual(MirrorText.stopNotice(by: "aegis-ios", here: false), "Stopped on aegis-ios.")
    }

    func testSendLabel() {
        XCTAssertEqual(SendChoice.sendLabel(running: false, live: true), "Send")
        XCTAssertEqual(SendChoice.sendLabel(running: true, live: true), "Add to the running turn")
        XCTAssertEqual(SendChoice.sendLabel(running: true, live: false), "Send (waits for the running turn)")
    }
}
