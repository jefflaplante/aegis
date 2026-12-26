import AegisCore
@testable import AegisScene
import XCTest
@testable import AegisKit

// Rows that are skipped while their data is unchanged (`.equatable()`):
// what they count as the same, and what they must not.

final class ViewEqualityTests: XCTestCase {
    func testAChatRowIsItsItem() {
        let item = ChatItem(id: "a", role: .assistant, text: "Hello", streaming: true)
        var grown = item
        grown.text += " there"
        // A closure made anew each time does not make a new row.
        XCTAssertEqual(ChatRow(item: item) { _ in }, ChatRow(item: item) { _ in })
        XCTAssertNotEqual(ChatRow(item: item) { _ in }, ChatRow(item: grown) { _ in })
        XCTAssertNotEqual(ChatRow(item: item) { _ in }, ChatRow(item: item))
        var cut = item
        cut.fullLength = 9000
        XCTAssertNotEqual(ChatRow(item: item), ChatRow(item: cut))
    }

    func testASceneNodeViewIsItsNode() throws {
        func node(_ label: String) throws -> SceneNode {
            try XCTUnwrap(SceneNode(.object([
                "type": .string("stack"),
                "children": .array([.object(["type": .string("action"), "label": .string(label), "action_id": .string("go")])]),
            ])))
        }
        XCTAssertEqual(SceneNodeView(node: try node("Run")), SceneNodeView(node: try node("Run")))
        // A change anywhere under a node makes it another view.
        XCTAssertNotEqual(SceneNodeView(node: try node("Run")), SceneNodeView(node: try node("Stop")))
    }

    func testAnEntityFaceComparesEverythingItDraws() {
        let spec = EntityNodeSpec(entity: "light.kitchen_ceiling")
        let on = EntityState(id: spec.entity, state: "on", attributes: ["brightness": .number(60)], capabilities: ["on_off", "brightness"])
        var dimmer = on
        dimmer.attributes["brightness"] = .number(20)
        func face(
            _ state: EntityState?, pending: Bool = false, busy: Bool = false, notice: EntityNotice? = nil,
            awaiting: Bool = false, tone: Tone? = nil
        ) -> EntityFace {
            EntityFace(
                spec: spec, tone: tone, state: state, reported: state, pending: pending, busy: busy, notice: notice,
                awaitingAnswer: awaiting, actions: nil)
        }
        XCTAssertEqual(face(on), face(on))
        XCTAssertEqual(EntityStyled(face: face(on)), EntityStyled(face: face(on)))
        XCTAssertNotEqual(EntityStyled(face: face(on)), EntityStyled(face: face(dimmer)))
        XCTAssertNotEqual(face(on), face(nil))
        XCTAssertNotEqual(face(on), face(on, pending: true))
        XCTAssertNotEqual(face(on), face(on, busy: true))
        XCTAssertNotEqual(face(on), face(on, notice: EntityNotice(entity: spec.entity, text: "Not sent")))
        XCTAssertNotEqual(face(on), face(on, awaiting: true))
        XCTAssertNotEqual(face(on), face(on, tone: .warn))
        XCTAssertNotEqual(face(on), EntityFace.idle(EntityNodeSpec(entity: "light.hall"), tone: nil))
        // What is guessed over the report is part of the face too.
        XCTAssertNotEqual(
            face(on),
            EntityFace(spec: spec, tone: nil, state: dimmer, reported: on, pending: false, busy: false, notice: nil, actions: nil))
    }

    func testInlineMarkdownIsTheSameKeptOrNot() {
        for source in ["plain", "**bold** and `code`", "a [link](https://example.com) here", "", "un*closed", "line\nbreak  kept"] {
            let parsed = MarkdownView.parseInline(source)
            XCTAssertEqual(MarkdownView.inline(source), parsed, source)
            // The second read comes from the cache.
            XCTAssertEqual(MarkdownView.inline(source), parsed, source)
            XCTAssertEqual(MarkdownView.inline(source, keep: false), parsed, source)
        }
        XCTAssertEqual(String(MarkdownView.inline("**bold** and `code`").characters), "bold and code")
    }
}
