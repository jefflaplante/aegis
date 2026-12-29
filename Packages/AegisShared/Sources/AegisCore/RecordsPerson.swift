import CryptoKit
import Foundation

/// Whose training, food and health records a store on this device holds:
/// one person on one gateway. Each person has stores of their own, with
/// their own queue of what is still to send and their own positions in
/// Apple Health, so signing in as someone else shows and sends only that
/// person's.
///
/// The records this device had before people were told apart are the
/// owner's (`original`) and stay in the folders they were always in. Anyone
/// else's are under `People/<id>`, laid out the same way. No store is moved
/// or changed for this, and a version of the app from before it finds the
/// owner's records exactly where it left them.
public struct RecordsPerson: Codable, Hashable, Sendable {
    /// Empty for `original`, else 16 hex digits made of the gateway and the
    /// principal (`RecordsBook`). It names a folder and nothing else.
    public let id: String
    /// Who this is on the gateway: "owner", or "m_<name>". Sent with every
    /// upload, so the gateway can refuse records meant for someone else.
    public let principal: String

    public init(id: String, principal: String) {
        self.id = id
        self.principal = principal
    }

    /// The id is the person; a reminder's or a tap's tag has no principal.
    public static func == (a: RecordsPerson, b: RecordsPerson) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// The owner, with the records this device has always kept.
    public static let original = RecordsPerson(id: "", principal: "owner")

    /// No one: the gateway has not said who is signed in. Has no store.
    public static let nobody = RecordsPerson(id: "nobody", principal: "")

    public var isOriginal: Bool { id.isEmpty }

    /// The id as widgets' files and reminders carry it: absent for the
    /// owner's, as in those written before there were people.
    public var tag: String? { isOriginal ? nil : id }

    /// The other way round. Nil for a tag that is not one of ours, which
    /// must never become part of a path.
    public static func tagged(_ tag: String?) -> RecordsPerson? {
        guard let tag, !tag.isEmpty else { return .original }
        guard tag.count == 16, tag.allSatisfy({ "0123456789abcdef".contains($0) }) else { return nil }
        return RecordsPerson(id: tag, principal: "")
    }

    /// The defaults key for a setting each person has their own of.
    public func key(_ base: String) -> String { isOriginal ? base : "\(base)@\(id)" }

    public static let folder = "People"
}

/// Which person each sign-in on this device is. One small value in the
/// defaults, because uploads and Health's background wakes need the answer
/// without a window or a connection.
///
/// It is learned from `gateway_info` and never guessed: until the gateway
/// has said who a new address and token are, `person(for:)` is nil, nothing
/// personal is shown and nothing is sent.
public struct RecordsBook: Codable, Equatable, Sendable {
    public static let key = "aegis.records.book.v1"

    /// The gateway whose owner the original records belong to. Nil until a
    /// gateway that names itself has signed the owner in.
    public private(set) var originalGateway: String?
    /// The gateway last met at an address, and a gateway's earlier name.
    /// A server set up again (a new name at the same address), and one that
    /// had no name before an update, are still the same gateway.
    private var addresses: [String: String] = [:]
    private var aliases: [String: String] = [:]
    /// By identity (`IdentityScope`: an address with a token).
    private var people: [String: RecordsPerson] = [:]
    /// The last person signed in. It stays when the token is taken out:
    /// signing out must not uncover someone else's records.
    public private(set) var last: RecordsPerson = .original

    public init() {}

    // MARK: Asking

    /// Nil: the gateway has not said who this identity is.
    public func person(for identity: String) -> RecordsPerson? {
        identity == IdentityScope.none ? last : people[identity]
    }

    // MARK: Learning

    /// `gateway_info` came for `identity` at `address`. `gateway` is the
    /// gateway's name for itself, nil from one that does not say.
    @discardableResult
    public mutating func learn(
        identity: String, address: String, gateway: String?, principal: PrincipalInfo?
    ) -> RecordsPerson {
        let member = principal?.isMember == true
        let name = member ? (principal?.id ?? "") : "owner"
        let known = gateway.flatMap { aliases[$0] } ?? addresses[address]
        let key = known ?? gateway ?? "at:" + address
        if let gateway, gateway != key { aliases[gateway] = key }
        addresses[address] = key

        let person: RecordsPerson
        if member {
            person = RecordsPerson(id: Self.digest(key, name), principal: name)
        } else if let originalGateway {
            person = originalGateway == key ? .original : RecordsPerson(id: Self.digest(key, name), principal: name)
        } else {
            // The first owner: the records here are theirs. A gateway that
            // does not name itself settles nothing, since its next address
            // could not be told from another gateway.
            person = .original
            if gateway != nil { originalGateway = key }
        }
        if identity != IdentityScope.none { people[identity] = person }
        last = person
        return person
    }

    /// Switched to an identity known from before.
    public mutating func use(_ identity: String) {
        if let person = person(for: identity) { last = person }
    }

    private static func digest(_ gateway: String, _ principal: String) -> String {
        SHA256.hash(data: Data((gateway + "\n" + principal).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Keeping

    /// The saved book. The first time, the one identity whose records are
    /// already here is written down: the last owner's, or, from before the
    /// app kept that, whoever is signed in unless the gateway said it is a
    /// member. `identity` is the one in use now.
    public static func load(_ store: KeyValueStore, identity: String, accessKey: String) -> RecordsBook {
        if let data = store.object(forKey: key) as? Data, let book = try? JSONDecoder().decode(RecordsBook.self, from: data) {
            return book
        }
        var book = RecordsBook()
        let lastOwner = store.object(forKey: OwnerCarryOver.lastOwnerKey) as? String
        if let lastOwner, lastOwner != IdentityScope.none {
            book.people[lastOwner] = .original
        } else if identity != IdentityScope.none,
                  store.object(forKey: IdentityScope.key(accessKey, identity: identity)) == nil {
            book.people[identity] = .original
        }
        book.save(store)
        return book
    }

    public func save(_ store: KeyValueStore) {
        if let data = try? JSONEncoder().encode(self) { store.set(data, forKey: Self.key) }
    }
}
