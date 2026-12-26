import XCTest
@testable import AegisCore

/// A list of journal bullets: the fields read, what a row offers by tap,
/// hold and slider, the option sent, the glyphs, and where the bullet is on
/// its track. All names are invented.
final class ListJournalTests: XCTestCase {
    /// The fixture the gateway's validator accepts (conduit
    /// internal/surface/testdata/list_journal.json, the same file).
    private func fixture() throws -> ListSpec {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "list_journal", withExtension: "json", subdirectory: "Fixtures"))
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
        return ListSpec(try XCTUnwrap(SceneNode(value)))
    }

    private func item(_ spec: ListSpec, _ id: String) throws -> ListItem {
        try XCTUnwrap(spec.items.first { $0.id == id })
    }

    func testTheGatewayFixtureIsReadInFull() throws {
        let spec = try fixture()
        XCTAssertTrue(spec.isJournal)
        XCTAssertEqual(spec.menu, ["priority", "explore"])
        XCTAssertEqual(spec.slider, ["done", "tomorrow", "later", "strike"])
        let later = try XCTUnwrap(spec.actions.first { $0.id == "later" })
        XCTAssertEqual(later.options.map(\.label), ["Next week", "February", "Someday"])
        XCTAssertEqual(later.pendingIcon, "bujo-scheduled")
        XCTAssertNil(spec.actions.first { $0.id == "priority" }?.pendingIcon)

        let first = try item(spec, "e1")
        XCTAssertEqual(first.tap, "done")
        XCTAssertEqual(first.signifiers, ["bujo-priority"])
        XCTAssertEqual(first.indent, 0)
        XCTAssertNil(first.menu)
        XCTAssertEqual(try item(spec, "e2").indent, 1)
        XCTAssertEqual(try item(spec, "e5").menu, [])
        XCTAssertTrue(try item(spec, "e8").struck)
        XCTAssertFalse(first.struck)
        for row in spec.items { XCTAssertNotNil(ListGlyph.named(row.icon), row.id) }
    }

    func testWhatARowOffers() throws {
        let spec = try fixture()
        let open = try item(spec, "e1")
        XCTAssertEqual(spec.tapAction(for: open)?.id, "done")
        XCTAssertEqual(spec.menuActions(for: open).map(\.id), ["priority", "explore"])
        // The tap's action first, then the sides, then what the menu adds.
        XCTAssertEqual(spec.allActions(for: open).map(\.id), ["done", "tomorrow", "later", "strike", "priority", "explore"])
        XCTAssertEqual(spec.sliderStops(for: open).map(\.id), ["done", "tomorrow", "later", "strike"])

        // An event has no done: its slider has the stops it offers.
        let event = try item(spec, "e3")
        XCTAssertNil(spec.tapAction(for: event))
        XCTAssertEqual(spec.sliderStops(for: event).map(\.id), ["tomorrow", "strike"])

        // A done task is reopened by a tap; reopen is not a stop.
        let done = try item(spec, "e5")
        XCTAssertEqual(spec.tapAction(for: done)?.id, "reopen")
        XCTAssertEqual(spec.menuActions(for: done), [])
        XCTAssertEqual(spec.allActions(for: done).map(\.id), ["reopen"])
        XCTAssertEqual(spec.sliderStops(for: done), [])

        // A migrated task offers nothing.
        let moved = try item(spec, "e6")
        XCTAssertEqual(spec.allActions(for: moved), [])
        XCTAssertEqual(spec.sliderStops(for: moved), [])
    }

    func testAMailListIsNoJournal() {
        let spec = ListSpec(
            actions: [ListAction(id: "archive", label: "Archive", effect: .remove)], trailing: ["archive"],
            items: [ListItem(id: "m1", title: "Acme Billing", icon: "envelope")])
        XCTAssertFalse(spec.isJournal)
        XCTAssertNil(spec.tapAction(for: spec.items[0]))
        XCTAssertEqual(spec.allActions(for: spec.items[0]).map(\.id), ["archive"])
        XCTAssertEqual(spec.sliderStops(for: spec.items[0]), [])
    }

    func testRowFieldsAreKeptWithinTheirLimits() {
        let row = ListItem(
            id: "a", title: "A", signifiers: ["bujo-priority", "bujo-explore", "star", "flag"], indent: 7)
        XCTAssertEqual(row.signifiers.count, ListSpec.maxSignifiers)
        XCTAssertEqual(row.indent, ListSpec.maxIndent)
        XCTAssertEqual(ListItem(id: "b", title: "B", indent: -1).indent, 0)
    }

    func testTheOptionIsSentAndSentAgain() throws {
        let key = ListRowKey(widgetID: "plugin.bujo.today", nodeID: "bujo-today", itemID: "e1")
        let later = ListAction(
            id: "later", label: "Later", pendingIcon: "bujo-scheduled",
            options: [ListOption(label: "Next week"), ListOption(label: "Someday")])
        var outbox = ListOutbox()
        let frame = outbox.begin(opID: "op-1", key: key, action: later, itemTitle: "Renew the Acme certificate", option: 1)
        XCTAssertEqual(frame.option, 1)
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(frame)) as? [String: Any]
        XCTAssertEqual(sent?["option"] as? Int, 1)
        XCTAssertEqual(sent?["action"] as? String, "later")
        // After a reconnect the same choice goes out under the same id.
        XCTAssertEqual(outbox.unanswered(), [.action(frame)])
        // Until the gateway speaks, the row waits on the action.
        let states = outbox.states(widgetID: key.widgetID, nodeID: key.nodeID, gateway: [:])
        XCTAssertEqual(states["e1"]?.pending, "later")

        // An action without options sends none.
        let plain = outbox.begin(opID: "op-2", key: key, action: ListAction(id: "done", label: "Done"), itemTitle: "A")
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plain)) as? [String: Any]
        XCTAssertNil(encoded?["option"])
        XCTAssertEqual(SurfaceItemResultIn.reason(code: "bad_option"), "That row no longer offers this")
    }

    /// With no gateway (the demo) a keep with a pending icon marks the row
    /// for good, and Undo takes the mark back.
    func testALocalKeepMarksTheBullet() throws {
        let spec = try fixture()
        let row = try item(spec, "e1")
        var local = ListLocalState()
        local.apply(try XCTUnwrap(spec.actions.first { $0.id == "done" }), to: row)
        var shown = try XCTUnwrap(local.visible(spec.items).first)
        XCTAssertEqual(shown.icon, "bujo-done")
        XCTAssertNil(shown.tap)
        XCTAssertNil(local.pending["e1"])
        local.undoLast()
        XCTAssertEqual(local.visible(spec.items).first?.icon, "bujo-task")

        local.apply(try XCTUnwrap(spec.actions.first { $0.id == "strike" }), to: row)
        shown = try XCTUnwrap(local.visible(spec.items).first)
        XCTAssertEqual(shown.icon, "bujo-struck")
        XCTAssertTrue(shown.struck)

        // A keep without one still shows as waiting.
        local.apply(try XCTUnwrap(spec.actions.first { $0.id == "priority" }), to: try item(spec, "e2"))
        XCTAssertEqual(local.pending["e2"], "Priority")
    }

    func testEveryJournalIconHasAGlyphAndAStandIn() {
        let names = [
            "bujo-task", "bujo-done", "bujo-migrated", "bujo-scheduled", "bujo-struck", "bujo-event", "bujo-note",
            "bujo-priority", "bujo-inspiration", "bujo-explore",
        ]
        XCTAssertEqual(Set(ListGlyph.all.keys), Set(names))
        for name in names {
            let glyph = try? XCTUnwrap(ListGlyph.named(name))
            XCTAssertFalse(glyph?.base.isEmpty ?? true, name)
            XCTAssertNotNil(ListIcon.symbol(name), name)
            XCTAssertNotNil(ListGlyph.spoken(name), name)
        }
        // The task's dot stays under the cross and the chevrons.
        for name in ["bujo-done", "bujo-migrated", "bujo-scheduled", "bujo-struck"] {
            let glyph = ListGlyph.all[name]
            XCTAssertFalse(glyph?.mark.isEmpty ?? true, name)
            guard case .dot? = glyph?.base.first else { return XCTFail("\(name) has no dot") }
        }
        XCTAssertNil(ListGlyph.named("archive"))
        XCTAssertNil(ListGlyph.named(nil))
        // Every part stays inside the box.
        for (name, glyph) in ListGlyph.all {
            for part in glyph.base + glyph.mark {
                switch part {
                case .dot(let c, let r), .ring(let c, let r):
                    XCTAssertTrue(c.x - r >= 0 && c.x + r <= ListGlyph.box && c.y - r >= 0 && c.y + r <= ListGlyph.box, name)
                case .line(let points):
                    for p in points { XCTAssertTrue((0...ListGlyph.box).contains(p.x) && (0...ListGlyph.box).contains(p.y), name) }
                case .eye:
                    break
                }
            }
        }
    }

    func testTheSliderSnapsToItsStops() {
        let slider = ListSlider(track: 200, stops: 4)
        XCTAssertEqual(slider.gap, 50)
        XCTAssertEqual(slider.position(0), 0)
        XCTAssertEqual(slider.position(4), 200)
        XCTAssertEqual(slider.position(9), 200)
        // Back at the start nothing runs.
        XCTAssertEqual(slider.stop(travel: 0), 0)
        XCTAssertEqual(slider.stop(travel: 24), 0)
        XCTAssertEqual(slider.stop(travel: -80), 0)
        XCTAssertEqual(slider.stop(travel: 26), 1)
        XCTAssertEqual(slider.stop(travel: 74), 1)
        XCTAssertEqual(slider.stop(travel: 120), 2)
        XCTAssertEqual(slider.stop(travel: 5000), 4)
        // The bullet never leaves the track.
        XCTAssertEqual(slider.offset(travel: -30), 0)
        XCTAssertEqual(slider.offset(travel: 130), 130)
        XCTAssertEqual(slider.offset(travel: 900), 200)
    }

    func testTheSliderClaimsOnlyADragAwayFromTheBullet() {
        let slider = ListSlider(track: 200, stops: 3)
        XCTAssertTrue(slider.claims(dx: 12, dy: 2))
        XCTAssertFalse(slider.claims(dx: -12, dy: 2), "towards the edge is the row's swipe or the pager's")
        XCTAssertFalse(slider.claims(dx: 8, dy: 9), "up and down scrolls the page")
        XCTAssertFalse(ListSlider(track: 200, stops: 0).claims(dx: 12, dy: 0), "nothing to stop at")
        let none = ListSlider(track: -4, stops: 2)
        XCTAssertEqual(none.track, 0)
        XCTAssertEqual(none.stop(travel: 50), 0)
    }
}
