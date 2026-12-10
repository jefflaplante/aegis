import Foundation

/// Which list the device follows: its own (a gateway without `threads.v1`)
/// or the gateway's.
public enum ThreadSyncMode: Equatable, Sendable {
    /// The device keeps its own list, exactly as before thread sync.
    case local
    /// The gateway's list is the truth for this identity; the device's copy
    /// is a cache shown until the snapshot arrives.
    case synced
}

/// Deciding, on each connection, whether the gateway keeps the list.
public enum ThreadSyncGate {
    /// A gateway with `threads.v1` that does not say so in `gateway_info`
    /// (before addendum A1) sends its snapshot right after the hello. One
    /// that has not within this long does not keep threads.
    public static let snapshotWait: TimeInterval = 5
    /// The longest wait between two `thread_sync` retries.
    public static let maxRetryDelay: TimeInterval = 30

    /// The mode at launch: an identity whose gateway kept its threads last
    /// time shows that list (from the cache) and waits for the snapshot.
    public static func launchMode(_ flags: ThreadSyncFlags) -> ThreadSyncMode {
        flags.gatewayThreads ? .synced : .local
    }

    /// What `gateway_info` (the first frame of a connection) decides.
    public enum Start: Equatable, Sendable {
        /// The gateway said it keeps threads: the snapshot (or a
        /// `thread_op unavailable`) will come. No fallback on a timer.
        case awaitPromised
        /// It did not say: wait `snapshotWait` for a snapshot, then fall
        /// back. The device's own reconnect work waits too.
        case awaitThenFallBack
        /// The device's own list, at once (as before thread sync). A
        /// snapshot that comes anyway still switches to the gateway's.
        case local
    }

    /// - Parameter supports: `gateway_info.supports`; nil when the gateway
    ///   does not send the field (older than addendum A1).
    public static func start(supports: [String]?, mode: ThreadSyncMode) -> Start {
        if let supports {
            return supports.contains(Capability.threadsV1) ? .awaitPromised : .local
        }
        return mode == .synced ? .awaitThenFallBack : .local
    }

    /// The delay before the `attempt`-th (from 0) `thread_sync` retry after
    /// the gateway could not send its list: what it asked for, at least
    /// 1 s doubling per attempt, at most `maxRetryDelay`.
    public static func retryDelay(attempt: Int, suggestedMs: Int?) -> TimeInterval {
        let doubling = pow(2.0, Double(min(max(attempt, 0), 5)))
        let suggested = Double(max(suggestedMs ?? 0, 0)) / 1000
        return min(maxRetryDelay, max(suggested, doubling))
    }

    /// With a promised list (A1) and neither a snapshot nor `unavailable`:
    /// `thread_sync` is sent again after `watchdogFirst`, then with the
    /// usual backoff, for as long as the connection lasts.
    public static let watchdogFirst: TimeInterval = 10
    /// After this many unanswered tries the user is told, once.
    public static let watchdogWarnAfter = 3

    public static func watchdogDelay(attempt: Int) -> TimeInterval {
        attempt <= 0 ? watchdogFirst : retryDelay(attempt: attempt, suggestedMs: nil)
    }

    /// What a `gateway_info` sent again on the same connection (a member's
    /// features changed) means for thread sync.
    public enum Recheck: Equatable, Sendable {
        case nothing
        /// The gateway no longer keeps threads for this connection.
        case fallBack
        /// It now does, and this connection has no list: connect again so
        /// the hello is taken with `threads.v1`.
        case reconnect
    }

    public static func recheck(supports: [String]?, mode: ThreadSyncMode, snapshotThisConnection: Bool) -> Recheck {
        guard let supports else { return .nothing }
        let keeps = supports.contains(Capability.threadsV1)
        if !keeps { return mode == .synced ? .fallBack : .nothing }
        return snapshotThisConnection ? .nothing : .reconnect
    }

    /// Whether a Main move is worth a notice: not one this device caused
    /// (`by` is its client name or, without `by`, it asked for one just
    /// now with `/topic` or `/home`).
    public static func saysMainMove(by: String?, ownClient: String, ownMoveRecent: Bool) -> Bool {
        if let by { return by != ownClient }
        return !ownMoveRecent
    }

    /// A snapshot arrived.
    public static func snapshotArrived(_ flags: inout ThreadSyncFlags) {
        flags.gatewayThreads = true
    }

    /// No snapshot came on a connection the device waited on: the gateway
    /// no longer keeps threads. The next connection does not wait, and
    /// whatever the device does with its own list from now on is offered
    /// to the gateway again if it ever keeps threads.
    public static func noSnapshot(_ flags: inout ThreadSyncFlags) {
        flags.gatewayThreads = false
        flags.adopted = false
    }
}

