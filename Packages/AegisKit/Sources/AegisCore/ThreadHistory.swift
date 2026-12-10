import Foundation

// Paged history of a synced thread (`thread_history`, `thread_message_get`;
// Conduit's docs/rich-client.md "Threads", "Paged history"). The newest page
// first, older pages on request, and what was written since (`after`) on
// reconnect and when the list says the thread moved on. A page with `reset`
// (or a new epoch) replaces what is shown.

/// One stored message as history sends it (user and assistant rows only).
public struct HistoryMessage: Decodable, Equatable, Sendable {
    public var id: String
    public var role: String
    public var content: String
    public var timestamp: String?
    /// `summary`: a compaction summary standing for older messages.
    public var kind: String?
    /// Images the user sent, by media id (only ids this reader may fetch).
    public var media: [String]
    /// The content was cut; `length` is the whole content in UTF-8 bytes.
    public var truncated: Bool
    public var length: Int?
    /// `thread_message_get`: the byte offset this content starts at.
    public var offset: Int?

    enum CodingKeys: String, CodingKey {
        case id, role, content, timestamp, kind, media, truncated, length, offset
    }

    private struct Media: Decodable { let id: String }

    public init(
        id: String, role: String, content: String, timestamp: String? = nil, kind: String? = nil,
        media: [String] = [], truncated: Bool = false, length: Int? = nil, offset: Int? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.kind = kind
        self.media = media
        self.truncated = truncated
        self.length = length
        self.offset = offset
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? ""
        content = (try? c.decodeIfPresent(String.self, forKey: .content)) ?? ""
        timestamp = try? c.decodeIfPresent(String.self, forKey: .timestamp)
        kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        media = (c.lossyList(Media.self, forKey: .media) ?? []).map(\.id).filter { !$0.isEmpty }
        truncated = (try? c.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        length = try? c.decodeIfPresent(Int.self, forKey: .length)
        offset = try? c.decodeIfPresent(Int.self, forKey: .offset)
    }

    public var isSummary: Bool { kind == "summary" }
}

/// `thread_history`: a page of a thread's transcript.
public struct ThreadHistoryIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var threadID: String
    public var sessionKey: String
    public var epoch: Int64
    /// The cursor was stale: this is the newest page; replace, not merge.
    public var reset: Bool
    /// More beyond this page in the direction read.
    public var hasMore: Bool
    public var archived: Bool
    /// The id to send as `after` next ("" for an empty thread).
    public var afterCursor: String
    /// Display order, oldest first.
    public var messages: [HistoryMessage]

    enum CodingKeys: String, CodingKey {
        case epoch, reset, archived, messages
        case requestID = "request_id"
        case threadID = "thread_id"
        case sessionKey = "session_key"
        case hasMore = "has_more"
        case afterCursor = "after_cursor"
    }

    public init(
        requestID: String, threadID: String, sessionKey: String = "", epoch: Int64 = 0, reset: Bool = false,
        hasMore: Bool = false, archived: Bool = false, afterCursor: String = "", messages: [HistoryMessage]
    ) {
        self.requestID = requestID
        self.threadID = threadID
        self.sessionKey = sessionKey
        self.epoch = epoch
        self.reset = reset
        self.hasMore = hasMore
        self.archived = archived
        self.afterCursor = afterCursor
        self.messages = messages
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        threadID = (try? c.decodeIfPresent(String.self, forKey: .threadID)) ?? ""
        sessionKey = (try? c.decodeIfPresent(String.self, forKey: .sessionKey)) ?? ""
        epoch = (try? c.decodeIfPresent(Int64.self, forKey: .epoch)) ?? 0
        reset = (try? c.decodeIfPresent(Bool.self, forKey: .reset)) ?? false
        hasMore = (try? c.decodeIfPresent(Bool.self, forKey: .hasMore)) ?? false
        archived = (try? c.decodeIfPresent(Bool.self, forKey: .archived)) ?? false
        afterCursor = (try? c.decodeIfPresent(String.self, forKey: .afterCursor)) ?? ""
        messages = c.lossyList(HistoryMessage.self, forKey: .messages) ?? []
    }
}

