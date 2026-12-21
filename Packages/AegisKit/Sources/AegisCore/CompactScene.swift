import Foundation

// Compact tiles (the gateway's `surface.compact.v1`, conduit
// docs/rich-client.md "Compact tiles"): a button drawn as an inline link, a
// small round button with a ring and a fill that say a state, a small
// picture button with a corner badge, rows that wrap, text held to a few
// lines and smaller list thumbnails. What is read from a node is here, so
// it can be tested without a screen.

extension Capability {
    /// This client draws `style: "link"`, `size: "s"` with `fill` and
    /// `badge` on `action`, `wrap` on a row, `lines` on `text` and
    /// `image_size: "s"` on `list`. A client that does not say so is sent
    /// plain buttons, normal round and picture buttons, and nothing of the
    /// rest.
    public static let surfaceCompactV1 = "surface.compact.v1"
}

public enum CompactScene {
    /// The side of a small round button, in points at standard text size.
    public static let smallRoundSide: Double = 28
    /// The side of a list row's small thumbnail.
    public static let smallThumbSide: Double = 36

    /// `style: "link"`: a button drawn as a line of text.
    public static func isLink(_ node: SceneNode) -> Bool {
        node.type == "action" && node.string("style") == "link"
    }

    /// `size: "s"`: a small round button, or a picture button that is only
    /// its picture.
    public static func isSmall(_ node: SceneNode) -> Bool {
        node.type == "action" && node.string("size") == "s"
    }

    /// How a small round button is filled.
    public enum Fill: String, Sendable {
        /// Filled with its tint.
        case solid
        /// A faint fill.
        case dim
    }

    public static func fill(_ node: SceneNode) -> Fill? {
        node.string("fill").flatMap(Fill.init(rawValue:))
    }

    /// The few letters on a small picture's corner ("DRAFT").
    public static func badge(_ node: SceneNode) -> String? {
        guard let badge = node.string("badge")?.trimmingCharacters(in: .whitespacesAndNewlines), !badge.isEmpty else { return nil }
        return String(badge.prefix(12))
    }

    /// `wrap: true` on a row: its children keep their own width and go
    /// onto another line when the row is full.
    public static func wraps(_ node: SceneNode) -> Bool {
        guard node.type == "stack", (node.string("axis") ?? "v") == "h" else { return false }
        if case .bool(let wrap)? = node.raw["wrap"] { return wrap }
        return false
    }

    /// `lines` on `text`: the most lines it takes, the rest cut with an
    /// ellipsis. Nil for as many as it needs.
    public static func lines(_ node: SceneNode) -> Int? {
        guard node.type == "text", let lines = node.number("lines"), lines >= 1 else { return nil }
        return min(Int(lines), 6)
    }

    /// The side of a list's row thumbnails.
    public static func thumbSide(_ node: SceneNode) -> Double {
        node.string("image_size") == "s" ? smallThumbSide : ListThumb.side
    }
}
