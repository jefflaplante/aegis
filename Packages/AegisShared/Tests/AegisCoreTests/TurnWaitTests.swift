import XCTest
@testable import AegisCore

final class TurnWaitTests: XCTestCase {
    private func wait(_ json: String) throws -> TurnWaitIn {
        guard case .turnWait(let f) = try WireCodec.decode(Data(json.utf8)) else {
            XCTFail("not a turn_wait")
            return TurnWaitIn(sessionKey: "", reason: "")
        }
        return f
    }

    func testReadsAndSaysEachReason() throws {
        let two = try wait(#"{"type":"turn_wait","session_key":"s","request_id":"r","reason":"model","ahead":2,"long":true,"text":"x"}"#)
        XCTAssertEqual(two.sessionKey, "s")
        XCTAssertEqual(two.requestID, "r")
        XCTAssertTrue(two.long)
        XCTAssertEqual(two.line, "Waiting for the model: 2 ahead of you")
        XCTAssertFalse(two.spoken.contains("2"))
        XCTAssertEqual(try wait(#"{"type":"turn_wait","session_key":"s","reason":"model"}"#).line, "Waiting for the model: you're next")
        XCTAssertEqual(try wait(#"{"type":"turn_wait","session_key":"s","reason":"own_chat"}"#).line, "Waiting for your other conversation to finish")
        XCTAssertEqual(try wait(#"{"type":"turn_wait","session_key":"s","reason":"provider_busy"}"#).line, "The model server is busy; trying again")
        XCTAssertEqual(try wait(#"{"type":"turn_wait","session_key":"s","reason":"model_loading"}"#).line, "The model is still loading")
        // A reason from a newer gateway: its own words.
        XCTAssertEqual(try wait(#"{"type":"turn_wait","session_key":"s","reason":"new","text":"Waiting for the sun"}"#).line, "Waiting for the sun")
        XCTAssertTrue(try wait(#"{"type":"turn_wait","session_key":"s","reason":""}"#).isOver)
    }

    func testAskedForOnlyWhenOffered() {
        XCTAssertEqual(TurnWaitNegotiation.capabilities(["a"], supports: nil), ["a"])
        XCTAssertEqual(TurnWaitNegotiation.capabilities(["a"], supports: ["turn.wait.v1"]), ["a", "turn.wait.v1"])
    }

    func testPresenceSaysTheWait() {
        var input = Presence.Input()
        input.online = true
        input.waiting = "Waiting for the model: you're next"
        XCTAssertEqual(Presence.phase(input), .thinking)
        XCTAssertEqual(Presence.status(input), "Waiting for the model: you're next")
        input.listening = true
        XCTAssertEqual(Presence.status(input), "Listening")
    }
}
