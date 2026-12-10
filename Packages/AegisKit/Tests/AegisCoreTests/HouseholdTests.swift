import XCTest
@testable import AegisCore

/// The household space and relay notices (`shared.v1`), client side. The
/// frames are the ones in Conduit's docs/rich-client.md. All names and ids
/// are invented.
final class HouseholdTests: XCTestCase {
    private func decode(_ json: String) throws -> Inbound {
        try WireCodec.decode(Data(json.utf8))
    }

    private let helloList = #"""
    {"type":"shared_items","id":"shi_1","timestamp":"2026-01-01T12:05:00Z","request_id":"",
     "items":[{"id":"sh_3f","kind":"list","title":"Groceries","author":"m_ana",
       "updated_by":"owner","audience":["all"],"created_at":"2026-01-01T12:00:00Z",
       "updated_at":"2026-01-01T12:05:00Z","entry_count":3,
       "author_name":"Ana","updated_by_name":"the owner","audience_names":["everyone"],
       "can_change":true},
      {"id":"sh_4a","kind":"note","title":"Wifi","author":"owner","author_name":"the owner",
       "body":"On the card by the door","truncated":true,"pinned":true,
       "created_at":"2026-01-01T11:00:00.123456789Z","updated_at":"2026-01-01T11:00:00.123456789Z","can_change":false}]}
    """#

    private func items(_ json: String) throws -> SharedItemsIn {
        guard case .sharedItems(let frame) = try decode(json) else {
            XCTFail("not shared_items")
            return SharedItemsIn(items: [])
        }
        return frame
    }

    private func listed(_ ids: [String], canChange: Bool = true) -> SharedItemsIn {
        SharedItemsIn(items: ids.map { SharedItem(id: $0, kind: "note", title: $0.uppercased(), canChange: canChange) })
    }

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    // MARK: Decoding every frame

    func testDecodesSharedItems() throws {
        let frame = try items(helloList)
        XCTAssertEqual(frame.requestID, "")
        XCTAssertEqual(frame.items.count, 2)
        let list = frame.items[0]
        XCTAssertEqual(list.id, "sh_3f")
        XCTAssertTrue(list.isList)
        XCTAssertEqual(list.title, "Groceries")
        XCTAssertEqual(list.authorName, "Ana")
        XCTAssertEqual(list.updatedByName, "the owner")
        XCTAssertEqual(list.audienceNames, ["everyone"])
        XCTAssertEqual(list.entryCount, 3)
        XCTAssertEqual(list.entriesShown, 3)
        XCTAssertTrue(list.canChange)
        let note = frame.items[1]
        XCTAssertTrue(note.isNote)
        XCTAssertTrue(note.truncated)
        XCTAssertTrue(note.pinned)
        XCTAssertFalse(note.canChange)
        XCTAssertEqual(note.body, "On the card by the door")
        XCTAssertNotNil(HomeBoard.age(updatedAt: note.updatedAt, now: t0), "fractional seconds read")
        XCTAssertNil(Inbound.sharedItems(frame).sessionKey, "the household belongs to no session")
    }

    func testSharedItemsAreLenient() throws {
        let frame = try items(#"""
        {"type":"shared_items","items":[{"id":"a","kind":"note"},{"kind":"note"},{"id":"b"},"x",
          {"id":"a","kind":"list"},{"id":"c","kind":"list","entry_count":"many","can_change":"yes"}]}
        """#)
        XCTAssertEqual(frame.requestID, "")
        XCTAssertEqual(frame.items.map(\.id), ["a", "c"], "unreadable and repeated entries are skipped")
        XCTAssertNil(frame.items[1].entryCount)
        XCTAssertFalse(frame.items[1].canChange, "only true is true")
        XCTAssertEqual(try items(#"{"type":"shared_items","items":null}"#).items, [])
    }

    func testDecodesSharedItemWithEntries() throws {
        guard case .sharedItem(let frame) = try decode(#"""
        {"type":"shared_item","request_id":"r2","item":{"id":"sh_3f","kind":"list","title":"Groceries",
          "author":"m_ana","audience":["all"],"author_name":"Ana","can_change":true,
          "entries":[{"id":"sh_9a","kind":"list_item","list_id":"sh_3f","title":"milk","checked":true,
            "author":"owner","author_name":"the owner","can_change":true,"created_at":"2026-01-01T12:00:00Z","updated_at":"2026-01-01T12:00:00Z"},
            {"id":"sh_9b","kind":"list_item","title":"bread"}],
          "created_at":"2026-01-01T12:00:00Z","updated_at":"2026-01-01T12:00:00Z"}}
        """#) else { return XCTFail("not shared_item") }
        XCTAssertEqual(frame.requestID, "r2")
        let item = try XCTUnwrap(frame.item)
        XCTAssertEqual(item.entries.map(\.title), ["milk", "bread"])
        XCTAssertEqual(item.entries.map(\.checked), [true, false])
        XCTAssertEqual(item.entriesShown, 2)
        guard case .sharedItem(let broken) = try decode(#"{"type":"shared_item","request_id":"r9","item":{"title":"x"}}"#) else {
            return XCTFail("not shared_item")
        }
        XCTAssertNil(broken.item)
    }

    func testDecodesResultChangedAndNotice() throws {
        guard case .sharedResult(let result) = try decode(#"""
        {"type":"shared_result","request_id":"r3","ok":false,"code":"not_allowed",
         "message":"only the item's author or the owner can change or delete it"}
        """#) else { return XCTFail("not shared_result") }
        XCTAssertEqual(result, SharedResultIn(
            requestID: "r3", ok: false, code: "not_allowed",
            message: "only the item's author or the owner can change or delete it"))
        guard case .sharedResult(let ok) = try decode(#"{"type":"shared_result","request_id":"r4","ok":true}"#) else {
            return XCTFail("not shared_result")
        }
        XCTAssertTrue(ok.ok)
        XCTAssertNil(ok.code)

        guard case .sharedChanged(let change) = try decode(#"{"type":"shared_changed","item_id":"sh_3f","change":"updated"}"#) else {
            return XCTFail("not shared_changed")
        }
        XCTAssertEqual(change, SharedChangedIn(itemID: "sh_3f", change: "updated"))
        XCTAssertFalse(change.isDeleted)

        guard case .relayNotice(let notice) = try decode(#"""
        {"type":"relay_notice","from":"m_ana","from_name":"Ana","agent":"Rex",
         "text":"Dinner at 7?","at":"2026-01-01T18:00:00Z"}
        """#) else { return XCTFail("not relay_notice") }
        XCTAssertEqual(notice, RelayNoticeIn(from: "m_ana", fromName: "Ana", agent: "Rex", text: "Dinner at 7?", at: "2026-01-01T18:00:00Z"))
        XCTAssertNil(Inbound.relayNotice(notice).sessionKey)
        XCTAssertNil(Inbound.relayNotice(notice).requestID, "never matched to a thread's request")
    }

    func testEncodesRequests() throws {
        func json<T: Encodable>(_ value: T) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        }
        let list = try json(SharedListOut(requestID: "r1", kind: "list"))
        XCTAssertEqual(list["type"] as? String, "shared_list")
        XCTAssertEqual(list["request_id"] as? String, "r1")
        XCTAssertEqual(list["kind"] as? String, "list")
        XCTAssertNil(try json(SharedListOut(requestID: "r1"))["kind"], "no kind: notes and lists")
        let get = try json(SharedGetOut(requestID: "r2", itemID: "sh_3f"))
        XCTAssertEqual(get["type"] as? String, "shared_get")
        XCTAssertEqual(get["item_id"] as? String, "sh_3f")
        let delete = try json(SharedDeleteOut(requestID: "r3", itemID: "sh_3f"))
        XCTAssertEqual(delete["type"] as? String, "shared_delete")
        XCTAssertEqual(delete["item_id"] as? String, "sh_3f")
        let mute = try json(RelayMuteOut(requestID: "r4", sender: "m_bo", muted: true))
        XCTAssertEqual(mute["type"] as? String, "relay_mute")
        XCTAssertEqual(mute["sender"] as? String, "m_bo")
        XCTAssertEqual(mute["muted"] as? Bool, true)
    }

    // MARK: The list and its confirmation

    func testListIsHiddenUntilTheGatewaySendsOne() throws {
        var state = HouseholdState()
        XCTAssertFalse(state.supported)
        state.connected()
        XCTAssertTrue(state.received(try items(helloList)))
        XCTAssertTrue(state.supported)
        XCTAssertFalse(state.awaitingList)
        // The hello's answer after the list starts no wait.
        XCTAssertFalse(state.helloAnswered(now: t0))
    }

    func testNoListAfterTheHelloHidesTheFeature() {
        var state = HouseholdState(items: [SharedItem(id: "a", kind: "note")])
        state.connected()
        XCTAssertTrue(state.supported, "kept on screen until confirmed or withdrawn")
        XCTAssertTrue(state.helloAnswered(now: t0))
        XCTAssertFalse(state.helloAnswered(now: t0), "one wait per connection")
        state.listOverdue()
        XCTAssertFalse(state.supported)
        XCTAssertNil(state.items, "nil, not empty: the gateway does not offer it")
    }

    func testAnEmptyListIsSupported() {
        var state = HouseholdState()
        state.connected()
        state.received(SharedItemsIn(items: []))
        XCTAssertTrue(state.supported)
        XCTAssertEqual(state.items, [])
        state.listOverdue()
        XCTAssertTrue(state.supported, "an empty list confirms the feature")
    }

    func testOnlyTheNewestListAnswerIsTaken() {
        var state = HouseholdState()
        state.received(listed(["a", "b"]))
        state.begin(.list, requestID: "l1")
        state.begin(.list, requestID: "l2")
        XCTAssertFalse(state.received(SharedItemsIn(requestID: "l1", items: listed(["a", "b", "x"]).items)), "overtaken")
        XCTAssertEqual(state.items?.map(\.id), ["a", "b"])
        XCTAssertTrue(state.received(SharedItemsIn(requestID: "l2", items: listed(["b"]).items)))
        XCTAssertEqual(state.items?.map(\.id), ["b"])
        XCTAssertTrue(state.pending.isEmpty)
        // A hello's list does not overtake a request in flight.
        state.begin(.list, requestID: "l3")
        XCTAssertFalse(state.received(listed(["z"])))
        XCTAssertEqual(state.items?.map(\.id), ["b"])
    }

    func testListRefusedForSharingOffHidesTheFeature() {
        var state = HouseholdState()
        state.received(listed(["a"]))
        state.begin(.list, requestID: "l1")
        XCTAssertEqual(state.received(SharedResultIn(requestID: "l1", ok: false, code: "unavailable")), HouseholdEffects.nothing)
        XCTAssertTrue(state.supported, "a passing failure keeps the list")
        state.begin(.list, requestID: "l2")
        _ = state.received(SharedResultIn(requestID: "l2", ok: false, code: "not_allowed"))
        XCTAssertFalse(state.supported)
        XCTAssertNil(state.received(SharedResultIn(requestID: "nobody", ok: true)), "not ours")
    }

    // MARK: shared_changed

    func testChangedAsksForTheListAgain() {
        var state = HouseholdState()
        state.received(listed(["a", "b"]))
        XCTAssertEqual(state.changed(SharedChangedIn(itemID: "c", change: "created")), HouseholdEffects(refreshList: true))
        XCTAssertEqual(state.changed(SharedChangedIn(itemID: "a", change: "updated")), HouseholdEffects(refreshList: true))
        // The open item is fetched again as well.
        state.openItem("a")
        XCTAssertEqual(
            state.changed(SharedChangedIn(itemID: "a", change: "updated")),
            HouseholdEffects(refreshList: true, fetch: ["a"]))
        // An unsupported household ignores changes.
        var none = HouseholdState()
        XCTAssertEqual(none.changed(SharedChangedIn(itemID: "a", change: "updated")), HouseholdEffects.nothing)
    }

    func testDeletedIsDroppedAtOnce() {
        var state = HouseholdState()
        state.received(listed(["a", "b"]))
        XCTAssertEqual(state.changed(SharedChangedIn(itemID: "a", change: "deleted")), HouseholdEffects.nothing)
        XCTAssertEqual(state.items?.map(\.id), ["b"])
        // Deleting the open item closes it, with a notice.
        state.openItem("b")
        let effects = state.changed(SharedChangedIn(itemID: "b", change: "deleted"))
        XCTAssertNil(state.open)
        XCTAssertEqual(effects.notice, "\u{201C}B\u{201D} was deleted.")
        XCTAssertEqual(state.items, [])
    }

    func testOpenAndFetch() {
        var state = HouseholdState()
        state.received(listed(["a", "b"]))
        XCTAssertFalse(state.openItem("zzz"))
        XCTAssertTrue(state.openItem("a"))
        XCTAssertEqual(state.open?.id, "a", "shown at once from the list")
        state.begin(.get("a"), requestID: "g1")
        let whole = SharedItem(id: "a", kind: "note", title: "A", body: "the whole text")
        // An answer that is not ours, or for another item, is dropped.
        XCTAssertFalse(state.received(SharedItemIn(requestID: "other", item: whole)))
        XCTAssertTrue(state.received(SharedItemIn(requestID: "g1", item: whole)))
        XCTAssertEqual(state.open?.body, "the whole text")
        state.begin(.get("a"), requestID: "g2")
        state.closeItem()
        XCTAssertFalse(state.received(SharedItemIn(requestID: "g2", item: whole)), "closed meanwhile")
        XCTAssertNil(state.open)
    }

    func testFetchNotFoundMeansNoLongerShared() {
        var state = HouseholdState()
        state.received(listed(["a"]))
        state.openItem("a")
        state.begin(.get("a"), requestID: "g1")
        let effects = state.received(SharedResultIn(requestID: "g1", ok: false, code: "not_found"))
        XCTAssertEqual(effects?.notice, "\u{201C}A\u{201D} is no longer shared with you.")
        XCTAssertNil(state.open)
        XCTAssertEqual(state.items, [])
    }

    // MARK: Delete

    func testDeleteOnlyWhereAllowed() {
        var state = HouseholdState()
        state.received(SharedItemsIn(items: [
            SharedItem(id: "mine", kind: "note", title: "Mine", canChange: true),
            SharedItem(id: "theirs", kind: "note", title: "Theirs", canChange: false),
        ]))
        XCTAssertTrue(state.canDelete("mine"))
        XCTAssertFalse(state.canDelete("theirs"))
        XCTAssertFalse(state.canDelete("missing"))
        state.begin(.delete("mine"), requestID: "d1")
        XCTAssertEqual(state.deleting, ["mine"])
        XCTAssertFalse(state.canDelete("mine"), "one delete at a time")
        XCTAssertEqual(state.received(SharedResultIn(requestID: "d1", ok: true)), HouseholdEffects.nothing)
        XCTAssertEqual(state.items?.map(\.id), ["theirs"])
        XCTAssertTrue(state.deleting.isEmpty)
    }

    func testDeleteFailures() {
        var state = HouseholdState()
        state.received(listed(["a", "b", "c"]))
        state.begin(.delete("a"), requestID: "d1")
        XCTAssertEqual(
            state.received(SharedResultIn(requestID: "d1", ok: false, code: "not_allowed"))?.notice,
            "Only the author of \u{201C}A\u{201D} or the owner can delete it.")
        XCTAssertEqual(state.items?.count, 3, "kept")
        state.begin(.delete("b"), requestID: "d2")
        XCTAssertEqual(state.received(SharedResultIn(requestID: "d2", ok: false, code: "not_found"))?.notice, "\u{201C}B\u{201D} was already gone.")
        XCTAssertEqual(state.items?.map(\.id), ["a", "c"])
        state.begin(.delete("c"), requestID: "d3")
        XCTAssertNotNil(state.received(SharedResultIn(requestID: "d3", ok: false, code: "unavailable"))?.notice)
        XCTAssertEqual(state.items?.map(\.id), ["a", "c"])
    }

    func testConnectionLostForgetsRequests() {
        var state = HouseholdState()
        state.received(listed(["a"]))
        state.begin(.delete("a"), requestID: "d1")
        state.begin(.list, requestID: "l1")
        state.connectionLost()
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertNil(state.latestList)
        XCTAssertTrue(state.supported, "the list stays until the next connection says otherwise")
        state.expire(requestID: "d1")
    }

    // MARK: Display text

    func testHouseholdTextIsPlain() {
        // Bidi overrides, zero-width characters and controls go; the text
        // itself, links and Markdown included, is kept as typed (it is
        // drawn verbatim).
        XCTAssertEqual(HouseholdText.line("Gro\u{202E}ceries\u{200B}\u{0007}"), "Groceries")
        XCTAssertEqual(HouseholdText.line("a\nb\tc  d"), "a b c d")
        XCTAssertEqual(HouseholdText.block("one\ntwo\u{2028}"), "one\ntwo")
        XCTAssertEqual(HouseholdText.line("[click](https://example.com) **bold**"), "[click](https://example.com) **bold**")
        XCTAssertEqual(HouseholdText.line(String(repeating: "x", count: 50), limit: 10), "xxxxxxxxx\u{2026}")
    }

    func testTitlesAndBylines() {
        XCTAssertEqual(HouseholdState.displayTitle(SharedItem(id: "a", kind: "note", body: "Water the fern")), "Water the fern")
        XCTAssertEqual(HouseholdState.displayTitle(SharedItem(id: "a", kind: "list")), "Untitled list")
        let item = SharedItem(id: "a", kind: "list", authorName: "Ana", updatedAt: "2026-01-01T12:00:00Z", entryCount: 1)
        let now = ISO8601DateFormatter().date(from: "2026-01-01T12:30:00Z")!
        XCTAssertEqual(HouseholdState.byline(item, now: now), "From Ana \u{00B7} updated 30m ago \u{00B7} 1 entry")
        let hidden = SharedItem(id: "b", kind: "note", authorName: "")
        XCTAssertEqual(HouseholdState.byline(hidden, now: now), "From someone in the household")
    }

    // MARK: Relay

    func testRelayInbox() {
        var inbox = RelayInbox()
        let first = inbox.receive(
            RelayNoticeIn(from: "m_ana", fromName: "Ana", agent: "Rex", text: "Dinner at 7?"), id: "n1", now: t0)
        XCTAssertEqual(first?.heading, "Message from Ana via Rex")
        XCTAssertEqual(inbox.unreadCount, 1)
        XCTAssertEqual(inbox.banner?.id, "n1")
        inbox.receive(RelayNoticeIn(from: "owner", fromName: "the owner", agent: "Rex", text: "Back late"), id: "n2", now: t0)
        XCTAssertEqual(inbox.notices.map(\.id), ["n2", "n1"], "newest first")
        XCTAssertEqual(inbox.banner?.id, "n2")
        inbox.markRead("n2")
        XCTAssertEqual(inbox.banner?.id, "n1", "the banner moves to the next unread")
        inbox.markAllRead()
        XCTAssertNil(inbox.banner)
        XCTAssertEqual(inbox.notices.count, 2, "read notices stay in the inbox")
        inbox.remove("n1")
        XCTAssertEqual(inbox.notices.map(\.id), ["n2"])
        // Nothing to show: not kept.
        XCTAssertNil(inbox.receive(RelayNoticeIn(from: "m_ana", fromName: "Ana", agent: "Rex", text: " \u{200B} ")))
    }

    func testRelayInboxIsBounded() {
        var inbox = RelayInbox()
        for index in 0..<(RelayInbox.limit + 5) {
            inbox.receive(RelayNoticeIn(from: "m_a", fromName: "A", agent: "Rex", text: "\(index)"), id: "n\(index)", now: t0)
        }
        XCTAssertEqual(inbox.notices.count, RelayInbox.limit)
        XCTAssertEqual(inbox.notices.first?.text, "\(RelayInbox.limit + 4)")
    }

    func testRelayHeadingWithoutNames() {
        var inbox = RelayInbox()
        let notice = inbox.receive(RelayNoticeIn(from: "member", fromName: "", agent: "", text: "hi"), id: "n", now: t0)
        XCTAssertEqual(notice?.heading, "Message from someone in the household via their assistant")
        XCTAssertFalse(RelayInbox.canMute("member"), "the gateway cannot resolve a hidden sender")
        XCTAssertFalse(RelayInbox.canMute(""))
        XCTAssertTrue(RelayInbox.canMute("owner"))
    }

    func testMuteAndUnmute() {
        var inbox = RelayInbox()
        inbox.receive(RelayNoticeIn(from: "m_bo", fromName: "Bo", agent: "Rex", text: "hi"), id: "n", now: t0)
        let frame = inbox.beginMute("m_bo", muted: true, requestID: "r1")
        XCTAssertEqual(frame, RelayMuteOut(requestID: "r1", sender: "m_bo", muted: true))
        XCTAssertTrue(inbox.isChangingMute("m_bo"))
        XCTAssertNil(inbox.beginMute("m_bo", muted: true, requestID: "r2"), "one change at a time")
        XCTAssertNil(inbox.beginMute("member", muted: true, requestID: "r3"))
        let outcome = inbox.received(SharedResultIn(requestID: "r1", ok: true))
        XCTAssertEqual(outcome?.notice, "Messages from Bo are muted.")
        XCTAssertTrue(inbox.isMuted("m_bo"))
        XCTAssertNotNil(inbox.beginMute("m_bo", muted: false, requestID: "r4"))
        XCTAssertEqual(inbox.received(SharedResultIn(requestID: "r4", ok: true))?.notice, "Messages from Bo are no longer muted.")
        XCTAssertFalse(inbox.isMuted("m_bo"))
        // A refusal changes nothing.
        XCTAssertNotNil(inbox.beginMute("m_bo", muted: true, requestID: "r5"))
        let refused = inbox.received(SharedResultIn(requestID: "r5", ok: false, code: "not_found"))
        XCTAssertEqual(refused?.ok, false)
        XCTAssertFalse(inbox.isMuted("m_bo"))
        XCTAssertNil(inbox.received(SharedResultIn(requestID: "r5", ok: true)), "answered once")
        // Dropped connection: nothing in flight.
        XCTAssertNotNil(inbox.beginMute("m_bo", muted: true, requestID: "r6"))
        inbox.connectionLost()
        XCTAssertFalse(inbox.isChangingMute("m_bo"))
    }

    func testMuteAndHouseholdResultsDoNotMix() {
        var state = HouseholdState()
        state.received(listed(["a"]))
        var inbox = RelayInbox()
        _ = inbox.beginMute("m_bo", muted: true, requestID: "mute1")
        state.begin(.delete("a"), requestID: "del1")
        XCTAssertNil(state.received(SharedResultIn(requestID: "mute1", ok: true)))
        XCTAssertNil(inbox.received(SharedResultIn(requestID: "del1", ok: true)))
    }

    // MARK: Demo

    func testDemoHousehold() {
        let items = HouseholdDemo.items(now: t0)
        XCTAssertEqual(items.count, 4)
        XCTAssertTrue(items.allSatisfy { HomeBoard.age(updatedAt: $0.updatedAt, now: t0) != nil })
        var state = HouseholdState(items: items)
        XCTAssertTrue(state.openItem("sh_demo_groceries"))
        let whole = HouseholdDemo.item("sh_demo_groceries")
        XCTAssertEqual(whole?.entries.count, 3)
        state.setOpen(whole!)
        XCTAssertEqual(state.open?.entries.count, 3)
        XCTAssertTrue(state.canDelete("sh_demo_groceries"))
        XCTAssertFalse(state.canDelete("sh_demo_wifi"))
        state.remove("sh_demo_groceries")
        XCTAssertNil(state.open)
        XCTAssertEqual(state.items?.count, 3)
        var inbox = RelayInbox()
        XCTAssertNotNil(inbox.receive(HouseholdDemo.notice))
        XCTAssertNotNil(inbox.receive(HouseholdDemo.ownerNotice))
    }

    // MARK: Review fixes

    func testWholeNoteIsNotReplacedByItsListCopy() {
        // M1: a long note, open and fetched whole; another item changes and
        // the list (with the note cut to 240 characters) comes back.
        let long = String(repeating: "word ", count: 80)
        var state = HouseholdState()
        state.received(SharedItemsIn(items: [
            SharedItem(id: "n", kind: "note", title: "Long", body: String(long.prefix(240)), truncated: true),
            SharedItem(id: "x", kind: "note", title: "Other"),
        ]))
        state.openItem("n")
        XCTAssertFalse(state.openWhole)
        state.begin(.get("n"), requestID: "g1")
        state.received(SharedItemIn(requestID: "g1", item: SharedItem(id: "n", kind: "note", title: "Long", body: long)))
        XCTAssertTrue(state.openWhole)
        XCTAssertEqual(state.changed(SharedChangedIn(itemID: "x", change: "updated")), HouseholdEffects(refreshList: true))
        state.begin(.list, requestID: "l1")
        XCTAssertTrue(state.received(SharedItemsIn(requestID: "l1", items: [
            SharedItem(id: "n", kind: "note", title: "Long", body: String(long.prefix(240)), truncated: true),
            SharedItem(id: "x", kind: "note", title: "Other, changed"),
        ])))
        XCTAssertEqual(state.open?.body, long, "the whole body stays")
        XCTAssertEqual(state.open?.truncated, false, "not shown as loading")
        // Before it is fetched whole, the list's copy is taken.
        state.closeItem()
        state.openItem("x")
        state.begin(.list, requestID: "l2")
        state.received(SharedItemsIn(requestID: "l2", items: [SharedItem(id: "x", kind: "note", title: "Other, again")]))
        XCTAssertEqual(state.open?.title, "Other, again")
    }

    func testListAnswersMustBePendingRequests() {
        var state = HouseholdState()
        state.received(listed(["a"]))
        // An id we never sent (or one already forgotten) is dropped.
        XCTAssertFalse(state.received(SharedItemsIn(requestID: "stranger", items: listed(["z"]).items)))
        state.begin(.list, requestID: "l1")
        state.expire(requestID: "l1")
        XCTAssertFalse(state.received(SharedItemsIn(requestID: "l1", items: listed(["z"]).items)))
        // An id of another kind of request is not a list answer.
        state.begin(.delete("a"), requestID: "d1")
        XCTAssertFalse(state.received(SharedItemsIn(requestID: "d1", items: listed(["z"]).items)))
        XCTAssertEqual(state.items?.map(\.id), ["a"])
    }

    func testExpiryNoticesForDeleteAndOpenItem() {
        var state = HouseholdState()
        state.received(listed(["a", "b"]))
        state.begin(.list, requestID: "l1")
        XCTAssertNil(state.expire(requestID: "l1"), "a list refresh is not waited on")
        state.begin(.delete("a"), requestID: "d1")
        XCTAssertEqual(state.expire(requestID: "d1"), "No answer from the household space; \u{201C}A\u{201D} may not have been deleted.")
        XCTAssertNil(state.expire(requestID: "d1"), "once")
        state.openItem("b")
        state.begin(.get("b"), requestID: "g1")
        XCTAssertNotNil(state.expire(requestID: "g1"))
        // A fetch for an item already shown whole needs no notice.
        state.begin(.get("b"), requestID: "g2")
        state.received(SharedItemIn(requestID: "g2", item: SharedItem(id: "b", kind: "note", title: "B")))
        state.begin(.get("b"), requestID: "g3")
        XCTAssertNil(state.expire(requestID: "g3"))
    }

    func testDecodesRelayMutes() throws {
        guard case .relayMutes(let frame) = try decode(#"""
        {"type":"relay_mutes","mutes":[{"sender":"m_ana","name":"Ana"},{"sender":"s_3f9a1c2b7d","name":"a household member"},
          {"sender":""},{"name":"x"},{"sender":"m_ana","name":"again"}]}
        """#) else { return XCTFail("not relay_mutes") }
        XCTAssertEqual(frame.mutes, [
            RelayMutesIn.Muted(sender: "m_ana", name: "Ana"),
            RelayMutesIn.Muted(sender: "s_3f9a1c2b7d", name: "a household member"),
        ])
        XCTAssertTrue(HouseholdRouting.owns(.relayMutes(frame)))
        guard case .relayMutes(let empty) = try decode(#"{"type":"relay_mutes","mutes":null}"#) else {
            return XCTFail("not relay_mutes")
        }
        XCTAssertEqual(empty.mutes, [])
    }

    func testRelayMutesAreTheTruth() {
        var inbox = RelayInbox()
        XCTAssertNil(inbox.mutedList, "an older gateway sends no list")
        // Muted from another device: the list says so.
        inbox.applyMutes(RelayMutesIn(mutes: [RelayMutesIn.Muted(sender: "s_0a1b2c3d4e", name: "a household member")]))
        XCTAssertTrue(inbox.isMuted("s_0a1b2c3d4e"))
        XCTAssertTrue(RelayInbox.canMute("s_0a1b2c3d4e"), "an opaque handle can be muted and unmuted")
        // Unmute from here: shown at once, and the next list settles it.
        XCTAssertNotNil(inbox.beginMute("s_0a1b2c3d4e", muted: false, requestID: "r1"))
        XCTAssertEqual(inbox.received(SharedResultIn(requestID: "r1", ok: true))?.notice,
                       "Messages from a household member are no longer muted.")
        XCTAssertEqual(inbox.mutedList, [])
        XCTAssertFalse(inbox.isMuted("s_0a1b2c3d4e"))
        inbox.applyMutes(RelayMutesIn(mutes: [RelayMutesIn.Muted(sender: "m_bo", name: "Bo")]))
        XCTAssertTrue(inbox.isMuted("m_bo"))
        XCTAssertFalse(inbox.isMuted("s_0a1b2c3d4e"))
        inbox.reset()
        XCTAssertNil(inbox.mutedList)
    }

    func testHouseholdFramesAreRoutedBeforeThreads() throws {
        // Gateway-wide frames: never offered to a thread.
        for json in [
            #"{"type":"shared_items","items":[]}"#,
            #"{"type":"shared_item","request_id":"r","item":null}"#,
            #"{"type":"shared_result","request_id":"r","ok":true}"#,
            #"{"type":"shared_changed","item_id":"a","change":"deleted"}"#,
            #"{"type":"relay_notice","from":"owner","from_name":"the owner","agent":"Rex","text":"hi"}"#,
            #"{"type":"relay_mutes","mutes":[]}"#,
            #"{"type":"error_response","session_key":"","code":"read_only","message":"x"}"#,
        ] {
            XCTAssertTrue(HouseholdRouting.owns(try decode(json)), json)
        }
        // Everything else goes on to the threads.
        for json in [
            #"{"type":"error_response","session_key":"","code":"forbidden","message":"x"}"#,
            #"{"type":"stream_start","session_key":"s1","request_id":"r1"}"#,
            #"{"type":"surface_op","scope":"home","op":"snapshot","rev":1}"#,
        ] {
            XCTAssertFalse(HouseholdRouting.owns(try decode(json)), json)
        }
    }

    func testReadOnlyErrorNamesItsTile() throws {
        guard case .error(let error) = try decode(#"""
        {"type":"error_response","session_key":"","code":"read_only","message":"x","widget_id":"shared.trash"}
        """#) else { return XCTFail("not error_response") }
        XCTAssertEqual(error.widgetID, "shared.trash")
        XCTAssertNotNil(MemberHome.notice(for: error))
        guard case .error(let older) = try decode(#"{"type":"error_response","code":"read_only","message":"x"}"#) else {
            return XCTFail("not error_response")
        }
        XCTAssertNil(older.widgetID, "an older gateway names no tile")
    }

    func testEmojiSurviveCleaning() {
        // Joiner sequences, variation selectors and subdivision flags.
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        XCTAssertEqual(HouseholdText.line("Dinner \(family)"), "Dinner \(family)")
        XCTAssertEqual(HouseholdText.line("\u{2764}\u{FE0F}"), "\u{2764}\u{FE0F}")
        let wales = "\u{1F3F4}\u{E0067}\u{E0062}\u{E0077}\u{E006C}\u{E0073}\u{E007F}"
        XCTAssertEqual(HouseholdText.line(wales), wales)
        // Bidi controls and other zero-width characters still go.
        XCTAssertEqual(HouseholdText.line("a\u{202E}b\u{200B}c\u{2066}d\u{FEFF}"), "abcd")
    }

    func testRelaySummaryCarriesNoText() {
        var inbox = RelayInbox()
        let notice = inbox.receive(
            RelayNoticeIn(from: "m_ana", fromName: "Ana", agent: "Rex", text: "The door code is 1234"), id: "n", now: t0)
        XCTAssertEqual(notice?.summary, "Message from Ana")
        XCTAssertFalse(notice?.summary.contains("1234") ?? true)
        let nameless = inbox.receive(RelayNoticeIn(from: "s_0a1b2c3d4e", fromName: "", agent: "Rex", text: "x"), id: "m", now: t0)
        XCTAssertEqual(nameless?.summary, "Message from someone in the household")
    }
}
