import Foundation

// Cameras: the `camera` scene node and the gateway's camera routes
// (Conduit's docs/rich-client.md, "Cameras"). The gateway is the only party
// that talks to the camera system. This app asks the gateway for a picture
// or the live stream with its own token and holds no camera credentials.

extension Capability {
    /// This client draws `camera` nodes and plays their live view.
    public static let camerasV1 = "cameras.v1"
    /// This client draws `camera_wall` nodes (CameraWall.swift).
    public static let camerasWallV1 = "cameras.wall.v1"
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
        refresh = Self.bounded(node.number("refresh_seconds"))
    }

    /// A gateway validates the range; one that did not is still bounded.
    static func bounded(_ asked: Double?) -> Double {
        guard let asked, asked.isFinite else { return defaultRefresh }
        return min(max(asked, refreshRange.lowerBound), refreshRange.upperBound)
    }
}

/// One camera in the gateway's list (`GET /api/cameras`).
public struct CameraInfo: Decodable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var state: String
    public var online: Bool
    /// When it was first seen disconnected, if the gateway knows.
    public var offlineSince: Date?
    /// The last thing it recognized, if the gateway follows detections.
    public var lastDetection: CameraDetection?

    public init(
        id: String, name: String, state: String = "CONNECTED", online: Bool = true, offlineSince: Date? = nil,
        lastDetection: CameraDetection? = nil
    ) {
        self.id = id
        self.name = name
        self.state = state
        self.online = online
        self.offlineSince = offlineSince
        self.lastDetection = lastDetection
    }

    enum CodingKeys: String, CodingKey {
        case id, name, state, online
        case offlineSince = "offline_since"
        case lastDetection = "last_detection"
    }

    // Lenient: a field left out reads as empty, never as a failed list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        state = (try? c.decode(String.self, forKey: .state)) ?? ""
        online = (try? c.decode(Bool.self, forKey: .online)) ?? (state.uppercased() == "CONNECTED")
        offlineSince = Date(cameraMillis: try? c.decode(Double.self, forKey: .offlineSince))
        lastDetection = try? c.decode(CameraDetection.self, forKey: .lastDetection)
    }

    /// The list out of a response body. Entries without a usable id are
    /// dropped.
    public static func list(from data: Data) throws -> [CameraInfo] {
        try CameraListing(from: data).cameras
    }
}

/// The gateway's answer to `GET /api/cameras`.
public struct CameraListing: Equatable, Sendable {
    public var cameras: [CameraInfo]
    /// Whether the camera system answers the gateway. A gateway older than
    /// this says nothing, which reads as fine.
    public var console: CameraConsole

    public init(cameras: [CameraInfo], console: CameraConsole = CameraConsole()) {
        self.cameras = cameras
        self.console = console
    }

    public init(from data: Data) throws {
        struct Body: Decodable { var cameras: [CameraInfo]?; var console: CameraConsole? }
        let body = try JSONDecoder().decode(Body.self, from: data)
        cameras = (body.cameras ?? []).filter { CameraID.isValid($0.id) }
        console = body.console ?? CameraConsole()
    }
}

/// How the camera system itself is doing.
public struct CameraConsole: Decodable, Equatable, Sendable {
    public var ok: Bool
    public var cause: String
    public var since: Date?

    public init(ok: Bool = true, cause: String = "", since: Date? = nil) {
        self.ok = ok
        self.cause = cause
        self.since = since
    }

    enum CodingKeys: String, CodingKey { case ok, cause, since }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? true
        cause = (try? c.decode(String.self, forKey: .cause)) ?? ""
        since = Date(cameraMillis: try? c.decode(Double.self, forKey: .since))
    }

    /// The line under the pictures while something is wrong; nil otherwise.
    /// - Parameter clock: writes a time of day ("4:09 PM").
    public func line(clock: (Date) -> String) -> String? {
        guard !ok else { return nil }
        let when = since.map { " since \(clock($0))" } ?? ""
        switch cause {
        case "auth": return "Protect refuses the gateway's key\(when). Showing the last pictures."
        case "rate_limited": return "Protect limits requests\(when). Showing the last pictures."
        default: return "Protect is not reachable\(when). Showing the last pictures."
        }
    }
}

