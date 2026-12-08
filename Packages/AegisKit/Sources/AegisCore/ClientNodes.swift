import Foundation

/// A node type this client draws that the gateway does not have built in.
///
/// The gateway's built-in node types are compiled into it. To add a purely
/// presentational node without a gateway release, draw it in `SceneNodeView`
/// and declare it here: the declaration goes out in `client_hello`, and the
/// gateway then validates scenes against it and tells the agent it exists.
///
/// The gateway only accepts leaf nodes with plain-data properties. Links,
/// html, images, actions, checklists and containers are its own. Every node
/// gets `id`, `tone`, `href` and the layout properties without declaring
/// them.
public struct ClientNode: Codable, Equatable, Sendable {
    public struct Prop: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case string, text, number, bool, `enum`, strings, numbers, objects
        }

        public var name: String
        public var kind: Kind
        public var required: Bool?
        /// The choices of an `enum`.
        public var values: [String]?
        public var min: Double?
        public var max: Double?
        /// The fields of each entry of an `objects` list.
        public var item: [Prop]?

        public init(
            _ name: String, _ kind: Kind, required: Bool = false, values: [String]? = nil,
            min: Double? = nil, max: Double? = nil, item: [Prop]? = nil
        ) {
            self.name = name
            self.kind = kind
            self.required = required ? true : nil
            self.values = values
            self.min = min
            self.max = max
            self.item = item
        }
    }

    public var type: String
    /// One line for the agent's index of node types (100 characters at most).
    public var summary: String
    /// How to use it, shown when the agent asks about the node (600 at most).
    public var notes: String?
    public var props: [Prop]

    public init(type: String, summary: String, notes: String? = nil, props: [Prop]) {
        self.type = type
        self.summary = summary
        self.notes = notes
        self.props = props
    }

    /// The node types this build adds. Sent in `client_hello`.
    public static let catalog: [ClientNode] = [
        ClientNode(
            type: "badge",
            summary: "a short status word in a pill, colored by tone",
            notes: "One or two words such as \"On call\", \"Degraded\" or \"3 new\". Set tone for the color. "
                + "In a row it keeps its own size, so it sits right beside a label.",
            props: [
                Prop("label", .string, required: true),
                Prop("style", .enum, values: ["solid", "outline"]),
            ]),
    ]

    /// Whether this build declares `type`.
    public static func declares(_ type: String) -> Bool {
        catalog.contains { $0.type == type }
    }
}
