import XCTest
@testable import AegisCore

/// Whose records are whose: every name, address and id here is invented.
final class RecordsPersonTests: XCTestCase {
    private final class Memory: KeyValueStore {
        var values: [String: Any] = [:]
        func object(forKey defaultName: String) -> Any? { values[defaultName] }
        func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
        func removeObject(forKey defaultName: String) { values[defaultName] = nil }
    }

    private let owner = PrincipalInfo(id: "owner", kind: "owner")
    private let alice = PrincipalInfo(id: "m_alice", kind: "member")
    private let bob = PrincipalInfo(id: "m_bob", kind: "member")

    func testAnUpgradeGivesWhatIsHereToTheLastOwner() {
        let store = Memory()
        store.set("own", forKey: OwnerCarryOver.lastOwnerKey)
        // A member is signed in at the moment of the update.
        store.set(Data("{}".utf8), forKey: IdentityScope.key("access", identity: "ali"))
        var book = RecordsBook.load(store, identity: "ali", accessKey: "access")
        XCTAssertNil(book.person(for: "ali"), "not known which member until the gateway says")
        XCTAssertEqual(book.person(for: "own"), .original)
        XCTAssertNil(book.person(for: "new"))
        let person = book.learn(identity: "ali", address: "https://a", gateway: "g1", principal: alice)
        XCTAssertFalse(person.isOriginal)
        XCTAssertNil(book.originalGateway, "a member claims nothing")
        XCTAssertEqual(book.learn(identity: "own", address: "https://a", gateway: "g1", principal: owner), .original)
        XCTAssertEqual(book.originalGateway, "g1")
    }

    func testAnUpgradeFromBeforeTheLastOwnerWasKept() {
        XCTAssertEqual(RecordsBook.load(Memory(), identity: "own", accessKey: "access").person(for: "own"), .original)
        let member = Memory()
        member.set(Data("{}".utf8), forKey: IdentityScope.key("access", identity: "ali"))
        XCTAssertNil(RecordsBook.load(member, identity: "ali", accessKey: "access").person(for: "ali"))
        // Nobody signed in yet: the pane works, on the owner's stores.
        let fresh = Memory()
        XCTAssertEqual(RecordsBook.load(fresh, identity: IdentityScope.none, accessKey: "access").person(for: IdentityScope.none), .original)
        XCTAssertNil(RecordsBook.load(fresh, identity: "x", accessKey: "access").person(for: "x"), "only the first load assumes")
    }

    func testEveryPersonAndGatewayIsApart() {
        var book = RecordsBook()
        let first = book.learn(identity: "1", address: "https://a", gateway: "g1", principal: nil)
        let a = book.learn(identity: "2", address: "https://a", gateway: "g1", principal: alice)
        let b = book.learn(identity: "3", address: "https://a", gateway: "g1", principal: bob)
        let elsewhere = book.learn(identity: "4", address: "https://b", gateway: "g2", principal: alice)
        let otherOwner = book.learn(identity: "5", address: "https://b", gateway: "g2", principal: owner)
        XCTAssertTrue(first.isOriginal)
        XCTAssertEqual(Set([first, a, b, elsewhere, otherOwner]).count, 5)
        XCTAssertEqual([a.principal, b.principal, otherOwner.principal], ["m_alice", "m_bob", "owner"])
        for (identity, person) in [("1", first), ("2", a), ("3", b), ("4", elsewhere), ("5", otherOwner)] {
            XCTAssertEqual(book.person(for: identity), person)
        }
    }

    func testTheSamePersonIsFoundAgain() {
        var book = RecordsBook()
        book.learn(identity: "1", address: "https://a", gateway: "g1", principal: owner)
        let a = book.learn(identity: "2", address: "https://a", gateway: "g1", principal: alice)
        // A new token, and a new address for the same gateway.
        XCTAssertEqual(book.learn(identity: "6", address: "https://tail", gateway: "g1", principal: alice), a)
        XCTAssertTrue(book.learn(identity: "7", address: "https://tail", gateway: "g1", principal: owner).isOriginal)
        // The server was set up again: another name at an address known.
        XCTAssertTrue(book.learn(identity: "8", address: "https://a", gateway: "g9", principal: owner).isOriginal)
        XCTAssertEqual(book.learn(identity: "9", address: "https://a", gateway: "g9", principal: alice), a)
    }

    func testAGatewayThatDoesNotNameItself() {
        var book = RecordsBook()
        // As before: the owner's records follow the owner to any address.
        XCTAssertTrue(book.learn(identity: "1", address: "https://a", gateway: nil, principal: nil).isOriginal)
        XCTAssertTrue(book.learn(identity: "2", address: "https://b", gateway: nil, principal: nil).isOriginal)
        // It is updated and has a name from now on.
        XCTAssertTrue(book.learn(identity: "2", address: "https://b", gateway: "g1", principal: owner).isOriginal)
        XCTAssertTrue(book.learn(identity: "1", address: "https://a", gateway: "g1", principal: owner).isOriginal)
        // Now another gateway's owner is told apart, named or not.
        XCTAssertFalse(book.learn(identity: "3", address: "https://c", gateway: "g2", principal: owner).isOriginal)
        XCTAssertFalse(book.learn(identity: "4", address: "https://d", gateway: nil, principal: nil).isOriginal)
    }

    func testSigningOutUncoversNothing() {
        var book = RecordsBook()
        book.learn(identity: "1", address: "https://a", gateway: "g1", principal: owner)
        let a = book.learn(identity: "2", address: "https://a", gateway: "g1", principal: alice)
        XCTAssertEqual(book.person(for: IdentityScope.none), a)
        book.use("1")
        XCTAssertEqual(book.person(for: IdentityScope.none), .original)
        book.use("unknown")
        XCTAssertEqual(book.last, .original)
    }

    func testATagNeverBecomesAPathOfItsOwn() {
        XCTAssertEqual(RecordsPerson.tagged(nil), .original)
        for tag in ["../../Food", "nobody", "ABCDEF0123456789", "0123", "0123456789abcdeg"] {
            XCTAssertNil(RecordsPerson.tagged(tag), tag)
        }
        XCTAssertEqual(RecordsPerson.tagged("0123456789abcdef")?.id, "0123456789abcdef")
    }
}
