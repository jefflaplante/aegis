import Foundation

// Saved views (Conduit's home pages and saved views contract v1, part B, as
// built). A view is a composition the agent saved by name. The gateway sends
// this app the list (`surface_views`) after `client_hello` and whenever it
// changes; this app lists the canvas views and opens one with
// `surface_view_show`. Opening a view runs no agent turn: the gateway sets
// the session's canvas from the view's last saved data and the content
// arrives as an ordinary `canvas.set`. The gateway answers a view it cannot
// show with an `error_response` and then a fresh list.

extension Capability {
    /// This client lists the saved views and may open a canvas view.
    public static let surfaceViewsV1 = "surface.views.v1"
}

/// One saved view as the gateway lists it. Only the name, kind and
/// description reach a client; the scene and its fields stay on the gateway.
public struct SavedView: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    /// `canvas`, `tile` or `page`. Only canvas views can be opened here.
    public var kind: String
    public var description: String

    public var id: String { name }

    public init(name: String, kind: String, description: String = "") {
        self.name = name
        self.kind = kind
        self.description = description
    }

    public var isCanvas: Bool { kind == SavedViews.canvasKind }

    /// What a menu shows: the name, then as much of the description as
    /// reads well on one line.
    public var menuTitle: String {
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return name }
        let limit = SavedViews.menuDescriptionLimit
        let short = text.count > limit
            ? String(text.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "\u{2026}"
            : text
        return "\(name) \u{2014} \(short)"
    }
}

/// The `surface_views` frame: every saved view, all kinds. Always the whole
/// list, never a change to an earlier one.
public struct SurfaceViewsIn: Decodable, Equatable, Sendable {
    public var views: [SavedView]

    enum CodingKeys: String, CodingKey { case views }

    public init(views: [SavedView]) {
        self.views = views
    }

    // Read leniently: an entry this build cannot read is skipped instead of
    // failing the frame, and a missing or null list is an empty one.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        views = SavedViews.lenient(try? c.decodeIfPresent(JSONValue.self, forKey: .views))
    }
}

/// Opens a canvas view on a session's canvas. An empty session key means the
/// connection's active session.
public struct SurfaceViewShowOut: Encodable, Sendable {
    public let type = "surface_view_show"
    public var name: String
    public var sessionKey: String

    enum CodingKeys: String, CodingKey {
        case type, name
        case sessionKey = "session_key"
    }

    public init(name: String, sessionKey: String) {
        self.name = name
        self.sessionKey = sessionKey
    }
}

public enum SavedViews {
    public static let canvasKind = "canvas"
    /// Views the keyboard reaches (Control-Command-1 to 9).
    public static let keyed = 9
    /// How long a show waits for its answer before it is forgotten. Past
    /// this an error is not taken to be about the view.
    public static let answerWindow: TimeInterval = 10
    static let menuDescriptionLimit = 48

