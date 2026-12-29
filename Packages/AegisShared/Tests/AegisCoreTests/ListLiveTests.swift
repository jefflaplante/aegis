import XCTest
@testable import AegisCore

/// Row actions against a gateway (`surface.list.v1`): the frames, the
/// gateway's row states in the home surface, and what this device shows
/// between a swipe and the gateway's word.
final class ListLiveTests: XCTestCase {
    private let key = ListRowKey(widgetID: "inbox", nodeID: "rows", itemID: "m1")
    private let t0 = Date(timeIntervalSince1970: 1_767_260_460)

    private let archive = ListAction(id: "archive", label: "Archive", effect: .remove)
    private let read = ListAction(id: "read", label: "Read", effect: .set, set: ["unread": false])
    private let remind = ListAction(id: "remind", label: "Remind me", effect: .keep)

    private func op(_ json: String) throws -> SurfaceOp {
        guard case .surfaceOp(let op) = try WireCodec.decode(Data(json.utf8)) else {
            XCTFail("not a surface_op")
            throw CocoaError(.coderInvalidValue)
        }
        return op
    }

    private let tile = """
        {"id":"inbox","root":{"type":"stack","children":[{"type":"list","id":"rows","items":[
          {"id":"m1","title":"Acme Billing","unread":true},{"id":"m2","title":"Rex"},
          {"id":"m3","title":"projects.alpha","flagged":true}]}]}}
        """

    private func rows(_ state: SurfaceState) -> String {
        guard let widget = state.widgets.first(where: { $0.id == "inbox" }),
              let list = SceneNode(widget.root)?.children.first
        else { return "?" }
        return ListSpec(list).items.map { $0.id + ($0.unread ? "*" : "") + ($0.flagged ? "!" : "") }
            .joined(separator: ",")
    }

    // MARK: Wire

    func testCapabilityIsDeclaredByAMemberWithTiles() {
        XCTAssertTrue(Capability.declared.contains("surface.list.v1"))
        let member = MemberAccess(
            principal: PrincipalInfo(id: "m_rex", kind: "member"), features: GatewayFeatures(homeScreen: true))
        XCTAssertFalse(member.capabilities().contains(Capability.surfaceListV1))
        XCTAssertTrue(member.capabilities().contains(Capability.surfaceHomeV1))
        XCTAssertFalse(member.tileActions)

        // The gateway lists them while the member has a plugin with tiles.
        let supports = ["threads.v1", Capability.surfaceListV1, Capability.surfaceListV2, Capability.surfaceSheetV1]
        func access(home: Bool, supports: [String]?) -> MemberAccess {
            MemberAccess(
                principal: PrincipalInfo(id: "m_rex", kind: "member"), features: GatewayFeatures(homeScreen: home),
                supports: supports)
        }
        let own = access(home: true, supports: supports)
        XCTAssertTrue(own.tileActions)
        XCTAssertTrue(Set(supports).isSubset(of: Set(own.capabilities())))
        XCTAssertNotEqual(own.helloSignature, member.helloSignature, "the app reconnects to declare them")
        XCTAssertFalse(access(home: false, supports: supports).capabilities().contains(Capability.surfaceListV1))
        XCTAssertFalse(access(home: true, supports: [Capability.surfaceListV1]).capabilities().contains(Capability.surfaceSheetV1))
        XCTAssertEqual(access(home: true, supports: ["threads.v1"]), member)
        // What the gateway lists changes nothing for the owner.
        let owner = MemberAccess(principal: PrincipalInfo(id: "owner", kind: "owner"), supports: supports)
        XCTAssertEqual(owner.capabilities(), Capability.declared)
        XCTAssertNil(owner.tileCapabilities)
    }

