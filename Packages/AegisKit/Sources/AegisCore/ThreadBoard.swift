import Foundation

/// The gateway's open thread list as this device last heard it, kept the
/// way `SurfaceState` keeps a surface: a revision, ops applied strictly in
/// order, a snapshot replacing everything. `apply` is a pure reducer.
public struct ThreadBoard: Equatable, Sendable {
    /// The gateway's open-thread cap until it says otherwise.
    public static let defaultMaxOpen = 24

    public private(set) var rev: Int64 = 0
    /// A snapshot arrived on the current connection. Until then ops are
    /// not applied (the gateway sends the snapshot first) and the list is
    /// a copy from an earlier connection, if any.
    public private(set) var synced = false
    public private(set) var maxOpen = ThreadBoard.defaultMaxOpen
    /// Open threads in list order: Main first.
    public private(set) var threads: [GatewayThread] = []

    public init() {}

    public enum Outcome: Equatable, Sendable {
        case applied
        /// Old, for another connection, or about a thread not held.
        case ignored
        /// A revision was skipped or the op cannot be applied to what is
        /// held: send `thread_sync` and take the snapshot.
        case needsSync
    }

    public func thread(_ id: String) -> GatewayThread? {
        threads.first { $0.id == id }
    }

    /// The connection dropped: the list stays as a copy, and the next
    /// connection's snapshot replaces it.
    public mutating func connectionLost() {
        synced = false
    }

    /// The list this device saved last time, shown until the gateway's
    /// snapshot replaces it (any snapshot does: the revision is 0).
    public mutating func seed(_ cached: [ThreadSummary]) {
        self = ThreadBoard()
        threads = Self.ordered(cached.filter { $0.localOnly != true }.map {
            GatewayThread(
                id: $0.id, main: $0.id == Threads.mainID, title: $0.title,
                titleAuto: Threads.isPlaceholder($0.title), sessionKey: $0.sessionKey ?? "",
                stopOnDisconnect: $0.stopOnDisconnect == true)
        })
    }

    @discardableResult
    public mutating func apply(_ op: ThreadOpIn) -> Outcome {
        switch op.op {
        case "snapshot":
            guard let list = op.threads else { return .needsSync }
            threads = Self.ordered(list)
            rev = op.rev ?? 0
            if let cap = op.maxOpen, cap > 0 { maxOpen = cap }
            synced = true
            return .applied
        case "thread.busy":
            // Not part of the revision sequence.
            guard synced, let id = op.id, let index = threads.firstIndex(where: { $0.id == id }) else { return .ignored }
            if let busy = op.busy { threads[index].busy = busy }
            // The newest message's id belongs to the count it came with:
            // a count without one leaves none, so an id is never held
            // next to a count it was not sent with.
            if let count = op.messageCount {
                threads[index].messageCount = count
                threads[index].lastMessageID = op.lastMessageID
            } else if let newest = op.lastMessageID {
                threads[index].lastMessageID = newest
            }
            if let at = op.lastActivityAt, !at.isEmpty { threads[index].lastActivityAt = at }
            return .applied
        default:
            break
        }
        guard synced, let next = op.rev else { return .ignored }
        if next <= rev { return .ignored }
        if next != rev + 1 { return .needsSync }
        switch op.op {
        case "thread.put":
            guard let thread = op.thread else { return .needsSync }
            put(thread)
        case "thread.remove":
            // An id this device does not hold moves the revision only.
            if let id = op.id {
                threads.removeAll { $0.id == id && !$0.main }
                threads = Self.ordered(threads)
            }
        case "thread.order":
            guard let order = op.order else { return .needsSync }
            threads = Self.reordered(threads, by: order)
        default:
            // An op this build does not know: the snapshot is readable.
            return .needsSync
        }
        rev = next
        return .applied
    }

    private mutating func put(_ thread: GatewayThread) {
        if let index = threads.firstIndex(where: { $0.id == thread.id }) {
            threads[index] = thread
        } else if thread.main {
            threads.insert(thread, at: 0)
        } else {
            // The gateway puts a new thread (create, unarchive, adopt) at
            // the end of the list; positions are renumbered here.
            threads.append(thread)
        }
        threads = Self.ordered(threads)
    }

    /// Main first, then the rest in the given order, positions renumbered
    /// 0..n as the gateway numbers them.
    static func ordered(_ list: [GatewayThread]) -> [GatewayThread] {
        var seen = Set<String>()
        var result = list.filter { $0.main && seen.insert($0.id).inserted }
        result += list.filter { !$0.main && seen.insert($0.id).inserted }
        for index in result.indices { result[index].position = index }
        return result
    }

