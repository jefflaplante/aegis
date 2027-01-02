import Foundation

// Refreshing the home screen (conduit docs/rich-client.md, "Refreshing the
// home screen"; `surface.refresh.v1`). The owner asks the gateway to draw
// the plugin tiles of one page, or of every page, again now instead of
// waiting for its next redraw. The gateway runs the plugins' views, sends
// the tiles that changed as ordinary home ops, and then answers with how
// many it drew. Tiles the agent draws are left alone: drawing one costs a
// model turn.

extension Capability {
    /// Listed by a gateway that answers `surface_refresh`. The app
    /// declares nothing: it may send the frame once it has seen this.
    public static let surfaceRefreshV1 = "surface.refresh.v1"
}

/// Asks for the tiles on `page` (a home page's id), or with no page for
/// every tile, to be drawn again now. With `plugin`, only that plugin's.
/// Always answered.
public struct SurfaceRefreshOut: Encodable, Equatable, Sendable {
    public let type = "surface_refresh"
    public var scope = "home"
    public var page: String?
    public var plugin: String?
    public var requestID: String

    enum CodingKeys: String, CodingKey {
        case type, scope, page, plugin
        case requestID = "request_id"
    }

    public init(page: String?, plugin: String? = nil, requestID: String) {
        self.page = page
        self.plugin = plugin
        self.requestID = requestID
    }
}

/// The gateway's answer to a `surface_refresh`, sent once the draws are
/// done.
public struct SurfaceRefreshedIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var ok: Bool
    /// The tiles whose plugin was asked for its view again.
    public var drawn: Int
    /// The tiles left alone because they were drawn a moment ago.
    public var fresh: Int
    /// The drawn tiles that now show an error.
    public var failed: [String]
    public var code: String?
    public var message: String?

    enum CodingKeys: String, CodingKey {
        case ok, drawn, fresh, failed, code, message
        case requestID = "request_id"
    }

    public init(
        requestID: String, ok: Bool, drawn: Int = 0, fresh: Int = 0, failed: [String] = [],
        code: String? = nil, message: String? = nil
    ) {
        self.requestID = requestID
        self.ok = ok
        self.drawn = drawn
        self.fresh = fresh
        self.failed = failed
        self.code = code
        self.message = message
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = try c.decodeIfPresent(String.self, forKey: .requestID) ?? ""
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        drawn = try c.decodeIfPresent(Int.self, forKey: .drawn) ?? 0
        fresh = try c.decodeIfPresent(Int.self, forKey: .fresh) ?? 0
        failed = try c.decodeIfPresent([String].self, forKey: .failed) ?? []
        code = try c.decodeIfPresent(String.self, forKey: .code)
        message = try c.decodeIfPresent(String.self, forKey: .message)
    }
}

/// A refresh the user asked for, from the key or the pull to its answer,
/// and the line the home screen shows about it.
public struct TileRefresh: Equatable, Sendable {
    /// How long an answer is waited for. A draw takes as long as the
    /// slowest plugin; the tiles still arrive after this.
    public static let patience: TimeInterval = 30
    /// How long the outcome stays on screen.
    public static let outcomeShown: TimeInterval = 4

    /// What a refresh was asked for.
    public enum Scope: Equatable, Sendable {
        case page
        case everyPage
        /// One tile. The gateway draws all of its plugin's
        /// tiles, which share their data.
        case tile(id: String, title: String)
    }

    /// The request that is out, and what it was for.
    public struct Waiting: Equatable, Sendable {
        public var requestID: String
        public var scope: Scope
    }

    /// What the last refresh came to, until it is cleared.
    public struct Outcome: Equatable, Sendable {
        public var text: String
        public var failed: Bool
    }

    public private(set) var waiting: Waiting?
    public private(set) var outcome: Outcome?

    public init() {}

    /// Whether the gateway refreshes tiles for this connection.
    public static func available(supports: [String]?) -> Bool {
        supports?.contains(Capability.surfaceRefreshV1) == true
    }

    /// The plugin that draws the home tile `id` (`plugin.<plugin>.<view>`),
    /// nil for a tile that is not a plugin's.
    public static func plugin(ofTile id: String) -> String? {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "plugin", !parts[1].isEmpty, !parts[2].isEmpty else { return nil }
        return String(parts[1])
    }

    /// A request went out. False while one is already waiting: a second
    /// press does not ask again.
    public mutating func begin(requestID: String, scope: Scope) -> Bool {
        guard waiting == nil else { return false }
        waiting = Waiting(requestID: requestID, scope: scope)
        outcome = nil
        return true
    }

    /// The gateway answered. False for an answer nobody waits for.
    public mutating func finish(_ answer: SurfaceRefreshedIn) -> Bool {
        guard let waiting, waiting.requestID == answer.requestID else { return false }
        outcome = Self.outcome(of: answer, scope: waiting.scope)
        self.waiting = nil
        return true
    }

    /// No answer came in time. False when that request is not the one
    /// waited for.
    public mutating func giveUp(requestID: String) -> Bool {
        guard waiting?.requestID == requestID else { return false }
        waiting = nil
        outcome = Outcome(text: "No answer from the gateway. Tiles update when it draws them", failed: true)
        return true
    }

    /// Says something that needed no gateway (not connected, say).
    public mutating func note(_ text: String, failed: Bool) {
        guard waiting == nil else { return }
        outcome = Outcome(text: text, failed: failed)
    }

    /// Takes the outcome off the screen, if it is still `shown`.
    public mutating func clear(_ shown: Outcome) {
        if outcome == shown { outcome = nil }
    }

    /// The line shown while a request is out.
    public static func waitingText(_ scope: Scope) -> String {
        switch scope {
        case .page: return "Refreshing this page"
        case .everyPage: return "Refreshing every page"
        case .tile(_, let title): return "Refreshing \(title)"
        }
    }

    /// The line shown for an answer.
    public static func outcome(of answer: SurfaceRefreshedIn, scope: Scope) -> Outcome {
        guard answer.ok else { return Outcome(text: reason(code: answer.code, message: answer.message), failed: true) }
        if case .tile(let id, let title) = scope {
            // The others drawn with it were not asked for.
            if answer.failed.contains(id) { return Outcome(text: "\(title) could not be drawn again", failed: true) }
            if answer.drawn + answer.fresh == 0 { return Outcome(text: "Nothing to refresh", failed: false) }
            return Outcome(text: answer.drawn == 0 ? "\(title) is up to date" : "Refreshed \(title)", failed: false)
        }
        if !answer.failed.isEmpty {
            let n = answer.failed.count
            return Outcome(
                text: n == 1 ? "Refreshed. 1 tile shows an error" : "Refreshed. \(n) tiles show an error",
                failed: true)
        }
        let total = answer.drawn + answer.fresh
        if total == 0 { return Outcome(text: scope == .page ? "Nothing to refresh on this page" : "Nothing to refresh", failed: false) }
        if answer.drawn == 0 { return Outcome(text: "Already up to date", failed: false) }
        return Outcome(text: total == 1 ? "Refreshed 1 tile" : "Refreshed \(total) tiles", failed: false)
    }

    /// A short sentence for a refresh the gateway refused.
    public static func reason(code: String?, message: String?) -> String {
        switch code {
        case "rate_limited": return "Refreshed a moment ago. Try again in a few seconds"
        case "draining": return "The gateway is restarting. Try again in a moment"
        case "forbidden": return "Not available on this connection"
        case "unavailable": return "Nothing to refresh"
        default:
            if let message, !message.isEmpty { return message }
            return "The tiles could not be refreshed"
        }
    }
}