/// A thread on this device as thread sync compares it.
public struct LocalThreadRef: Equatable, Sendable {
    public var id: String
    public var sessionKey: String?
    /// The id it had before the gateway's list gave it another.
    public var origin: String?
    /// Kept on this device only (the gateway refused it).
    public var localOnly: Bool
    /// LOCAL because of a refusal that may go away: offered again at the
    /// next connection.
    public var retry: Bool

    public init(id: String, sessionKey: String? = nil, origin: String? = nil, localOnly: Bool = false, retry: Bool = false) {
        self.id = id
        self.sessionKey = sessionKey
        self.origin = origin
        self.localOnly = localOnly
        self.retry = retry
    }

    public var summary: ThreadSummary {
        ThreadSummary(id: id, title: "", sessionKey: sessionKey, localOnly: localOnly ? true : nil)
    }
}

/// One offering of this device's threads to the gateway (`adopt`). It
/// lasts until every request is answered; a fall back to the device's own
/// list starts it over, so threads made meanwhile are offered too.
public struct AdoptionRound: Equatable, Sendable {
    /// What was offered under a local id: the conversation it was and the
    /// session offered.
    public struct Offer: Equatable, Sendable {
        public var conversationID: String
        public var sessionKey: String

        public init(conversationID: String, sessionKey: String) {
            self.conversationID = conversationID
            self.sessionKey = sessionKey
        }
    }

    public private(set) var started = false
    public private(set) var requests: Set<String> = []
    public private(set) var offers: [String: Offer] = [:]
    /// A refusal that may go away (the cap, a storage error).
    public private(set) var retry = false
    /// A whole request failed.
    public private(set) var failed = false

    public init() {}

    /// Every request of a started round is answered, and none failed.
    public var done: Bool { started && requests.isEmpty && !failed }
    /// The identity can be marked adopted.
    public var complete: Bool { done && !retry }

    public mutating func reset() { self = AdoptionRound() }

    /// Whether to offer this device's threads on this snapshot: not yet
    /// adopted for the identity, and no round already under way.
    public func shouldStart(_ flags: ThreadSyncFlags) -> Bool {
        !flags.adopted && !started
    }

    public mutating func begin() { started = true }

    /// An `adopt` request about to be sent with these entries, made from
    /// conversations with the entries' ids.
    public mutating func offered(requestID: String, entries: [ThreadSpecOut]) {
        started = true
        requests.insert(requestID)
        for entry in entries {
            offers[entry.id] = Offer(conversationID: entry.id, sessionKey: entry.sessionKey ?? "")
        }
    }

    public func owns(_ requestID: String) -> Bool { requests.contains(requestID) }

    public mutating func answered(_ requestID: String, retryNeeded: Bool) {
        requests.remove(requestID)
        if retryNeeded { retry = true }
    }

    public mutating func requestFailed(_ requestID: String) {
        requests.remove(requestID)
        failed = true
    }

    /// The conversation an answer about `localID` is for: the one holding
    /// the session that was offered, else the one that had that id before
    /// the list renamed it (`origin`), else (for an id not offered in this
    /// round) one still under that id. The gateway's own Main is never the
    /// answer for this device's Main entry unless it holds the offered
    /// session.
    public func conversation(for localID: String, in local: [LocalThreadRef]) -> String? {
        let offer = offers[localID]
        if let key = offer?.sessionKey, !key.isEmpty, let match = local.first(where: { $0.sessionKey == key }) {
            return match.id
        }
        let wanted = offer?.conversationID ?? localID
        if let match = local.first(where: { $0.origin == wanted }) { return match.id }
        // Not offered in this round (or its session is gone from every
        // conversation): only a thread still under that id, never Main.
        guard wanted != Threads.mainID, offer == nil else { return nil }
        return local.first(where: { $0.id == wanted })?.id
    }

    /// An entry the gateway took into a thread on another session (this
    /// device's Main mapped into the shared Main's home, say): its content
    /// is the gateway's, so the local copy can go.
    public static func releasesOffer(offeredKey: String, mapped: GatewayThread?) -> Bool {
        guard let mapped, !offeredKey.isEmpty else { return false }
        return mapped.sessionKey != offeredKey
    }
}

/// How the conversations on this device line up with the gateway's list
/// after any change. The one rule above the others: a conversation with a
/// session is never dropped unless the gateway said it left the list
/// (archived, deleted or expired: `released`) or the user archived it.
public struct ThreadListPlan: Equatable, Sendable {
    public enum Fate: Equatable, Sendable {
        /// Continues as the gateway's thread with this id.
        case synced(String)
        /// Stays as it is (adoption under way, or already LOCAL).
        case kept
        /// Stays, now LOCAL: the list does not have it; offered again.
        case keptLocal
        /// Gone: the gateway released it, or the user archived it.
        case dropped
    }

    /// Gateway thread id -> the local thread it continues.
    public var claims: [String: String]
    /// Every local thread's fate, by local id.
    public var fates: [String: Fate]
    /// Keyed local threads to offer (`adopt`) now.
    public var offer: [String]
    /// Local threads without a session to make (`create`) now.
    public var create: [String]
    /// The gateway's list had no Main: this device keeps its own, and asks
    /// for the list again.
    public var mainMissing: Bool

