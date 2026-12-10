import Foundation

// Thread sync (`threads.v1`): the gateway keeps the thread list of each
// person (its principal), so every device of that person shows the same
// threads. The frames are in Conduit's docs/rich-client.md, "Threads".
// A gateway without `threads.v1` never sends a snapshot, and the app keeps
// its own list as before (ThreadSync.swift decides which).
//
// Decoding is lenient: a field this build does not know is ignored, a
// missing one takes its default, and a thread entry that cannot be read is
// left out of its list instead of failing the frame.

extension Capability {
    /// This client keeps the gateway's thread list.
    public static let threadsV1 = "threads.v1"
}

/// A thread as the gateway describes it (open or archived).
public struct GatewayThread: Decodable, Equatable, Sendable, Identifiable {
    public var id: String
    /// Only Main: always first, never renamed, archived or kept.
    public var main: Bool
    public var title: String
    /// The title is a placeholder or an automatic name, which an automatic
    /// rename may replace. A manual rename makes it false.
    public var titleAuto: Bool
    /// The session to chat in. Can change for Main (`/topic`, `/home`).
    /// Empty for a thread the gateway has not confirmed yet.
    public var sessionKey: String
    public var position: Int
    public var busy: Bool
    public var keep: Bool
    public var stopOnDisconnect: Bool
    public var graceSeconds: Int?
    /// Transcript epoch: moves on `/reset`, `/new`, `/goodbye` and every
    /// compaction.
    public var epoch: Int64
    public var messageCount: Int
    public var createdAt: String?
    public var updatedAt: String?
    public var lastActivityAt: String?
    /// Archived threads only.
    public var archivedAt: String?
    public var expiresAt: String?
    /// `scheduled`, `kept`, `forever` or `waiting_for_summary`.
    public var retentionState: String?
    /// Archived search answers only: where the query matched.
    public var snippet: String?
    public var messageID: String?
    /// Memo before deletion (owner decision 8), archived threads only: the
    /// memo kept for the thread, its state, why it waits, and when the
    /// messages go once it exists.
    public var memoID: String?
    public var memoState: String?
    public var memoReason: String?
    public var deleteAfter: String?

    enum CodingKeys: String, CodingKey {
        case id, main, title, position, busy, keep, epoch, snippet
        case memoID = "memo_id"
        case memoState = "memo_state"
        case memoReason = "memo_reason"
        case deleteAfter = "delete_after"
        case titleAuto = "title_auto"
        case sessionKey = "session_key"
        case stopOnDisconnect = "stop_on_disconnect"
        case graceSeconds = "grace_seconds"
        case messageCount = "message_count"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case lastActivityAt = "last_activity_at"
        case archivedAt = "archived_at"
        case expiresAt = "expires_at"
        case retentionState = "retention_state"
        case messageID = "message_id"
    }

