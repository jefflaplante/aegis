import Foundation

// Text the user types into a list on a plugin's home tile (conduit
// surface/list_input.go, `surface.list.v2`): the capture line under the
// rows (`compose`), and an action that asks for a line before it runs
// (`input`). Either way the text goes to the gateway, which gives it to the
// plugin's tool; nothing is parsed or kept here beyond what is drawn.

extension Capability {
    /// This client knows the journal additions to a list: options, typed
    /// text, the compose line and the journal icons.
    public static let surfaceListV2 = "surface.list.v2"
}

/// A line of text an action or a list asks for.
public struct ListInputAsk: Equatable, Sendable {
    public var placeholder: String?
    /// A compose line's `icon`: the bullet every line typed there becomes.
    /// Nil when the bullet is read from how the line starts.
    public var icon: String?

    public init(placeholder: String? = nil, icon: String? = nil) {
        self.placeholder = placeholder
        self.icon = icon
    }

    init?(_ raw: JSONValue?) {
        guard let object = raw?.objectValue else { return nil }
        let text = object["placeholder"]?.stringValue
        placeholder = text?.isEmpty == false ? text : nil
        let name = object["icon"]?.stringValue
        icon = ListGlyph.named(name) != nil || ListIcon.symbol(name) != nil ? name : nil
    }
}

public enum ListInput {
    /// The most characters the gateway takes.
    public static let maxLength = 500
    /// The row id the gateway files a compose line under, and its action.
    public static let composeItemID = "_compose"
    public static let composeAction = "compose"

    /// The text as the gateway will read it: line breaks and tabs become
    /// spaces, control and invisible format characters go, the ends are
    /// trimmed. Nil when nothing is left or it is too long.
    public static func clean(_ text: String) -> String? {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\n", "\r", "\t":
                scalars.append(" ")
            case "\u{200D}":
                scalars.append(scalar) // joins emoji
            default:
                let category = scalar.properties.generalCategory
                if category == .control || category == .format { continue }
                scalars.append(scalar)
            }
        }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty, cleaned.count <= maxLength else { return nil }
        return cleaned
    }

    /// The action a compose line is recorded as on this device.
    public static let composeListAction = ListAction(id: composeAction, label: "Log", effect: .keep)
}

/// What a line of rapid logging will become, read as it is typed: the
/// bullet at its start (`.` task, `o` event, `-` note; a task when there is
/// none) and the marks before it (`*` priority, `!` inspiration, `?`
/// explore). The journal reads the line the same way when it arrives; this
/// is only so the field can show the bullet while the user types.
public struct ListCapture: Equatable, Sendable {
    /// The icon of the bullet.
    public var icon: String
    /// The icons of the marks, in the order typed.
    public var signifiers: [String]

    public init(icon: String = "bujo-task", signifiers: [String] = []) {
        self.icon = icon
        self.signifiers = signifiers
    }

    private static let bullets: [String: String] = [
        ".": "bujo-task", "•": "bujo-task",
        "o": "bujo-event", "O": "bujo-event", "○": "bujo-event",
        "-": "bujo-note", "–": "bujo-note", "—": "bujo-note",
    ]
    private static let marks: [Character: String] = [
        "*": "bujo-priority", "!": "bujo-inspiration", "?": "bujo-explore",
    ]

    /// Reads the start of `text`. A bullet or a mark counts only as a word
    /// of its own with something typed after it (at least a space), so
    /// "order paper" stays a task.
    ///
    /// `fixed` is the bullet of a line that has one already (a list whose
    /// compose line names its `icon`): the marks are still read, and only
    /// that bullet's own character is read as a bullet.
    public static func read(_ text: String, fixed: String? = nil) -> ListCapture {
        var capture = ListCapture(icon: fixed ?? "bujo-task")
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        // The last word is still being typed unless a space follows it.
        if let last = text.last, !last.isWhitespace, !words.isEmpty { words.removeLast() }
        var bullet = false
        for word in words {
            if let icon = bullets[word], !bullet, fixed == nil || icon == fixed {
                capture.icon = icon
                bullet = true
                continue
            }
            let found = word.compactMap { marks[$0] }
            guard found.count == word.count else { break }
            capture.signifiers.append(contentsOf: found)
        }
        capture.signifiers = Array(capture.signifiers.prefix(ListSpec.maxSignifiers))
        return capture
    }

