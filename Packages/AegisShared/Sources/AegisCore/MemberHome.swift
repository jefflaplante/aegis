import Foundation

// A household member's home screen (docs/rich-client.md, "Member home
// screen and devices"). The gateway sends it only as whole home-scope
// snapshots (`SurfaceState` takes each as the whole home, whatever its
// rev), on pages of the member's own where the gateway has them; an empty snapshot (home switched off, the member
// expired) clears the screen. It holds the member's own tiles and the
// tiles the owner shares: an id starting `shared.` with `"shared": true`.
// A shared tile is read-only: closing it, ticking a checklist on it or
// running one of its actions is refused by the gateway (`read_only`,
// `stale_action`). Its devices are only the ones granted to this member;
// any other is replaced by the gateway with a plain "Unavailable" text.

public enum MemberHome {
    /// The id prefix of the owner's shared tiles.
    public static let sharedPrefix = "shared."

    /// Whether a tile is one the owner shares: read-only on this device.
    /// Either mark is enough, since the gateway refuses both.
    public static func isShared(_ widget: SurfaceWidget?, id: String) -> Bool {
        widget?.shared == true || id.hasPrefix(sharedPrefix)
    }

    /// The notice for an `error_response` about the member's home screen;
    /// nil for any other error.
    public static func notice(for error: ErrorResponse) -> String? {
        guard error.code == "read_only" else { return nil }
        return "That tile is shared by the owner and is read-only here."
    }

    /// What an empty member home screen says.
    public static func emptyText(assistant: String) -> String {
        "Nothing on your home screen yet. Ask \(assistant) to add a tile."
    }

    /// What a member without a home screen sees instead of tiles.
    public static let unavailableText = "The home screen is not turned on for you. The conversation works as usual."
}

/// Shared tiles the member closed on this device. The gateway keeps a
/// shared tile (it is the owner's) and tells the client to hide it on the
/// device instead. A hidden tile comes back when the owner changes it (its
/// `updated_at` moves) and is forgotten when it is no longer shared.
public struct SharedTileHides: Equatable, Sendable {
    /// Tile id to the `updated_at` it had when it was closed ("" if none).
    public private(set) var hidden: [String: String]

    public init(hidden: [String: String] = [:]) {
        self.hidden = hidden
    }

    public mutating func hide(_ widget: SurfaceWidget) {
        hidden[widget.id] = widget.updatedAt ?? ""
    }

    /// Undoes `hide`.
    public mutating func unhide(_ id: String) {
        hidden.removeValue(forKey: id)
    }

    public func isHidden(_ widget: SurfaceWidget) -> Bool {
        guard let stamp = hidden[widget.id] else { return false }
        return stamp == (widget.updatedAt ?? "")
    }

    /// The ids to leave off the home screen.
    public func hiddenIDs(in widgets: [SurfaceWidget]) -> Set<String> {
        Set(widgets.filter(isHidden).map(\.id))
    }

    /// Forgets tiles that are gone or have changed since. True when
    /// something was forgotten (save it).
    @discardableResult
    public mutating func prune(_ widgets: [SurfaceWidget]) -> Bool {
        let before = hidden
        hidden = hidden.filter { id, stamp in
            widgets.contains { $0.id == id && ($0.updatedAt ?? "") == stamp }
        }
        return hidden != before
    }
}
