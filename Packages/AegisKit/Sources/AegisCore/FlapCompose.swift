import Foundation

// A board to write on: the `compose` of a `flapboard` node on a plugin's
// home tile (conduit surface/flapboard_compose.go). The owner types under
// the board, which is laid out again as they type (FlapWrap.swift), and a
// button gives the text to one of the plugin's tools.
//
// The draft is this device's. The plugin's own (`text`, `align`) is taken
// when the tile first appears and again whenever its `rev` changes: after
// a send, a discard, or when something else loaded a message to edit.

public struct FlapComposeSpec: Equatable, Sendable {
    public static let maxActions = 4

    public struct Action: Equatable, Sendable, Identifiable {
        public var id: String
        public var label: String
        public var primary: Bool
        public var confirm: String?
        public var form: ActionForm?
        /// Whether the tool is given what was typed: such an action is off
        /// while the field is empty or holds too much.
        public var usesText: Bool
        /// The action asks for a form this build cannot show.
        public var unusable: Bool

        public init(
            id: String, label: String, primary: Bool = false, confirm: String? = nil, form: ActionForm? = nil,
            usesText: Bool = true, unusable: Bool = false
        ) {
            self.id = id
            self.label = label
            self.primary = primary
            self.confirm = confirm
            self.form = form
            self.usesText = usesText
            self.unusable = unusable
        }
    }

    public var placeholder: String?
    /// The plugin's draft, with real line breaks.
    public var text: String
    public var align: FlapAlign
    public var rev: Int
    public var actions: [Action]

    public init(placeholder: String? = nil, text: String = "", align: FlapAlign = .left, rev: Int = 0, actions: [Action]) {
        self.placeholder = placeholder
        self.text = text
        self.align = align
        self.rev = rev
        self.actions = actions
    }

    /// Nil for a board without a compose field, or one with no action.
    public init?(_ node: SceneNode) {
        guard node.type == FlapBoardSpec.nodeType, let object = node.raw["compose"]?.objectValue else { return nil }
        var seen = Set<String>()
        actions = (object["actions"]?.arrayValue ?? []).prefix(Self.maxActions).compactMap { entry in
            guard let raw = entry.objectValue, let id = raw["id"]?.stringValue, !id.isEmpty,
                  seen.insert(id).inserted else { return nil }
            let label = raw["label"]?.stringValue ?? ""
            let confirm = raw["confirm"]?.stringValue
            let args = raw["plugin"]?.objectValue?["args"]?.objectValue ?? [:]
            let form = ActionForm(raw["form"])
            return Action(
                id: id, label: label.isEmpty ? id : label, primary: raw["style"]?.stringValue == "primary",
                confirm: confirm?.isEmpty == false ? confirm : nil, form: form,
                usesText: args.values.contains { $0.stringValue?.contains("{{input.text}}") == true },
                unusable: raw["form"] != nil && form == nil)
        }
        guard !actions.isEmpty else { return nil }
        let placeholder = object["placeholder"]?.stringValue
        self.placeholder = placeholder?.isEmpty == false ? placeholder : nil
        text = object["text"]?.stringValue ?? ""
        align = object["align"]?.stringValue.flatMap(FlapAlign.init(rawValue:)) ?? .left
        rev = object["rev"]?.numberValue.map { Int($0.rounded()) } ?? 0
    }

    /// The text as it is sent: every line cleaned like any typed line,
    /// empty lines at the end dropped, real line breaks between the rest.
    /// Nil when nothing is left or it is more than the gateway takes (it
    /// joins the lines with two characters each).
    public static func clean(_ text: String) -> String? {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { ListInput.clean(String($0)) ?? "" }
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        guard lines.contains(where: { !$0.isEmpty }) else { return nil }
        let length = lines.reduce(0) { $0 + $1.count } + 2 * (lines.count - 1)
        guard length <= ListInput.maxLength else { return nil }
        return lines.joined(separator: "\n")
    }

    /// The escape codes the keys under the field insert, in the order of
    /// the board's color flaps, and the heart.
    public static let colorKeys: [(code: Int, escape: String, name: String)] = [
        (63, "{red}", "Red"), (64, "{orange}", "Orange"), (65, "{yellow}", "Yellow"), (66, "{green}", "Green"),
        (67, "{blue}", "Blue"), (68, "{violet}", "Violet"), (69, "{white}", "White"),
    ]
    public static let heartKey = "<3"
}

/// The user pressed a button under a board's compose field.
public struct SurfaceBoardActionOut: Encodable, Equatable, Sendable {
    public let type = "surface_board_action"
    public var scope = "home"
    public var widgetID: String
    public var nodeID: String
    public var action: String
    /// What the field held, with real line breaks. Left out for an action
    /// that takes no text.
    public var text: String?
    public var align: String
    public var form: [String: String]?
    /// A UUID made for this one press; sent again with the same id after a
    /// reconnect, the tool is called once.
    public var opID: String

    enum CodingKeys: String, CodingKey {
        case type, scope, action, text, align, form
        case widgetID = "widget_id"
        case nodeID = "node_id"
        case opID = "op_id"
    }

    public init(
        widgetID: String, nodeID: String, action: String, text: String?, align: FlapAlign, form: [String: String]? = nil,
        opID: String
    ) {
        self.widgetID = widgetID
        self.nodeID = nodeID
        self.action = action
        self.text = text
        self.align = align.rawValue
        self.form = form
        self.opID = opID
    }
}
