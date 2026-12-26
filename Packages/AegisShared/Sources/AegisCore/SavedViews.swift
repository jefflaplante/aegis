import Foundation

// Saved views (Conduit's home pages and saved views contract v1, part B,
// wire revision 2). A view is a composition the agent saved by name. The
// gateway sends this app the list (`surface_views`) right after the home
// snapshot that answers `client_hello`, and whenever it changes; this app
// lists the canvas views and opens one with `surface_view_show`, which names
// the session and carries a request id. Opening a view runs no agent turn:
// the gateway sets the session's canvas from the view's last saved data
// (an ordinary `canvas.set`) and then answers `surface_view_shown`, or an
// `error_response`, with the same request id. The state is in
// SavedViewList.swift.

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

/// Opens a canvas view on a session's canvas. The session key is never
/// empty; the request id comes back on the answer.
public struct SurfaceViewShowOut: Encodable, Sendable {
    public let type = "surface_view_show"
    public var requestID: String
    public var name: String
    public var sessionKey: String

    enum CodingKeys: String, CodingKey {
        case type, name
        case requestID = "request_id"
        case sessionKey = "session_key"
    }

    public init(requestID: String, name: String, sessionKey: String) {
        self.requestID = requestID
        self.name = name
        self.sessionKey = sessionKey
    }
}

/// The gateway's answer to a show that worked. The `canvas.set` for the
/// session was queued before it.
public struct SurfaceViewShownIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var name: String
    public var sessionKey: String

    enum CodingKeys: String, CodingKey {
        case name
        case requestID = "request_id"
        case sessionKey = "session_key"
    }

    public init(requestID: String, name: String = "", sessionKey: String = "") {
        self.requestID = requestID
        self.name = name
        self.sessionKey = sessionKey
    }

    // A field left out is empty, never a failed frame.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        sessionKey = (try? c.decodeIfPresent(String.self, forKey: .sessionKey)) ?? ""
    }
}

public enum SavedViews {
    public static let canvasKind = "canvas"
    /// Views the keyboard reaches (Control-Command-1 to 9).
    public static let keyed = 9
    /// How long an open waits for its answer. Past this its request id is
    /// forgotten (a gateway from before wire revision 2 sends no answer).
    public static let answerWindow: TimeInterval = 15
    /// How long an open waits for its thread's new session.
    public static let sessionWait: TimeInterval = 15
    /// After the hello's home snapshot or session info, how long the list
    /// may take to arrive before the gateway is taken to have no views. The
    /// gateway queues the list right behind the home snapshot; the grace
    /// only covers frames handled side by side on the gateway.
    public static let listGrace: TimeInterval = 3
    static let menuDescriptionLimit = 48

    /// The gateway's rule for view names.
    public static func isValidName(_ name: String) -> Bool {
        name.range(of: #"^[a-z0-9][a-z0-9_-]{0,39}$"#, options: .regularExpression) != nil
    }

    /// A fresh request id for one open: "vs_" and a UUID (39 characters;
    /// the gateway allows 64).
    public static func newRequestID() -> String {
        "vs_\(UUID().uuidString.lowercased())"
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

    /// Where an open goes: the session of the thread on screen, which is
    /// never empty on the wire.
    public enum Target: Equatable, Sendable {
        case session(String)
        /// A thread other than Main with no session yet: ask for one
        /// (session_switch "create"), then send.
        case needsSession
        /// Main with no session key yet. Main is the chat's home session,
        /// which the gateway resolves only for a chat message without a
        /// key (topic pointer, then the user's home session); the app
        /// learns its key from the first reply. "create" would make a new
        /// session and detach Main from its history, and no other frame
        /// resolves the home session, so nothing is sent.
        case mainNeedsMessage
        /// No connection: nothing can be sent.
        case offline
    }

    public static func target(sessionKey: String?, isMain: Bool, online: Bool) -> Target {
        guard online else { return .offline }
        guard let key = sessionKey, !key.isEmpty else { return isMain ? .mainNeedsMessage : .needsSession }
        return .session(key)
    }
}