    /// The words of `line` after the bullet and marks `read` finds at its
    /// start: the row's title. The last word is always kept.
    public static func words(_ line: String, fixed: String? = nil) -> String {
        var words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        var bullet = false
        while words.count > 1, let first = words.first {
            if let icon = bullets[first], !bullet, fixed == nil || icon == fixed {
                bullet = true
            } else if !first.allSatisfy({ marks[$0] != nil }) {
                break
            }
            words.removeFirst()
        }
        return words.joined(separator: " ")
    }
}

/// The user sent a line typed into a list's compose line.
public struct SurfaceComposeOut: Encodable, Equatable, Sendable {
    public let type = "surface_compose"
    public var scope = "home"
    public var widgetID: String
    public var nodeID: String
    public var text: String
    /// A UUID made for this one line; sent again with the same id after a
    /// reconnect, it is logged once.
    public var opID: String

    enum CodingKeys: String, CodingKey {
        case type, scope, text
        case widgetID = "widget_id"
        case nodeID = "node_id"
        case opID = "op_id"
    }

    public init(widgetID: String, nodeID: String, text: String, opID: String) {
        self.widgetID = widgetID
        self.nodeID = nodeID
        self.text = text
        self.opID = opID
    }
}

/// A frame the outbox sends: a row's action, a compose line, or a button
/// under a board's compose field.
public enum ListFrame: Encodable, Equatable, Sendable {
    case action(SurfaceItemActionOut)
    case compose(SurfaceComposeOut)
    case board(SurfaceBoardActionOut)

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .action(let frame): try frame.encode(to: encoder)
        case .compose(let frame): try frame.encode(to: encoder)
        case .board(let frame): try frame.encode(to: encoder)
        }
    }
}

/// The gateway's answer to a tap on a button that calls a plugin's tool:
/// the call was made and the tiles it changed are drawn.
public struct SurfaceAckIn: Decodable, Equatable, Sendable {
    public var ok: Bool
    public var requestID: String?
    public var actionID: String?
    public var widgetID: String?

    enum CodingKeys: String, CodingKey {
        case ok
        case requestID = "request_id"
        case actionID = "action_id"
        case widgetID = "widget_id"
    }

    public init(ok: Bool = true, requestID: String? = nil, actionID: String? = nil, widgetID: String? = nil) {
        self.ok = ok
        self.requestID = requestID
        self.actionID = actionID
        self.widgetID = widgetID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        requestID = try? c.decodeIfPresent(String.self, forKey: .requestID)
        actionID = try? c.decodeIfPresent(String.self, forKey: .actionID)
        widgetID = try? c.decodeIfPresent(String.self, forKey: .widgetID)
    }
}

/// The buttons of plugin tiles this device has tapped and not yet heard
/// about. A button is drawn busy while it is here.
public struct PluginButtons: Equatable, Sendable {
    public struct Tap: Equatable, Sendable {
        public var widgetID: String
        public var actionID: String
        public var at: Date
    }

    /// How long a tap waits for its answer before the button is let go.
    public static let patience: Double = 45

    public private(set) var waiting: [String: Tap] = [:]

    public init() {}

    public static func key(widgetID: String, actionID: String) -> String { "\(widgetID)\u{1F}\(actionID)" }

    /// The keys of the buttons to draw busy.
    public var busy: Set<String> {
        Set(waiting.values.map { Self.key(widgetID: $0.widgetID, actionID: $0.actionID) })
    }

    public func isBusy(widgetID: String, actionID: String) -> Bool {
        waiting.values.contains { $0.widgetID == widgetID && $0.actionID == actionID }
    }

    /// Records a tap. False when that button is already waiting: a second
    /// tap is not sent.
    public mutating func begin(requestID: String, widgetID: String, actionID: String, now: Date) -> Bool {
        guard !isBusy(widgetID: widgetID, actionID: actionID) else { return false }
        waiting[requestID] = Tap(widgetID: widgetID, actionID: actionID, at: now)
        return true
    }

    /// The answer to a tap arrived; returns the tap it was for.
    @discardableResult
    public mutating func finish(requestID: String?) -> Tap? {
        guard let requestID else { return nil }
        return waiting.removeValue(forKey: requestID)
    }

    /// Lets go of taps that were never answered. Returns whether any were.
    @discardableResult
    public mutating func expire(now: Date) -> Bool {
        let before = waiting.count
        waiting = waiting.filter { now.timeIntervalSince($0.value.at) < Self.patience }
        return waiting.count != before
    }

    /// The connection dropped: nothing will be answered.
    public mutating func reset() { waiting = [:] }

    /// Whether an `action` node calls a plugin's tool: its tap is answered
    /// by the gateway and starts no turn.
    public static func isPlugin(_ node: SceneNode) -> Bool {
        node.type == "action" && node.raw["plugin"]?.objectValue != nil
    }
}
