import Foundation

/// One conversation the app keeps open. Each has its own session on the
/// gateway, so turns in different threads run side by side. This is the
/// part that is saved on the device; the transcript is not.
public struct ThreadSummary: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// The gateway session behind the thread. Nil until the gateway has
    /// assigned one.
    public var sessionKey: String?
    /// Ask the gateway to stop this thread's work when the app has been
    /// disconnected for a while. Off (nil) by default: work carries on and
    /// the reply is waiting when the app comes back.
    public var stopOnDisconnect: Bool?
    /// With a gateway that keeps the thread list: the gateway did not take
    /// this thread when the device's threads were offered to it, so it is
    /// kept here only (ThreadAdopt). Nil otherwise.
    public var localOnly: Bool?
    /// Why it is kept here only, as shown in the thread.
    public var note: String?

    public init(
        id: String, title: String, sessionKey: String? = nil, stopOnDisconnect: Bool? = nil,
        localOnly: Bool? = nil, note: String? = nil
    ) {
        self.id = id
        self.title = title
        self.sessionKey = sessionKey
        self.stopOnDisconnect = stopOnDisconnect
        self.localOnly = localOnly
        self.note = note
    }
}

public enum Threads {
    /// How long the gateway waits, after the last connection with a thread
    /// open has gone, before it stops the thread's work. Long enough for a
    /// network change or a short sleep.
    public static let disconnectGraceSeconds = 60

    /// The thread the app starts with. It cannot be closed.
    public static let mainID = "main"
    public static let mainTitle = "Main"
    /// More than this is clutter, and the gateway keeps 16 sessions open
    /// per connection. A gateway that keeps the thread list sets its own
    /// cap (`ThreadBoard.maxOpen`).
    public static let limit = 12
    /// The most threads read back from the device: a gateway's list (24)
    /// and the threads kept here only.
    public static let savedLimit = 48

    /// "Thread 2", "Thread 3", ...: the lowest number not in use.
    public static func nextTitle(existing: [String]) -> String {
        var number = 2
        while existing.contains("Thread \(number)") { number += 1 }
        return "Thread \(number)"
    }

    /// The longest title the gateway keeps.
    public static let maxTitle = 80

    /// A title typed by the user, as the gateway would store it: one line,
    /// runs of white space and control characters folded to one space, at
    /// most `maxTitle` characters. Nil when nothing is left.
    public static func cleanTitle(_ raw: String) -> String? {
        var words: [String] = []
        var current = ""
        for scalar in raw.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) || CharacterSet.controlCharacters.contains(scalar) {
                if !current.isEmpty { words.append(current); current = "" }
            } else {
                current.unicodeScalars.append(scalar)
            }
        }
        if !current.isEmpty { words.append(current) }
        let joined = words.joined(separator: " ")
        guard !joined.isEmpty else { return nil }
        return String(joined.prefix(maxTitle)).trimmingCharacters(in: .whitespaces)
    }

    /// True for a title the app made up, which the first message replaces.
    public static func isPlaceholder(_ title: String) -> Bool {
        guard title.hasPrefix("Thread ") else { return false }
        return Int(title.dropFirst("Thread ".count)) != nil
    }

    /// A short title from the first thing said in a thread: its first
    /// line, cut at a word boundary. Nil when there is nothing to name it
    /// after (an empty message, a slash command).
    public static func title(fromFirstMessage text: String, limit: Int = 26) -> String? {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/") else { return nil }
        guard trimmed.count > limit else { return trimmed }
        let head = trimmed.prefix(limit)
        if let space = head.lastIndex(of: " "), head.distance(from: head.startIndex, to: space) >= limit / 2 {
            return String(head[..<space]) + "\u{2026}"
        }
        return String(head) + "\u{2026}"
    }

    /// Which thread a frame from the gateway belongs to.
    ///
    /// - A frame answering a request goes to the thread that sent it, even
    ///   when its session key is new to the app: that is how a thread
    ///   learns its key, and how it follows a topic switch.
    /// - Otherwise the session key decides.
    /// - A frame with no session at all (a notice, an error about the
    ///   connection) goes to the thread on screen.
    /// - A frame for a session no thread has belongs to the main thread
    ///   while that has no session yet, and otherwise to nobody: nil.
    public static func route(
        sessionKey: String?, requestID: String?, threads: [ThreadSummary],
        requestOwners: [String: String], active: String
    ) -> String? {
        route(
            sessionKey: sessionKey, requestID: requestID,
            sessions: ThreadSessions(threads.map { ($0.id, $0.sessionKey) }),
            requestOwners: requestOwners, active: active)
    }

    /// The same, against a lookup made once for a list of threads: every
    /// frame is routed, and the list changes far less often.
    public static func route(
        sessionKey: String?, requestID: String?, sessions: ThreadSessions,
        requestOwners: [String: String], active: String
    ) -> String? {
        if let requestID, !requestID.isEmpty, let owner = requestOwners[requestID], sessions.ids.contains(owner) {
            return owner
        }
        guard let sessionKey, !sessionKey.isEmpty else { return active }
        if let match = sessions.owners[sessionKey] { return match }
        // The main thread learns its session from the gateway's first
        // answer; until then a session nobody has is taken to be its.
        if sessions.mainAwaitsSession { return mainID }
        return nil
    }

    /// The thread after (or before) `active` in the list, wrapping round.
    public static func neighbor(of active: String, in ids: [String], forward: Bool) -> String? {
        guard ids.count > 1, let index = ids.firstIndex(of: active) else { return nil }
        let next = (index + (forward ? 1 : ids.count - 1)) % ids.count
        return ids[next]
    }
}