    public init(
        id: String, main: Bool = false, title: String, titleAuto: Bool = false, sessionKey: String = "",
        position: Int = 0, busy: Bool = false, keep: Bool = false, stopOnDisconnect: Bool = false,
        graceSeconds: Int? = nil, epoch: Int64 = 0, messageCount: Int = 0, createdAt: String? = nil,
        updatedAt: String? = nil, lastActivityAt: String? = nil, archivedAt: String? = nil,
        expiresAt: String? = nil, retentionState: String? = nil, snippet: String? = nil, messageID: String? = nil
    ) {
        self.id = id
        self.main = main
        self.title = title
        self.titleAuto = titleAuto
        self.sessionKey = sessionKey
        self.position = position
        self.busy = busy
        self.keep = keep
        self.stopOnDisconnect = stopOnDisconnect
        self.graceSeconds = graceSeconds
        self.epoch = epoch
        self.messageCount = messageCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastActivityAt = lastActivityAt
        self.archivedAt = archivedAt
        self.expiresAt = expiresAt
        self.retentionState = retentionState
        self.snippet = snippet
        self.messageID = messageID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        guard !id.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "a thread without an id")
        }
        self.id = id
        main = (try? c.decodeIfPresent(Bool.self, forKey: .main)) ?? false
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        titleAuto = (try? c.decodeIfPresent(Bool.self, forKey: .titleAuto)) ?? false
        sessionKey = (try? c.decodeIfPresent(String.self, forKey: .sessionKey)) ?? ""
        position = (try? c.decodeIfPresent(Int.self, forKey: .position)) ?? 0
        busy = (try? c.decodeIfPresent(Bool.self, forKey: .busy)) ?? false
        keep = (try? c.decodeIfPresent(Bool.self, forKey: .keep)) ?? false
        stopOnDisconnect = (try? c.decodeIfPresent(Bool.self, forKey: .stopOnDisconnect)) ?? false
        graceSeconds = try? c.decodeIfPresent(Int.self, forKey: .graceSeconds)
        epoch = (try? c.decodeIfPresent(Int64.self, forKey: .epoch)) ?? 0
        messageCount = (try? c.decodeIfPresent(Int.self, forKey: .messageCount)) ?? 0
        createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        lastActivityAt = try? c.decodeIfPresent(String.self, forKey: .lastActivityAt)
        archivedAt = try? c.decodeIfPresent(String.self, forKey: .archivedAt)
        expiresAt = try? c.decodeIfPresent(String.self, forKey: .expiresAt)
        retentionState = try? c.decodeIfPresent(String.self, forKey: .retentionState)
        snippet = try? c.decodeIfPresent(String.self, forKey: .snippet)
        messageID = try? c.decodeIfPresent(String.self, forKey: .messageID)
        memoID = try? c.decodeIfPresent(String.self, forKey: .memoID)
        memoState = try? c.decodeIfPresent(String.self, forKey: .memoState)
        memoReason = try? c.decodeIfPresent(String.self, forKey: .memoReason)
        deleteAfter = try? c.decodeIfPresent(String.self, forKey: .deleteAfter)
    }
}

/// Decodes one element of a list and keeps going when it cannot.
struct Lossy<Element: Decodable>: Decodable {
    let value: Element?

    init(from decoder: Decoder) throws {
        value = try? Element(from: decoder)
    }
}

extension KeyedDecodingContainer {
    /// A list whose unreadable entries are left out; nil when the key is
    /// missing or is not a list.
    func lossyList<Element: Decodable>(_ type: Element.Type, forKey key: Key) -> [Element]? {
        guard let raw = try? decodeIfPresent([Lossy<Element>].self, forKey: key) else { return nil }
        return raw.compactMap(\.value)
    }
}

// MARK: Gateway -> client

/// `thread_op`: a change to the open list, or all of it (`snapshot`).
public struct ThreadOpIn: Decodable, Equatable, Sendable {
    public var op: String
    /// The list revision after the op. `thread.busy` carries none.
    public var rev: Int64?
    public var maxOpen: Int?
    public var threads: [GatewayThread]?
    public var thread: GatewayThread?
    public var id: String?
    /// `thread.remove`: `archived` or `deleted`.
    public var reason: String?
    public var order: [String]?
    /// `thread.busy` only.
    public var busy: Bool?
    public var messageCount: Int?
    public var lastActivityAt: String?
    /// The `thread_update` that caused the op, and the client name of the
    /// connection that sent it (addendum A4).
    public var requestID: String?
    public var by: String?
    /// `unavailable`: the snapshot could not be built; ask again after
    /// this long (addendum A3).
    public var retryAfterMs: Int?

    enum CodingKeys: String, CodingKey {
        case op, rev, threads, thread, id, reason, order, busy, by
        case maxOpen = "max_open"
        case messageCount = "message_count"
        case lastActivityAt = "last_activity_at"
        case requestID = "request_id"
        case retryAfterMs = "retry_after_ms"
    }

