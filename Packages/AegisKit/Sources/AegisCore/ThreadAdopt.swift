import Foundation

/// What this identity has learned about thread sync, kept on the device per
/// identity (not carried to a new owner identity: a new identity adopts
/// again, which is harmless).
public struct ThreadSyncFlags: Codable, Equatable, Sendable {
    /// This identity's gateway answered with a thread snapshot before, so a
    /// new connection waits a moment for one before doing anything the
    /// old way.
    public var gatewayThreads: Bool
    /// This device's own threads were offered to the gateway and every one
    /// was answered for good.
    public var adopted: Bool

    public init(gatewayThreads: Bool = false, adopted: Bool = false) {
        self.gatewayThreads = gatewayThreads
        self.adopted = adopted
    }
}

/// Bringing the threads this device kept on its own into the gateway's
/// list, once, the first time the gateway offers threads for the identity,
/// and lining up the gateway's list with what the device shows.
public enum ThreadAdopt {
    /// The gateway takes 1 to 24 threads per `adopt`.
    public static let batchSize = 24
    /// The id a device-only copy of this device's Main is kept under while
    /// the gateway's Main is in the list.
    public static let localMainID = "t-local-main"
    public static let localMainTitle = "Main (this device)"

    public struct Plan: Equatable, Sendable {
        /// `adopt` frames' entries, at most `batchSize` each.
        public var adopt: [[ThreadSpecOut]]
        /// Threads that never got a session: made on the gateway with
        /// their own ids (`create` is idempotent by id).
        public var create: [ThreadSummary]

        public init(adopt: [[ThreadSpecOut]] = [], create: [ThreadSummary] = []) {
            self.adopt = adopt
            self.create = create
        }

        public var isEmpty: Bool { adopt.isEmpty && create.isEmpty }
    }

    /// What to send for the threads kept here, given the gateway's open
    /// list. A thread whose session the list already has needs nothing:
    /// it is matched by its session (`claims`). Main with a session is
    /// offered under the local id `main` and without a title, so the
    /// gateway maps it to its Main, to the thread it registered for that
    /// session ("Main (<client name>)"), or to a new one.
    public static func plan(local: [ThreadSummary], board: [GatewayThread]) -> Plan {
        let held = Set(board.map(\.sessionKey).filter { !$0.isEmpty })
        var entries: [ThreadSpecOut] = []
        var creates: [ThreadSummary] = []
        for thread in local {
            if let key = thread.sessionKey, !key.isEmpty {
                guard !held.contains(key) else { continue }
                if thread.id == Threads.mainID {
                    entries.append(ThreadSpecOut(id: Threads.mainID, sessionKey: key))
                } else {
                    // An id the gateway does not take is refused, and the
                    // thread stays on this device: nothing is renamed here
                    // that the answer would then not match.
                    entries.append(ThreadSpecOut(
                        id: thread.id,
                        title: thread.title,
                        titleAuto: Threads.isPlaceholder(thread.title) ? true : nil,
                        sessionKey: key))
                }
            } else if thread.id != Threads.mainID, thread.localOnly != true, validID(thread.id) {
                creates.append(thread)
            }
        }
        var batches: [[ThreadSpecOut]] = []
        var start = 0
        while start < entries.count {
            batches.append(Array(entries[start..<min(start + batchSize, entries.count)]))
            start += batchSize
        }
        return Plan(adopt: batches, create: creates)
    }