    /// `order` first (Main stays first; unknown and repeated ids are
    /// ignored), then whatever it did not name, in its current order.
    public static func reordered(_ list: [GatewayThread], by order: [String]) -> [GatewayThread] {
        var remaining = list
        var result = remaining.filter(\.main)
        remaining.removeAll(where: \.main)
        for id in order {
            guard let index = remaining.firstIndex(where: { $0.id == id }) else { continue }
            result.append(remaining.remove(at: index))
        }
        return ordered(result + remaining)
    }
}

/// One change this device asked the gateway for, waiting for its answer.
public struct ThreadEdit: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case create(id: String, title: String)
        /// `auto`: a name made from the first message, which only replaces
        /// an automatic title.
        case rename(id: String, title: String, auto: Bool)
        case archive(id: String)
        /// The archived entry, shown at the end of the list until the
        /// gateway answers.
        case unarchive(GatewayThread)
        case keep(id: String, on: Bool)
        case reorder([String])
        case policy(id: String, on: Bool, graceSeconds: Int)
        case adopt([ThreadSpecOut])
    }

    public var requestID: String
    public var kind: Kind

    public init(requestID: String, kind: Kind) {
        self.requestID = requestID
        self.kind = kind
    }

    /// What to tell the user when the gateway refused the edit.
    public func refusalText(code: String, message: String) -> String {
        let reason = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let what: String
        switch kind {
        case .create: what = "The new thread was not made"
        case .rename: what = "The thread was not renamed"
        case .archive: what = "The thread was not archived"
        case .unarchive: what = "The thread was not unarchived"
        case .keep(_, let on): what = on ? "The thread was not kept" : "The thread is still kept"
        case .reorder: what = "The threads were not reordered"
        case .policy: what = "The disconnect setting was not changed"
        case .adopt: what = "This device\u{2019}s threads were not synced"
        }
        guard !reason.isEmpty else { return what + " (\(code))." }
        return what + ": " + reason + (reason.hasSuffix(".") ? "" : ".")
    }

    public var frame: ThreadUpdateOut {
        switch kind {
        case .create(let id, let title):
            return ThreadUpdateOut(requestID: requestID, action: "create", thread: ThreadSpecOut(id: id, title: title, titleAuto: true))
        case .rename(let id, let title, let auto):
            return ThreadUpdateOut(requestID: requestID, action: "rename", thread: ThreadSpecOut(id: id, title: title, titleAuto: auto ? true : nil))
        case .archive(let id):
            return ThreadUpdateOut(requestID: requestID, action: "archive", thread: ThreadSpecOut(id: id))
        case .unarchive(let thread):
            return ThreadUpdateOut(requestID: requestID, action: "unarchive", thread: ThreadSpecOut(id: thread.id))
        case .keep(let id, let on):
            return ThreadUpdateOut(requestID: requestID, action: on ? "keep" : "unkeep", thread: ThreadSpecOut(id: id))
        case .reorder(let order):
            return ThreadUpdateOut(requestID: requestID, action: "reorder", order: order)
        case .policy(let id, let on, let grace):
            return ThreadUpdateOut(
                requestID: requestID, action: "policy",
                thread: ThreadSpecOut(id: id, stopOnDisconnect: on, graceSeconds: on ? grace : nil))
        case .adopt(let entries):
            return ThreadUpdateOut(requestID: requestID, action: "adopt", threads: entries)
        }
    }
}

/// The changes this device has asked for and not had answered, in the
/// order they were made. They are sent one at a time: the next goes when
/// the one before is answered. What the interface lists is the gateway's
/// list with these laid over it (`view`), so an answer, or a refusal,
/// needs no undo: the edit is dropped and the list is the gateway's again.
public struct ThreadUpdates: Equatable, Sendable {
    public private(set) var queue: [ThreadEdit] = []
    /// The request sent on this connection and not answered yet: always
    /// the first in the queue.
    public private(set) var inFlight: String?

    public init() {}

    public var isEmpty: Bool { queue.isEmpty }

    public func owns(_ requestID: String?) -> Bool {
        guard let requestID else { return false }
        return queue.contains { $0.requestID == requestID }
    }

    public mutating func enqueue(_ edit: ThreadEdit) {
        queue.append(edit)
    }

    /// The edit to send now, if nothing is waiting for an answer. It is
    /// marked as sent.
    public mutating func next() -> ThreadEdit? {
        guard inFlight == nil, let first = queue.first else { return nil }
        inFlight = first.requestID
        return first
    }

    /// The answer (`thread_ack` or an error) to `requestID` arrived.
    @discardableResult
    public mutating func answered(_ requestID: String) -> ThreadEdit? {
        guard let index = queue.firstIndex(where: { $0.requestID == requestID }) else { return nil }
        let edit = queue.remove(at: index)
        if inFlight == requestID { inFlight = nil }
        return edit
    }

