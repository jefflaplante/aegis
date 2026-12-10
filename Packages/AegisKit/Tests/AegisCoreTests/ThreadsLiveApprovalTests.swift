import XCTest
@testable import AegisCore

/// Thread sync Phase 3: approval cards on every device.
final class ApprovalCardTests: XCTestCase {
    private func card(_ cards: ApprovalCards, _ code: String = "AB12CD") -> ApprovalCard {
        cards.card(code) ?? ApprovalCard(
            code: "", sessionKey: "", text: "", truncated: false, by: nil, turn: nil, state: .closed, shownHere: false,
            settled: false, alreadyAnswered: false, result: nil)
    }

    private func prompted(turn: String? = "req_9") -> ApprovalCards {
        var cards = ApprovalCards()
        cards.prompt(code: "AB12CD", sessionKey: "s1", text: "APPROVAL NEEDED [AB12CD]", by: "aegis-mac", turn: turn)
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
        for n in 0..<30 { cards.prompt(code: "C\(n)", sessionKey: "s1", text: "x", by: nil) }
        XCTAssertEqual(cards.cards.count, ApprovalCards.maxCards)
        cards.clear()
        XCTAssertTrue(cards.cards.isEmpty, "a new identity sees none")
    }

    func testApprovedHereThenRunningThenDone() {
        var cards = prompted()
        XCTAssertTrue(card(cards).isOpen)
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Waiting for an answer")
        XCTAssertEqual(cards.answer("AB12CD", approve: true), "yes AB12CD")
        XCTAssertNil(cards.answer("AB12CD", approve: false), "answered once")
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Approving\u{2026}")
        // The "yes" bound: the prompt is closed at once, the action runs.
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-macos", resolving: true, ownName: "aegis-macos")
        XCTAssertEqual(card(cards).state, .resolving(by: "aegis-macos"))
        XCTAssertFalse(card(cards).isOpen)
        XCTAssertFalse(card(cards).alreadyAnswered, "this device's answer won")
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Approved on aegis-macos, running\u{2026}")
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-macos", ownName: "aegis-macos")
        XCTAssertEqual(card(cards).state, .approved(by: "aegis-macos"))
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Approved on aegis-macos")
        // A late resolving frame never undoes the final state.
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-macos", resolving: true)
        XCTAssertEqual(card(cards).state, .approved(by: "aegis-macos"))
        XCTAssertNil(cards.answer("AB12CD", approve: true))
    }

    func testASecondAnswerIsAlreadyAnsweredNotAnError() {
        var cards = prompted()
        _ = cards.answer("AB12CD", approve: false)
        // Another device's "yes" bound first; this device's "no" is
        // answered with the ticket's state.
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-ios", resolving: true, ownName: "aegis-macos")
        XCTAssertTrue(card(cards).alreadyAnswered)
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Already answered. Approved on aegis-ios, running\u{2026}")
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-ios", ownName: "aegis-macos")
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Already answered. Approved on aegis-ios")
        // Typed: the same.
        var typed = prompted()
        typed.typed("no ab12cd")
        XCTAssertEqual(card(typed).state, .answering(approve: false))
        typed.answerFailed("AB12CD")
        XCTAssertTrue(card(typed).isOpen, "open again when the reply could not be sent")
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
        XCTAssertTrue(cards.cards.allSatisfy { !$0.isOpen && $0.settled })
        // A code without a card (a joiner that was not sent the prompt).
        cards.resolved(code: "ZZ99ZZ", decision: "approved", by: nil)
        XCTAssertNil(cards.card("ZZ99ZZ"))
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
        XCTAssertFalse(card(cards).isOpen, "closed at the stop: no Approve on a revoked prompt")
        XCTAssertEqual(ApprovalCards.line(card(cards)), "Cancelled: the turn was stopped")
        XCTAssertNil(cards.answer("AB12CD", approve: true))
        cards.resolved(code: "AB12CD", decision: "denied", by: nil, reason: "turn_stopped")
        XCTAssertEqual(card(cards).state, .cancelled(reason: "turn_stopped"))
        XCTAssertTrue(card(cards).settled)
        // A stop never touches another turn's card, nor one already bound.
        var other = prompted(turn: "req_other")
        other.turnStopped("req_9")
        XCTAssertTrue(card(other).isOpen)
        var bound = prompted()
        bound.resolved(code: "AB12CD", decision: "approved", by: "aegis-ios", resolving: true)
        bound.turnStopped("req_9")
        XCTAssertEqual(card(bound).state, .resolving(by: "aegis-ios"))
    }

