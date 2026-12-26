import Foundation

// Cameras: the `camera` scene node and the gateway's camera routes
// (Conduit's docs/rich-client.md, "Cameras"). The gateway is the only party
// that talks to the camera system. This app asks the gateway for a picture
// or the live stream with its own token and holds no camera credentials.

extension Capability {
    /// This client draws `camera` nodes and plays their live view.
    public static let camerasV1 = "cameras.v1"
}

/// Camera ids as the gateway accepts them in a path.
public enum CameraID {
    public static func isValid(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9_-]{1,64}$"#, options: .regularExpression) != nil
    }
}

/// A `camera` scene node: `{"type": "camera", "camera": "<id>", "label":
/// "Front door", "refresh_seconds": 10}`. Nil for a node whose `camera` is
/// missing or not a valid id; the view draws a placeholder then.
public struct CameraNodeSpec: Equatable, Sendable {
    public static let nodeType = "camera"
    /// How often the picture is fetched again when the node does not say.
    public static let defaultRefresh: Double = 10
    public static let refreshRange: ClosedRange<Double> = 2...3600

    public var camera: String
    public var label: String?
    /// Seconds between two pictures while the node is on screen.
    public var refresh: Double

    public init(camera: String, label: String? = nil, refresh: Double = CameraNodeSpec.defaultRefresh) {
        self.camera = camera
        self.label = label
        self.refresh = refresh
    }

    public init?(_ node: SceneNode) {
        guard node.type == Self.nodeType, let id = node.string("camera"), CameraID.isValid(id) else { return nil }
        camera = id
        let label = node.string("label")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.label = label.isEmpty ? nil : label
        // A gateway validates the range; one that did not is still bounded.
        let asked = node.number("refresh_seconds") ?? Self.defaultRefresh
        refresh = asked.isFinite
            ? min(max(asked, Self.refreshRange.lowerBound), Self.refreshRange.upperBound)
            : Self.defaultRefresh
    }
}

/// One camera in the gateway's list (`GET /api/cameras`).
public struct CameraInfo: Decodable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var state: String
    public var online: Bool

    public init(id: String, name: String, state: String = "CONNECTED", online: Bool = true) {
        self.id = id
        self.name = name
        self.state = state
        self.online = online
    }

    enum CodingKeys: String, CodingKey { case id, name, state, online }

    // Lenient: a field left out reads as empty, never as a failed list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        state = (try? c.decode(String.self, forKey: .state)) ?? ""
        online = (try? c.decode(Bool.self, forKey: .online)) ?? (state == "CONNECTED")
    }

    /// The list out of a response body. Entries without a usable id are
    /// dropped.
    public static func list(from data: Data) throws -> [CameraInfo] {
        struct Body: Decodable { var cameras: [CameraInfo]? }
        let body = try JSONDecoder().decode(Body.self, from: data)
        return (body.cameras ?? []).filter { CameraID.isValid($0.id) }
    }
}

/// Why a camera's picture or live view cannot be shown.
public enum CameraFailure: Error, Equatable, Sendable {
    /// No connection to the gateway yet.
    case notConnected
    /// The gateway is older than cameras, built without them, or has them
    /// switched off.
    case unsupported
    /// This token may not see cameras: they are the owner's, and a
    /// household member's only while the owner allows it.
    case forbidden
    /// The gateway knows no camera with this id.
    case unknownCamera
    /// The camera is not connected to the camera system.
    case offline
    /// Every live stream the gateway relays at once is taken.
    case busy
    /// The camera system did not answer the gateway.
    case upstream
    case other(String)

    /// What an HTTP status from a camera route means. `retryAfter` tells
    /// the two meanings of 503 apart: with a `Retry-After` header the
    /// stream cap is reached, without one the gateway has no cameras.
    public init(status: Int, retryAfter: Bool = false) {
        switch status {
        case 401, 403: self = .forbidden
        case 404: self = .unknownCamera
        case 409: self = .offline
        case 502, 504: self = .upstream
        case 503: self = retryAfter ? .busy : .unsupported
        default: self = .other("The gateway answered \(status).")
        }
    }

    /// A short heading for the tile.
    public var title: String {
        switch self {
        case .notConnected: return "Not connected"
        case .unsupported: return "No camera support"
        case .forbidden: return "Not allowed"
        case .unknownCamera: return "Unknown camera"
        case .offline: return "Camera offline"
        case .busy: return "Streams in use"
        case .upstream: return "No answer"
        case .other: return "Camera unavailable"
        }
    }

