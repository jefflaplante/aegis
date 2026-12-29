import XCTest
@testable import AegisCore

/// Household members, client side: `gateway_info.principal` and
/// `features`, what each connection is offered, and the member's home
/// screen. All names and ids here are invented.
final class MembersTests: XCTestCase {
    private func info(_ json: String) throws -> GatewayInfo {
        guard case .gatewayInfo(let frame) = try WireCodec.decode(Data(json.utf8)) else {
            XCTFail("not gateway_info")
            return GatewayInfo(assistantName: "")
        }
        return frame
    }

    // MARK: gateway_info

    func testOlderGatewaySendsNoPrincipal() throws {
        let frame = try info(#"{"type":"gateway_info","assistant_name":"Rex","version":"1.0","tool_count":12}"#)
        XCTAssertEqual(frame.assistantName, "Rex")
        XCTAssertNil(frame.principal)
        XCTAssertNil(frame.features)
        XCTAssertFalse(MemberAccess(frame).isMember)
        XCTAssertEqual(MemberAccess(frame), .owner)
    }

    func testOwnerOfAHouseholdHasAPrincipalAndNoFeatures() throws {
        let frame = try info(#"""
        {"type":"gateway_info","assistant_name":"Rex","principal":{"id":"owner","kind":"owner"}}
        """#)
        XCTAssertEqual(frame.principal, PrincipalInfo(id: "owner", kind: "owner"))
        XCTAssertNil(frame.features)
        let access = MemberAccess(frame)
        XCTAssertFalse(access.isMember)
        XCTAssertNil(access.signedInAs, "the owner gets no badge")
        XCTAssertEqual(access.capabilities(), Capability.declared)
    }

    func testDecodesTheDocumentedMemberFrame() throws {
        let frame = try info(#"""
        {"type":"gateway_info","id":"gi_1","timestamp":"2026-01-01T00:00:00Z","assistant_name":"Rex","tool_count":5,
         "principal": { "id": "m_ana", "kind": "member", "display_name": "Ana" },
         "features":  { "home_screen": false, "entities": false, "voice": false,
                        "media_upload": false, "shared_space": true, "relay": true }}
        """#)
        XCTAssertEqual(frame.principal, PrincipalInfo(id: "m_ana", kind: "member", displayName: "Ana"))
        XCTAssertEqual(frame.features, GatewayFeatures(sharedSpace: true, relay: true))
        let access = MemberAccess(frame)
        XCTAssertTrue(access.isMember)
        XCTAssertEqual(access.signedInAs, "Signed in as Ana")
    }

    func testDecodingIsLenient() throws {
        // A principal without a kind, features of the wrong type, a flag
        // that is not `true`: the frame still reads, and nothing is on.
        let frame = try info(#"""
        {"type":"gateway_info","assistant_name":"Rex","principal":{"id":"m_x"},
         "features":{"home_screen":"yes","entities":1,"relay":true,"later_feature":true}}
        """#)
        XCTAssertNil(frame.principal)
        XCTAssertEqual(frame.features, GatewayFeatures(relay: true))
        let broken = try info(#"{"type":"gateway_info","assistant_name":"Rex","principal":"m_x","features":[1]}"#)
        XCTAssertNil(broken.principal)
        XCTAssertNil(broken.features)
        XCTAssertEqual(MemberAccess(broken), .owner)
    }

    func testMemberWithoutNameOrFeatures() throws {
        let frame = try info(#"{"type":"gateway_info","assistant_name":"Rex","principal":{"id":"m_x","kind":"member","display_name":"  "}}"#)
        let access = MemberAccess(frame)
        XCTAssertTrue(access.isMember)
        XCTAssertEqual(access.signedInAs, "Signed in as a household member")
        // Features missing: a member gets none of them.
        XCTAssertFalse(access.homeScreen)
        XCTAssertFalse(access.entities)
        XCTAssertFalse(access.householdSpace)
        XCTAssertFalse(access.relay)
    }

    func testSignedInNameIsCleaned() {
        let access = MemberAccess(
            principal: PrincipalInfo(id: "m_x", kind: "member", displayName: "Ro\u{202E}bin\nX"), features: GatewayFeatures())
        XCTAssertEqual(access.signedInAs, "Signed in as Robin X")
    }

    // MARK: The gating table

    private struct Row {
        var features: GatewayFeatures?
        var member: Bool
        var homeScreen, homePages, savedViews, entities, images, voice, declarations, household, relay: Bool
    }

    /// Every owner-only affordance, for the owner (with and without a
    /// principal), and for a member with each flag on alone, all on, and
    /// none.
    func testGatingTable() {
        let all = GatewayFeatures(homeScreen: true, entities: true, voice: true, mediaUpload: true, sharedSpace: true, relay: true)
        let rows: [(String, MemberAccess, Row)] = [
            ("no info", .owner, Row(member: false, homeScreen: true, homePages: true, savedViews: true, entities: true,
                                     images: true, voice: true, declarations: true, household: true, relay: true)),
            ("owner principal", MemberAccess(principal: PrincipalInfo(id: "owner", kind: "owner")),
             Row(member: false, homeScreen: true, homePages: true, savedViews: true, entities: true,
                 images: true, voice: true, declarations: true, household: true, relay: true)),
            ("member, no features", member(nil),
             Row(member: true, homeScreen: false, homePages: false, savedViews: false, entities: false,
                 images: false, voice: false, declarations: false, household: false, relay: false)),
            ("member, all false", member(GatewayFeatures()),
             Row(member: true, homeScreen: false, homePages: false, savedViews: false, entities: false,
                 images: false, voice: false, declarations: false, household: false, relay: false)),
            ("member, home", member(GatewayFeatures(homeScreen: true)),
             Row(member: true, homeScreen: true, homePages: false, savedViews: false, entities: false,
                 images: false, voice: false, declarations: false, household: false, relay: false)),
            ("member, home with pages and views", member(GatewayFeatures(homeScreen: true, homePages: true, savedViews: true)),
             Row(member: true, homeScreen: true, homePages: true, savedViews: true, entities: false,
                 images: false, voice: false, declarations: false, household: false, relay: false)),
            ("member, pages and views without a home", member(GatewayFeatures(homePages: true, savedViews: true)),
             Row(member: true, homeScreen: false, homePages: false, savedViews: false, entities: false,
                 images: false, voice: false, declarations: false, household: false, relay: false)),
            ("member, entities", member(GatewayFeatures(entities: true)),
             Row(member: true, homeScreen: false, homePages: false, savedViews: false, entities: true,
                 images: false, voice: false, declarations: false, household: false, relay: false)),
            ("member, voice", member(GatewayFeatures(voice: true)),
             Row(member: true, homeScreen: false, homePages: false, savedViews: false, entities: false,
                 images: false, voice: true, declarations: false, household: false, relay: false)),
            ("member, media", member(GatewayFeatures(mediaUpload: true)),
             Row(member: true, homeScreen: false, homePages: false, savedViews: false, entities: false,
                 images: true, voice: false, declarations: false, household: false, relay: false)),
            ("member, shared space", member(GatewayFeatures(sharedSpace: true)),
             Row(member: true, homeScreen: false, homePages: false, savedViews: false, entities: false,
                 images: false, voice: false, declarations: false, household: true, relay: false)),
            ("member, relay", member(GatewayFeatures(relay: true)),
             Row(member: true, homeScreen: false, homePages: false, savedViews: false, entities: false,
                 images: false, voice: false, declarations: false, household: false, relay: true)),
            ("member, all", member(all),
             Row(member: true, homeScreen: true, homePages: false, savedViews: false, entities: true,
                 images: true, voice: true, declarations: false, household: true, relay: true)),
        ]
        for (name, access, want) in rows {
            XCTAssertEqual(access.isMember, want.member, name)
            XCTAssertEqual(access.homeScreen, want.homeScreen, "\(name): home screen")
            XCTAssertEqual(access.homePages, want.homePages, "\(name): home pages")
            XCTAssertEqual(access.savedViews, want.savedViews, "\(name): saved views")
            XCTAssertEqual(access.entities, want.entities, "\(name): entities")
            XCTAssertEqual(access.imageAttachments, want.images, "\(name): images")
            XCTAssertEqual(access.gatewayVoice, want.voice, "\(name): voice")
            XCTAssertEqual(access.clientDeclarations, want.declarations, "\(name): client tools and nodes")
            XCTAssertEqual(access.householdSpace, want.household, "\(name): household")
            XCTAssertEqual(access.relay, want.relay, "\(name): relay")
            // No feature brings a plugin with it.
            for plugin in DataPlugin.allCases {
                XCTAssertEqual(access.uses(plugin), !want.member, "\(name): \(plugin)")
            }
        }
    }

    /// Training, the food log, and Health sync with lab results: the
    /// owner's always, a member's as `gateway_info.plugins` names them.
    func testPluginGatingTable() {
        let id = PrincipalInfo(id: "m_x", kind: "member")
        let all = GatewayFeatures(homeScreen: true, entities: true, voice: true, mediaUpload: true, sharedSpace: true, relay: true)
        let rows: [(String, MemberAccess, Set<DataPlugin>)] = [
            ("no info", .owner, [.training, .food, .health]),
            ("owner", MemberAccess(principal: PrincipalInfo(id: "owner", kind: "owner")), [.training, .food, .health]),
            ("owner, list ignored", MemberAccess(principal: PrincipalInfo(id: "owner", kind: "owner"), plugins: []), [.training, .food, .health]),
            ("member, no list", MemberAccess(principal: id, features: all), []),
            ("member, empty list", MemberAccess(principal: id, features: all, plugins: []), []),
            ("member, reps", MemberAccess(principal: id, plugins: ["reps"]), [.training]),
            ("member, fuel", MemberAccess(principal: id, plugins: ["fuel"]), [.food]),
            ("member, vitals", MemberAccess(principal: id, plugins: ["vitals"]), [.health]),
            ("member, all and one unknown", MemberAccess(principal: id, plugins: ["reps", "acme", "fuel", "vitals"]), [.training, .food, .health]),
        ]
        for (name, access, want) in rows {
            XCTAssertEqual(Set(DataPlugin.allCases.filter(access.uses)), want, name)
        }
    }

    func testPluginsAreReadFromGatewayInfo() throws {
        let member = #""principal":{"id":"m_x","kind":"member"}"#
        XCTAssertEqual(try info(#"{"type":"gateway_info","assistant_name":"Rex",\#(member),"plugins":["reps"]}"#).plugins, ["reps"])
        XCTAssertEqual(try info(#"{"type":"gateway_info","assistant_name":"Rex",\#(member),"plugins":[]}"#).plugins, [])
        XCTAssertNil(try info(#"{"type":"gateway_info","assistant_name":"Rex",\#(member)}"#).plugins)
        // One this build cannot read is none, not a failed frame.
        let odd = try info(#"{"type":"gateway_info","assistant_name":"Rex",\#(member),"plugins":{"reps":true}}"#)
        XCTAssertFalse(MemberAccess(odd).uses(.training))
    }

    /// Uploads run without a window: they go by what is saved for the
    /// address and token.
    func testRecordsGoOnlyFromSomeoneKnownToHaveThePlugin() throws {
        final class Memory: KeyValueStore {
            var values: [String: Any] = [:]
            func object(forKey defaultName: String) -> Any? { values[defaultName] }
            func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
            func removeObject(forKey defaultName: String) { values[defaultName] = nil }
        }
        let store = Memory()
        func state(_ identity: String, _ plugin: DataPlugin = .training) -> PersonalSync {
            .decide(plugin, store, accessKey: "access", identity: identity)
        }
        XCTAssertEqual(state("a"), .unknown, "the gateway has not said who this is")
        XCTAssertEqual(state(IdentityScope.none), .unknown)
        store.set("a", forKey: OwnerCarryOver.lastOwnerKey)
        XCTAssertEqual(state("a"), .allowed)
        XCTAssertEqual(state("b"), .unknown, "another token waits, also after an owner's")
        store.set(try JSONEncoder().encode(member(GatewayFeatures(homeScreen: true))), forKey: IdentityScope.key("access", identity: "b"))
        XCTAssertEqual(state("b"), .notOffered)
        XCTAssertEqual(state("a"), .allowed, "back on the owner's token")
        // An identity that was the owner's and is now a member's.
        store.set("b", forKey: OwnerCarryOver.lastOwnerKey)
        XCTAssertEqual(state("b"), .notOffered)
        // A member who has one plugin.
        let reps = MemberAccess(principal: PrincipalInfo(id: "m_y", kind: "member"), plugins: ["reps"])
        store.set(try JSONEncoder().encode(reps), forKey: IdentityScope.key("access", identity: "c"))
        XCTAssertEqual(state("c"), .allowed)
        XCTAssertEqual(state("c", .food), .notOffered)
    }

    /// A member's device never says to enter the owner's token.
    func testRefusalsDoNotAskForTheOwnersToken() {
        let text = HealthUploadError.notAllowed.message
        XCTAssertFalse(text.lowercased().contains("owner"), text)
    }

    private func member(_ features: GatewayFeatures?) -> MemberAccess {
        MemberAccess(principal: PrincipalInfo(id: "m_x", kind: "member"), features: features)
    }

    func testHelloCapabilitiesFollowAccess() {
        XCTAssertTrue(Capability.declared.contains("shared.v1"), "the owner declares the household space")
        XCTAssertEqual(MemberAccess.owner.capabilities(), Capability.declared)
        // A member never declares pages or saved views, and declares the
        // rest only as its features allow. Threads sync for a member the
        // same way as for the owner: no feature flag gates them. Drawing
        // the health nodes is about this app, not about access; so is
        // drawing a board, a music page's slider and round buttons, and
        // a page's chips, thumbnails and compact charts, and holding a
        // tile to its size.
        XCTAssertEqual(
            member(GatewayFeatures()).capabilities(),
            [Capability.surfaceV1, Capability.surfaceHealthV1, Capability.sessionInfoV1, Capability.threadsV1, Capability.camerasWallV1, Capability.camerasEventsV1, Capability.surfaceFlapV1, Capability.surfaceMediaV1,
             Capability.surfaceRichV1, Capability.surfaceLayoutV1, Capability.surfaceCompactV1, Capability.surfaceBarsV1,
             Capability.surfaceFormsV1, Capability.houseV1, Capability.houseCamerasV1])
        XCTAssertEqual(
            member(GatewayFeatures(homeScreen: true, entities: true, sharedSpace: true, relay: true)).capabilities(),
            [Capability.surfaceV1, Capability.surfaceHomeV1, Capability.surfaceHealthV1, Capability.sessionInfoV1, Capability.entities,
             Capability.sharedV1, Capability.threadsV1, Capability.camerasWallV1, Capability.camerasEventsV1, Capability.surfaceFlapV1, Capability.surfaceMediaV1,
             Capability.surfaceRichV1, Capability.surfaceLayoutV1, Capability.surfaceCompactV1, Capability.surfaceBarsV1,
             Capability.surfaceFormsV1, Capability.houseV1, Capability.houseCamerasV1])
        XCTAssertEqual(
            member(GatewayFeatures(relay: true)).capabilities(),
            [Capability.surfaceV1, Capability.surfaceHealthV1, Capability.sessionInfoV1, Capability.sharedV1, Capability.threadsV1, Capability.camerasWallV1, Capability.camerasEventsV1, Capability.surfaceFlapV1, Capability.surfaceMediaV1,
             Capability.surfaceRichV1, Capability.surfaceLayoutV1, Capability.surfaceCompactV1, Capability.surfaceBarsV1,
             Capability.surfaceFormsV1, Capability.houseV1, Capability.houseCamerasV1],
            "relay notices come with shared.v1")
    }

    func testMemberHelloLeavesOutClientTools() throws {
        let access = member(GatewayFeatures(homeScreen: true))
        let hello = ClientHello(
            client: "t", version: "1", capabilities: access.capabilities(),
            nodes: access.clientDeclarations ? ClientNode.catalog : nil,
            tools: access.clientDeclarations ? ClientTool.catalog : nil)
        let text = try XCTUnwrap(String(data: JSONEncoder().encode(hello), encoding: .utf8))
        XCTAssertFalse(text.contains("\"tools\""))
        XCTAssertFalse(text.contains("\"nodes\""))
        XCTAssertFalse(text.contains("surface.home.pages.v1"))
        XCTAssertFalse(text.contains("surface.views.v1"))
    }

    // MARK: The member's home screen

    private let memberSnapshot = #"""
    {"type": "surface_op", "id": "so_1", "timestamp": "2026-01-01T10:00:00Z",
     "session_key": "", "scope": "home",
     "op": "snapshot", "rev": 7, "widgets": [
       {"id": "todo", "title": "My list", "slot": "home", "order": 10,
        "updated_at": "2026-01-01T09:58:00Z",
        "root": {"type": "checklist", "items": [{"id": "milk", "label": "Milk"}]}},
       {"id": "shared.trash", "title": "Trash day", "slot": "home", "span": 2,
        "updated_at": "2026-01-01T06:00:00Z", "shared": true,
        "root": {"type": "stack", "children": [
          {"type": "text", "value": "Monday"},
          {"type": "entity", "entity": "light.guest_room", "label": "Guest light"},
          {"type": "text", "value": "Unavailable", "style": "caption"}]}}]}
    """#

    private func op(_ json: String) throws -> SurfaceOp {
        guard case .surfaceOp(let op) = try WireCodec.decode(Data(json.utf8)) else {
            XCTFail("not surface_op")
            return SurfaceOp(op: "snapshot", rev: 0)
        }
        return op
    }

    func testMemberSnapshotDecodesSharedTiles() throws {
        let snapshot = try op(memberSnapshot)
        var home = SurfaceState()
        XCTAssertEqual(home.apply(snapshot), .applied)
        XCTAssertNil(home.pages, "a member's home has one page")
        let shared = try XCTUnwrap(home.widgets.first { $0.id == "shared.trash" })
        XCTAssertEqual(shared.shared, true)
        XCTAssertTrue(MemberHome.isShared(shared, id: shared.id))
        let own = try XCTUnwrap(home.widgets.first { $0.id == "todo" })
        XCTAssertNil(own.shared)
        XCTAssertFalse(MemberHome.isShared(own, id: own.id))
        // Either mark makes a tile read-only.
        XCTAssertTrue(MemberHome.isShared(nil, id: "shared.other"))
        var flagged = own
        flagged.shared = true
        XCTAssertTrue(MemberHome.isShared(flagged, id: flagged.id))
    }

    /// A tile one of the owner's plugins draws, as the gateway sends a
    /// member its copy: display nodes only, rows numbered by position,
    /// pictures by their stored id alone.
    func testSharedPluginTileIsReadOnly() throws {
        let media = String(repeating: "a", count: 32)
        var home = SurfaceState()
        home.apply(try op(#"""
        {"type":"surface_op","session_key":"","scope":"home","op":"snapshot","rev":3,"widgets":[
          {"id":"shared.plugin.wx.now","title":"Weather","slot":"home","detail":"Rain at 4","shared":true,
           "root":{"type":"stack","children":[
             {"type":"list","empty":"Nothing","items":[{"id":"r1","title":"Today","image":{"media":"\#(media)","alt":"Rain"}}]},
             {"type":"image","media":"\#(media)"}]}}]}
        """#))
        let tile = try XCTUnwrap(home.widgets.first)
        XCTAssertTrue(MemberHome.isShared(tile, id: tile.id))
        XCTAssertEqual(tile.detail, "Rain at 4")
        let root = try XCTUnwrap(SceneNode(tile.root))
        XCTAssertEqual(root.children.map(\.type), ["list", "image"])
        XCTAssertEqual(root.children.last?.string("media"), media)
        // Not one of the member's own plugin tiles, by its id.
        XCTAssertFalse(tile.id.hasPrefix("plugin."))
    }

    func testMemberHomeHasNoBuiltInPlaceholders() throws {
        var home = SurfaceState()
        home.apply(try op(memberSnapshot))
        let owner = HomeBoard.tiles(widgets: home.widgets, placeholders: true).map(\.id)
        XCTAssertTrue(owner.contains("weather"), "the owner's board keeps its built-in tiles")
        let member = HomeBoard.tiles(widgets: home.widgets, placeholders: false).map(\.id)
        XCTAssertEqual(member, ["todo", "shared.trash"])
        // A member tile that reuses a built-in id is still shown.
        let reused = SurfaceWidget(id: "weather", slot: "home", root: .object(["type": .string("text")]))
        XCTAssertEqual(HomeBoard.tiles(widgets: [reused], placeholders: false).map(\.id), ["weather"])
    }

    func testEmptySnapshotClearsTheMemberHome() throws {
        var home = SurfaceState()
        home.apply(try op(memberSnapshot))
        XCTAssertFalse(home.widgets.isEmpty)
        // Home switched off: one empty snapshot, no widgets key at all.
        XCTAssertEqual(home.apply(try op(#"{"type":"surface_op","session_key":"","scope":"home","op":"snapshot","rev":8}"#)), .applied)
        XCTAssertTrue(home.widgets.isEmpty)
        XCTAssertTrue(HomeBoard.tiles(widgets: home.widgets, placeholders: false).isEmpty)
    }

    func testSnapshotsAreTakenWhateverTheirRev() throws {
        // Member home revs restart with the gateway; a snapshot is always
        // the whole home.
        var home = SurfaceState()
        home.apply(try op(memberSnapshot))
        XCTAssertEqual(home.apply(SurfaceOp(scope: "home", op: "snapshot", rev: 1, widgets: [])), .applied)
        XCTAssertEqual(home.rev, 1)
        XCTAssertTrue(home.widgets.isEmpty)
    }

    func testReadOnlyErrorBecomesANotice() throws {
        guard case .error(let error) = try WireCodec.decode(Data(#"""
        {"type":"error_response","session_key":"","code":"read_only","message":"That tile is shared by the owner and is read-only"}
        """#.utf8)) else { return XCTFail("not error_response") }
        XCTAssertNotNil(MemberHome.notice(for: error))
        XCTAssertNil(MemberHome.notice(for: ErrorResponse(code: "forbidden", message: "x")))
    }

    func testSharedTileHides() {
        let tile = SurfaceWidget(id: "shared.trash", slot: "home", updatedAt: "2026-01-01T06:00:00Z", root: .null)
        var hides = SharedTileHides()
        hides.hide(tile)
        XCTAssertTrue(hides.isHidden(tile))
        XCTAssertEqual(hides.hiddenIDs(in: [tile]), ["shared.trash"])
        XCTAssertFalse(hides.prune([tile]), "unchanged: kept")
        // The owner changed it: it comes back and is forgotten.
        var changed = tile
        changed.updatedAt = "2026-01-02T06:00:00Z"
        XCTAssertFalse(hides.isHidden(changed))
        XCTAssertTrue(hides.prune([changed]))
        XCTAssertTrue(hides.hidden.isEmpty)
        // No longer shared (gone): forgotten.
        hides.hide(tile)
        XCTAssertTrue(hides.prune([]))
        // Undo.
        hides.hide(tile)
        hides.unhide(tile.id)
        XCTAssertFalse(hides.isHidden(tile))
    }

    func testDemoMemberHomeReadsLikeTheGateway() {
        let op = HouseholdDemo.memberHome(now: Date(timeIntervalSince1970: 1_000_000))
        var home = SurfaceState()
        XCTAssertEqual(home.apply(op), .applied)
        XCTAssertEqual(home.widgets.filter { MemberHome.isShared($0, id: $0.id) }.map(\.id), ["shared.bins"])
        XCTAssertTrue(MemberAccess(principal: HouseholdDemo.member, features: HouseholdDemo.memberFeatures).isMember)
    }
}
