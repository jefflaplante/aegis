import XCTest
@testable import AegisCore

/// `surface.compact.v1`: links, small round and picture buttons, rows that
/// wrap, text held to a few lines and smaller list thumbnails.
final class CompactSceneTests: XCTestCase {
    private func node(_ json: String) throws -> SceneNode {
        try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
    }

    func testTheCapabilityIsDeclaredForOwnersAndMembers() {
        XCTAssertEqual(Capability.surfaceCompactV1, "surface.compact.v1")
        XCTAssertTrue(Capability.declared.contains(Capability.surfaceCompactV1))
        let member = MemberAccess(principal: PrincipalInfo(id: "m_x", kind: "member"), features: GatewayFeatures())
        XCTAssertTrue(member.capabilities().contains(Capability.surfaceCompactV1))
    }

    func testARoomsStatusButton() throws {
        let here = try node(#"""
        {"type": "action", "action_id": "here-kitchen", "label": "Kitchen: playing Disappear · Lane 8. Music you start plays here.",
         "style": "round", "icon": "speaker", "size": "s", "on": true, "fill": "solid", "tone": "accent",
         "plugin": {"tool": "target", "args": {"room": "Kitchen"}}}
        """#)
        XCTAssertTrue(CompactScene.isSmall(here))
        XCTAssertTrue(MediaAction.isRound(here))
        XCTAssertTrue(MediaAction.isOn(here))
        XCTAssertEqual(CompactScene.fill(here), .solid)
        XCTAssertFalse(CompactScene.isLink(here))

        let idle = try node(#"{"type": "action", "action_id": "here-den", "label": "Den", "style": "round", "icon": "speaker", "size": "s"}"#)
        XCTAssertNil(CompactScene.fill(idle))
        XCTAssertFalse(MediaAction.isOn(idle))
        let odd = try node(#"{"type": "action", "action_id": "x", "label": "X", "style": "round", "icon": "speaker", "size": "s", "fill": "sparkly"}"#)
        XCTAssertNil(CompactScene.fill(odd), "a fill this build has no name for is none")
    }

    func testALinkAndASmallCover() throws {
        let link = try node(#"{"type": "action", "action_id": "move", "label": "Move music…", "style": "link", "sheet": {"view": "rooms_sheet"}}"#)
        XCTAssertTrue(CompactScene.isLink(link))
        XCTAssertNil(CoverButton.picture(link))

        let cover = try node(#"""
        {"type": "action", "action_id": "d1", "label": "Night drive · Draft", "size": "s", "badge": "  DRAFT  ",
         "image": {"media": "0123456789abcdef0123456789abcdef", "alt": "Cover"}}
        """#)
        XCTAssertTrue(CompactScene.isSmall(cover))
        XCTAssertEqual(CompactScene.badge(cover), "DRAFT")
        let long = try node(#"{"type": "action", "action_id": "d2", "label": "x", "size": "s", "badge": "ABCDEFGHIJKLMNOP"}"#)
        XCTAssertEqual(CompactScene.badge(long), "ABCDEFGHIJKL")
    }

    func testWrapLinesAndThumbnails() throws {
        XCTAssertTrue(CompactScene.wraps(try node(#"{"type": "stack", "axis": "h", "wrap": true, "children": []}"#)))
        XCTAssertFalse(CompactScene.wraps(try node(#"{"type": "stack", "axis": "v", "wrap": true, "children": []}"#)))
        XCTAssertFalse(CompactScene.wraps(try node(#"{"type": "stack", "axis": "h", "children": []}"#)))
        XCTAssertEqual(CompactScene.lines(try node(#"{"type": "text", "value": "a", "lines": 1}"#)), 1)
        XCTAssertEqual(CompactScene.lines(try node(#"{"type": "text", "value": "a", "lines": 40}"#)), 6)
        XCTAssertNil(CompactScene.lines(try node(#"{"type": "text", "value": "a"}"#)))
        XCTAssertEqual(CompactScene.thumbSide(try node(#"{"type": "list", "image_size": "s", "items": []}"#)), CompactScene.smallThumbSide)
        XCTAssertEqual(CompactScene.thumbSide(try node(#"{"type": "list", "items": []}"#)), ListThumb.side)
    }

    /// Six small covers across on a tile wide enough, fewer on a narrow
    /// one: `columns` is the most, `min_cell` the narrowest.
    func testColumnsAndMinCellTogether() {
        XCTAssertEqual(SceneLayoutMath.requestedColumns(wanted: 6, minCell: 40, width: 500, spacing: 8), 6)
        XCTAssertEqual(SceneLayoutMath.requestedColumns(wanted: 6, minCell: 40, width: 200, spacing: 8), 4)
        XCTAssertEqual(SceneLayoutMath.requestedColumns(wanted: nil, minCell: 40, width: 500, spacing: 8), 10)
    }
}