    func testResultNoticeGoesOnItsCard() {
        var cards = prompted()
        cards.resolved(code: "AB12CD", decision: "approved", by: "aegis-ios")
        XCTAssertTrue(cards.result(code: "AB12CD", text: "Approved (AB12CD) and done: Send the mail"))
        XCTAssertEqual(card(cards).result, "Approved (AB12CD) and done: Send the mail")
        XCTAssertEqual(card(cards).state, .approved(by: "aegis-ios"))
        XCTAssertFalse(cards.result(code: "QQ11QQ", text: "Denied (QQ11QQ): x"), "no card: a notice as before")

        // The notice before the final state: the card closes, then settles.
        var early = prompted()
        XCTAssertTrue(early.result(code: "AB12CD", text: "Denied (AB12CD): x. Nothing was done."))
        XCTAssertFalse(card(early).isOpen)
        XCTAssertEqual(card(early).state, .closed)
        early.resolved(code: "AB12CD", decision: "denied", by: "aegis-ios")
        XCTAssertEqual(card(early).state, .denied(by: "aegis-ios"))
        XCTAssertEqual(card(early).result, "Denied (AB12CD): x. Nothing was done.")
    }

    func testOnlyAPromptThisConnectionWasShownIsAnswerable() {
        var cards = prompted()
        _ = cards.answer("AB12CD", approve: true)
        cards.connectionLost()
        XCTAssertEqual(card(cards).state, .open)
        XCTAssertFalse(card(cards).isOpen, "shown on the connection that dropped")
        XCTAssertNil(cards.answer("AB12CD", approve: true))
        cards.typed("yes AB12CD")
        XCTAssertEqual(card(cards).state, .open, "a typed reply goes as text; the card is not answered from here")
        XCTAssertEqual(
            ApprovalCards.line(card(cards)), "Shown before reconnecting; answerable here once it is shown again")
        // The catch-up shows it again, cut to 4 KiB; then whole.
        cards.prompt(code: "AB12CD", sessionKey: "s1", text: "APPROVAL NEEDED [AB12CD] cut", by: "aegis-mac", truncated: true)
        XCTAssertTrue(card(cards).isOpen)
        XCTAssertEqual(card(cards).text, "APPROVAL NEEDED [AB12CD]", "the whole text is kept")
        var cut = ApprovalCards()
        cut.prompt(code: "AB12CD", sessionKey: "s1", text: "part", by: nil, truncated: true)
        cut.prompt(code: "AB12CD", sessionKey: "s1", text: "whole", by: nil)
        XCTAssertEqual(card(cut).text, "whole")
        XCTAssertFalse(card(cut).truncated)
        // A settled card stays settled across a reconnect.
        var done = prompted()
        done.resolved(code: "AB12CD", decision: "expired", by: nil)
        done.connectionLost()
        done.prompt(code: "AB12CD", sessionKey: "s1", text: "again", by: nil)
        XCTAssertEqual(card(done).state, .expired)
    }

    func testPromptOrResultNotice() {
        XCTAssertTrue(ApprovalNotice.isPrompt(text: "anything", live: LiveFields(seq: 4)), "a frame of the turn")
        XCTAssertTrue(ApprovalNotice.isPrompt(text: "anything", live: LiveFields(mirror: true)), "mirrored")
        XCTAssertTrue(ApprovalNotice.isPrompt(text: "APPROVAL NEEDED [AB12CD]\nSend mail", live: LiveFields(approvalCode: "AB12CD")))
        XCTAssertFalse(ApprovalNotice.isPrompt(text: "Approved (AB12CD) and done: Send mail", live: LiveFields(approvalCode: "AB12CD")))
        XCTAssertFalse(ApprovalNotice.isPrompt(text: "Cancelled (AB12CD): x", live: nil))
    }
}