public struct ThreadHistoryOut: Encodable, Equatable, Sendable {
    public let type = "thread_history"
    public var requestID: String
    public var threadID: String
    public var before: String?
    public var after: String?
    public var epoch: Int64?
    public var limit: Int?
    public var maxBytes: Int?

    enum CodingKeys: String, CodingKey {
        case type, before, after, epoch, limit
        case requestID = "request_id"
        case threadID = "thread_id"
        case maxBytes = "max_bytes"
    }

    public init(
        requestID: String, threadID: String, before: String? = nil, after: String? = nil, epoch: Int64? = nil,
        limit: Int? = nil, maxBytes: Int? = nil
    ) {
        self.requestID = requestID
        self.threadID = threadID
        self.before = before
        self.after = after
        self.epoch = epoch
        self.limit = limit
        self.maxBytes = maxBytes
    }
}

/// `thread_message_get`: one message, or the part of it from `offset`.
public struct ThreadMessageGetOut: Encodable, Equatable, Sendable {
    public let type = "thread_message_get"
    public var requestID: String
    public var threadID: String
    public var messageID: String
    public var offset: Int?
    public var maxBytes: Int?

    enum CodingKeys: String, CodingKey {
        case type, offset
        case requestID = "request_id"
        case threadID = "thread_id"
        case messageID = "message_id"
        case maxBytes = "max_bytes"
    }

    public init(requestID: String, threadID: String, messageID: String, offset: Int? = nil, maxBytes: Int? = nil) {
        self.requestID = requestID
        self.threadID = threadID
        self.messageID = messageID
        self.offset = offset
        self.maxBytes = maxBytes
    }
}

public struct ThreadMessageGetIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var threadID: String
    public var messageID: String
    public var message: HistoryMessage?

    enum CodingKeys: String, CodingKey {
        case message
        case requestID = "request_id"
        case threadID = "thread_id"
        case messageID = "message_id"
    }

    public init(requestID: String, threadID: String, messageID: String, message: HistoryMessage?) {
        self.requestID = requestID
        self.threadID = threadID
        self.messageID = messageID
        self.message = message
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        threadID = (try? c.decodeIfPresent(String.self, forKey: .threadID)) ?? ""
        messageID = (try? c.decodeIfPresent(String.self, forKey: .messageID)) ?? ""
        message = try? c.decodeIfPresent(HistoryMessage.self, forKey: .message)
    }
}

/// Where a thread's paged history stands on this device: its epoch, the
/// cursors, whether older messages exist, and the requests in flight (one
/// per direction).
public struct HistoryPager: Equatable, Sendable {
    public enum Direction: Equatable, Sendable {
        case newest, older, newer
    }

    /// What to do with an answer.
    public enum Received: Equatable, Sendable {
        /// The newest page (or a reset): it replaces what is shown.
        case replace([HistoryMessage])
        /// An older page: before what is shown.
        case prepend([HistoryMessage])
        /// What was written since: after what is shown. `again`: ask for
        /// more (the page was cut, or more was asked meanwhile).
        case append([HistoryMessage], again: Bool)
        /// An older page of an epoch that has gone: ask for the newest.
        case stale
    }

    public static let pageLimit = 50

    public private(set) var epoch: Int64?
    /// The `after` cursor of the last answer; nil until a page arrived.
    public private(set) var afterCursor: String?
    /// The oldest message shown (the `before` anchor).
    public private(set) var oldestID: String?
    public private(set) var hasOlder = false
    public private(set) var pending: [String: Direction] = [:]
    private var newerWanted = false

    public init() {}

    public var loaded: Bool { afterCursor != nil }

    public func isLoading(_ direction: Direction) -> Bool { pending.values.contains(direction) }

    public func owns(_ requestID: String) -> Bool { pending[requestID] != nil }