    func testActionAndUndoFrames() throws {
        let frame = SurfaceItemActionOut(key: key, action: "archive", opID: "0b0e7c58-0000-4000-8000-000000000001")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: WireCodec.encode(frame)) as? [String: String])
        XCTAssertEqual(object, [
            "type": "surface_item_action", "scope": "home", "widget_id": "inbox", "node_id": "rows",
            "item_id": "m1", "action": "archive", "op_id": "0b0e7c58-0000-4000-8000-000000000001",
        ])
        let undo = try XCTUnwrap(JSONSerialization.jsonObject(
            with: WireCodec.encode(SurfaceItemUndoOut(opID: "op-1"))) as? [String: String])
        XCTAssertEqual(undo, ["type": "surface_item_undo", "op_id": "op-1"])
    }

    func testResultFrameDecodesLeniently() throws {
        let json = #"{"type":"surface_item_result","id":"si_1","op_id":"op-1","ok":true,"state":"queued","undo_ms":5000}"#
        guard case .surfaceItemResult(let result) = try WireCodec.decode(Data(json.utf8)) else { return XCTFail() }
        XCTAssertEqual(result, SurfaceItemResultIn(opID: "op-1", ok: true, state: "queued", undoMS: 5000))
        let refused = #"{"type":"surface_item_result","op_id":"op-2","ok":false,"code":"busy","undo_ms":"soon","more":1}"#
        guard case .surfaceItemResult(let no) = try WireCodec.decode(Data(refused.utf8)) else { return XCTFail() }
        XCTAssertEqual(no, SurfaceItemResultIn(opID: "op-2", ok: false, code: "busy"))
        XCTAssertEqual(SurfaceItemResultIn.reason(code: "too_late"), "Too late to undo")
        XCTAssertEqual(SurfaceItemResultIn.reason(code: "something_new"), "It did not go through")
    }

    // MARK: The gateway's row states

    /// An action the agent handles waits a while. The gateway marks its
    /// row with `pending` for as long, beside the flags a set shows at
    /// once; the row is as the tile has it when the agent is done.
    func testARowWaitingForTheAgentKeepsItsFlagAndIsMarked() throws {
        var home = SurfaceState()
        XCTAssertEqual(home.apply(try op("""
            {"type":"surface_op","scope":"home","op":"snapshot","rev":4,"widgets":[\(tile)],
             "item_states":[{"widget_id":"inbox","node_id":"rows","item_id":"m1","flags":{"flagged":true},"pending":"star"}]}
            """)), .applied)
        XCTAssertEqual(home.itemStates[key]?.flags, ["flagged": true])
        XCTAssertEqual(home.itemStates[key]?.pending, "star")
        XCTAssertEqual(home.apply(try op("""
            {"type":"surface_op","scope":"home","op":"item.state","rev":5,"widget_id":"inbox","node_id":"rows",
             "item_id":"m1","state":{"flags":{"flagged":true},"commit":true}}
            """)), .applied)
        XCTAssertNil(home.itemStates[key]?.pending)
    }

    func testSnapshotPutAndItemStateOps() throws {
        var home = SurfaceState()
        XCTAssertEqual(home.apply(try op("""
            {"type":"surface_op","scope":"home","op":"snapshot","rev":4,"widgets":[\(tile)],
             "item_states":[{"widget_id":"inbox","node_id":"rows","item_id":"m2","hidden":true},
                            {"widget_id":"inbox","node_id":"rows","item_id":"m1","flags":{"unread":false,"done":true}},
                            {"node_id":"rows","item_id":"m3","hidden":true},
                            {"widget_id":"other","node_id":"rows","item_id":"x","pending":"remind"}]}
            """)), .applied)
        XCTAssertEqual(home.itemStates.count, 3, "an entry that names no row is dropped")
        XCTAssertEqual(home.itemStates[key]?.flags, ["unread": false], "only row flags this build knows")
        XCTAssertEqual(rows(home), "m1*,m2,m3!", "the tile itself is as sent")

        // One row changes.
        XCTAssertEqual(home.apply(try op("""
            {"type":"surface_op","scope":"home","op":"item.state","rev":5,"widget_id":"inbox","node_id":"rows",
             "item_id":"m3","state":{"failed":"archive","reason":"It did not go through","op_id":"op-9"}}
            """)), .applied)
        let m3 = ListRowKey(widgetID: "inbox", nodeID: "rows", itemID: "m3")
        XCTAssertEqual(home.itemStates[m3]?.failed, "archive")
        XCTAssertEqual(home.itemStates[m3]?.opID, "op-9")

        // An empty state: the row is as the tile has it again.
        XCTAssertEqual(home.apply(try op("""
            {"type":"surface_op","scope":"home","op":"item.state","rev":6,"widget_id":"inbox","node_id":"rows",
             "item_id":"m3","state":{}}
            """)), .applied)
        XCTAssertNil(home.itemStates[m3])

        // A put says how every row of that tile stands; other tiles keep theirs.
        XCTAssertEqual(home.apply(try op("""
            {"type":"surface_op","scope":"home","op":"widget.put","rev":7,"widget":\(tile),
             "item_states":[{"widget_id":"inbox","node_id":"rows","item_id":"m2","hidden":true}]}
            """)), .applied)
        XCTAssertNil(home.itemStates[key])
        XCTAssertEqual(home.itemStates.count, 2)
        XCTAssertEqual(home.apply(try op(#"{"type":"surface_op","scope":"home","op":"widget.put","rev":8,"widget":\#(tile)}"#)), .applied)
        XCTAssertEqual(home.itemStates.keys.map(\.widgetID), ["other"])
        XCTAssertEqual(home.apply(try op(#"{"type":"surface_op","scope":"home","op":"widget.clear","rev":9}"#)), .applied)
        XCTAssertTrue(home.itemStates.isEmpty)

        // An item.state that names no row, or skips a revision, asks for a snapshot.
        XCTAssertEqual(home.apply(try op(#"{"type":"surface_op","scope":"home","op":"item.state","rev":10,"widget_id":"inbox"}"#)), .needsSync)
        XCTAssertEqual(home.apply(try op("""
            {"type":"surface_op","scope":"home","op":"item.state","rev":12,"widget_id":"inbox","node_id":"rows","item_id":"m1","state":{}}
            """)), .needsSync)
    }

    func testCommitWritesTheEffectIntoTheTile() throws {
        var home = SurfaceState()
        home.apply(try op(#"{"type":"surface_op","scope":"home","op":"snapshot","rev":1,"widgets":[\#(tile)]}"#))
        home.apply(try op("""
            {"type":"surface_op","scope":"home","op":"item.state","rev":2,"widget_id":"inbox","node_id":"rows",
             "item_id":"m1","state":{"flags":{"unread":false,"flagged":true},"commit":true}}
            """))
        XCTAssertEqual(rows(home), "m1!,m2,m3!")
        XCTAssertEqual(home.itemStates[key]?.commit, false)
        home.apply(try op("""
            {"type":"surface_op","scope":"home","op":"item.state","rev":3,"widget_id":"inbox","node_id":"rows",
             "item_id":"m2","state":{"hidden":true,"commit":true}}
            """))
        XCTAssertEqual(rows(home), "m1!,m3!")
        // Without commit the tile is left alone.
        home.apply(try op("""
            {"type":"surface_op","scope":"home","op":"item.state","rev":4,"widget_id":"inbox","node_id":"rows",
             "item_id":"m3","state":{"hidden":true}}
            """))
        XCTAssertEqual(rows(home), "m1!,m3!")
        // A row or list that is not there changes nothing.
        let root = try XCTUnwrap(home.widgets.first?.root)
        XCTAssertEqual(ListTree.committing(ListItemState(hidden: true), nodeID: "rows", itemID: "m9", in: root), root)
        XCTAssertEqual(ListTree.committing(ListItemState(hidden: true), nodeID: "nope", itemID: "m1", in: root), root)
    }

    func testVisibleRows() {
        let items = [
            ListItem(id: "m1", title: "a", unread: true), ListItem(id: "m2", title: "b"),
            ListItem(id: "m3", title: "c", flagged: true),
        ]
        let shown = ListItemState.visible(items, states: [
            "m1": ListItemState(flags: ["unread": false, "flagged": true]), "m2": ListItemState(hidden: true),
            "m3": ListItemState(pending: "remind"),
        ])
        XCTAssertEqual(shown.map(\.id), ["m1", "m3"])
        XCTAssertFalse(shown[0].unread)
        XCTAssertTrue(shown[0].flagged)
        XCTAssertTrue(shown[1].flagged)
    }

    // MARK: What this device has sent

    func testASwipeShowsAtOnceAndTheGatewayTakesOver() {
        var outbox = ListOutbox()
        let frame = outbox.begin(opID: "op-1", key: key, action: archive, itemTitle: "Acme Billing")
        XCTAssertEqual(frame, SurfaceItemActionOut(key: key, action: "archive", opID: "op-1"))
        XCTAssertEqual(outbox.states(widgetID: "inbox", nodeID: "rows", gateway: [:])["m1"]?.hidden, true)
        XCTAssertTrue(outbox.states(widgetID: "inbox", nodeID: "other", gateway: [:]).isEmpty)
        XCTAssertNil(outbox.undoable(widgetID: "inbox", nodeID: "rows", now: t0), "no Undo before the gateway has it")

        outbox.apply(SurfaceItemResultIn(opID: "op-1", ok: true, state: "queued", undoMS: 5000), now: t0)
        XCTAssertEqual(outbox.undoable(widgetID: "inbox", nodeID: "rows", now: t0)?.opID, "op-1")
        XCTAssertEqual(outbox.nextExpiry(), t0.addingTimeInterval(5))
        XCTAssertTrue(outbox.unanswered().isEmpty)

        // The gateway's item.state arrives: its word is shown, and the
        // entry stays only for its Undo.
        outbox.gatewaySpoke(of: key)
        XCTAssertTrue(outbox.states(widgetID: "inbox", nodeID: "rows", gateway: [:]).isEmpty)
        XCTAssertEqual(outbox.sent.count, 1)
        XCTAssertNil(outbox.undoable(widgetID: "inbox", nodeID: "rows", now: t0.addingTimeInterval(5)))
        outbox.expire(now: t0.addingTimeInterval(5))
        XCTAssertTrue(outbox.sent.isEmpty)
    }

    func testUndo() {
        var outbox = ListOutbox()
        _ = outbox.begin(opID: "op-1", key: key, action: archive, itemTitle: "Acme Billing")
        outbox.apply(SurfaceItemResultIn(opID: "op-1", ok: true, state: "queued", undoMS: 5000), now: t0)
        outbox.gatewaySpoke(of: key)
        outbox.undoRequested(opID: "op-1")
        XCTAssertNil(outbox.undoable(widgetID: "inbox", nodeID: "rows", now: t0))
        outbox.apply(SurfaceItemResultIn(opID: "op-1", ok: true, state: "cancelled"), now: t0)
        XCTAssertTrue(outbox.sent.isEmpty)
        XCTAssertNil(outbox.notice)

        // Too late: the action stands and the list says so.
        _ = outbox.begin(opID: "op-2", key: key, action: archive, itemTitle: "Acme Billing")
        outbox.apply(SurfaceItemResultIn(opID: "op-2", ok: true, state: "queued", undoMS: 5000), now: t0)
        outbox.undoRequested(opID: "op-2")
        outbox.apply(SurfaceItemResultIn(opID: "op-2", ok: false, code: "too_late"), now: t0)
        XCTAssertEqual(outbox.notice?.text, "Too late to undo")
        XCTAssertEqual(outbox.states(widgetID: "inbox", nodeID: "rows", gateway: [:])["m1"]?.hidden, true)
        outbox.gatewaySpoke(of: key)
        XCTAssertTrue(outbox.sent.isEmpty)
        outbox.expire(now: t0.addingTimeInterval(ListOutbox.noticeSeconds))
        XCTAssertNil(outbox.notice)
    }

    func testARefusalPutsTheRowBackAndSaysWhy() {
        var outbox = ListOutbox()
        _ = outbox.begin(opID: "op-1", key: key, action: read, itemTitle: "Acme Billing")
        XCTAssertEqual(outbox.states(widgetID: "inbox", nodeID: "rows", gateway: [:])["m1"]?.flags, ["unread": false])
        outbox.apply(SurfaceItemResultIn(opID: "op-1", ok: false, code: "rate_limited"), now: t0)
        XCTAssertTrue(outbox.states(widgetID: "inbox", nodeID: "rows", gateway: [:]).isEmpty)
        XCTAssertEqual(outbox.notice, .init(key: key, text: "Too many at once. Try again in a moment", at: t0))
        // The next action on the row clears what was said about it.
        _ = outbox.begin(opID: "op-2", key: key, action: read, itemTitle: "Acme Billing")
        XCTAssertNil(outbox.notice)
        // A result for an op this device does not hold is ignored.
        outbox.apply(SurfaceItemResultIn(opID: "op-9", ok: false, code: "busy"), now: t0)
        XCTAssertNil(outbox.notice)

        outbox.note("Not connected. Nothing was sent", key: key, now: t0)
        XCTAssertEqual(outbox.notice?.text, "Not connected. Nothing was sent")
        XCTAssertEqual(outbox.nextExpiry(), t0.addingTimeInterval(ListOutbox.noticeSeconds))
    }

    func testUnansweredActionsAreSentAgainUnderTheSameID() {
        var outbox = ListOutbox()
        let other = ListRowKey(widgetID: "inbox", nodeID: "rows", itemID: "m2")
        _ = outbox.begin(opID: "op-1", key: key, action: archive, itemTitle: "Acme Billing")
        outbox.apply(SurfaceItemResultIn(opID: "op-1", ok: true, state: "queued"), now: t0)
        _ = outbox.begin(opID: "op-2", key: other, action: remind, itemTitle: "Rex")
        // The connection drops before op-2 is answered; the snapshot after
        // the reconnect covers what the gateway had answered.
        outbox.gatewaySent(widgetID: nil)
        XCTAssertEqual(outbox.unanswered(), [.action(SurfaceItemActionOut(key: other, action: "remind", opID: "op-2"))])
        XCTAssertEqual(outbox.sent.map(\.opID), ["op-2"])
        XCTAssertEqual(outbox.states(widgetID: "inbox", nodeID: "rows", gateway: [:])["m2"]?.pending, "remind")

        // The gateway had it after all.
        outbox.apply(SurfaceItemResultIn(opID: "op-2", ok: true, state: "duplicate", entryState: "queued"), now: t0)
        XCTAssertTrue(outbox.unanswered().isEmpty)
        outbox.gatewaySent(widgetID: "inbox")
        XCTAssertTrue(outbox.sent.isEmpty)

        // Or it had already finished it one way or the other.
        _ = outbox.begin(opID: "op-3", key: other, action: remind, itemTitle: "Rex")
        outbox.apply(SurfaceItemResultIn(opID: "op-3", ok: true, state: "duplicate", entryState: "failed"), now: t0)
        XCTAssertTrue(outbox.sent.isEmpty)
    }

    func testGuessesSitOnTopOfTheGatewaysStates() {
        var outbox = ListOutbox()
        let gateway: [ListRowKey: ListItemState] = [
            key: ListItemState(flags: ["flagged": true], failed: "archive", reason: "It did not go through", opID: "op-0"),
            ListRowKey(widgetID: "inbox", nodeID: "rows", itemID: "m2"): ListItemState(hidden: true),
            ListRowKey(widgetID: "other", nodeID: "rows", itemID: "m1"): ListItemState(hidden: true),
        ]
        var shown = outbox.states(widgetID: "inbox", nodeID: "rows", gateway: gateway)
        XCTAssertEqual(shown.keys.sorted(), ["m1", "m2"])
        XCTAssertEqual(shown["m1"]?.failed, "archive")

        // Retry: the failure goes at once, the flags the gateway shows stay.
        _ = outbox.begin(opID: "op-1", key: key, action: read, itemTitle: "Acme Billing")
        shown = outbox.states(widgetID: "inbox", nodeID: "rows", gateway: gateway)
        XCTAssertNil(shown["m1"]?.failed)
        XCTAssertEqual(shown["m1"]?.flags, ["flagged": true, "unread": false])
    }

    // MARK: What a finished action leaves on its row

    func testAFinishedActionLeavesItsOutcomeOnTheRow() throws {
        let json = """
            {"widget_id":"inbox","node_id":"rows","item_id":"m2","done":"later","note":"Snoozed until Monday","op_id":"op-1"}
            """
        let state = try JSONDecoder().decode(ListItemState.self, from: Data(json.utf8))
        XCTAssertEqual(state.done, "later")
        XCTAssertEqual(state.note, "Snoozed until Monday")
        XCTAssertFalse(state.isEmpty, "an outcome alone keeps the row's state")
        XCTAssertEqual(ListItemState.table([state]).count, 1)
        XCTAssertEqual(ListItemState.outcome(label: "Later", note: state.note), "Later: Snoozed until Monday")
        XCTAssertEqual(ListItemState.outcome(label: "Ping", note: nil), "Ping: done")

        // A note with no finished action says nothing, and an older
        // gateway's state (neither field) reads as before.
        let stray = try JSONDecoder().decode(ListItemState.self, from: Data(#"{"item_id":"m2","note":"x"}"#.utf8))
        XCTAssertNil(stray.note)
        XCTAssertTrue(stray.isEmpty)
        let old = try JSONDecoder().decode(ListItemState.self, from: Data(#"{"item_id":"m2","pending":"later"}"#.utf8))
        XCTAssertNil(old.done)
        XCTAssertEqual(old.pending, "later")
    }

    func testARefusedChainSaysTheOwnerCanCureIt() {
        XCTAssertEqual(SurfaceItemResultIn.reason(code: "needs_approval"), "Its chain needs your approval again")
        XCTAssertEqual(SurfaceItemResultIn.reason(code: "not_allowed"), "The gateway does not allow that")
        XCTAssertEqual(SurfaceItemResultIn.reason(code: "unavailable"), "Not available right now")
        XCTAssertEqual(SurfaceItemResultIn.reason(code: "something_new"), "It did not go through")
    }

    func testAChainRefusalStaysOnItsRowUntilRetried() throws {
        var outbox = ListOutbox()
        _ = outbox.begin(opID: "op-1", key: key, action: remind, itemTitle: "Acme Billing")
        outbox.apply(SurfaceItemResultIn(opID: "op-1", ok: false, code: "needs_approval"), now: t0)
        XCTAssertNil(outbox.notice, "said on the row, not in the passing bar")
        var shown = outbox.states(widgetID: "inbox", nodeID: "rows", gateway: [:])
        XCTAssertEqual(shown["m1"]?.failed, "remind")
        XCTAssertEqual(shown["m1"]?.reason, "Its chain needs your approval again")
        // It does not go with time.
        outbox.expire(now: t0.addingTimeInterval(600))
        XCTAssertEqual(outbox.states(widgetID: "inbox", nodeID: "rows", gateway: [:])["m1"]?.failed, "remind")
        XCTAssertTrue(outbox.states(widgetID: "inbox", nodeID: "other", gateway: [:]).isEmpty)

        // Retry is the same action again: the row waits, and the gateway's
        // word from then on is what shows.
        _ = outbox.begin(opID: "op-2", key: key, action: remind, itemTitle: "Acme Billing")
        shown = outbox.states(widgetID: "inbox", nodeID: "rows", gateway: [:])
        XCTAssertNil(shown["m1"]?.failed)
        XCTAssertEqual(shown["m1"]?.pending, "remind")

        // Any other refusal is still said once and leaves the row alone.
        outbox.apply(SurfaceItemResultIn(opID: "op-2", ok: false, code: "rate_limited"), now: t0)
        XCTAssertNotNil(outbox.notice)
        XCTAssertNil(outbox.states(widgetID: "inbox", nodeID: "rows", gateway: [:])["m1"])

        // The gateway speaking of the row replaces a refusal kept here.
        _ = outbox.begin(opID: "op-3", key: key, action: remind, itemTitle: "Acme Billing")
        outbox.apply(SurfaceItemResultIn(opID: "op-3", ok: false, code: "needs_approval"), now: t0)
        outbox.gatewaySpoke(of: key)
        XCTAssertTrue(outbox.refused.isEmpty)
    }

    func testAButtonWithoutAKnownIconStillLooksLikeItsAction() {
        XCTAssertEqual(ListIcon.buttonSymbol(icon: "flag", id: "x", label: "X"), "flag.fill")
        XCTAssertEqual(ListIcon.buttonSymbol(icon: "tray", id: "file", label: "File"), "folder.fill")
        XCTAssertEqual(ListIcon.buttonSymbol(icon: nil, id: "done", label: "Done"), "checkmark")
        XCTAssertEqual(ListIcon.buttonSymbol(icon: "sparkles", id: "a1", label: "Triage"), "t.circle.fill")
        XCTAssertEqual(ListIcon.buttonSymbol(icon: nil, id: "a1", label: "Zap"), "z.circle.fill")
        XCTAssertEqual(ListIcon.buttonSymbol(icon: nil, id: "1", label: "42"), "ellipsis")
        let three = [("file", "File"), ("done", "Done"), ("flag-it", "Flag")].map {
            ListIcon.buttonSymbol(icon: "unknown", id: $0.0, label: $0.1)
        }
        XCTAssertEqual(Set(three).count, 3, "File, Done and Flag no longer look the same")
    }

    func testARefusedChainLeadsToAskingForItsApproval() {
        let text = ListOutbox.approvalRequest(tileTitle: "Inbox", tileID: "inbox", action: "File")
        XCTAssertTrue(text.contains("\"File\"") && text.contains("Inbox (inbox)") && text.contains("Put the tile again"))
        XCTAssertTrue(ListOutbox.approvalRequest(tileTitle: "", tileID: "inbox", action: "File").contains("home tile inbox "))

        var outbox = ListOutbox()
        _ = outbox.begin(opID: "op-1", key: key, action: remind, itemTitle: "Acme Billing")
        outbox.apply(SurfaceItemResultIn(opID: "op-1", ok: false, code: "needs_approval"), now: t0)
        XCTAssertEqual(
            outbox.states(widgetID: "inbox", nodeID: "rows", gateway: [:])["m1"]?.reason, ListOutbox.needsApprovalReason)
        // Asked: the row stops saying it was refused.
        outbox.approvalAsked(for: key)
        XCTAssertTrue(outbox.refused.isEmpty)

        // The tile put again (how a chain gets approved) clears it too,
        // and only for that tile.
        _ = outbox.begin(opID: "op-2", key: key, action: remind, itemTitle: "Acme Billing")
        outbox.apply(SurfaceItemResultIn(opID: "op-2", ok: false, code: "needs_approval"), now: t0)
        outbox.gatewaySent(widgetID: "other")
        XCTAssertEqual(outbox.refused.count, 1)
        outbox.gatewaySent(widgetID: "inbox")
        XCTAssertTrue(outbox.refused.isEmpty)
    }

    func testActionsWithNoSideNamedAreTrailing() throws {
        func spec(_ sides: String) throws -> ListSpec {
            let json = """
                {"type":"list","id":"rows","actions":[{"id":"a","label":"A"},{"id":"b","label":"B"},
                 {"id":"c","label":"C"},{"id":"d","label":"D"}]\(sides),"items":[{"id":"r1","title":"Acme"}]}
                """
            return ListSpec(try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))))
        }
        let bare = try spec("")
        XCTAssertEqual(bare.allActions(for: bare.items[0]).map(\.id), ["a", "b", "c"])
        XCTAssertTrue(bare.leading.isEmpty)
        let led = try spec(#","leading":["b"]"#)
        XCTAssertEqual(led.allActions(for: led.items[0]).map(\.id), ["b"])
        let none = try spec(#","trailing":[]"#)
        XCTAssertTrue(none.allActions(for: none.items[0]).isEmpty)
    }
}
