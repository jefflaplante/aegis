import Foundation

// The thread sync requests a client sends (`threads.v1`); the frames the
// gateway sends are in ThreadSyncWire.swift.

// MARK: Client -> gateway

/// `thread_sync`: asks for a snapshot (after a revision gap).
public struct ThreadSyncOut: Encodable, Equatable, Sendable {
    public let type = "thread_sync"
    public var rev: Int64

    enum CodingKeys: String, CodingKey { case type, rev }

    public init(rev: Int64) { self.rev = rev }
}

/// A thread named in a `thread_update`.
public struct ThreadSpecOut: Encodable, Equatable, Sendable {
    public var id: String
    public var title: String?
    public var titleAuto: Bool?
    public var sessionKey: String?
    public var stopOnDisconnect: Bool?
    public var graceSeconds: Int?

    enum CodingKeys: String, CodingKey {
        case id, title
        case titleAuto = "title_auto"
        case sessionKey = "session_key"
        case stopOnDisconnect = "stop_on_disconnect"
        case graceSeconds = "grace_seconds"
    }

    public init(
        id: String, title: String? = nil, titleAuto: Bool? = nil, sessionKey: String? = nil,
        stopOnDisconnect: Bool? = nil, graceSeconds: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.titleAuto = titleAuto
        self.sessionKey = sessionKey
        self.stopOnDisconnect = stopOnDisconnect
        self.graceSeconds = graceSeconds
    }
}

/// `thread_update`: one change to the list. Answered once, to this
/// device, with `thread_ack` or an `error_response` with the request id.
public struct ThreadUpdateOut: Encodable, Equatable, Sendable {
    public let type = "thread_update"
    public var requestID: String
    public var action: String
    public var thread: ThreadSpecOut?
    public var threads: [ThreadSpecOut]?
    public var order: [String]?

    enum CodingKeys: String, CodingKey {
        case type, action, thread, threads, order
        case requestID = "request_id"
    }

    public init(
        requestID: String, action: String, thread: ThreadSpecOut? = nil, threads: [ThreadSpecOut]? = nil,
        order: [String]? = nil
    ) {
        self.requestID = requestID
        self.action = action
        self.thread = thread
        self.threads = threads
        self.order = order
    }
}

/// `thread_archived`: a page of archived threads (`cursor` from the last
/// answer's `next`), or a search (`query`).
public struct ThreadArchivedOut: Encodable, Equatable, Sendable {
    public let type = "thread_archived"
    public var requestID: String
    public var cursor: String?
    public var limit: Int?
    public var query: String?

    enum CodingKeys: String, CodingKey {
        case type, cursor, limit, query
        case requestID = "request_id"
    }

    public init(requestID: String, cursor: String? = nil, limit: Int? = nil, query: String? = nil) {
        self.requestID = requestID
        self.cursor = cursor
        self.limit = limit
        self.query = query
    }
}

/// `thread_settings`: reads the settings, or sets the retention.
public struct ThreadSettingsOut: Encodable, Equatable, Sendable {
    public let type = "thread_settings"
    public var requestID: String
    public var retentionDays: Int?

    enum CodingKeys: String, CodingKey {
        case type
        case requestID = "request_id"
        case retentionDays = "retention_days"
    }

    public init(requestID: String, retentionDays: Int? = nil) {
        self.requestID = requestID
        self.retentionDays = retentionDays
    }
}