    /// The connection dropped: what was sent is never answered now.
    public mutating func connectionLost() {
        inFlight = nil
    }

    /// The gateway is one without `threads.v1` after all: nothing here can
    /// be sent.
    public mutating func clear() {
        queue = []
        inFlight = nil
    }

    /// The gateway stopped keeping threads for now (no snapshot came). Edits
    /// that only mean something to the gateway's list right now are taken
    /// out and returned: a `create` (the thread gets a session of its own
    /// on this device and is offered when sync returns), an `adopt` (the
    /// next adoption offers again) and an `unarchive`. The rest stays
    /// queued and is sent when sync returns, after the snapshot has shown
    /// what is still needed (`reconcile`).
    public mutating func pauseForFallback() -> [ThreadEdit] {
        var dropped: [ThreadEdit] = []
        queue = queue.filter { edit in
            switch edit.kind {
            case .create, .adopt, .unarchive:
                dropped.append(edit)
                return false
            default:
                return true
            }
        }
        inFlight = nil
        return dropped
    }

    /// Drops the `adopt` requests not answered: a new adoption round offers
    /// what is still needed.
    public mutating func removeAdopts() {
        queue.removeAll { edit in
            if case .adopt = edit.kind { return edit.requestID != inFlight }
            return false
        }
    }

    /// The ids with an `archive` waiting: gone from the list by the user's
    /// own hand.
    public var archiving: Set<String> {
        var ids = Set<String>()
        for edit in queue {
            if case .archive(let id) = edit.kind { ids.insert(id) }
        }
        return ids
    }

    /// The ids with a `create` waiting.
    public var creating: Set<String> {
        var ids = Set<String>()
        for edit in queue {
            if case .create(let id, _) = edit.kind { ids.insert(id) }
        }
        return ids
    }

    /// After a new connection's snapshot: drops edits the snapshot already
    /// shows, so only what still needs doing is sent again (the contract's
    /// "unanswered requests" rule).
    public mutating func reconcile(with board: ThreadBoard) {
        var creating = Set<String>()
        queue = queue.filter { edit in
            switch edit.kind {
            case .create(let id, _):
                guard board.thread(id) == nil else { return false }
                creating.insert(id)
                return true
            case .rename(let id, let title, let auto):
                guard let held = board.thread(id) else { return creating.contains(id) }
                return held.title != title && (!auto || held.titleAuto)
            case .archive(let id):
                return board.thread(id) != nil
            case .unarchive(let thread):
                return board.thread(thread.id) == nil
            case .keep(let id, let on):
                // Archived threads are not in the snapshot: send again
                // (keeping what is kept changes nothing).
                guard let held = board.thread(id) else { return true }
                return held.keep != on
            case .policy(let id, let on, _):
                guard let held = board.thread(id) else { return creating.contains(id) }
                return held.stopOnDisconnect != on
            case .reorder, .adopt:
                // Both are harmless to repeat.
                return true
            }
        }
        inFlight = nil
    }

    /// The gateway's list with every edit still waiting laid over it.
    public func view(of board: ThreadBoard) -> [GatewayThread] {
        var list = board.threads
        for edit in queue {
            switch edit.kind {
            case .create(let id, let title):
                if !list.contains(where: { $0.id == id }) {
                    list.append(GatewayThread(id: id, title: title, titleAuto: true))
                }
            case .rename(let id, let title, let auto):
                if let index = list.firstIndex(where: { $0.id == id }), !list[index].main, !auto || list[index].titleAuto {
                    list[index].title = title
                    list[index].titleAuto = auto
                }
            case .archive(let id):
                list.removeAll { $0.id == id && !$0.main }
            case .unarchive(let thread):
                if !list.contains(where: { $0.id == thread.id }) {
                    var reopened = thread
                    reopened.archivedAt = nil
                    reopened.expiresAt = nil
                    reopened.retentionState = nil
                    reopened.snippet = nil
                    reopened.messageID = nil
                    list.append(reopened)
                }
            case .keep(let id, let on):
                if let index = list.firstIndex(where: { $0.id == id }), !list[index].main { list[index].keep = on }
            case .reorder(let order):
                list = ThreadBoard.reordered(list, by: order)
            case .policy(let id, let on, let grace):
                if let index = list.firstIndex(where: { $0.id == id }) {
                    list[index].stopOnDisconnect = on
                    list[index].graceSeconds = on ? grace : nil
                }
            case .adopt:
                break
            }
        }
        return ThreadBoard.ordered(list)
    }
}