    public init(
        op: String, rev: Int64? = nil, maxOpen: Int? = nil, threads: [GatewayThread]? = nil,
        thread: GatewayThread? = nil, id: String? = nil, reason: String? = nil, order: [String]? = nil,
        busy: Bool? = nil, messageCount: Int? = nil, lastActivityAt: String? = nil
    ) {
        self.op = op
        self.rev = rev
        self.maxOpen = maxOpen
        self.threads = threads
        self.thread = thread
        self.id = id
        self.reason = reason
        self.order = order
        self.busy = busy
        self.messageCount = messageCount
        self.lastActivityAt = lastActivityAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        op = try c.decode(String.self, forKey: .op)
        rev = try? c.decodeIfPresent(Int64.self, forKey: .rev)
        maxOpen = try? c.decodeIfPresent(Int.self, forKey: .maxOpen)
        threads = c.lossyList(GatewayThread.self, forKey: .threads)
        thread = try? c.decodeIfPresent(GatewayThread.self, forKey: .thread)
        id = try? c.decodeIfPresent(String.self, forKey: .id)
        reason = try? c.decodeIfPresent(String.self, forKey: .reason)
        order = try? c.decodeIfPresent([String].self, forKey: .order)
        busy = try? c.decodeIfPresent(Bool.self, forKey: .busy)
        messageCount = try? c.decodeIfPresent(Int.self, forKey: .messageCount)
        lastActivityAt = try? c.decodeIfPresent(String.self, forKey: .lastActivityAt)
        requestID = try? c.decodeIfPresent(String.self, forKey: .requestID)
        by = try? c.decodeIfPresent(String.self, forKey: .by)
        retryAfterMs = try? c.decodeIfPresent(Int.self, forKey: .retryAfterMs)
    }
}

/// `thread_ack`: a `thread_update` was applied, or changed nothing. It
/// comes after the ops the update caused.
public struct ThreadAckIn: Decodable, Equatable, Sendable {
    public struct Adopted: Decodable, Equatable, Sendable {
        public var localID: String
        public var id: String
        /// The existing thread the entry was mapped to, when no op was
        /// sent for it (addendum A5).
        public var mappedTo: String?
        /// The resulting thread (addendum A5).
        public var thread: GatewayThread?

        enum CodingKeys: String, CodingKey {
            case id, thread
            case localID = "local_id"
            case mappedTo = "mapped_to"
        }

        public init(localID: String, id: String, mappedTo: String? = nil, thread: GatewayThread? = nil) {
            self.localID = localID
            self.id = id
            self.mappedTo = mappedTo
            self.thread = thread
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            localID = try c.decode(String.self, forKey: .localID)
            id = try c.decode(String.self, forKey: .id)
            mappedTo = try? c.decodeIfPresent(String.self, forKey: .mappedTo)
            thread = try? c.decodeIfPresent(GatewayThread.self, forKey: .thread)
        }
    }

    public struct Refused: Decodable, Equatable, Sendable {
        public var localID: String
        /// `forbidden`, `archived`, `thread_limit` or `invalid_request`.
        public var code: String
        public var message: String?
        /// What the gateway knows about the entry (addendum A5), such as
        /// `is_main_home`, and the thread its session is registered as.
        public var reason: String?
        public var registeredAs: String?

        enum CodingKeys: String, CodingKey {
            case code, message, reason
            case localID = "local_id"
            case registeredAs = "registered_as"
        }

        public init(localID: String, code: String, message: String? = nil, reason: String? = nil, registeredAs: String? = nil) {
            self.localID = localID
            self.code = code
            self.message = message
            self.reason = reason
            self.registeredAs = registeredAs
        }
    }

    public var requestID: String
    public var action: String
    public var rev: Int64
    public var changed: Bool
    public var id: String?
    public var adopted: [Adopted]
    public var refused: [Refused]
    /// The resulting threads (addendum A5): each adopted entry's `thread`
    /// and an unarchive's `thread`.
    public var threads: [GatewayThread]

    enum CodingKeys: String, CodingKey {
        case action, rev, changed, id, adopted, refused, threads, thread
        case requestID = "request_id"
    }

    public init(
        requestID: String, action: String, rev: Int64 = 0, changed: Bool = false, id: String? = nil,
        adopted: [Adopted] = [], refused: [Refused] = [], threads: [GatewayThread] = []
    ) {
        self.requestID = requestID
        self.action = action
        self.rev = rev
        self.changed = changed
        self.id = id
        self.adopted = adopted
        self.refused = refused
        self.threads = threads
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = try c.decode(String.self, forKey: .requestID)
        action = (try? c.decodeIfPresent(String.self, forKey: .action)) ?? ""
        rev = (try? c.decodeIfPresent(Int64.self, forKey: .rev)) ?? 0
        changed = (try? c.decodeIfPresent(Bool.self, forKey: .changed)) ?? false
        id = try? c.decodeIfPresent(String.self, forKey: .id)
        adopted = c.lossyList(Adopted.self, forKey: .adopted) ?? []
        refused = c.lossyList(Refused.self, forKey: .refused) ?? []
        // The contract puts each adopted thread in its entry, and an
        // unarchived one in `thread`; a top-level `threads` list is taken
        // too.
        var resulting = adopted.compactMap(\.thread)
        if let one = try? c.decodeIfPresent(GatewayThread.self, forKey: .thread) { resulting.append(one) }
        for extra in c.lossyList(GatewayThread.self, forKey: .threads) ?? [] where !resulting.contains(where: { $0.id == extra.id }) {
            resulting.append(extra)
        }
        threads = resulting
    }
}

