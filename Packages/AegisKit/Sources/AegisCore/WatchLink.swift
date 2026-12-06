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
}

public enum WatchLink {
    /// Metadata key carrying the request id on a transferred recording.
    public static let requestIDKey = "request_id"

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
