import Foundation

// Memos before deletion (owner decision 8; Conduit's docs/rich-client.md
// "Memos"). Everything about memos and the deletion mode lives in this file:
// the gateway side is still settling, so every field is optional, and a
// gateway that sends none of them shows nothing of them here.

/// What an archived entry says about its memo and its deletion.
public struct ThreadMemoStatus: Decodable, Equatable, Sendable {
    public var memoID: String?
    /// `waiting`, `in_progress` or `ready`.
    public var memoState: String?
    /// Why it is not ready (or the deletion state: `deletion_off`, ...).
    public var memoReason: String?
    /// `none`, `partial` or `full`.
    public var memoCoverage: String?
    /// The earliest time retention may delete the thread.
    public var deleteAfter: String?
    /// The deletion mode when it is not `on` (`off`, `verbatim`).
    public var deletion: String?

    enum CodingKeys: String, CodingKey {
        case deletion
        case memoID = "memo_id"
        case memoState = "memo_state"
        case memoReason = "memo_reason"
        case memoCoverage = "memo_coverage"
        case deleteAfter = "delete_after"
    }

    public init(
        memoID: String? = nil, memoState: String? = nil, memoReason: String? = nil, memoCoverage: String? = nil,
        deleteAfter: String? = nil, deletion: String? = nil
    ) {
        self.memoID = memoID
        self.memoState = memoState
        self.memoReason = memoReason
        self.memoCoverage = memoCoverage
        self.deleteAfter = deleteAfter
        self.deletion = deletion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            let value = (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil
            return (value ?? "").isEmpty ? nil : value
        }
        memoID = text(.memoID)
        memoState = text(.memoState)
        memoReason = text(.memoReason)
        memoCoverage = text(.memoCoverage)
        deleteAfter = text(.deleteAfter)
        deletion = text(.deletion)
    }

    /// Nil when the entry says nothing about memos or deletion.
    static func read(from decoder: Decoder) -> ThreadMemoStatus? {
        guard let status = try? ThreadMemoStatus(from: decoder), status != ThreadMemoStatus() else { return nil }
        return status
    }
}

/// The deletion mode and its clock, as `thread_settings` reports them.
/// Display only: the mode is set in the gateway's configuration.
public struct ThreadDeletionStatus: Decodable, Equatable, Sendable {
    /// `off`, `verbatim` or `on`.
    public var deletion: String?
    public var deletionEnabledAt: String?
    public var summariesEnabledAt: String?
    /// Days a summary memo is ready before its thread may be deleted.
    public var summaryReviewDays: Int?
    /// Set while the retention clock is suspended (`clock_jump`).
    public var clockAnomaly: String?

    enum CodingKeys: String, CodingKey {
        case deletion
        case deletionEnabledAt = "deletion_enabled_at"
        case summariesEnabledAt = "summaries_enabled_at"
        case summaryReviewDays = "summary_review_days"
        case clockAnomaly = "clock_anomaly"
    }

    public init(
        deletion: String? = nil, deletionEnabledAt: String? = nil, summariesEnabledAt: String? = nil,
        summaryReviewDays: Int? = nil, clockAnomaly: String? = nil
    ) {
        self.deletion = deletion
        self.deletionEnabledAt = deletionEnabledAt
        self.summariesEnabledAt = summariesEnabledAt
        self.summaryReviewDays = summaryReviewDays
        self.clockAnomaly = clockAnomaly
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            let value = (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil
            return (value ?? "").isEmpty ? nil : value
        }
        deletion = text(.deletion)
        deletionEnabledAt = text(.deletionEnabledAt)
        summariesEnabledAt = text(.summariesEnabledAt)
        summaryReviewDays = (try? c.decodeIfPresent(Int.self, forKey: .summaryReviewDays)) ?? nil
        clockAnomaly = text(.clockAnomaly)
    }

    /// Nil from a gateway without memos (no `deletion` reported).
    static func read(from decoder: Decoder) -> ThreadDeletionStatus? {
        guard let status = try? ThreadDeletionStatus(from: decoder), status.deletion != nil else { return nil }
        return status
    }
}

