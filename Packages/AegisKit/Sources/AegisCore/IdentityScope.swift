import Foundation

/// Where this device keeps per-identity state: the thread list and its
/// sessions, the cached home screen and how it is arranged, shared tiles
/// closed here, and the last known access. An identity is one gateway
/// address with one token, named by a non-reversible digest of both (the
/// app computes it; see AppModel+Identity). Another token or gateway sees
/// only its own (possibly empty) state, and switching back restores the
/// previous one.
public enum IdentityScope {
    /// The identity of a device with no token yet.
    public static let none = "none"
    /// Set once the state kept before identities existed has been moved.
    public static let migratedKey = "aegis.identity.migrated.v1"

    /// The defaults key for `base` under `identity`.
    public static func key(_ base: String, identity: String) -> String {
        "\(base)@\(identity)"
    }

    /// Moves state saved before identities existed (under the plain `bases`)
    /// to `identity`, once per install, so nothing is lost on upgrade. A
    /// value already saved for the identity is kept. Nothing happens for
    /// `none`: the move waits for the first real identity. True when the
    /// move ran.
    @discardableResult
    public static func migrateOnce(_ store: KeyValueStore, bases: [String], identity: String) -> Bool {
        guard identity != none, store.object(forKey: migratedKey) == nil else { return false }
        for base in bases {
            guard let value = store.object(forKey: base) else { continue }
            let scoped = key(base, identity: identity)
            if store.object(forKey: scoped) == nil { store.set(value, forKey: scoped) }
            store.removeObject(forKey: base)
        }
        store.set(true, forKey: migratedKey)
        return true
    }
}

/// The part of UserDefaults the identity scope uses, so it can be tested
/// with a dictionary.
public protocol KeyValueStore: AnyObject {
    func object(forKey defaultName: String) -> Any?
    func set(_ value: Any?, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
}

extension UserDefaults: KeyValueStore {}

/// Speech on the gateway, as a connection may use it. The stored setting
/// is the person's choice and is never rewritten: on a connection without
/// gateway voice (a household member without `voice`) the value in effect
/// falls back to the device, and the stored choice returns when the role
/// does.
public enum VoicePolicy {
    public static func effective<Mode: Equatable>(_ stored: Mode, server: Mode, device: Mode, access: MemberAccess) -> Mode {
        guard stored == server, !access.gatewayVoice else { return stored }
        return device
    }
}

/// Carrying the owner's state to the owner's new identity. An identity is a
/// gateway address with a token, so a new owner token or a new address for
/// the same gateway (plain to TLS, a host name to a tailnet name) is a new
/// identity, and would start empty. The owner's threads, sessions and home
/// screen arrangement follow the owner instead: the last identity the
/// device used as the owner is remembered, and when a new identity turns
/// out to be the owner's too and has nothing of its own, that state is
/// copied to it, once. A member's identity never receives anything, and
/// the owner's state is never copied from or to a member's.
public enum OwnerCarryOver {
    /// The last identity this device used as the owner (device-wide, not
    /// per identity).
    public static let lastOwnerKey = "aegis.identity.lastOwner.v1"

    /// Whether to copy the last owner identity's state to `identity`.
    /// - Parameters:
    ///   - lastOwner: the last identity used as the owner, if any.
    ///   - identity: the identity now connected.
    ///   - isMember: what the gateway said this identity is (a gateway
    ///     without members, or without `principal`, means the owner).
    ///   - hasOwnState: the identity has a saved thread list of its own,
    ///     which is never overwritten.
    public static func shouldAdopt(lastOwner: String?, identity: String, isMember: Bool, hasOwnState: Bool) -> Bool {
        guard !isMember, !hasOwnState, identity != IdentityScope.none,
              let lastOwner, lastOwner != identity, lastOwner != IdentityScope.none
        else { return false }
        return true
    }

    /// Copies every `bases` value saved for `from` to `to`. The source is
    /// left as it is.
    public static func copy(_ store: KeyValueStore, bases: [String], from: String, to: String) {
        for base in bases {
            guard let value = store.object(forKey: IdentityScope.key(base, identity: from)) else { continue }
            store.set(value, forKey: IdentityScope.key(base, identity: to))
        }
    }
}