    /// The gateway's rule for view names.
    public static func isValidName(_ name: String) -> Bool {
        name.range(of: #"^[a-z0-9][a-z0-9_-]{0,39}$"#, options: .regularExpression) != nil
    }

    /// The views in a frame. Entries without a valid name or a kind are
    /// skipped (the gateway would refuse to show them), a repeated name
    /// keeps its first place, a missing description is empty. Order is kept:
    /// the gateway sorts by name.
    public static func lenient(_ value: JSONValue?) -> [SavedView] {
        guard case .array(let entries)? = value else { return [] }
        var seen = Set<String>()
        var out: [SavedView] = []
        for entry in entries {
            guard case .object(let fields) = entry,
                  case .string(let name)? = fields["name"], isValidName(name), !seen.contains(name),
                  case .string(let kind)? = fields["kind"], !kind.isEmpty
            else { continue }
            seen.insert(name)
            var description = ""
            if case .string(let text)? = fields["description"] {
                description = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            out.append(SavedView(name: name, kind: kind, description: description))
        }
        return out
    }

    /// What to say when a view could not be opened.
    public static func failureText(_ failure: SavedViewList.Failure) -> String {
        switch failure {
        case .notShown(let name):
            return "\u{201C}\(name)\u{201D} could not be opened. It may have been removed or changed."
        case .notAllowed:
            return "This connection cannot open saved views."
        }
    }
}

/// The saved views this app knows, and the one it asked the gateway to open
/// and has no answer for yet.
public struct SavedViewList: Equatable, Sendable {
    /// A show sent and not answered yet.
    public struct Pending: Equatable, Sendable {
        public var name: String
        /// The session the view was sent for; empty for the active one.
        public var sessionKey: String
        public var sentAt: Date
    }

    /// Why a show failed, as the gateway's `error_response` says.
    public enum Failure: Equatable, Sendable {
        /// The view is gone, or is not a canvas view, or is malformed.
        case notShown(String)
        /// The connection may not open views (not an owner connection).
        case notAllowed
    }

    /// Every view the gateway listed. Nil until a list arrives: a gateway
    /// without saved views never sends one, and then nothing is shown.
    public private(set) var all: [SavedView]?
    public private(set) var pending: Pending?

    public init(all: [SavedView]? = nil) {
        self.all = all
    }

    /// Whether the gateway lists views at all (an empty list included).
    public var supported: Bool { all != nil }

    /// The views that can be opened here, in the gateway's order.
    public var canvas: [SavedView] { (all ?? []).filter(\.isCanvas) }

    /// The canvas view with this 1-based number, or nil.
    public func canvas(number: Int) -> SavedView? {
        let list = canvas
        guard number >= 1, number <= list.count else { return nil }
        return list[number - 1]
    }

    /// A `surface_views` frame: the whole list, replacing what was held.
    public mutating func replace(with views: [SavedView]) {
        all = views
    }

    /// Another gateway or identity: its views are not ours.
    public mutating func reset() {
        self = SavedViewList()
    }

    /// The connection dropped: no answer will come for a show in flight.
    public mutating func connectionLost() {
        pending = nil
    }

    /// The user opened `name`. False, and nothing is pending, when it is not
    /// a canvas view this list holds.
    @discardableResult
    public mutating func begin(_ name: String, sessionKey: String, now: Date) -> Bool {
        guard canvas.contains(where: { $0.name == name }) else { return false }
        pending = Pending(name: name, sessionKey: sessionKey, sentAt: now)
        return true
    }

    /// A `canvas.set` arrived for `sessionKey`: the show it answers, if any,
    /// is over.
    public mutating func canvasSet(sessionKey: String?) {
        guard let pending else { return }
        if pending.sessionKey.isEmpty || (sessionKey ?? "") == pending.sessionKey {
            self.pending = nil
        }
    }

    /// An `error_response`. When it answers the show in flight, the show is
    /// over, the view is taken off the list (the gateway sends a fresh one
    /// after a view it could not show) and the failure is returned. Any
    /// other error returns nil and changes nothing.
    public mutating func failed(_ error: ErrorResponse, now: Date) -> Failure? {
        guard let pending, now.timeIntervalSince(pending.sentAt) <= SavedViews.answerWindow,
              error.message.range(of: "view", options: .caseInsensitive) != nil
        else { return nil }
        let key = error.sessionKey ?? ""
        guard key.isEmpty || pending.sessionKey.isEmpty || key == pending.sessionKey else { return nil }
        switch error.code {
        case "invalid_request":
            self.pending = nil
            all?.removeAll { $0.name == pending.name }
            return .notShown(pending.name)
        case "forbidden":
            // Only a connection that cannot open views is refused this way;
            // it is sent no list either, so the menu goes.
            self.pending = nil
            all = nil
            return .notAllowed
        default:
            return nil
        }
    }

    /// No answer within the window: the show is forgotten, so a later error
    /// is not taken for its answer. Only the show sent at `sentAt` ends.
    public mutating func expire(sentAt: Date) {
        if pending?.sentAt == sentAt { pending = nil }
    }
}