/// A memo, listed or read (`thread_memos`, `thread_memo_get`).
public struct ThreadMemoInfo: Decodable, Equatable, Sendable, Identifiable {
    public var id: String
    public var threadID: String?
    public var title: String
    /// `waiting`, `in_progress`, `ready` or `deleted`.
    public var state: String?
    public var reason: String?
    /// `verbatim` or `summary` (written by a model).
    public var kind: String?
    public var coverage: String?
    public var charsRead: Int?
    public var totalChars: Int?
    /// The whole text (`thread_memo_get` only).
    public var summary: String?
    public var snippet: String?
    public var mediaIDs: [String]
    public var messageCount: Int?
    public var model: String?
    public var archivedAt: String?
    public var deletedAt: String?
    public var nextAttemptAt: String?
    public var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, title, state, reason, kind, coverage, summary, snippet, model
        case threadID = "thread_id"
        case charsRead = "chars_read"
        case totalChars = "total_chars"
        case mediaIDs = "media_ids"
        case messageCount = "message_count"
        case archivedAt = "archived_at"
        case deletedAt = "deleted_at"
        case nextAttemptAt = "next_attempt_at"
        case updatedAt = "updated_at"
    }

    public init(id: String, title: String, state: String? = nil, kind: String? = nil, summary: String? = nil,
                snippet: String? = nil, deletedAt: String? = nil) {
        self.id = id
        self.title = title
        self.state = state
        self.kind = kind
        self.summary = summary
        self.snippet = snippet
        self.deletedAt = deletedAt
        mediaIDs = []
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        func text(_ key: CodingKeys) -> String? { (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil }
        threadID = text(.threadID)
        title = text(.title) ?? ""
        state = text(.state)
        reason = text(.reason)
        kind = text(.kind)
        coverage = text(.coverage)
        charsRead = (try? c.decodeIfPresent(Int.self, forKey: .charsRead)) ?? nil
        totalChars = (try? c.decodeIfPresent(Int.self, forKey: .totalChars)) ?? nil
        summary = text(.summary)
        snippet = text(.snippet)
        mediaIDs = ((try? c.decodeIfPresent([String].self, forKey: .mediaIDs)) ?? nil) ?? []
        messageCount = (try? c.decodeIfPresent(Int.self, forKey: .messageCount)) ?? nil
        model = text(.model)
        archivedAt = text(.archivedAt)
        deletedAt = text(.deletedAt)
        nextAttemptAt = text(.nextAttemptAt)
        updatedAt = text(.updatedAt)
    }
}

public struct ThreadMemosIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var query: String?
    public var memos: [ThreadMemoInfo]
    public var next: String?

    enum CodingKeys: String, CodingKey {
        case query, memos, next
        case requestID = "request_id"
    }

    public init(requestID: String, query: String? = nil, memos: [ThreadMemoInfo], next: String? = nil) {
        self.requestID = requestID
        self.query = query
        self.memos = memos
        self.next = next
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        query = try? c.decodeIfPresent(String.self, forKey: .query)
        memos = c.lossyList(ThreadMemoInfo.self, forKey: .memos) ?? []
        let cursor = (try? c.decodeIfPresent(String.self, forKey: .next)) ?? nil
        next = (cursor ?? "").isEmpty ? nil : cursor
    }
}

public struct ThreadMemoGetIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var memoID: String
    public var memo: ThreadMemoInfo?

    enum CodingKeys: String, CodingKey {
        case memo
        case requestID = "request_id"
        case memoID = "memo_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        memoID = (try? c.decodeIfPresent(String.self, forKey: .memoID)) ?? ""
        memo = try? c.decodeIfPresent(ThreadMemoInfo.self, forKey: .memo)
    }
}

public struct ThreadMemosOut: Encodable, Equatable, Sendable {
    public let type = "thread_memos"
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

public struct ThreadMemoGetOut: Encodable, Equatable, Sendable {
    public let type = "thread_memo_get"
    public var requestID: String
    public var memoID: String