    /// - Parameters:
    ///   - released: sessions the gateway removed from the list.
    ///   - archiving: ids the user is archiving (an `archive` waiting).
    ///   - creating: ids with a `create` waiting.
    ///   - attempted: local ids already offered or made on this connection.
    public static func make(
        view: [GatewayThread], local: [LocalThreadRef], adoptSettled: Bool, released: Set<String>,
        archiving: Set<String>, creating: Set<String>, attempted: Set<String>
    ) -> ThreadListPlan {
        let found = ThreadAdopt.claims(gateway: view, local: local.map(\.summary), adoptSettled: adoptSettled)
        var fates: [String: Fate] = [:]
        for (gatewayID, localID) in found.byGateway { fates[localID] = .synced(gatewayID) }
        var offer: [String] = []
        var create: [String] = []
        let mainMissing = !view.contains { $0.main }
        for localID in found.unclaimed {
            guard let thread = local.first(where: { $0.id == localID }) else { continue }
            let key = thread.sessionKey ?? ""
            if thread.id == Threads.mainID, mainMissing {
                fates[localID] = .kept
                continue
            }
            if archiving.contains(thread.id) || (!key.isEmpty && released.contains(key)) {
                fates[localID] = .dropped
                continue
            }
            let fresh = !attempted.contains(thread.id)
            if key.isEmpty {
                fates[localID] = .kept
                if thread.id != Threads.mainID, !creating.contains(thread.id), fresh, !thread.localOnly || thread.retry {
                    create.append(thread.id)
                }
                continue
            }
            if thread.localOnly {
                fates[localID] = .kept
                if thread.retry, fresh { offer.append(thread.id) }
            } else if !adoptSettled {
                fates[localID] = .kept
            } else {
                fates[localID] = .keptLocal
                if fresh { offer.append(thread.id) }
            }
        }
        return ThreadListPlan(claims: found.byGateway, fates: fates, offer: offer, create: create, mainMissing: mainMissing)
    }
}

/// Where a change the user makes to a thread goes.
public enum ThreadEditTarget: Equatable, Sendable {
    /// The gateway's list has it: a `thread_update`.
    case gateway
    /// Kept on this device only (or the gateway does not keep the list):
    /// changed here.
    case local
    /// Offered to the gateway and not answered yet: kept, and applied to
    /// the thread it becomes once the answer comes.
    case deferred

    public static func decide(synced: Bool, inList: Bool, localOnly: Bool) -> ThreadEditTarget {
        guard synced, !localOnly else { return .local }
        return inList ? .gateway : .deferred
    }
}

/// Changes made to threads still waiting for the gateway's answer to an
/// `adopt`, by the local id they were made to.
public struct DeferredThreadEdits: Equatable, Sendable {
    public enum Change: Equatable, Sendable {
        case rename(String)
        case archive
        case keep(Bool)
    }

    public private(set) var changes: [String: [Change]] = [:]

    public init() {}

    public var isEmpty: Bool { changes.isEmpty }

    public mutating func add(_ change: Change, to id: String) {
        var list = changes[id] ?? []
        // A later rename or keep replaces an earlier one.
        switch change {
        case .rename: list.removeAll { if case .rename = $0 { return true }; return false }
        case .keep: list.removeAll { if case .keep = $0 { return true }; return false }
        case .archive: list.removeAll { $0 == .archive }
        }
        list.append(change)
        changes[id] = list
    }

    /// The changes for a local thread that is now gateway thread
    /// `gatewayID`, as edits to send, taken out.
    public mutating func resolve(_ localID: String, as gatewayID: String) -> [ThreadEdit.Kind] {
        guard let list = changes.removeValue(forKey: localID) else { return [] }
        return list.map { change in
            switch change {
            case .rename(let title): return .rename(id: gatewayID, title: title, auto: false)
            case .archive: return .archive(id: gatewayID)
            case .keep(let on): return .keep(id: gatewayID, on: on)
            }
        }
    }

    /// Every change whose thread the list now has, as edits to send, taken
    /// out (`claims`: gateway id -> the local id it continues).
    public mutating func resolveAll(claims: [String: String]) -> [ThreadEdit.Kind] {
        guard !changes.isEmpty else { return [] }
        var edits: [ThreadEdit.Kind] = []
        for (gatewayID, localID) in claims.sorted(by: { $0.key < $1.key }) {
            edits += resolve(localID, as: gatewayID)
        }
        return edits
    }

    /// The changes for a local thread the gateway refused, taken out: they
    /// are applied on this device.
    public mutating func refused(_ localID: String) -> [Change] {
        changes.removeValue(forKey: localID) ?? []
    }

    public mutating func removeAll() { changes = [:] }
}
