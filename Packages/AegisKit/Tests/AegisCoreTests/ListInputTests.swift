import XCTest
@testable import AegisCore

/// Text typed into a list on a plugin's tile, and the buttons that call a
/// plugin's tool: what is read, cleaned, sent and shown. All names are
/// invented.
final class ListInputTests: XCTestCase {
    private func node(_ json: String) throws -> SceneNode {
        try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
    }

    func testComposeAndInputAreRead() throws {
        let spec = ListSpec(try node(#"""
        {"type": "list", "id": "today",
         "compose": {"placeholder": "Log a task", "plugin": {"tool": "log", "args": {"text": "{{input.text}}"}}},
         "actions": [
           {"id": "rewrite", "label": "Rewrite", "effect": "keep", "input": {"placeholder": "Write it out again"},
            "plugin": {"tool": "migrate", "args": {"id": "{{item.ref}}", "rewrite": "{{input.text}}"}}},
           {"id": "done", "label": "Done", "effect": "keep", "plugin": {"tool": "complete", "args": {}}}],
         "items": [{"id": "e1", "title": "Renew the Acme certificate"}]}
        """#))
        XCTAssertEqual(spec.compose?.placeholder, "Log a task")
        XCTAssertNil(spec.compose?.icon)
        // A line that is always a note says so; an icon this build does
        // not know is left out, and the bullet is read from the line.
        func composeIcon(_ name: String) throws -> String? {
            ListSpec(try node(
                #"{"type": "list", "compose": {"icon": "\#(name)", "plugin": {"tool": "reflect", "args": {}}}, "items": []}"#
            )).compose?.icon
        }
        XCTAssertEqual(try composeIcon("bujo-note"), "bujo-note")
        XCTAssertNil(try composeIcon("sparkle-pony"))
        XCTAssertEqual(spec.actions.first?.input, ListInputAsk(placeholder: "Write it out again"))
        XCTAssertNil(spec.actions.last?.input)
        // A compose line with no tool named is not offered.
        XCTAssertNil(ListSpec(try node(#"{"type": "list", "compose": {"placeholder": "x"}, "items": []}"#)).compose)
        XCTAssertNil(ListSpec(try node(#"{"type": "list", "items": []}"#)).compose)
    }

    func testTextIsCleanedAsTheGatewayCleansIt() {
        XCTAssertEqual(ListInput.clean("  walk Rex\tbefore\nlunch  "), "walk Rex before lunch")
        XCTAssertEqual(ListInput.clean("a\u{0007}b\u{200B}c"), "abc")
        XCTAssertEqual(ListInput.clean("👩\u{200D}🚀 launch"), "👩\u{200D}🚀 launch")
        XCTAssertNil(ListInput.clean(" \n\t "))
        XCTAssertNil(ListInput.clean(String(repeating: "x", count: ListInput.maxLength + 1)))
        XCTAssertNotNil(ListInput.clean(String(repeating: "x", count: ListInput.maxLength)))
    }

    func testTheBulletIsReadAsTheLineIsTyped() {
        XCTAssertEqual(ListCapture.read(""), ListCapture())
        XCTAssertEqual(ListCapture.read("order paper").icon, "bujo-task")
        // A bullet counts once a space follows it.
        XCTAssertEqual(ListCapture.read("o").icon, "bujo-task")
        XCTAssertEqual(ListCapture.read("o ").icon, "bujo-event")
        XCTAssertEqual(ListCapture.read("o standup @09:30").icon, "bujo-event")
        XCTAssertEqual(ListCapture.read("- paint is in the shed").icon, "bujo-note")
        XCTAssertEqual(ListCapture.read(". call Acme").icon, "bujo-task")
        XCTAssertEqual(
            ListCapture.read("* . renew the Acme certificate"),
            ListCapture(icon: "bujo-task", signifiers: ["bujo-priority"]))
        XCTAssertEqual(
            ListCapture.read("*! o demo for projects.alpha"),
            ListCapture(icon: "bujo-event", signifiers: ["bujo-priority", "bujo-inspiration"]))
        XCTAssertEqual(ListCapture.read("? ").signifiers, ["bujo-explore"])
        // Only at the start, and only one bullet.
        XCTAssertEqual(ListCapture.read("call o Acme - now").icon, "bujo-task")
        XCTAssertEqual(ListCapture.read("o - two ").icon, "bujo-event")
    }

    func testALineWithItsOwnBulletStillTakesMarks() {
        // The evening's line is a note whatever it starts with.
        let note = "bujo-note"
        XCTAssertEqual(ListCapture.read("Slow start", fixed: note), ListCapture(icon: note))
        XCTAssertEqual(
            ListCapture.read("* call Acme about the renewal", fixed: note),
            ListCapture(icon: note, signifiers: ["bujo-priority"]))
        XCTAssertEqual(ListCapture.read("!? - both", fixed: note).signifiers, ["bujo-inspiration", "bujo-explore"])
        // Another bullet's character is a word of the line.
        XCTAssertEqual(ListCapture.read("o what a day", fixed: note), ListCapture(icon: note))
        XCTAssertEqual(ListCapture.read(". * no", fixed: note), ListCapture(icon: note))
    }

    func testTheWordsAreWhatFollowsTheBulletAndMarks() {
        XCTAssertEqual(ListCapture.words("* . renew the Acme certificate"), "renew the Acme certificate")
        XCTAssertEqual(ListCapture.words("o standup"), "standup")
        XCTAssertEqual(ListCapture.words("order paper"), "order paper")
        XCTAssertEqual(ListCapture.words("*"), "*")
        XCTAssertEqual(ListCapture.words("* call Acme about the renewal", fixed: "bujo-note"), "call Acme about the renewal")
        XCTAssertEqual(ListCapture.words("- ! the glyphs could morph", fixed: "bujo-note"), "the glyphs could morph")
        XCTAssertEqual(ListCapture.words("o what a day", fixed: "bujo-note"), "o what a day")
    }

    func testFramesCarryTheText() throws {
        func object(_ frame: some Encodable) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(frame)) as? [String: Any])
        }
        let compose = try object(ListFrame.compose(
            SurfaceComposeOut(widgetID: "plugin.bujo.today", nodeID: "today", text: "o standup", opID: "op-1")))
        XCTAssertEqual(compose["type"] as? String, "surface_compose")
        XCTAssertEqual(compose["scope"] as? String, "home")
        XCTAssertEqual(compose["widget_id"] as? String, "plugin.bujo.today")
        XCTAssertEqual(compose["node_id"] as? String, "today")
        XCTAssertEqual(compose["text"] as? String, "o standup")
        XCTAssertEqual(compose["op_id"] as? String, "op-1")

        let key = ListRowKey(widgetID: "plugin.bujo.today", nodeID: "today", itemID: "e1")
        let action = try object(SurfaceItemActionOut(key: key, action: "rewrite", opID: "op-2", text: "Call Acme"))
        XCTAssertEqual(action["text"] as? String, "Call Acme")
        XCTAssertNil(try object(SurfaceItemActionOut(key: key, action: "done", opID: "op-3"))["text"])
    }

    func testAComposeLineIsShownOnItsWayAndSentAgain() {
        var outbox = ListOutbox()
        let now = Date(timeIntervalSince1970: 1_000)
        let frame = outbox.compose(opID: "op-1", widgetID: "w", nodeID: "today", text: "o standup")
        XCTAssertEqual(outbox.composing(widgetID: "w", nodeID: "today"), "o standup")
        XCTAssertNil(outbox.composing(widgetID: "w", nodeID: "other"))
        XCTAssertEqual(outbox.states(widgetID: "w", nodeID: "today", gateway: [:])[ListInput.composeItemID]?.pending, "compose")
        // Not answered before the connection dropped: sent again as it was.
        XCTAssertEqual(outbox.unanswered(), [.compose(frame)])

        outbox.apply(SurfaceItemResultIn(opID: "op-1", ok: true, state: "queued"), now: now)
        XCTAssertTrue(outbox.unanswered().isEmpty)
        XCTAssertNil(outbox.undoable(widgetID: "w", nodeID: "today", now: now), "a line has no undo window")
        // The gateway speaks of the line: its word is shown from here.
        outbox.gatewaySpoke(of: ListRowKey(widgetID: "w", nodeID: "today", itemID: ListInput.composeItemID))
        XCTAssertNil(outbox.composing(widgetID: "w", nodeID: "today"))
        XCTAssertTrue(outbox.sent.isEmpty)
    }

    func testARefusedLineStaysSaidUnderItsField() {
        var outbox = ListOutbox()
        let now = Date(timeIntervalSince1970: 1_000)
        _ = outbox.compose(opID: "op-1", widgetID: "w", nodeID: "today", text: "x")
        outbox.apply(SurfaceItemResultIn(opID: "op-1", ok: false, code: "not_allowed"), now: now)
        let state = outbox.states(widgetID: "w", nodeID: "today", gateway: [:])[ListInput.composeItemID]
        XCTAssertEqual(state?.failed, "compose")
        XCTAssertEqual(state?.reason, "The gateway does not allow that")
        XCTAssertNil(outbox.composing(widgetID: "w", nodeID: "today"))
        // The next line is the retry.
        _ = outbox.compose(opID: "op-2", widgetID: "w", nodeID: "today", text: "y")
        XCTAssertNil(outbox.states(widgetID: "w", nodeID: "today", gateway: [:])[ListInput.composeItemID]?.failed)
    }

    func testAnActionKeepsItsTypedLineForAResend() {
        var outbox = ListOutbox()
        let key = ListRowKey(widgetID: "w", nodeID: "today", itemID: "e1")
        let rewrite = ListAction(id: "rewrite", label: "Rewrite", input: ListInputAsk())
        let frame = outbox.begin(opID: "op-1", key: key, action: rewrite, itemTitle: "Old", text: "New words")
        XCTAssertEqual(frame.text, "New words")
        XCTAssertEqual(outbox.unanswered(), [.action(frame)])
        XCTAssertEqual(
            SurfaceItemResultIn.reason(code: "bad_input"), "That text cannot be sent: it is empty or too long")
    }

    func testAButtonIsBusyUntilItIsAnswered() throws {
        var buttons = PluginButtons()
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(buttons.begin(requestID: "act_1", widgetID: "plugin.bujo.trackers", actionID: "trk.walk.1", now: now))
        // A second tap on a waiting button is not sent.
        XCTAssertFalse(buttons.begin(requestID: "act_2", widgetID: "plugin.bujo.trackers", actionID: "trk.walk.1", now: now))
        XCTAssertTrue(buttons.begin(requestID: "act_3", widgetID: "plugin.bujo.trackers", actionID: "trk.walk.2", now: now))
        XCTAssertTrue(buttons.isBusy(widgetID: "plugin.bujo.trackers", actionID: "trk.walk.1"))
        XCTAssertFalse(buttons.isBusy(widgetID: "plugin.bujo.ritual", actionID: "trk.walk.1"))

        XCTAssertNil(buttons.finish(requestID: "act_9"))
        XCTAssertNil(buttons.finish(requestID: nil))
        XCTAssertEqual(buttons.finish(requestID: "act_1")?.actionID, "trk.walk.1")
        XCTAssertFalse(buttons.isBusy(widgetID: "plugin.bujo.trackers", actionID: "trk.walk.1"))

        XCTAssertFalse(buttons.expire(now: now.addingTimeInterval(PluginButtons.patience - 1)))
        XCTAssertTrue(buttons.expire(now: now.addingTimeInterval(PluginButtons.patience + 1)))
        XCTAssertTrue(buttons.waiting.isEmpty)

        let button = try node(#"{"type": "action", "action_id": "a", "label": "Close the day", "plugin": {"tool": "review_close", "args": {}}}"#)
        XCTAssertTrue(PluginButtons.isPlugin(button))
        XCTAssertFalse(PluginButtons.isPlugin(try node(#"{"type": "action", "action_id": "a", "label": "Ask"}"#)))
    }

    func testTheAckAndItsRefusalAreDecoded() throws {
        let ack = try WireCodec.decode(Data(#"""
        {"type": "surface_ack", "ok": true, "request_id": "act_1", "action_id": "day-close", "widget_id": "plugin.bujo.ritual"}
        """#.utf8))
        XCTAssertEqual(ack, .surfaceAck(SurfaceAckIn(
            ok: true, requestID: "act_1", actionID: "day-close", widgetID: "plugin.bujo.ritual")))
        guard case .error(let refusal) = try WireCodec.decode(Data(#"""
        {"type": "error_response", "code": "plugin_failed", "message": "The day still has open tasks",
         "request_id": "act_1", "widget_id": "plugin.bujo.ritual"}
        """#.utf8)) else { return XCTFail("not an error") }
        XCTAssertEqual(refusal.requestID, "act_1")
        XCTAssertEqual(refusal.widgetID, "plugin.bujo.ritual")
    }

    func testThisBuildDeclaresTheJournalAdditions() {
        XCTAssertTrue(Capability.declared.contains(Capability.surfaceListV2))
        XCTAssertTrue(Capability.declared.contains(Capability.surfaceListV1))
    }

    func testAPluginsPageIsTwoColumns() {
        let journal = ["ritual", "today", "month", "future"].map { "plugin.bujo.\($0)" }
        XCTAssertEqual(HomeBoard.maxColumns(tileIDs: journal), 2)
        XCTAssertNil(HomeBoard.maxColumns(tileIDs: journal + ["weather"]))
        XCTAssertNil(HomeBoard.maxColumns(tileIDs: journal + ["plugin.acme.today"]))
        XCTAssertNil(HomeBoard.maxColumns(tileIDs: ["plugin.bujo.today"]))
        XCTAssertNil(HomeBoard.maxColumns(tileIDs: ["weather", "inbox"]))
        XCTAssertNil(HomeBoard.maxColumns(tileIDs: []))
        // Two columns however wide the board; one where only one fits.
        let wide = SceneLayoutMath.grid(
            spans: [1, 1, 1, 1], wanted: nil, minCell: 320, cap: 12, width: 1600, spacing: 14, maxColumns: 2)
        XCTAssertEqual(wide.map(\.row), [0, 0, 1, 1])
        let phone = SceneLayoutMath.grid(
            spans: [1, 1, 1], wanted: nil, minCell: 320, cap: 12, width: 390, spacing: 14, maxColumns: 2)
        XCTAssertEqual(phone.map(\.row), [0, 1, 2])
    }
}