    public var message: String {
        switch self {
        case .notConnected: return "Not connected to the gateway yet."
        case .unsupported: return "This gateway has no camera support. It needs a newer Conduit with cameras configured."
        case .forbidden: return "This token may not see cameras. The owner decides who can."
        case .unknownCamera: return "The gateway knows no camera with this id."
        case .offline: return "The camera is offline."
        case .busy: return "The gateway is already relaying as many live streams as it allows. Close another one and try again."
        case .upstream: return "The camera system did not answer the gateway."
        case .other(let reason): return reason
        }
    }

    /// Whether asking again later can help without anything else changing.
    /// A gateway without cameras will not grow them while connected.
    public var retries: Bool {
        switch self {
        case .unsupported, .forbidden, .unknownCamera: return false
        default: return true
        }
    }
}

/// Whether cameras can be asked for on this connection.
public enum CameraSupport {
    /// - Parameter supports: `gateway_info.supports` (nil: not said).
    public static func available(supports: [String]?) -> Bool {
        supports?.contains(Capability.camerasV1) ?? false
    }
}

/// When a camera's picture is fetched next.
public enum CameraRefresh {
    /// Seconds to wait after a picture arrived (`failures` 0) or after that
    /// many failures in a row: the node's own interval, stretched while the
    /// camera is failing so an offline camera is not asked every few
    /// seconds, and never beyond a minute so it comes back promptly.
    public static func wait(interval: Double, failures: Int) -> Double {
        guard failures > 0 else { return interval }
        let stretched = interval * pow(2, Double(min(failures, 5)))
        return min(max(stretched, 5), max(60, interval))
    }

    /// Whether a camera tile fetches pictures now: only one somebody can
    /// see. Every condition must hold.
    /// - Parameters:
    ///   - onScreen: the tile has appeared and not disappeared since.
    ///   - pageInView: its home page is the one the pager shows (true for
    ///     a tile that is not on a page of several). The pager lays every
    ///     page out side by side, so a tile on a page scrolled away has
    ///     appeared all the same.
    ///   - appShowing: the app is in front of the user and its window can
    ///     be seen (not in the Dock, on another Space or wholly covered).
    ///   - liveOpen: a camera's live view covers the window.
    ///   - hasPicture: the tile shows a picture already. One without
    ///     fetches its first wherever its page is, so a page arrived at
    ///     shows pictures and not empty frames.
    public static func fetches(
        onScreen: Bool, pageInView: Bool, appShowing: Bool, liveOpen: Bool, hasPicture: Bool = true
    ) -> Bool {
        onScreen && appShowing && !liveOpen && (pageInView || !hasPicture)
    }
}

/// What a camera tile says beside the camera's name about the picture it
/// shows. It goes by when that picture was fetched and by nothing else: a
/// tile back in view after a while away shows its old picture until the
/// next one arrives, and says how old it is until then.
public enum CameraCaption: Equatable, Sendable {
    /// The picture is as new as the tile's interval allows.
    case live
    /// The picture is older than that: "3 min ago".
    case aged(String)

    /// Seconds a picture counts as current: the tile's interval and time
    /// for the next fetch to arrive. A tile that fetches less often than
    /// once a minute says how old its picture is after the first minute.
    public static func currentFor(interval: Double) -> Double {
        min(max(interval, 0), 60) + 15
    }

    /// The caption at `now` for a picture fetched at `fetchedAt`; nil for
    /// a tile with no picture.
    public static func showing(fetchedAt: Date?, now: Date, interval: Double) -> CameraCaption? {
        guard let fetchedAt else { return nil }
        let age = now.timeIntervalSince(fetchedAt)
        // A clock set back between the two is no reason to call it old.
        guard age > currentFor(interval: interval) else { return .live }
        if age < 60 { return .aged("\(Int(age)) s ago") }
        if age < 3600 { return .aged("\(Int(age / 60)) min ago") }
        if age < 86_400 { return .aged("\(Int(age / 3600)) h ago") }
        return .aged("\(Int(age / 86_400)) d ago")
    }

    /// The words on the tile. The arrow says a tap opens the live view.
    public var text: String {
        switch self {
        case .live: return "Live ▸"
        case .aged(let age): return "\(age) ▸"
        }
    }

    /// What VoiceOver reads as the tile's value.
    public var spoken: String {
        switch self {
        case .live: return "Showing the current picture"
        case .aged(let age): return "Showing a picture from \(Self.inWords(age))"
        }
    }

    /// "3 min ago" as VoiceOver should say it: "3 minutes ago".
    static func inWords(_ age: String) -> String {
        let parts = age.split(separator: " ")
        guard parts.count == 3, let count = Int(parts[0]) else { return age }
        let units = ["s": "second", "min": "minute", "h": "hour", "d": "day"]
        guard let unit = units[String(parts[1])] else { return age }
        return "\(count) \(unit)\(count == 1 ? "" : "s") ago"
    }
}