    /// A thread id the gateway takes from a client: "t-" and 1 to 64
    /// letters, digits, '_' or '-'.
    public static func validID(_ id: String) -> Bool {
        guard id.hasPrefix("t-") else { return false }
        let rest = id.dropFirst(2)
        guard !rest.isEmpty, rest.count <= 64 else { return false }
        return rest.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    /// Which local thread each of the gateway's threads takes over.
    public struct Claims: Equatable, Sendable {
        /// Gateway thread id -> the local thread id whose conversation it
        /// continues.
        public var byGateway: [String: String]
        /// Local threads no gateway thread took, in their order.
        public var unclaimed: [String]

        public init(byGateway: [String: String] = [:], unclaimed: [String] = []) {
            self.byGateway = byGateway
            self.unclaimed = unclaimed
        }
    }

    /// Lines the gateway's list up with the threads on this device: first
    /// by session (the gateway may know a local thread under another id),
    /// then by id. While adoption is still under way, a local thread with
    /// a session of its own is not taken over by id by a gateway thread
    /// on another session: its own session may still become a thread.
    public static func claims(gateway: [GatewayThread], local: [ThreadSummary], adoptSettled: Bool) -> Claims {
        var byGateway: [String: String] = [:]
        var taken = Set<String>()
        for thread in gateway where !thread.sessionKey.isEmpty {
            if let match = local.first(where: { !taken.contains($0.id) && $0.sessionKey == thread.sessionKey }) {
                byGateway[thread.id] = match.id
                taken.insert(match.id)
            }
        }
        for thread in gateway where byGateway[thread.id] == nil {
            guard let match = local.first(where: { !taken.contains($0.id) && $0.id == thread.id && $0.localOnly != true })
            else { continue }
            let ownSession = !(match.sessionKey ?? "").isEmpty && match.sessionKey != thread.sessionKey
            if ownSession, !adoptSettled { continue }
            byGateway[thread.id] = match.id
            taken.insert(match.id)
        }
        return Claims(byGateway: byGateway, unclaimed: local.map(\.id).filter { !taken.contains($0) })
    }

    /// Whether a local thread no gateway thread took stays in the list: one
    /// kept on this device after the gateway refused it, and, until
    /// adoption is settled, one with a session (it may still be adopted).
    /// Anything else the gateway's list does not have is gone from it
    /// (archived or deleted on another device).
    public static func keepsUnclaimed(_ thread: ThreadSummary, adoptSettled: Bool) -> Bool {
        if thread.localOnly == true { return true }
        return !adoptSettled && !(thread.sessionKey ?? "").isEmpty
    }

    /// The id a kept local thread is shown under when its own id is used
    /// by a gateway thread (this device's Main, typically).
    public static func localID(for id: String, taken: Set<String>) -> String {
        var candidate = id == Threads.mainID ? localMainID : "t-local-" + String(id.dropFirst(id.hasPrefix("t-") ? 2 : 0))
        var suffix = 2
        while taken.contains(candidate) {
            candidate = (id == Threads.mainID ? localMainID : "t-local-" + id) + "-\(suffix)"
            suffix += 1
        }
        return String(candidate.prefix(66))
    }

    /// What happens to a local thread the gateway refused to adopt.
    public enum Refusal: Equatable, Sendable {
        /// It is archived on the gateway: it is in the archived list, so
        /// the local copy goes.
        case archived
        /// Kept on this device only, with this note; tried again at the
        /// next adoption when `retry` (the cap, a storage error).
        case keepLocal(note: String, retry: Bool)
    }

    public static func refusal(code: String, message: String?) -> Refusal {
        switch code {
        case "archived":
            return .archived
        case "thread_limit":
            return .keepLocal(
                note: "Kept on this device only: the gateway already has the most threads open. Archive one, and this thread is offered again at the next connection.",
                retry: true)
        case "unavailable":
            return .keepLocal(note: "Kept on this device only for now: the gateway could not store it. It is offered again at the next connection.", retry: true)
        default:
            let reason = (message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return .keepLocal(
                note: "Kept on this device only: the gateway did not take this thread into the synced list"
                    + (reason.isEmpty ? "." : " (\(reason)).")
                    + " It is not shown on your other devices.",
                retry: false)
        }
    }
}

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
    /// A gateway with `threads.v1` sends its snapshot right after the
    /// hello. One that has not within this long does not keep threads.
    public static let snapshotWait: TimeInterval = 5

    /// The mode at launch: an identity whose gateway kept its threads last
    /// time shows that list (from the cache) and waits for the snapshot.
    public static func launchMode(_ flags: ThreadSyncFlags) -> ThreadSyncMode {
        flags.gatewayThreads ? .synced : .local
    }

    /// Whether the device's own reconnect work (reopening every thread,
    /// asking for sessions) runs at once. In synced mode it waits for the
    /// snapshot, or for `snapshotWait` to pass without one.
    public static func reconnectsLocally(_ mode: ThreadSyncMode) -> Bool {
        mode == .local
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
