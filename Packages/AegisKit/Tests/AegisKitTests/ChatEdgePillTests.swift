@testable import AegisKit
import AegisCore
import AegisDesign
import SwiftUI
import XCTest

final class ChatEdgePillTests: XCTestCase {
    func testThePillTakesTheAvatarsColour() {
        XCTAssertEqual(ChatEdgePill.colour(phase: .idle, replyWaiting: false), Palette.accent)
        XCTAssertEqual(ChatEdgePill.colour(phase: .thinking, replyWaiting: false), Color(hex: 0xB58CFF))
        XCTAssertEqual(ChatEdgePill.colour(phase: .writing, replyWaiting: false), Color(hex: 0x6FA8FF))
        XCTAssertEqual(ChatEdgePill.colour(phase: .speaking, replyWaiting: false), Palette.pink)
        XCTAssertEqual(ChatEdgePill.colour(phase: .listening, replyWaiting: false), Palette.ok)
    }

    func testAWaitingReplyIsOkUntilWorkStartsAgain() {
        XCTAssertEqual(ChatEdgePill.colour(phase: .idle, replyWaiting: true), Palette.ok)
        XCTAssertEqual(ChatEdgePill.colour(phase: .thinking, replyWaiting: true), Palette.violet)
    }

    func testEveryPhaseHasAPillActivity() {
        XCTAssertEqual(CorePhase.idle.pillActivity, .idle)
        XCTAssertEqual(CorePhase.listening.pillActivity, .listening)
        for phase in [CorePhase.thinking, .working, .writing, .speaking] {
            XCTAssertEqual(phase.pillActivity, .turn)
        }
        for phase in [CorePhase.offline, .connecting, .fault] {
            XCTAssertEqual(phase.pillActivity, .quiet)
        }
        XCTAssertEqual(Set(CorePhase.allCases.map(\.pillKey)).count, CorePhase.allCases.count)
    }
}