/// `thread_archived`: a page of archived threads, newest first, or the
/// answer to a search (`query` set, no `next`).
public struct ThreadArchivedIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var query: String?
    public var threads: [GatewayThread]
    /// Opaque cursor for the next page; nil on the last one.
    public var next: String?

    enum CodingKeys: String, CodingKey {
        case query, threads, next
        case requestID = "request_id"
    }

    public init(requestID: String, query: String? = nil, threads: [GatewayThread], next: String? = nil) {
        self.requestID = requestID
        self.query = query
        self.threads = threads
        self.next = next
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        query = try? c.decodeIfPresent(String.self, forKey: .query)
        threads = c.lossyList(GatewayThread.self, forKey: .threads) ?? []
        let cursor = try? c.decodeIfPresent(String.self, forKey: .next)
        next = (cursor ?? "").isEmpty ? nil : cursor
    }
}

/// `thread_settings`: the person's archive retention. With a request id it
/// answers this device; without one it is a change made on another device.
public struct ThreadSettingsIn: Decodable, Equatable, Sendable {
    public var requestID: String?
    /// Days an archived thread is kept; 0 is forever.
    public var retentionDays: Int
    /// False: the gateway's default applies.
    public var chosen: Bool
    public var defaultDays: Int
    /// Members only, when the household bounds them.
    public var maxDays: Int?
    public var retentionChoices: [Int]
    /// `waiting_for_summary` while due threads are not deleted.
    public var pruning: String
    public var maxOpen: Int
    public var maxKept: Int

    enum CodingKeys: String, CodingKey {
        case chosen, pruning
        case requestID = "request_id"
        case retentionDays = "retention_days"
        case defaultDays = "default_days"
        case maxDays = "max_days"
        case retentionChoices = "retention_choices"
        case maxOpen = "max_open"
        case maxKept = "max_kept"
    }

    public init(
        requestID: String? = nil, retentionDays: Int, chosen: Bool = false, defaultDays: Int = 90,
        maxDays: Int? = nil, retentionChoices: [Int] = ThreadRetention.choices, pruning: String = "",
        maxOpen: Int = ThreadBoard.defaultMaxOpen, maxKept: Int = 200
    ) {
        self.requestID = requestID
        self.retentionDays = retentionDays
        self.chosen = chosen
        self.defaultDays = defaultDays
        self.maxDays = maxDays
        self.retentionChoices = retentionChoices
        self.pruning = pruning
        self.maxOpen = maxOpen
        self.maxKept = maxKept
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let request = try? c.decodeIfPresent(String.self, forKey: .requestID)
        requestID = (request ?? "").isEmpty ? nil : request
        retentionDays = try c.decode(Int.self, forKey: .retentionDays)
        chosen = (try? c.decodeIfPresent(Bool.self, forKey: .chosen)) ?? false
        defaultDays = (try? c.decodeIfPresent(Int.self, forKey: .defaultDays)) ?? 90
        let bound = try? c.decodeIfPresent(Int.self, forKey: .maxDays)
        maxDays = (bound ?? 0) > 0 ? bound : nil
        let offered = (try? c.decodeIfPresent([Int].self, forKey: .retentionChoices)) ?? []
        retentionChoices = offered.isEmpty ? ThreadRetention.choices : offered
        pruning = (try? c.decodeIfPresent(String.self, forKey: .pruning)) ?? ""
        maxOpen = (try? c.decodeIfPresent(Int.self, forKey: .maxOpen)) ?? ThreadBoard.defaultMaxOpen
        maxKept = (try? c.decodeIfPresent(Int.self, forKey: .maxKept)) ?? 200
    }
}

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