    enum CodingKeys: String, CodingKey {
        case type
        case requestID = "request_id"
        case memoID = "memo_id"
    }

    public init(requestID: String, memoID: String) {
        self.requestID = requestID
        self.memoID = memoID
    }
}

/// The memo list the recall view shows: pages newest change first, or a
/// search. Only the answer to the last request is taken.
public struct MemoList: Equatable, Sendable {
    public static let pageSize = 20
    /// The most memos listed in memory; past it no more are offered.
    public static let maxEntries = 500
    public private(set) var entries: [ThreadMemoInfo] = []
    public private(set) var next: String?
    public private(set) var query = ""
    public private(set) var loading: String?
    public private(set) var loaded = false
    public private(set) var error: String?
    /// A memo read whole.
    public private(set) var open: ThreadMemoInfo?
    public private(set) var opening: String?
    private var appending = false

    public init() {}

    public var canLoadMore: Bool { next != nil && loading == nil && query.isEmpty }

    public func owns(_ requestID: String?) -> Bool {
        guard let requestID else { return false }
        return requestID == loading || requestID == opening
    }

    public mutating func start(query raw: String, requestID: String) -> ThreadMemosOut {
        let trimmed = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(ArchivedThreadList.maxQuery))
        if trimmed != query { loaded = false }
        query = trimmed
        loading = requestID
        appending = false
        error = nil
        return ThreadMemosOut(requestID: requestID, limit: Self.pageSize, query: trimmed.isEmpty ? nil : trimmed)
    }

    public mutating func more(requestID: String) -> ThreadMemosOut? {
        guard canLoadMore, let cursor = next else { return nil }
        loading = requestID
        appending = true
        return ThreadMemosOut(requestID: requestID, cursor: cursor, limit: Self.pageSize)
    }

    @discardableResult
    public mutating func receive(_ answer: ThreadMemosIn) -> Bool {
        guard answer.requestID == loading else { return false }
        loading = nil
        loaded = true
        if appending {
            let held = Set(entries.map(\.id))
            entries += answer.memos.filter { !held.contains($0.id) }
        } else {
            entries = answer.memos
        }
        let full = entries.count >= Self.maxEntries
        if full { entries = Array(entries.prefix(Self.maxEntries)) }
        next = query.isEmpty && !full ? answer.next : nil
        appending = false
        return true
    }

    public mutating func read(_ memoID: String, requestID: String) -> ThreadMemoGetOut {
        opening = requestID
        open = entries.first { $0.id == memoID }
        return ThreadMemoGetOut(requestID: requestID, memoID: memoID)
    }

    @discardableResult
    public mutating func receive(_ answer: ThreadMemoGetIn) -> Bool {
        guard answer.requestID == opening else { return false }
        opening = nil
        if let memo = answer.memo { open = memo }
        return true
    }

    public mutating func close() {
        open = nil
        opening = nil
    }

    @discardableResult
    public mutating func failed(requestID: String, message: String) -> Bool {
        if requestID == opening {
            opening = nil
            error = message
            return true
        }
        guard requestID == loading else { return false }
        loading = nil
        appending = false
        error = message
        return true
    }

    public mutating func connectionLost() {
        loading = nil
        opening = nil
        appending = false
    }

    public mutating func reset() { self = MemoList() }
}

/// Whether the gateway offers memos: it says so in `supports`, or its
/// thread settings report a deletion mode (only a gateway with memos does).
public enum MemoSupport {
    public static let capability = "threads.memos.v1"

    /// `gateway_info.supports` decides; only a gateway that does not say
    /// what it supports is judged by its settings.
    public static func available(supports: [String]?, settings: ThreadSettingsIn?) -> Bool {
        if let supports { return supports.contains(capability) }
        return settings?.deletionStatus != nil
    }
}

