import Foundation

public struct SurfaceCanvas: Codable, Equatable, Sendable {
    public var title: String?
    public var root: JSONValue?

    public init(title: String? = nil, root: JSONValue? = nil) {
        self.title = title
        self.root = root
    }
}

public struct SurfaceWidget: Codable, Equatable, Sendable, Identifiable {
    /// How the gateway keeps a home tile up to date.
    public struct Refresh: Codable, Equatable, Sendable {
        public var every: String
        public var instructions: String?

        public init(every: String, instructions: String? = nil) {
            self.every = every
            self.instructions = instructions
        }
    }

    public var id: String
    public var title: String?
    public var slot: String?
    /// Position among tiles in the same slot, lowest first.
    public var order: Int?
    /// The agent asked for the tile with this id not to be shown.
    public var hidden: Bool?
    /// The user closed this tile and the gateway kept it for its refresh
    /// schedule: not shown until its content next changes.
    public var dismissed: Bool?
    public var refresh: Refresh?
    /// Home tiles: columns of the home grid the tile takes (nil = one).
    public var span: Int?
    /// When the content last changed (RFC 3339), stamped by the gateway.
    public var updatedAt: String?
    public var root: JSONValue

    enum CodingKeys: String, CodingKey {
        case id, title, slot, order, hidden, dismissed, refresh, root, span
        case updatedAt = "updated_at"
    }

    public init(
        id: String, title: String? = nil, slot: String? = nil, order: Int? = nil,
        hidden: Bool? = nil, refresh: Refresh? = nil, updatedAt: String? = nil, span: Int? = nil,
        root: JSONValue
    ) {
        self.span = span
        self.id = id
        self.title = title
        self.slot = slot
        self.order = order
        self.hidden = hidden
        self.refresh = refresh
        self.updatedAt = updatedAt
        self.root = root
    }
}

/// One surface mutation as sent by the gateway (`surface_op` frame).
public struct SurfaceOp: Codable, Equatable, Sendable {
    public var sessionKey: String?
    /// "home" for an op on the gateway's saved home screen, which has its
    /// own revision sequence; nil for a session's surface.
    public var scope: String?
    public var op: String
    public var rev: UInt64
    public var canvas: SurfaceCanvas?
    public var widget: SurfaceWidget?
    public var widgets: [SurfaceWidget]?
    public var widgetID: String?
    public var nodeID: String?
    public var node: JSONValue?

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case scope, op, rev, canvas, widget, widgets
        case widgetID = "widget_id"
        case nodeID = "node_id"
        case node
    }

    public init(
        sessionKey: String? = nil, scope: String? = nil, op: String, rev: UInt64, canvas: SurfaceCanvas? = nil,
        widget: SurfaceWidget? = nil, widgets: [SurfaceWidget]? = nil,
        widgetID: String? = nil, nodeID: String? = nil, node: JSONValue? = nil
    ) {
        self.sessionKey = sessionKey
        self.scope = scope
        self.op = op
        self.rev = rev
        self.canvas = canvas
        self.widget = widget
        self.widgets = widgets
        self.widgetID = widgetID
        self.nodeID = nodeID
        self.node = node
    }
}

/// The client's copy of a session's surface. `apply` is a pure reducer so
/// it can be tested without any UI.
public struct SurfaceState: Equatable, Sendable {
    public private(set) var rev: UInt64 = 0
    public private(set) var canvas: SurfaceCanvas?
    public private(set) var widgets: [SurfaceWidget] = []

    public init() {}

    public enum ApplyResult: Equatable, Sendable {
        case applied
        /// The op could not be applied to what we hold (revision gap or a
        /// reference we do not have). Ask the gateway for a snapshot.
        case needsSync
    }

    public var isEmpty: Bool { canvas?.root == nil && widgets.isEmpty }

    public mutating func reset() { self = SurfaceState() }

    @discardableResult
    public mutating func apply(_ op: SurfaceOp) -> ApplyResult {
        if op.op == "snapshot" {
            rev = op.rev
            canvas = op.canvas?.root == nil ? nil : op.canvas
            widgets = (op.widgets ?? []).sorted { $0.id < $1.id }
            return .applied
        }
        // Ops must arrive in order. Anything else means a frame was lost.
        guard op.rev == rev &+ 1 else { return .needsSync }

        switch op.op {
        case "canvas.set":
            guard let next = op.canvas, next.root != nil else { return .needsSync }
            canvas = next
        case "canvas.patch":
            guard let root = canvas?.root, let nodeID = op.nodeID, let node = op.node,
                  let updated = SceneTree.replacing(nodeID: nodeID, in: root, with: node)
            else { return .needsSync }
            canvas?.root = updated
        case "canvas.clear":
            canvas = nil
        case "widget.put":
            guard let widget = op.widget else { return .needsSync }
            widgets.removeAll { $0.id == widget.id }
            widgets.append(widget)
            widgets.sort { $0.id < $1.id }
        case "widget.patch":
            guard let widgetID = op.widgetID, let nodeID = op.nodeID, let node = op.node,
                  let index = widgets.firstIndex(where: { $0.id == widgetID }),
                  let updated = SceneTree.replacing(nodeID: nodeID, in: widgets[index].root, with: node)
            else { return .needsSync }
            widgets[index].root = updated
        case "widget.remove":
            widgets.removeAll { $0.id == op.widgetID }
        case "widget.clear":
            widgets = []
        default:
            // An op kind this build does not know. A snapshot brings us to
            // a state we can render.
            return .needsSync
        }
        rev = op.rev
        return .applied
    }
}
