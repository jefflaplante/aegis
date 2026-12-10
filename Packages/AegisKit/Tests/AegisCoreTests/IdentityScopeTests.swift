import XCTest
@testable import AegisCore

/// Per-identity state on the device, the one-time move of what was saved
/// before identities existed, and speech on the gateway by role.
final class IdentityScopeTests: XCTestCase {
    private final class MemoryStore: KeyValueStore {
        var values: [String: Any] = [:]
        func object(forKey defaultName: String) -> Any? { values[defaultName] }
        func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
        func removeObject(forKey defaultName: String) { values.removeValue(forKey: defaultName) }
    }

    private let bases = ["aegis.threads.v1", "aegis.home.cache.v1"]

    func testKeysAreScopedPerIdentity() {
        let owner = IdentityScope.key("aegis.threads.v1", identity: "aaaa")
        let member = IdentityScope.key("aegis.threads.v1", identity: "bbbb")
        XCTAssertNotEqual(owner, member)
        XCTAssertNotEqual(owner, "aegis.threads.v1")
        XCTAssertTrue(owner.hasPrefix("aegis.threads.v1"))
    }

    func testSwitchingIdentityKeepsEachOnesState() {
        let store = MemoryStore()
        store.set("owner threads", forKey: IdentityScope.key("aegis.threads.v1", identity: "aaaa"))
        // Another token: nothing of the first identity's.
        XCTAssertNil(store.object(forKey: IdentityScope.key("aegis.threads.v1", identity: "bbbb")))
        store.set("member threads", forKey: IdentityScope.key("aegis.threads.v1", identity: "bbbb"))
        // Switching back finds the first identity's state untouched.
        XCTAssertEqual(store.object(forKey: IdentityScope.key("aegis.threads.v1", identity: "aaaa")) as? String, "owner threads")
    }

    func testLegacyStateMovesToTheFirstIdentityOnce() {
        let store = MemoryStore()
        store.set("legacy threads", forKey: "aegis.threads.v1")
        store.set("legacy home", forKey: "aegis.home.cache.v1")
        // No token yet: nothing moves, and the move is still to come.
        XCTAssertFalse(IdentityScope.migrateOnce(store, bases: bases, identity: IdentityScope.none))
        XCTAssertEqual(store.object(forKey: "aegis.threads.v1") as? String, "legacy threads")

        XCTAssertTrue(IdentityScope.migrateOnce(store, bases: bases, identity: "aaaa"))
        XCTAssertEqual(store.object(forKey: IdentityScope.key("aegis.threads.v1", identity: "aaaa")) as? String, "legacy threads")
        XCTAssertEqual(store.object(forKey: IdentityScope.key("aegis.home.cache.v1", identity: "aaaa")) as? String, "legacy home")
        XCTAssertNil(store.object(forKey: "aegis.threads.v1"), "the plain key is gone")

        // Once only: another identity later gets nothing of it.
        store.set("stray", forKey: "aegis.threads.v1")
        XCTAssertFalse(IdentityScope.migrateOnce(store, bases: bases, identity: "bbbb"))
        XCTAssertNil(store.object(forKey: IdentityScope.key("aegis.threads.v1", identity: "bbbb")))
    }

    func testMigrationKeepsStateAlreadyScoped() {
        let store = MemoryStore()
        store.set("legacy", forKey: "aegis.threads.v1")
        store.set("newer", forKey: IdentityScope.key("aegis.threads.v1", identity: "aaaa"))
        IdentityScope.migrateOnce(store, bases: bases, identity: "aaaa")
        XCTAssertEqual(store.object(forKey: IdentityScope.key("aegis.threads.v1", identity: "aaaa")) as? String, "newer")
    }

    // MARK: Voice

    private enum Mode: Equatable { case off, device, server }

    func testVoiceFallsBackWithoutGatewayVoice() {
        let member = MemberAccess(principal: PrincipalInfo(id: "m_x", kind: "member"), features: GatewayFeatures())
        let voiced = MemberAccess(principal: PrincipalInfo(id: "m_x", kind: "member"), features: GatewayFeatures(voice: true))
        XCTAssertEqual(VoicePolicy.effective(Mode.server, server: .server, device: .device, access: member), .device)
        XCTAssertEqual(VoicePolicy.effective(Mode.server, server: .server, device: .device, access: voiced), .server)
        XCTAssertEqual(VoicePolicy.effective(Mode.server, server: .server, device: .device, access: .owner), .server)
        // Other choices are never changed.
        XCTAssertEqual(VoicePolicy.effective(Mode.off, server: .server, device: .device, access: member), .off)
        XCTAssertEqual(VoicePolicy.effective(Mode.device, server: .server, device: .device, access: member), .device)
    }

    // MARK: Access across launches and changes

    func testAccessRoundTripsForTheNextLaunch() throws {
        let access = MemberAccess(
            principal: PrincipalInfo(id: "m_x", kind: "member", displayName: "Robin"),
            features: GatewayFeatures(homeScreen: true, relay: true))
        let data = try JSONEncoder().encode(access)
        XCTAssertEqual(try JSONDecoder().decode(MemberAccess.self, from: data), access)
    }