/// How memos and deletion are described.
public enum MemoText {
    /// One line about an archived thread's memo; empty when there is none.
    public static func archivedLine(_ status: ThreadMemoStatus?) -> String {
        guard let status else { return "" }
        var parts: [String] = []
        switch status.memoState {
        case "ready": parts.append("Memo ready")
        case "in_progress":
            parts.append("Summarising" + (status.memoCoverage == "partial" ? " (part read)" : ""))
        case "waiting": parts.append("Memo waiting" + reasonWords(status.memoReason).map { ": \($0)" }.orEmpty)
        default: break
        }
        // With deletion off the retention label says so; no date here.
        if status.deletion != "off", let at = ThreadDates.parse(status.deleteAfter) {
            parts.append("may be deleted after " + ArchivedThreadText.day(at))
        }
        if status.deletion == "verbatim" { parts.append("only short threads are deleted") }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// A memo's state, as its row says it.
    public static func stateLine(_ memo: ThreadMemoInfo) -> String {
        switch memo.state {
        case "deleted":
            if let at = ThreadDates.parse(memo.deletedAt) { return "Thread deleted " + ArchivedThreadText.day(at) }
            return "Thread deleted"
        case "ready": return "Ready"
        case "in_progress":
            if let read = memo.charsRead, let total = memo.totalChars, total > 0 {
                return "Summarising, \(min(100, read * 100 / total))% read"
            }
            return "Summarising"
        case "waiting": return "Waiting" + reasonWords(memo.reason).map { ": \($0)" }.orEmpty
        default: return ""
        }
    }

    /// Said above a memo's text: what it is and how far to trust it.
    public static func kindLine(_ memo: ThreadMemoInfo) -> String {
        switch memo.kind {
        case "summary":
            return "A summary written by a model" + (memo.model.map { " (\($0))" } ?? "") + ". It may be incomplete or wrong."
        case "verbatim": return "The conversation's own messages, word for word."
        default: return ""
        }
    }

    public static func reasonWords(_ reason: String?) -> String? {
        switch reason {
        case nil, "": return nil
        case "budget": return "today's budget for summaries is used up"
        case "run_limit": return "next run"
        case "owner_memos_off": return "summaries are turned off"
        case "unpriced_model", "no_model", "unsupported_provider", "model_not_allowed": return "no model to write it"
        case "member_refused": return "not allowed for this person"
        case "too_large": return "too long to summarise"
        case "model_error": return "the model failed; tried again later"
        case "draining", "canceled": return "the gateway stopped; tried again later"
        case "deletion_off": return "deletion is off"
        case "verbatim_only": return "only short threads are deleted"
        case "enable_grace", "grace": return "waiting out the grace period"
        case "summary_review": return "the summary is kept for review first"
        case "clock_anomaly": return "the gateway's clock is in doubt"
        default: return reason
        }
    }

    /// The deletion mode, for Configuration (display only).
    public static func deletionSummary(_ status: ThreadDeletionStatus) -> String {
        var parts: [String] = []
        switch status.deletion {
        case "off": parts.append("Deletion is off on this gateway: nothing is ever deleted.")
        case "verbatim": parts.append("The gateway deletes only threads short enough to keep word for word in their memo.")
        case "on": parts.append("The gateway deletes a thread past its time once a memo of it is written.")
        default: break
        }
        if let at = ThreadDates.parse(status.deletionEnabledAt) {
            parts.append("Enabled " + ArchivedThreadText.day(at) + "; nothing is deleted in the 14 days after.")
        }
        if status.deletion == "on", let at = ThreadDates.parse(status.summariesEnabledAt) {
            parts.append("Summaries enabled " + ArchivedThreadText.day(at) + "; no summarised thread is deleted in the 14 days after.")
        }
        if let days = status.summaryReviewDays, days > 0, status.deletion == "on" {
            parts.append("A summary is kept \(days) day\(days == 1 ? "" : "s") before its thread may go.")
        }
        if status.clockAnomaly != nil {
            parts.append("Deletion is paused: the gateway\u{2019}s clock changed; run `conduit thread retention accept-clock` on the gateway.")
        }
        parts.append("Set by the owner in the gateway's configuration.")
        return parts.joined(separator: " ")
    }
}

extension Optional where Wrapped == String {
    var orEmpty: String { self ?? "" }
}
