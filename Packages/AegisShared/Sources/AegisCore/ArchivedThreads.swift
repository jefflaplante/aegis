import Foundation

/// The archived threads the recall view shows: a list read page by page,
/// newest first, or the result of a search. Only the answer to the request
/// sent last is taken; an older one (the user typed on) is dropped.
public struct ArchivedThreadList: Equatable, Sendable {
    public static let pageSize = 20
    /// The gateway matches at most this many characters of a query.
    public static let maxQuery = 200

    public private(set) var entries: [GatewayThread] = []
    /// The cursor for the next page; nil on the last page and for a search.
    public private(set) var next: String?
    /// The search shown; empty for the list of every archived thread.
    public private(set) var query = ""
    /// The request waiting for its answer.
    public private(set) var loading: String?
    /// An answer arrived for the current list or search.
    public private(set) var loaded = false
    /// Why the last request failed.
    public private(set) var error: String?
    private var appending = false

    public init() {}

    public var isSearch: Bool { !query.isEmpty }
    public var canLoadMore: Bool { next != nil && loading == nil && !isSearch }

    public func owns(_ requestID: String?) -> Bool {
        guard let requestID else { return false }
        return requestID == loading
    }

    public mutating func reset() { self = ArchivedThreadList() }

    /// Starts the list again from its first page, or a search. What is
    /// shown stays until the answer replaces it.
    public mutating func start(query raw: String, requestID: String) -> ThreadArchivedOut {
        let trimmed = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxQuery))
        if trimmed != query { loaded = false }
        query = trimmed
        loading = requestID
        appending = false
        error = nil
        return ThreadArchivedOut(
            requestID: requestID, limit: Self.pageSize, query: trimmed.isEmpty ? nil : trimmed)
    }

    /// The next page of the list, when there is one and nothing is loading.
    public mutating func more(requestID: String) -> ThreadArchivedOut? {
        guard canLoadMore, let cursor = next else { return nil }
        loading = requestID
        appending = true
        error = nil
        return ThreadArchivedOut(requestID: requestID, cursor: cursor, limit: Self.pageSize)
    }

    /// An answer arrived. True when it was the one awaited.
    @discardableResult
    public mutating func receive(_ answer: ThreadArchivedIn) -> Bool {
        guard answer.requestID == loading else { return false }
        loading = nil
        loaded = true
        if appending {
            let held = Set(entries.map(\.id))
            entries += answer.threads.filter { !held.contains($0.id) }
        } else {
            entries = answer.threads
        }
        next = isSearch ? nil : answer.next
        appending = false
        return true
    }

    /// The request failed (an error with its request id). True when it was
    /// the one awaited.
    @discardableResult
    public mutating func failed(requestID: String, message: String) -> Bool {
        guard requestID == loading else { return false }
        loading = nil
        appending = false
        error = message
        return true
    }

    /// The connection dropped: the request is never answered now.
    public mutating func connectionLost() {
        if loading != nil {
            loading = nil
            appending = false
        }
    }

    /// The thread left the archive (unarchived here or elsewhere).
    public mutating func remove(_ id: String) {
        entries.removeAll { $0.id == id }
    }

    /// Kept or no longer kept, until the list is read again.
    public mutating func setKeep(_ id: String, _ on: Bool) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].keep = on
        if on {
            entries[index].retentionState = "kept"
            entries[index].expiresAt = nil
        } else if entries[index].retentionState == "kept" {
            // Its expiry is the gateway's to say: unknown until read again.
            entries[index].retentionState = nil
        }
    }
}

/// The archive retention setting, as the gateway offers it.
public enum ThreadRetention {
    /// Days; 0 is forever.
    public static let choices = [7, 30, 90, 180, 365, 0]

    public static func label(_ days: Int) -> String {
        switch days {
        case 0: return "Forever"
        case 1: return "1 day"
        default: return "\(days) days"
        }
    }

    /// Whether a member bounded to `maxDays` may choose `days` (forever
    /// is above every bound).
    public static func allowed(_ days: Int, maxDays: Int?) -> Bool {
        guard let maxDays, maxDays > 0 else { return true }
        return days > 0 && days <= maxDays
    }

    /// The choices to offer, in the gateway's order.
    public static func offered(_ settings: ThreadSettingsIn) -> [Int] {
        settings.retentionChoices.filter { allowed($0, maxDays: settings.maxDays) }
    }