/// Which thread has which session, for routing frames (`Threads.route`):
/// made once from the list of threads and used until the list changes.
public struct ThreadSessions: Equatable, Sendable {
    /// Every thread's id.
    public let ids: Set<String>
    /// The thread of each session. Of two threads with one session, the
    /// first in the list.
    public let owners: [String: String]
    /// The main thread is there and has no session yet.
    public let mainAwaitsSession: Bool

    public init(_ threads: some Sequence<(id: String, sessionKey: String?)>) {
        var ids: Set<String> = []
        var owners: [String: String] = [:]
        var mainKnown = false
        var mainAwaits = false
        for thread in threads {
            ids.insert(thread.id)
            if let key = thread.sessionKey, owners[key] == nil { owners[key] = thread.id }
            // Of two entries for Main, the first counts.
            if thread.id == Threads.mainID, !mainKnown {
                mainKnown = true
                mainAwaits = thread.sessionKey == nil
            }
        }
        self.ids = ids
        self.owners = owners
        self.mainAwaitsSession = mainAwaits
    }
}

/// A sub-agent a session spawned, as `session_info` lists it.
public struct SessionSubAgent: Decodable, Equatable, Sendable, Identifiable {
    public var sessionKey: String
    public var label: String?
    public var task: String?
    public var model: String?
    /// running, completed, failed or canceled.
    public var status: String
    public var startedAt: String?
    public var endedAt: String?
    /// What it has done and has left, kept after it ended.
    public var run: RunState?

    public var id: String { sessionKey }
    public var isRunning: Bool { status == "running" }
    /// What to call it: its label, else the start of its task.
    public var name: String {
        if let label, !label.isEmpty { return label }
        if let task, !task.isEmpty { return Threads.title(fromFirstMessage: task, limit: 22) ?? "sub-agent" }
        return "sub-agent"
    }

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case label, task, model, status, run
        case startedAt = "started_at"
        case endedAt = "ended_at"
    }

    public init(sessionKey: String, label: String? = nil, task: String? = nil, model: String? = nil,
                status: String, startedAt: String? = nil, endedAt: String? = nil, run: RunState? = nil) {
        self.run = run
        self.sessionKey = sessionKey
        self.label = label
        self.task = task
        self.model = model
        self.status = status
        self.startedAt = startedAt
        self.endedAt = endedAt
    }
}

/// `session_switch` from the gateway: a session was created for a thread,
/// or one was reopened and here is its recent history.
public struct SessionSwitchIn: Decodable, Equatable, Sendable {
    public struct Message: Decodable, Equatable, Sendable {
        public var role: String
        public var content: String
    }

    public var action: String
    public var sessionKey: String?
    public var requestID: String?
    public var history: [Message]?

    enum CodingKeys: String, CodingKey {
        case action, history
        case sessionKey = "session_key"
        case requestID = "request_id"
    }
}

/// Asks the gateway to create a session for a new thread, or to reopen an
/// existing one (which also returns its recent messages).
public struct SessionSwitchOut: Encodable, Sendable {
    public let type = "session_switch"
    public var action: String
    public var sessionKey: String?
    public var requestID: String?
    /// Action "policy": stop the session's work once no connection has
    /// had it open for `graceSeconds`.
    public var stopOnDisconnect: Bool?
    public var graceSeconds: Int?
    /// `false` on `switch`/`watch`: answer without the session's history
    /// (paged history reads it). Only to a gateway with threads.live.v1:
    /// an older one cannot read `false` here and refuses the frame.
    public var history: Bool?

    enum CodingKeys: String, CodingKey {
        case type, action, history
        case sessionKey = "session_key"
        case requestID = "request_id"
        case stopOnDisconnect = "stop_on_disconnect"
        case graceSeconds = "grace_seconds"
    }

    public init(action: String, sessionKey: String? = nil, requestID: String? = nil) {
        self.action = action
        self.sessionKey = sessionKey
        self.requestID = requestID
    }

    /// The "policy" request for a session.
    public static func policy(sessionKey: String, stopOnDisconnect: Bool, graceSeconds: Int) -> SessionSwitchOut {
        var out = SessionSwitchOut(action: "policy", sessionKey: sessionKey)
        out.stopOnDisconnect = stopOnDisconnect
        out.graceSeconds = stopOnDisconnect ? graceSeconds : nil
        return out
    }
}
