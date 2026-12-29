import Foundation

/// Whether this device may send one plugin's records (training, food,
/// health and labs) to the gateway. A person the gateway does not take them
/// from sends nothing: not refused after the fact, never tried. The records
/// on the device stay as they are and go once someone who may send them is
/// signed in.
///
/// Decided from what is saved per identity (`IdentityScope`), because a
/// background wake uploads without a connection or a window.
public enum PersonalSync: Equatable, Sendable {
    /// The gateway takes the plugin's records from this identity.
    case allowed
    /// A household member who does not have the plugin.
    case notOffered
    /// The gateway has not said yet who this address and token are: wait
    /// for `gateway_info`, or a member's new device would try once.
    case unknown

    public static func decide(_ plugin: DataPlugin, access: MemberAccess?, lastOwner: String?, identity: String) -> PersonalSync {
        if let access, access.isMember { return access.uses(plugin) ? .allowed : .notOffered }
        guard identity != IdentityScope.none, lastOwner == identity else { return .unknown }
        return .allowed
    }

    public static func decide(_ plugin: DataPlugin, _ store: KeyValueStore, accessKey: String, identity: String) -> PersonalSync {
        let saved = store.object(forKey: IdentityScope.key(accessKey, identity: identity)) as? Data
        return decide(
            plugin, access: saved.flatMap { try? JSONDecoder().decode(MemberAccess.self, from: $0) },
            lastOwner: store.object(forKey: OwnerCarryOver.lastOwnerKey) as? String, identity: identity)
    }
}
