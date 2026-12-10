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