    func testWhatIsForgottenWhenAccessNarrows() {
        let member = MemberAccess(principal: PrincipalInfo(id: "m_x", kind: "member"), features: GatewayFeatures())
        // Owner to member: everything owner-only goes.
        XCTAssertEqual(member.changes(from: .owner), AccessChanges(
            clearHome: true, resetSavedViews: true, resetEntities: true, dropAttachments: true, hideHousehold: true))
        // Member gains features: nothing to forget.
        let more = MemberAccess(principal: member.principal, features: GatewayFeatures(homeScreen: true, entities: true))
        XCTAssertEqual(more.changes(from: member), AccessChanges())
        // Home switched off while connected.
        XCTAssertEqual(member.changes(from: more), AccessChanges(clearHome: true, resetEntities: true))
        // Back to the owner (another token): nothing narrows.
        XCTAssertEqual(MemberAccess.owner.changes(from: member), AccessChanges())
    }

    func testReconnectOnlyWhenTheHelloWouldChange() {
        let before = MemberAccess(principal: PrincipalInfo(id: "m_x", kind: "member"), features: GatewayFeatures(relay: true))
        // A display name change does not change the hello.
        let renamed = MemberAccess(
            principal: PrincipalInfo(id: "m_x", kind: "member", displayName: "Robin"), features: GatewayFeatures(relay: true))
        XCTAssertEqual(before.helloSignature, renamed.helloSignature)
        // Voice does not either (it is not a capability).
        let voiced = MemberAccess(principal: before.principal, features: GatewayFeatures(voice: true, relay: true))
        XCTAssertEqual(before.helloSignature, voiced.helloSignature)
        // Home turned on does.
        let home = MemberAccess(principal: before.principal, features: GatewayFeatures(homeScreen: true, relay: true))
        XCTAssertNotEqual(before.helloSignature, home.helloSignature)
        // The household appearing for the owner changes nothing declared.
        XCTAssertEqual(MemberAccess.owner.helloSignature, MemberAccess(principal: PrincipalInfo(id: "owner", kind: "owner")).helloSignature)
    }

    // MARK: The owner's state follows the owner

    /// The decision for every case: (last owner identity, new identity,
    /// new identity is a member, new identity has its own threads).
    func testOwnerCarryOverTable() {
        let cases: [(String, String?, String, Bool, Bool, Bool)] = [
            ("owner to owner, new token", "owner-a", "owner-b", false, false, true),
            ("owner to owner, new address", "owner-a", "owner-a-tls", false, false, true),
            ("owner to member", "owner-a", "member-x", true, false, false),
            ("member to owner: the owner's state comes back", "owner-a", "owner-b", false, false, true),
            ("member to member (no owner yet)", nil, "member-y", true, false, false),
            ("member to member (an owner before)", "owner-a", "member-y", true, false, false),
            ("new identity has its own threads", "owner-a", "owner-b", false, true, false),
            ("same identity", "owner-a", "owner-a", false, false, false),
            ("first owner on this device", nil, "owner-a", false, false, false),
            ("no token", "owner-a", IdentityScope.none, false, false, false),
        ]
        for (name, last, identity, isMember, hasOwn, want) in cases {
            XCTAssertEqual(
                OwnerCarryOver.shouldAdopt(lastOwner: last, identity: identity, isMember: isMember, hasOwnState: hasOwn),
                want, name)
        }
    }

    func testLegacyGatewayWithoutPrincipalCountsAsOwner() throws {
        guard case .gatewayInfo(let info) = try WireCodec.decode(Data(#"{"type":"gateway_info","assistant_name":"Rex"}"#.utf8)) else {
            return XCTFail("not gateway_info")
        }
        let isMember = MemberAccess(info).isMember
        XCTAssertFalse(isMember)
        XCTAssertTrue(OwnerCarryOver.shouldAdopt(lastOwner: "owner-a", identity: "owner-b", isMember: isMember, hasOwnState: false))
    }

    func testCarryOverCopiesAndKeepsTheSource() {
        let store = MemoryStore()
        store.set("owner threads", forKey: IdentityScope.key("aegis.threads.v1", identity: "owner-a"))
        store.set("member hides", forKey: IdentityScope.key("aegis.home.sharedHidden.v1", identity: "owner-a"))
        OwnerCarryOver.copy(store, bases: ["aegis.threads.v1", "aegis.home.cache.v1"], from: "owner-a", to: "owner-b")
        XCTAssertEqual(store.object(forKey: IdentityScope.key("aegis.threads.v1", identity: "owner-b")) as? String, "owner threads")
        XCTAssertEqual(store.object(forKey: IdentityScope.key("aegis.threads.v1", identity: "owner-a")) as? String, "owner threads",
                       "the previous identity keeps its copy")
        XCTAssertNil(store.object(forKey: IdentityScope.key("aegis.home.cache.v1", identity: "owner-b")), "nothing saved, nothing copied")
        XCTAssertNil(store.object(forKey: IdentityScope.key("aegis.home.sharedHidden.v1", identity: "owner-b")), "only the bases named")
        // Once copied the new identity has its own threads: no second copy.
        XCTAssertFalse(OwnerCarryOver.shouldAdopt(lastOwner: "owner-a", identity: "owner-b", isMember: false, hasOwnState: true))
    }
}
