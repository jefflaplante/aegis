import XCTest
@testable import AegisCore

/// Thread sync Phase 3: approval cards on every device.
final class ApprovalCardTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func card(_ cards: ApprovalCards, _ code: String = "AB12CD") -> ApprovalCard {
        cards.card(code) ?? ApprovalCard(
            code: "", sessionKey: "", text: "", truncated: false, by: nil, turn: nil, state: .closed,
            settled: false, alreadyAnswered: false, result: nil, doneAt: nil)
    }

    private func prompted(turn: String? = "req_9", truncated: Bool = false) -> ApprovalCards {
        var cards = ApprovalCards()
        cards.prompt(code: "AB12CD", sessionKey: "s1", text: "APPROVAL NEEDED [AB12CD]", by: "aegis-mac", turn: turn, truncated: truncated)
        return cards
    }

    func testOneCardPerCode() {
        var cards = prompted()
        cards.prompt(code: "AB12CD", sessionKey: "s1", text: "again", by: nil)
        XCTAssertEqual(cards.cards.count, 1)
        XCTAssertEqual(card(cards).text, "APPROVAL NEEDED [AB12CD]")
        XCTAssertTrue(cards.cards(in: "s2").isEmpty)
        cards.prompt(code: "", sessionKey: "s1", text: "no code", by: nil)
        XCTAssertEqual(cards.cards.count, 1, "no code, no card")
        cards.clear()
        XCTAssertTrue(cards.cards.isEmpty, "a new identity sees none")
    }

    func testApprovedHereThenRunningThenDone() {
        var cards = prompted()
        XCTAssertTrue(card(cards).canApprove(live: true))
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Waiting for an answer")
        XCTAssertEqual(cards.answer("AB12CD", approve: true, live: true), "yes AB12CD")
        XCTAssertNil(cards.answer("AB12CD", approve: false, live: true), "answered once")
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Approving\u{2026}")
        // The "yes" bound: the prompt is closed at once, the action runs.
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-macos", resolving: true, ownName: "aegis-macos", now: t0)
        XCTAssertEqual(card(cards).state, .resolving(by: "aegis-macos"))
        XCTAssertNil(card(cards).doneAt, "still running: stays on screen")
        XCTAssertFalse(card(cards).alreadyAnswered, "this device's answer won")
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Approved on aegis-macos, running\u{2026}")
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-macos", ownName: "aegis-macos", now: t0)
        XCTAssertEqual(card(cards).state, .approved(by: "aegis-macos"))
        XCTAssertEqual(card(cards).doneAt, t0)
        // A late resolving frame never undoes the final state.
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-macos", resolving: true)
        XCTAssertEqual(card(cards).state, .approved(by: "aegis-macos"))
        XCTAssertNil(cards.answer("AB12CD", approve: true, live: true))
    }

    func testASecondAnswerIsAlreadyAnsweredNotAnError() {
        var cards = prompted()
        _ = cards.answer("AB12CD", approve: false, live: true)
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-ios", resolving: true, ownName: "aegis-macos")
        XCTAssertTrue(card(cards).alreadyAnswered)
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Already answered. Approved on aegis-ios, running\u{2026}")
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-ios", ownName: "aegis-macos")
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Already answered. Approved on aegis-ios")
        var typed = prompted()
        typed.typed("no ab12cd", live: true)
        XCTAssertEqual(card(typed).state, .answering(approve: false))
        typed.answerFailed("AB12CD")
        XCTAssertTrue(card(typed).canAnswer(live: true), "open again when the reply could not be sent")
    }

    func testEveryWayAPromptEnds() {
        var cards = ApprovalCards()
        for code in ["DE12NY", "EX12PD", "ST12OP", "BA12DR", "UN12KN"] {
            cards.prompt(code: code, sessionKey: "s1", text: "APPROVAL NEEDED", by: nil)
        }
        cards.resolved(code: "DE12NY", decision: "denied", by: "aegis-ios")
        cards.resolved(code: "EX12PD", decision: "expired", by: nil)
        cards.resolved(code: "ST12OP", decision: "denied", by: nil, reason: "turn_stopped")
        cards.resolved(code: "BA12DR", decision: "denied", by: nil, reason: "too_many_bad_replies")
        cards.resolved(code: "UN12KN", decision: "later", by: nil)
        XCTAssertEqual(ApprovalCards.line(card(cards, "DE12NY")), "Denied on aegis-ios")
        XCTAssertEqual(ApprovalCards.line(card(cards, "EX12PD")), "Expired")
        XCTAssertEqual(ApprovalCards.line(card(cards, "ST12OP")), "Cancelled: the turn was stopped")
        XCTAssertEqual(ApprovalCards.line(card(cards, "BA12DR")), "Cancelled: too many wrong codes")
        XCTAssertEqual(ApprovalCards.line(card(cards, "UN12KN")), "Answered")
        XCTAssertTrue(cards.cards.allSatisfy { !$0.isOpen && $0.settled && $0.doneAt != nil })
        cards.resolved(code: "ZZ99ZZ", decision: "approved", by: nil)
        XCTAssertNil(cards.card("ZZ99ZZ"), "a joiner that was not sent the prompt ignores it")
    }

    func testStoppedTurnResolvedBeforeTheCancelledEnd() {
        var cards = prompted()
        cards.resolved(code: "AB12CD", decision: "denied", by: nil, reason: "turn_stopped")
        cards.turnStopped("req_9")
        XCTAssertEqual(card(cards).state, .cancelled(reason: "turn_stopped"))
        XCTAssertTrue(card(cards).settled)
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Cancelled: the turn was stopped")
    }

    func testStoppedTurnResolvedAfterTheCancelledEnd() {
        var cards = prompted()
        cards.turnStopped("req_9")
        XCTAssertFalse(card(cards).canAnswer(live: true), "closed at the stop: no Approve on a revoked prompt")
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Cancelled: the turn was stopped")
        XCTAssertNil(cards.answer("AB12CD", approve: true, live: true))
        cards.resolved(code: "AB12CD", decision: "denied", by: nil, reason: "turn_stopped")
        XCTAssertEqual(card(cards).state, .cancelled(reason: "turn_stopped"))
        XCTAssertTrue(card(cards).settled)
        var other = prompted(turn: "req_other")
        other.turnStopped("req_9")
        XCTAssertTrue(card(other).isOpen, "another turn's stop")
        var bound = prompted()
        bound.resolved(code: "AB12CD", decision: "approved", by: "aegis-ios", resolving: true)
        bound.turnStopped("req_9")
        XCTAssertEqual(card(bound).state, .resolving(by: "aegis-ios"))
    }

    func testAPromptOutsideATurnIsClosedOnlyByItsOwnResolution() {
        // A prompt without seq is tied to no turn: no stop closes it.
        var cards = prompted(turn: nil)
        cards.turnStopped("req_9")
        cards.turnStopped("")
        XCTAssertTrue(card(cards).isOpen)
        cards.resolved(code: "AB12CD", decision: "expired", by: nil)
        XCTAssertEqual(card(cards).state, .expired)
    }

    func testResultNoticeGoesOnItsCard() {
        var cards = prompted()
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-ios")
        XCTAssertTrue(cards.result(code: "AB12CD", text: "Approved (AB12CD) and done: Send the mail"))
        XCTAssertEqual(card(cards).result, "Approved (AB12CD) and done: Send the mail")
        XCTAssertEqual(card(cards).state, .approved(by: "aegis-ios"))
        XCTAssertFalse(cards.result(code: "QQ11QQ", text: "Denied (QQ11QQ): x"), "no card: a notice as before")
        var early = prompted()
        XCTAssertTrue(early.result(code: "AB12CD", text: "Denied (AB12CD): x. Nothing was done."))
        XCTAssertFalse(card(early).canAnswer(live: true))
        XCTAssertEqual(card(early).state, .closed)
        early.resolved(code: "AB12CD", decision: "denied", by: "aegis-ios")
        XCTAssertEqual(card(early).state, .denied(by: "aegis-ios"))
        XCTAssertEqual(card(early).result, "Denied (AB12CD): x. Nothing was done.")
    }

    func testAShortenedPromptOffersDenyOnly() {
        var cards = prompted(truncated: true)
        XCTAssertTrue(card(cards).canAnswer(live: true))
        XCTAssertFalse(card(cards).canApprove(live: true), "the cut part is the end of what would run")
        XCTAssertNil(cards.answer("AB12CD", approve: true, live: true))
        XCTAssertEqual(
            ApprovalCards.line(card(cards)),
            "The request was shortened here. Approve it on the device that started it, or deny.")
        // A whole copy of the same prompt: Approve again.
        cards.prompt(code: "AB12CD", sessionKey: "s1", text: "APPROVAL NEEDED [AB12CD] whole", by: "aegis-mac")
        XCTAssertTrue(card(cards).canApprove(live: true))
        XCTAssertEqual(card(cards).text, "APPROVAL NEEDED [AB12CD] whole")
        // A cut copy never replaces a whole one.
        cards.prompt(code: "AB12CD", sessionKey: "s1", text: "cut", by: nil, truncated: true)
        XCTAssertTrue(card(cards).canApprove(live: true))
        var deny = prompted(truncated: true)
        XCTAssertEqual(deny.answer("AB12CD", approve: false, live: true), "no AB12CD")
    }

    func testAnsweredFromAnyLiveConnectionOfTheSignIn() {
        var cards = prompted()
        _ = cards.answer("AB12CD", approve: true, live: true)
        cards.connectionLost()
        XCTAssertEqual(card(cards).state, .open, "an answer on its way is not known to have arrived")
        // The reconnected connection is live: the gateway takes its answer.
        XCTAssertTrue(card(cards).canApprove(live: true))
        // Not live (an older gateway after a reconnect): no buttons.
        XCTAssertFalse(card(cards).canAnswer(live: false))
        XCTAssertEqual(ApprovalCards.line(card(cards), live: false), "Not answerable from this connection")
        XCTAssertNil(cards.answer("AB12CD", approve: false, live: false))
        cards.typed("yes AB12CD", live: false)
        XCTAssertEqual(card(cards).state, .open)
        var done = prompted()
        done.resolved(code: "AB12CD", decision: "expired", by: nil)
        done.connectionLost()
        done.prompt(code: "AB12CD", sessionKey: "s1", text: "again", by: nil)
        XCTAssertEqual(card(done).state, .expired, "a settled card stays settled")
    }

    func testDoneCardsLeaveAfterAWhileOrWhenClosed() {
        var cards = prompted()
        cards.prompt(code: "CD34EF", sessionKey: "s1", text: "x", by: nil)
        cards.resolved(code: "AB12CD", decision: "denied", by: nil, now: t0)
        XCTAssertTrue(cards.lingering)
        XCTAssertFalse(cards.prune(now: t0.addingTimeInterval(ApprovalCards.doneLinger - 1)))
        XCTAssertTrue(cards.prune(now: t0.addingTimeInterval(ApprovalCards.doneLinger)))
        XCTAssertNil(cards.card("AB12CD"))
        XCTAssertNotNil(cards.card("CD34EF"), "an open card never leaves by itself")
        XCTAssertFalse(cards.lingering)
        cards.dismiss("CD34EF")
        XCTAssertNotNil(cards.card("CD34EF"), "an open card cannot be closed by hand")
        cards.resolved(code: "CD34EF", decision: "expired", by: nil)
        cards.dismiss("CD34EF")
        XCTAssertNil(cards.card("CD34EF"))
    }

    func testEvictionDropsDoneCardsNeverOpenOnes() {
        var cards = ApprovalCards()
        cards.prompt(code: "DONE01", sessionKey: "s1", text: "x", by: nil)
        cards.resolved(code: "DONE01", decision: "denied", by: nil)
        cards.prompt(code: "RUN001", sessionKey: "s1", text: "x", by: nil)
        cards.resolved(code: "RUN001", decision: "approved", by: nil, resolving: true)
        for n in 0..<(ApprovalCards.maxCards - 1) { cards.prompt(code: "OPEN\(n)", sessionKey: "s1", text: "x", by: nil) }
        XCTAssertEqual(cards.cards.count, ApprovalCards.maxCards + 1 - 1, "the done card went first")
        XCTAssertNil(cards.card("DONE01"))
        XCTAssertNotNil(cards.card("RUN001"), "an action still running is never dropped")
        for n in 0..<5 { cards.prompt(code: "MORE\(n)", sessionKey: "s1", text: "x", by: nil) }
        XCTAssertEqual(cards.cards.count, ApprovalCards.maxCards + 5, "all waiting: none dropped")
        XCTAssertNotNil(cards.card("OPEN0"))
    }

    func testTheStripShowsTheNewestFewAndHowManyMore() {
        var cards = ApprovalCards()
        for n in 0..<5 { cards.prompt(code: "C\(n)AAAA", sessionKey: "s1", text: "x", by: nil) }
        cards.prompt(code: "OTHER1", sessionKey: "s2", text: "x", by: nil)
        let few = cards.visible(in: "s1", expanded: false)
        XCTAssertEqual(few.cards.map(\.code), ["C2AAAA", "C3AAAA", "C4AAAA"])
        XCTAssertEqual(few.more, 2)
        let all = cards.visible(in: "s1", expanded: true)
        XCTAssertEqual(all.cards.count, 5)
        XCTAssertEqual(all.more, 0)
        XCTAssertEqual(cards.visible(in: "s2", expanded: false).more, 0)
    }

    func testPromptOrResultNotice() {
        XCTAssertTrue(ApprovalNotice.isPrompt(text: "anything", live: LiveFields(seq: 4)), "a frame of the turn")
        XCTAssertTrue(ApprovalNotice.isPrompt(text: "anything", live: LiveFields(mirror: true)), "mirrored")
        XCTAssertTrue(ApprovalNotice.isPrompt(text: "APPROVAL NEEDED [AB12CD]\nSend mail", live: LiveFields(approvalCode: "AB12CD")))
        XCTAssertFalse(ApprovalNotice.isPrompt(text: "Approved (AB12CD) and done: Send mail", live: LiveFields(approvalCode: "AB12CD")))
        XCTAssertFalse(ApprovalNotice.isPrompt(text: "Cancelled (AB12CD): x", live: nil))
    }

    // MARK: Expiry

    func testACardCountsDownToTheGatewaysExpiry() {
        var cards = ApprovalCards()
        let text = "APPROVAL NEEDED [AB12CD]\nRun the chain\n\nReply \"YES AB12CD\" to approve or \"NO AB12CD\" to cancel. Expires in 5m0s (13:51:02)."
        cards.prompt(code: "AB12CD", sessionKey: "s1", text: text, by: nil, expiresAt: t0.addingTimeInterval(300))
        let open = card(cards)
        XCTAssertEqual(open.countdown(now: t0), "Expires in 5:00")
        XCTAssertEqual(open.countdown(now: t0.addingTimeInterval(28.2)), "Expires in 4:32")
        XCTAssertEqual(open.countdown(now: t0.addingTimeInterval(299.5)), "Expires in 0:01")
        XCTAssertEqual(open.countdown(now: t0.addingTimeInterval(301)), "Expiring\u{2026}")
        // The static sentence is not shown beside the live one.
        XCTAssertTrue(open.shownText.hasSuffix("to cancel."))
        XCTAssertFalse(open.shownText.contains("5m0s"))
        XCTAssertEqual(open.text, text, "the prompt itself is kept whole")

        cards.resolved(code: "AB12CD", decision: "expired", by: nil, ownName: "aegis-macos", now: t0)
        XCTAssertNil(card(cards).countdown(now: t0), "nothing counts down once it is over")
    }

    func testAnOlderGatewaysPromptIsShownAsWritten() {
        var cards = ApprovalCards()
        let text = "APPROVAL NEEDED [AB12CD]\nSend mail. Expires in 5m0s (13:51:02)."
        cards.prompt(code: "AB12CD", sessionKey: "s1", text: text, by: nil)
        XCTAssertNil(card(cards).countdown(now: t0))
        XCTAssertEqual(card(cards).shownText, text)
        // A catch-up that knows the time adds it.
        cards.prompt(code: "AB12CD", sessionKey: "s1", text: text, by: nil, expiresAt: t0.addingTimeInterval(90))
        XCTAssertEqual(card(cards).countdown(now: t0), "Expires in 1:30")
    }

    func testTheExpiryIsReadFromThePromptFrame() throws {
        let frame = #"{"type":"command_response","session_key":"s1","command":"approval","response":"APPROVAL NEEDED [AB12CD]","approval_code":"AB12CD","approval_expires_at":"2026-01-01T10:05:00Z"}"#
        guard case .commandResponse(let f) = try WireCodec.decode(Data(frame.utf8)) else { return XCTFail("not a command_response") }
        XCTAssertEqual(f.live?.approvalExpiresAt, Date(timeIntervalSince1970: 1_767_261_900))
        XCTAssertNil(LiveFields.read(Data(#"{"approval_expires_at":"soon"}"#.utf8)), "an unreadable time is no time")
    }

    func testAConfirmNeedsASecondTapNotADoubleClick() {
        XCTAssertFalse(ConfirmTap.confirms(armedAt: t0, now: t0.addingTimeInterval(0.2)))
        XCTAssertTrue(ConfirmTap.confirms(armedAt: t0, now: t0.addingTimeInterval(0.8)))
    }
}