    /// One paragraph saying what the setting does now.
    public static func summary(_ settings: ThreadSettingsIn) -> String {
        var parts: [String] = []
        let value = label(settings.retentionDays).lowercased()
        if settings.retentionDays == 0 {
            parts.append("Archived threads are kept forever")
        } else {
            parts.append("Archived threads are kept for \(value) after they are archived")
        }
        parts[0] += settings.chosen ? "." : " (the gateway\u{2019}s default)."
        if let bound = settings.maxDays {
            parts.append("Your household allows at most \(label(bound).lowercased()).")
        }
        switch settings.pruning {
        case "waiting_for_summary":
            parts.append("Nothing is deleted yet: a thread past its time waits until a summary of it can be kept.")
        case "memo_first":
            parts.append("A thread past its time is summarised first; then its messages are deleted and the summary is kept.")
        default:
            break
        }
        parts.append("Kept threads never expire. The setting applies to every device you use.")
        return parts.joined(separator: " ")
    }
}

/// How an archived thread is described in the recall view.
public enum ArchivedThreadText {
    public enum Retention: Equatable, Sendable {
        /// The user kept it: it never expires.
        case kept
        /// The gateway archived it (an extra home session on upgrade): kept
        /// until the user lets it expire.
        case archivedAutomatically
        /// Retention is set to forever.
        case forever
        /// Past its time, waiting for a summary before anything is
        /// deleted; the gateway's reason when it gives one.
        case waitingForSummary(String?)
        /// A summary (memo) of it is kept.
        case summarised
        /// It will be summarised and its messages deleted after this date.
        case deleteAfter(Date)
        /// The gateway's deletion mode is off: nothing is deleted.
        case deletionOff
        case expires(Date)
        /// The gateway said nothing this build can read.
        case unknown
    }

    static let summarisedStates: Set<String> = ["ready"]

    public static func retention(_ thread: GatewayThread) -> Retention {
        if thread.retentionState == "archived_automatically" { return .archivedAutomatically }
        if thread.keep || thread.retentionState == "kept" { return .kept }
        if thread.retentionState == "forever" { return .forever }
        let memo = thread.memo
        if thread.retentionState == "waiting_for_summary" {
            let reason = MemoText.reasonWords(memo?.memoReason)
            return .waitingForSummary(reason)
        }
        // One statement about deletion: with it off, no date is offered.
        if memo?.deletion == "off" { return .deletionOff }
        if summarisedStates.contains(memo?.memoState ?? "") { return .summarised }
        if let at = ThreadDates.parse(memo?.deleteAfter) { return .deleteAfter(at) }
        if let at = ThreadDates.parse(thread.expiresAt) { return .expires(at) }
        return .unknown
    }

    /// "Kept", "Expires 1 Apr 2026", ...
    public static func retentionLine(_ thread: GatewayThread) -> String {
        switch retention(thread) {
        case .kept: return "Kept"
        case .archivedAutomatically: return "Kept (archived automatically)"
        case .forever: return "Kept forever"
        case .waitingForSummary(let reason): return "Waiting for summary" + (reason.map { ": \($0)" } ?? "")
        case .summarised: return "Memo ready"
        case .deleteAfter(let at): return "May be deleted after " + day(at)
        case .deletionOff: return "Not deleted (deletion is off)"
        case .expires(let at): return "Expires " + day(at)
        case .unknown: return ""
        }
    }

    /// Why an archived thread's transcript is not shown (never "Nothing
    /// stored", which is what an empty answer says).
    public static func transcriptFailure(code: String?, message: String?) -> String {
        switch code {
        case "not_found": return "This thread is no longer stored on the gateway."
        case "timeout": return "The gateway did not answer. Try again."
        case "offline": return "Not connected to the gateway. It is read when the connection is back."
        default:
            let detail = (message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return "The transcript could not be read" + (detail.isEmpty ? "." : ": \(detail)")
        }
    }

    /// "Archived 1 Jan 2026 · last active 31 Dec 2025 · 12 messages"
    public static func detail(_ thread: GatewayThread) -> String {
        var parts: [String] = []
        if let at = ThreadDates.parse(thread.archivedAt) { parts.append("Archived " + day(at)) }
        if let at = ThreadDates.parse(thread.lastActivityAt) { parts.append("last active " + day(at)) }
        parts.append(thread.messageCount == 1 ? "1 message" : "\(thread.messageCount) messages")
        return parts.joined(separator: " \u{00B7} ")
    }

    static func day(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }
}

/// The gateway's times: RFC 3339, UTC.
public enum ThreadDates {
    public static func parse(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}