/// Something a camera recognized.
public struct CameraDetection: Decodable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case person, vehicle, animal, package }

    public var kind: Kind
    public var at: Date
    public var active: Bool

    public init(kind: Kind, at: Date, active: Bool = false) {
        self.kind = kind
        self.at = at
        self.active = active
    }

    enum CodingKeys: String, CodingKey { case kind, at, active }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A kind this build has no name for is no detection to it.
        guard let kind = Kind(rawValue: try c.decode(String.self, forKey: .kind)),
              let at = Date(cameraMillis: try c.decode(Double.self, forKey: .at))
        else { throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "not a detection")) }
        self.kind = kind
        self.at = at
        active = (try? c.decode(Bool.self, forKey: .active)) ?? false
    }

    public var name: String { rawName.prefix(1).uppercased() + rawName.dropFirst() }
    private var rawName: String { kind.rawValue }

    /// "Person, now" or "Vehicle, 3 min ago"; nil for one a day old.
    public func badge(now: Date) -> String? {
        let age = now.timeIntervalSince(at)
        if active || age < 15 { return "\(name), now" }
        guard age < 86_400 else { return nil }
        return "\(name), \(CameraAge.text(age)) ago"
    }
}

extension Date {
    /// Unix milliseconds as the camera routes write a time; nil for none.
    init?(cameraMillis: Double?) {
        guard let cameraMillis, cameraMillis > 0, cameraMillis.isFinite else { return nil }
        self.init(timeIntervalSince1970: cameraMillis / 1000)
    }
}

/// A camera's picture as the gateway sent it.
public struct CameraPicture: Equatable, Sendable {
    public var data: Data
    /// The gateway's own time stamp, to tell a new picture from the last
    /// one again. 0 from a gateway that sends none.
    public var stamp: Int64
    /// When it was taken, by this device's clock.
    public var takenAt: Date
    /// "ok", "offline", or why there is no newer one.
    public var state: String

    /// - Parameters header: reads a response header by name.
    public init(data: Data, arrived: Date, header: (String) -> String?) {
        self.data = data
        stamp = header("X-Camera-Captured-At").flatMap { Int64($0) } ?? 0
        // Its age, not its time stamp: the two clocks may differ. A gateway
        // older than both only ever sends the picture of the moment.
        let age = header("X-Camera-Age").flatMap { Double($0) } ?? 0
        takenAt = arrived.addingTimeInterval(-min(max(age, 0), 1e12) / 1000)
        state = header("X-Camera-State") ?? "ok"
    }

    public init(data: Data, takenAt: Date, state: String = "ok", stamp: Int64 = 0) {
        self.data = data
        self.takenAt = takenAt
        self.state = state
        self.stamp = stamp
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
    /// The wait after a picture that did not come.
    public static let retry: Double = 5

    /// Seconds to wait after a picture arrived, or after one did not come
    /// (`late`). The same short wait each time: the gateway paces what it
    /// asks the cameras, however often it is asked itself. A camera that is
    /// offline keeps the node's own interval.
    public static func wait(interval: Double, late: Bool, offline: Bool = false) -> Double {
        late && !offline ? min(interval, retry) : interval
    }

    /// The widths the gateway scales pictures to.
    static let widths = [320, 640, 1280]

    /// The width to ask for to fill `pixels` across; nil for the camera's
    /// own size.
    public static func width(pixels: Double) -> Int? {
        guard pixels > 0 else { return 640 }
        return widths.first { Double($0) >= pixels * 0.9 }
    }

    /// The width of the sharp picture that fills `pixels` while a live view
    /// starts.
    public static func sharpWidth(pixels: Double) -> Int {
        [1280, 1920, 2560].first { Double($0) >= pixels * 0.9 } ?? 3840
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