    /// Asks for the newest page (opening a thread with nothing or something
    /// stale shown, a new epoch). Answers to anything asked before it are
    /// dropped.
    public mutating func newest(requestID: String, threadID: String) -> ThreadHistoryOut? {
        guard !isLoading(.newest) else { return nil }
        pending = [requestID: .newest]
        newerWanted = false
        return ThreadHistoryOut(requestID: requestID, threadID: threadID, limit: Self.pageLimit)
    }

    /// Asks for the page before the oldest message shown.
    public mutating func older(requestID: String, threadID: String) -> ThreadHistoryOut? {
        guard loaded, hasOlder, let anchor = oldestID, !isLoading(.older), !isLoading(.newest) else { return nil }
        pending[requestID] = .older
        return ThreadHistoryOut(requestID: requestID, threadID: threadID, before: anchor, epoch: epoch, limit: Self.pageLimit)
    }

    /// Asks for what was written since the last answer (reconnect, another
    /// device wrote). Before any page, or for an empty thread, that is the
    /// newest page. With one in flight it is asked again when it answers.
    public mutating func newer(requestID: String, threadID: String) -> ThreadHistoryOut? {
        guard let cursor = afterCursor, !cursor.isEmpty else { return newest(requestID: requestID, threadID: threadID) }
        guard !isLoading(.newest) else { return nil }
        if isLoading(.newer) {
            newerWanted = true
            return nil
        }
        pending[requestID] = .newer
        return ThreadHistoryOut(requestID: requestID, threadID: threadID, after: cursor, epoch: epoch)
    }

    /// A page arrived. Nil when it was not asked for here, or is outdated.
    public mutating func receive(_ page: ThreadHistoryIn) -> Received? {
        guard let direction = pending.removeValue(forKey: page.requestID) else { return nil }
        if page.reset || direction == .newest {
            pending = [:]
            newerWanted = false
            epoch = page.epoch
            afterCursor = page.afterCursor
            hasOlder = page.hasMore
            oldestID = page.messages.first?.id
            return .replace(page.messages)
        }
        switch direction {
        case .older:
            guard page.epoch == epoch else { return .stale }
            hasOlder = page.hasMore
            if let first = page.messages.first?.id { oldestID = first }
            return .prepend(page.messages)
        case .newer:
            if !page.afterCursor.isEmpty { afterCursor = page.afterCursor }
            epoch = page.epoch
            let again = page.hasMore || newerWanted
            newerWanted = false
            if oldestID == nil { oldestID = page.messages.first?.id }
            return .append(page.messages, again: again)
        case .newest:
            return .replace(page.messages)
        }
    }

    /// The request failed or will never be answered.
    public mutating func failed(_ requestID: String) {
        pending.removeValue(forKey: requestID)
    }

    public mutating func connectionLost() {
        pending = [:]
        newerWanted = false
    }

    /// The list says the thread's epoch is now `epoch`: true when what is
    /// shown is of another one and the newest page must replace it.
    public func isStale(epoch current: Int64) -> Bool {
        guard loaded, let epoch else { return false }
        return epoch != current
    }

    /// The transcript was cut at its front to stay bounded: older messages
    /// exist again, before `oldestID`.
    public mutating func trimmed(oldestID id: String?) {
        guard let id else { return }
        oldestID = id
        hasOlder = true
    }

    public mutating func reset() { self = HistoryPager() }
}

/// Reading one long message whole, part by part (`thread_message_get`).
public enum RangedRead {
    /// The most of one message kept in memory.
    public static let maxBytes = 8 << 20

    /// Where the next part starts, or nil when this part was the last (or
    /// the whole would pass `maxBytes`).
    public static func nextOffset(after part: HistoryMessage, readSoFar: Int) -> Int? {
        guard part.truncated else { return nil }
        let next = (part.offset ?? 0) + part.content.utf8.count
        guard next > (part.offset ?? 0), readSoFar < maxBytes else { return nil }
        return next
    }
}
