import Foundation

// Messages between the watch app and the iPhone app. The watch never talks
// to the gateway itself: watchOS does not allow WebSockets for ordinary
// apps and cannot join the tailnet, so the iPhone relays. Both sides are
// always the same build, so the encoding only has to agree with itself.

/// Watch -> iPhone.
public enum WatchRequest: Codable, Equatable, Sendable {
    /// Ask for the current state (also wakes the iPhone app).
    case hello
    /// A typed or already-transcribed question.
    case ask(id: String, text: String)
    /// Ask which cameras the gateway relays.
    case cameras
    /// Ask for one camera's current picture.
    case snapshot(camera: String)
}

/// A camera as the watch lists it.
public struct WatchCamera: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var online: Bool

    public init(id: String, name: String, online: Bool) {
        self.id = id
        self.name = name
        self.online = online
    }
}

/// iPhone -> watch.
public enum WatchEvent: Codable, Equatable, Sendable {
    case state(assistantName: String, online: Bool)
    /// What the iPhone understood from the watch's recording.
    case heard(id: String, text: String)
    /// The reply so far. Each event carries the whole text, not a delta, so
    /// a lost event costs nothing once the next one arrives.
    case reply(id: String, text: String, final: Bool)
    case failed(id: String, message: String)
    /// The gateway's cameras; `reason` says why there are none when the
    /// list could not be read.
    case cameras(list: [WatchCamera], reason: String?)
    /// A camera's picture: a small JPEG, scaled down on the iPhone to fit
    /// in one message. The watch shows pictures only, never the stream.
    case snapshot(camera: String, jpeg: Data)
    case snapshotFailed(camera: String, message: String)
}

public enum WatchLink {
    /// Metadata key carrying the request id on a transferred recording.
    public static let requestIDKey = "request_id"
    /// The application context's key for the iPhone app's mode
    /// (`conduit` or `standalone`): in standalone the watch shows only
    /// the lifting screens.
    public static let modeKey = "aegis.mode"

    /// The most a snapshot may weigh on the way to the watch. A message
    /// between the two devices is limited to tens of kilobytes, and the
    /// JSON around the picture grows it by a third.
    public static let snapshotByteLimit = 40_000
    /// The longer side of a snapshot on the watch, in pixels.
    public static let snapshotPixels = 400

    public static func encode<T: Encodable>(_ value: T) -> Data? {
        try? JSONEncoder().encode(value)
    }

    public static func decodeRequest(_ data: Data) -> WatchRequest? {
        try? JSONDecoder().decode(WatchRequest.self, from: data)
    }

    public static func decodeEvent(_ data: Data) -> WatchEvent? {
        try? JSONDecoder().decode(WatchEvent.self, from: data)
    }
}
