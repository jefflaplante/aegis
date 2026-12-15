import XCTest
@testable import AegisCore

/// The `list` node: reading it, which actions a row offers, what the
/// actions do on this device, and where a swipe is. All names are invented.
final class ListNodeTests: XCTestCase {
    private func node(_ json: String) throws -> SceneNode {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try XCTUnwrap(SceneNode(value))
    }

    /// A list whose actions the agent handles (conduit
    /// internal/surface/testdata/list_agent.json, the same file). Who
    /// handles an action is the gateway's business: this build offers and
    /// sends such an action like any other.
    func testAListWithAgentActionsIsReadLikeAnyOther() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "list_agent", withExtension: "json", subdirectory: "Fixtures"))
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
        let spec = ListSpec(try XCTUnwrap(SceneNode(value)))
        XCTAssertEqual(spec.actions.map(\.id), ["file", "star", "later", "read"])
        XCTAssertEqual(spec.actions.map(\.effect), [.remove, .set, .keep, .set])
        let first = try XCTUnwrap(spec.items.first)
        XCTAssertEqual(spec.actions(for: first, edge: .trailing).map(\.label), ["File", "Read later"])
        XCTAssertEqual(spec.actions(for: first, edge: .leading).map(\.label), ["Read", "Star"])
    }

    /// The fixture the gateway's validator accepts (conduit
    /// internal/surface/testdata/list_mail.json, the same file): what the
    /// gateway lets through, this build reads in full.
    func testTheGatewayFixtureIsReadInFull() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "list_mail", withExtension: "json", subdirectory: "Fixtures"))
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
        let node = try XCTUnwrap(SceneNode(value))
        XCTAssertEqual(node.type, ListSpec.nodeType)
        let spec = ListSpec(node)

        XCTAssertEqual(spec.empty, "Inbox zero")
        XCTAssertEqual(spec.maxRows, 5)
        XCTAssertEqual(spec.rowLimit(narrow: true), 5)
        XCTAssertEqual(spec.actions.map(\.id), ["read", "flag", "remind", "archive", "trash"])
        XCTAssertEqual(spec.actions.map(\.effect), [.set, .set, .keep, .remove, .remove])
        XCTAssertEqual(spec.actions[0].set, ["unread": false])
        XCTAssertEqual(spec.actions[0].altLabel, "Unread")
        XCTAssertEqual(spec.actions[0].altIcon, "envelope")
        XCTAssertEqual(spec.actions[1].tone, .warn)
        XCTAssertEqual(spec.leading, ["read", "remind"])
        XCTAssertEqual(spec.trailing, ["archive", "trash", "flag"])
        // Every icon the fixture names has a symbol here.
        for name in spec.actions.compactMap(\.icon) + spec.actions.compactMap(\.altIcon) + spec.items.compactMap(\.icon) {
            XCTAssertNotNil(ListIcon.symbol(name), name)
        }

        XCTAssertEqual(spec.items.map(\.id), ["m1", "m2", "m3", "m4"])
        let first = spec.items[0]
        XCTAssertEqual(first.title, "Acme Billing")
        XCTAssertEqual(first.subtitle, "Invoice for January")
        XCTAssertEqual(first.meta, "9:41")
        XCTAssertEqual(first.badge, "2")
        XCTAssertEqual(first.ref, "msg-0001")
        XCTAssertTrue(first.unread)
        XCTAssertFalse(first.flagged)
        XCTAssertEqual(first.detail?.hasPrefix("## Invoice for January"), true)
        XCTAssertEqual(spec.actions(for: first, edge: .leading).map(\.label), ["Read", "Remind me"])
        XCTAssertEqual(spec.actions(for: first, edge: .trailing).map(\.id), ["archive", "trash", "flag"])

        // A row's own sides replace the list's; a flagged row offers Unflag.
        let second = spec.items[1]
        XCTAssertTrue(second.flagged)
        XCTAssertEqual(spec.actions(for: second, edge: .trailing).map(\.id), ["trash"])
        XCTAssertEqual(spec.actions(for: second, edge: .leading).map(\.label), ["Unread", "Remind me"])

        let third = spec.items[2]
        XCTAssertEqual(third.icon, "check")
        XCTAssertEqual(third.tone, .ok)
        XCTAssertEqual(third.href, "https://example.com/builds/42")
        XCTAssertEqual(third.ref, "list:alpha@example.com=42")
        XCTAssertTrue(spec.allActions(for: third).isEmpty)

        let last = spec.items[3]
        XCTAssertNil(last.ref)
        XCTAssertNil(last.detail)
        XCTAssertNil(last.leading)
    }

    private func spec() throws -> ListSpec {
        ListSpec(try node(#"""
        {"type": "list", "empty": "All clear.",
         "actions": [
           {"id": "archive", "label": "Archive", "icon": "archive", "tone": "accent", "effect": "remove"},
           {"id": "read", "label": "Read", "icon": "envelope-open", "effect": "set", "set": {"unread": false, "color": true}},
           {"id": "flag", "label": "Flag", "effect": "set", "set": {"flagged": true}},
           {"id": "snooze", "label": "Snooze", "effect": "keep"},
           {"id": "reply", "effect": "later"},
           {"id": "archive", "label": "Twice"},
           {"label": "No id"}
         ],
         "leading": ["read"],
         "trailing": ["archive", "flag", "snooze", "reply"],
         "items": [
           {"id": "a", "title": "Rex", "subtitle": "Plan", "preview": "Two cases", "meta": "09:42", "unread": true},
           {"id": "b", "title": "Acme", "flagged": true, "badge": "Invoice", "trailing": ["snooze", "nope", "snooze"], "leading": []},
           {"id": "a", "title": "Same id"},
           {"title": "No id"},
           {"id": "c", "title": "Jo", "subtitle": "", "detail": "**Lunch**"}
         ]}
        """#))
    }

    // MARK: Reading

    /// An action with a `confirm` text asks before it runs, whatever
    /// started it; one without runs at once, and so does taking a `set`
    /// action back.
    func testAnActionWithConfirmAsksFirst() throws {
        let spec = ListSpec(try node("""
        {"type":"list","id":"rows","actions":[
          {"id":"trash","label":"Trash","tone":"crit","effect":"remove","confirm":"Delete this message?"},
          {"id":"file","label":"File","effect":"remove","confirm":"  File it away?  "},
          {"id":"remind","label":"Remind","confirm":"Remind tomorrow?"},
          {"id":"read","label":"Read","effect":"set","set":{"unread":false},"alt_label":"Unread","confirm":"Mark as read?"},
          {"id":"archive","label":"Archive","effect":"remove"},
          {"id":"blank","label":"Blank","confirm":"   "}],
         "items":[{"id":"m1","title":"Acme Billing","unread":true},{"id":"m2","title":"Rex"}]}
        """))
        let unread = spec.items[0], read = spec.items[1]
        func action(_ id: String) throws -> ListAction { try XCTUnwrap(spec.actions.first { $0.id == id }) }

        let trash = try XCTUnwrap(try action("trash").confirmation(for: unread))
        XCTAssertEqual(trash.title, "Delete this message?")
        XCTAssertEqual(trash.subject, "Acme Billing")
        XCTAssertEqual(trash.button, "Trash")
        XCTAssertEqual(trash.itemID, "m1")
        XCTAssertEqual(trash.action.id, "trash")
        XCTAssertTrue(trash.destructive)
        XCTAssertNotEqual(trash.id, try action("trash").confirmation(for: read)?.id)

        XCTAssertEqual(try action("file").confirmation(for: unread)?.title, "File it away?")
        XCTAssertEqual(try action("file").confirmation(for: unread)?.destructive, true)
        XCTAssertEqual(try action("remind").confirmation(for: unread)?.destructive, false)

        XCTAssertNil(try action("archive").confirmation(for: unread))
        XCTAssertNil(try action("blank").confirmation(for: unread))

        // As a row offers it: asked on the unread row, not when it would
        // only take the state back.
        XCTAssertEqual(try action("read").resolved(for: unread).confirmation(for: unread)?.title, "Mark as read?")
        let back = try action("read").resolved(for: read)
        XCTAssertEqual(back.label, "Unread")
        XCTAssertNil(back.confirmation(for: read))
    }

    func testReadsActionsAndRows() throws {
        let spec = try spec()
        XCTAssertEqual(spec.actions.map(\.id), ["archive", "read", "flag", "snooze", "reply"])
        XCTAssertEqual(spec.actions[0], ListAction(id: "archive", label: "Archive", icon: "archive", tone: .accent, effect: .remove))
        // Only the row state a list has can be set.
        XCTAssertEqual(spec.actions[1].set, ["unread": false])
        // No label: the id. An effect this build does not know: the row stays.
        XCTAssertEqual(spec.actions[4].label, "reply")
        XCTAssertEqual(spec.actions[4].effect, .keep)

        XCTAssertEqual(spec.items.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(spec.items[0].title, "Rex")
        XCTAssertEqual(spec.items[0].meta, "09:42")
        XCTAssertTrue(spec.items[0].unread)
        XCTAssertFalse(spec.items[0].flagged)
        XCTAssertNil(spec.items[0].leading)
        XCTAssertEqual(spec.items[1].leading, [])
        XCTAssertEqual(spec.items[1].badge, "Invoice")
        // An empty string is no subtitle.
        XCTAssertNil(spec.items[2].subtitle)
        XCTAssertEqual(spec.items[2].detail, "**Lunch**")
        XCTAssertEqual(spec.empty, "All clear.")
    }

    func testAnEmptyNodeReadsAsAnEmptyList() throws {
        let spec = ListSpec(try node(#"{"type": "list"}"#))
        XCTAssertEqual(spec, ListSpec())
    }

    // MARK: Actions per row

    func testARowUsesTheListsActionsUpToThree() throws {
        let spec = try spec()
        let row = spec.items[0]
        XCTAssertEqual(spec.actions(for: row, edge: .leading).map(\.id), ["read"])
        // Four were named; three are kept, the first first.
        XCTAssertEqual(spec.actions(for: row, edge: .trailing).map(\.id), ["archive", "flag", "snooze"])
    }

    func testARowsOwnActionsReplaceTheLists() throws {
        let spec = try spec()
        let row = spec.items[1]
        // An empty list of its own: no actions on that side.
        XCTAssertEqual(spec.actions(for: row, edge: .leading), [])
        // Unknown ids are skipped and an id counts once.
        XCTAssertEqual(spec.actions(for: row, edge: .trailing).map(\.id), ["snooze"])
    }

    func testAllActionsListsEachOnceTrailingFirst() throws {
        var spec = try spec()
        spec.leading = ["read", "archive"]
        XCTAssertEqual(spec.allActions(for: spec.items[0]).map(\.id), ["archive", "flag", "snooze", "read"])
    }

    func testIconNamesMapToSymbols() {
        for name in ["archive", "trash", "clock", "bell", "flag", "envelope", "envelope-open", "reply", "pin", "check",
                     "star", "folder", "mute", "eye", "more", "undo"] {
            XCTAssertNotNil(ListIcon.symbol(name), name)
        }
        // The sixteen mail icons, the ten of a journal (ListJournalTests)
        // and `edit` (ListSheetTests).
        XCTAssertEqual(ListIcon.symbols.count, 27)
        XCTAssertNil(ListIcon.symbol("rocket"))
        XCTAssertNil(ListIcon.symbol(nil))
    }

    // MARK: Local effects

    func testRemoveHidesTheRowAndUndoBringsItBack() throws {
        let spec = try spec()
        var state = ListLocalState()
        state.apply(spec.actions[0], to: spec.items[0])
        XCTAssertEqual(state.visible(spec.items).map(\.id), ["b", "c"])
        XCTAssertEqual(state.undo?.itemID, "a")
        XCTAssertEqual(state.undo?.itemTitle, "Rex")
        XCTAssertEqual(state.undo?.action.id, "archive")
        state.undoLast()
        XCTAssertEqual(state.visible(spec.items), spec.items)
        XCTAssertNil(state.undo)
    }

    func testSetWritesTheStateAndFlipsWhenItIsAlreadySo() throws {
        let spec = try spec()
        let read = spec.actions[1], flag = spec.actions[2]
        var state = ListLocalState()

        state.apply(read, to: spec.items[0])
        XCTAssertFalse(state.visible(spec.items)[0].unread)
        // Already read: the same action marks it unread again.
        state.apply(read, to: state.visible(spec.items)[0])
        XCTAssertTrue(state.visible(spec.items)[0].unread)

        // Row b is flagged already: "Flag" takes the flag off.
        state.apply(flag, to: state.visible(spec.items)[1])
        XCTAssertFalse(state.visible(spec.items)[1].flagged)
        state.undoLast()
        XCTAssertTrue(state.visible(spec.items)[1].flagged)
        // Only the last action is undone.
        XCTAssertTrue(state.visible(spec.items)[0].unread)
    }

    func testKeepMarksTheRowPendingUntilUndone() throws {
        let spec = try spec()
        var state = ListLocalState()
        state.apply(spec.actions[3], to: spec.items[2])
        XCTAssertEqual(state.pending, ["c": "Snooze"])
        XCTAssertEqual(state.visible(spec.items).map(\.id), ["a", "b", "c"])
        state.undoLast()
        XCTAssertEqual(state.pending, [:])
    }

    func testForgettingTheUndoKeepsTheEffect() throws {
        let spec = try spec()
        var state = ListLocalState()
        state.apply(spec.actions[0], to: spec.items[1])
        state.forgetUndo()
        state.undoLast()
        XCTAssertEqual(state.visible(spec.items).map(\.id), ["a", "c"])
    }

    // MARK: Swipe

    /// A 320 point row, 64 point buttons, one leading and three trailing.
    private let swipe = ListSwipe(width: 320, button: 64, leadingCount: 1, trailingCount: 3)

    func testOpenWidthsAndFullThresholds() {
        XCTAssertEqual(swipe.openWidth(.leading), 64)
        XCTAssertEqual(swipe.openWidth(.trailing), 192)
        // One button: half the row and a bit. Three: past the buttons.
        XCTAssertEqual(swipe.fullThreshold(.leading), 176)
        XCTAssertEqual(swipe.fullThreshold(.trailing), 192 + 57.6, accuracy: 0.001)
    }

    func testButtonsNarrowSoAFullSwipeFitsInANarrowRow() {
        XCTAssertEqual(ListSwipe.buttonWidth(preferred: 64, rowWidth: 320, count: 3), 64)
        XCTAssertEqual(ListSwipe.buttonWidth(preferred: 64, rowWidth: 320, count: 0), 64)
        let button = ListSwipe.buttonWidth(preferred: 64, rowWidth: 200, count: 3)
        XCTAssertEqual(button, 200 * 0.62 / 3, accuracy: 0.001)
        let narrow = ListSwipe(width: 200, button: button, leadingCount: 0, trailingCount: 3)
        XCTAssertGreaterThan(narrow.fullThreshold(.trailing), narrow.openWidth(.trailing))
        // The row can be dragged that far.
        XCTAssertLessThan(narrow.fullThreshold(.trailing), narrow.width)
        XCTAssertEqual(narrow.phase(offset: narrow.offset(start: 0, translation: -190)), .full(.trailing))
    }

    func testOffsetFollowsTheDragWithinTheRow() {
        XCTAssertEqual(swipe.offset(start: 0, translation: -80), -80)
        XCTAssertEqual(swipe.offset(start: 0, translation: 500), 320)
        XCTAssertEqual(swipe.offset(start: -192, translation: 100), -92)
        XCTAssertEqual(swipe.offset(start: 0, translation: 0), 0)
    }

    func testASideWithNoActionsOnlyGivesALittle() {
        let oneSided = ListSwipe(width: 320, button: 64, leadingCount: 0, trailingCount: 2)
        XCTAssertEqual(oneSided.offset(start: 0, translation: 50), 9, accuracy: 0.001)
        XCTAssertEqual(oneSided.offset(start: 0, translation: 400), 18)
        XCTAssertEqual(oneSided.phase(offset: 18), .rest)
        XCTAssertEqual(oneSided.settle(offset: 18), .close)
    }

    func testPhases() {
        XCTAssertEqual(swipe.phase(offset: 0), .rest)
        XCTAssertEqual(swipe.phase(offset: -40), .reveal(.trailing))
        XCTAssertEqual(swipe.phase(offset: -249), .reveal(.trailing))
        XCTAssertEqual(swipe.phase(offset: -250), .full(.trailing))
        XCTAssertEqual(swipe.phase(offset: 100), .reveal(.leading))
        XCTAssertEqual(swipe.phase(offset: 176), .full(.leading))
    }

    func testSettling() {
        // Short of half the buttons: shut. Past it: open.
        XCTAssertEqual(swipe.settle(offset: -90), .close)
        XCTAssertEqual(swipe.settle(offset: -100), .open(.trailing))
        XCTAssertEqual(swipe.settle(offset: 40), .open(.leading))
        // A flick decides, whichever side of half-way.
        XCTAssertEqual(swipe.settle(offset: -30, velocity: -600), .open(.trailing))
        XCTAssertEqual(swipe.settle(offset: -150, velocity: 600), .close)
        XCTAssertEqual(swipe.settle(offset: 20, velocity: 600), .open(.leading))
        // Only distance runs an action, and speed cannot stop one.
        XCTAssertEqual(swipe.settle(offset: -200, velocity: -5000), .open(.trailing))
        XCTAssertEqual(swipe.settle(offset: -260, velocity: 900), .run(.trailing))
        XCTAssertEqual(swipe.settle(offset: 180), .run(.leading))

        XCTAssertEqual(swipe.restOffset(.close), 0)
        XCTAssertEqual(swipe.restOffset(.run(.trailing)), 0)
        XCTAssertEqual(swipe.restOffset(.open(.leading)), 64)
        XCTAssertEqual(swipe.restOffset(.open(.trailing)), -192)
    }

    func testARowClaimsOnlySidewaysDragsTowardsItsActions() {
        // Sideways, towards actions.
        XCTAssertTrue(swipe.claims(dx: -10, dy: 2, start: 0))
        XCTAssertTrue(swipe.claims(dx: 10, dy: -3, start: 0))
        // Up, down and diagonal belong to the page.
        XCTAssertFalse(swipe.claims(dx: 0, dy: 12, start: 0))
        XCTAssertFalse(swipe.claims(dx: 8, dy: 8, start: 0))
        XCTAssertFalse(swipe.claims(dx: -10, dy: 9, start: 0))
        XCTAssertFalse(swipe.claims(dx: 0, dy: 0, start: 0))

        // Towards a side with nothing on it: the pager's.
        let oneSided = ListSwipe(width: 320, button: 64, leadingCount: 0, trailingCount: 2)
        XCTAssertFalse(oneSided.claims(dx: 10, dy: 0, start: 0))
        XCTAssertTrue(oneSided.claims(dx: -10, dy: 0, start: 0))
        // An open row takes a drag either way, to close.
        XCTAssertTrue(oneSided.claims(dx: 10, dy: 0, start: -128))
        // No actions at all (a shared tile): never.
        let none = ListSwipe(width: 320, button: 64, leadingCount: 0, trailingCount: 0)
        XCTAssertFalse(none.claims(dx: 10, dy: 0, start: 0))
        XCTAssertFalse(none.claims(dx: -10, dy: 0, start: 0))
    }

    // MARK: Actions that set a state

    func testASetActionIsOfferedAsWhatItWillDo() throws {
        let spec = try spec()
        let read = ListAction(
            id: "read", label: "Read", icon: "envelope-open", effect: .set, set: ["unread": false],
            altLabel: "Unread", altIcon: "envelope")
        // An unread row: the action as written.
        let unread = ListItem(id: "x", title: "X", unread: true)
        XCTAssertEqual(read.resolved(for: unread), read)
        // A read row: its opposite, by name, icon and what it writes.
        let opposite = read.resolved(for: ListItem(id: "y", title: "Y"))
        XCTAssertEqual(opposite.id, "read")
        XCTAssertEqual(opposite.label, "Unread")
        XCTAssertEqual(opposite.icon, "envelope")
        XCTAssertEqual(opposite.set, ["unread": true])
        // And back again from there.
        XCTAssertEqual(opposite.resolved(for: unread).label, "Read")

        // No other name given: "Undo" and its own.
        let flag = ListAction(id: "flag", label: "Flag", effect: .set, set: ["flagged": true])
        XCTAssertEqual(flag.resolved(for: ListItem(id: "z", title: "Z", flagged: true)).label, "Undo flag")
        // Other effects are never turned round.
        let archive = ListAction(id: "archive", label: "Archive", effect: .remove)
        XCTAssertEqual(archive.resolved(for: unread), archive)

        // A row's actions come resolved, and running one does what it says.
        var state = ListLocalState()
        let row = try XCTUnwrap(state.visible(spec.items).first { $0.id == "c" })
        let offered = try XCTUnwrap(spec.actions(for: row, edge: .leading).first)
        XCTAssertEqual(offered.label, "Undo read")
        state.apply(offered, to: row)
        XCTAssertEqual(state.visible(spec.items).first { $0.id == "c" }?.unread, true)
        let after = try XCTUnwrap(state.visible(spec.items).first { $0.id == "c" })
        XCTAssertEqual(spec.actions(for: after, edge: .leading).first?.label, "Read")
    }

    // MARK: The box

    func testMaxRowsIsReadAndKeptInRange() throws {
        XCTAssertNil(try spec().maxRows)
        XCTAssertEqual(ListSpec(try node(#"{"type": "list", "max_rows": 3}"#)).maxRows, 3)
        XCTAssertEqual(ListSpec(try node(#"{"type": "list", "max_rows": 0}"#)).maxRows, 1)
        XCTAssertEqual(ListSpec(try node(#"{"type": "list", "max_rows": 400}"#)).maxRows, 50)
        XCTAssertNil(ListSpec(try node(#"{"type": "list", "max_rows": "many"}"#)).maxRows)
        XCTAssertEqual(ListSpec(maxRows: 99).maxRows, 50)
    }

    func testTheDefaultRowLimitIsLowerOnANarrowScreen() throws {
        // The node does not say: four on a phone, six elsewhere.
        XCTAssertEqual(try spec().rowLimit(narrow: true), 4)
        XCTAssertEqual(try spec().rowLimit(narrow: false), 6)
        // It does: that number on every width, above or below the default.
        let eight = ListSpec(try node(#"{"type": "list", "max_rows": 8}"#))
        XCTAssertEqual(eight.rowLimit(narrow: true), 8)
        XCTAssertEqual(eight.rowLimit(narrow: false), 8)
        let two = ListSpec(maxRows: 2)
        XCTAssertEqual(two.rowLimit(narrow: true), 2)
        XCTAssertEqual(two.rowLimit(narrow: false), 2)
    }

    func testALongListIsAsTallAsItsFirstRows() {
        // Every row fits: no box.
        XCTAssertNil(ListSpec.boxHeight(rowHeights: [60, 70], maxRows: 2))
        XCTAssertNil(ListSpec.boxHeight(rowHeights: [], maxRows: 6))
        // One more than fits: the height of the first two.
        XCTAssertEqual(ListSpec.boxHeight(rowHeights: [60, 70, 80], maxRows: 2), 130)
        // A row on show not measured yet: wait for it.
        XCTAssertNil(ListSpec.boxHeight(rowHeights: [60, 0, 80], maxRows: 2))
        // A row beyond the box need not be.
        XCTAssertEqual(ListSpec.boxHeight(rowHeights: [60, 70, 0], maxRows: 2), 130)
    }

    /// A row's menu offers Details only when they say more than the row.
    func testARowHasMoreToShowOnlyWithTextOfItsOwn() throws {
        let spec = ListSpec(try node("""
        {"type": "list", "items": [
          {"id": "plain", "title": "Acme Paper", "subtitle": "contact: Rex", "meta": "9:41", "badge": "2"},
          {"id": "detail", "title": "Acme Tools", "detail": "**Acme Tools**"},
          {"id": "link", "title": "Acme Freight", "href": "https://example.com/freight"},
          {"id": "preview", "title": "Acme Ink", "preview": "A long line the row may cut short."},
          {"id": "empty", "title": "Acme Glue", "detail": ""}
        ]}
        """))
        XCTAssertEqual(spec.items.map(\.hasMoreToShow), [false, true, true, true, false])
    }
}
