import Foundation

// The decisions of thread sync Phase 3 (wire: ThreadsLiveWire.swift): which
// turn frames to apply, what a mirrored turn shows, approval cards, and
// whether a message steers or interrupts.

/// The turns this connection is receiving, by `request_id`: each frame is
/// applied once and in order (`seq`), and a frame missing from the middle
/// is noticed so the transcript is read again from history rather than
/// guessed. Frames without `seq` (no Phase 3) are applied as before.
public struct LiveTurns: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// `message`: a `thread_message` folded into the turn.
        case start, delta, tool, end, error, approval, message
    }

    public struct Turn: Equatable, Sendable {
        public var requestID: String
        /// The session it runs in ("" when the frames did not say).
        public var sessionKey: String
        /// The highest `seq` applied.
        public var highest: Int
        /// Another device started it.
        public var mirror: Bool
        /// The device it runs on.
        public var by: String?
        /// Its beginning was dropped before this device joined.
        public var truncated: Bool
        /// The first frame seen was not its start.
        var startMissing = false
        /// Numbers skipped between live frames.
        var missing = 0
        /// Messages this device folded into it: each one's number is
        /// skipped here on purpose (the sender does not get its own
        /// `thread_message`).
        var ownSteers = 0
        /// The last frame applied was part of a catch-up: the first live
        /// frame after it may jump (a prompt answered meanwhile, a tick
        /// not kept for catch-up).
        var afterCatchup = false

        /// A frame went missing (a slow connection loses deltas): read
        /// history when it ends.
        public var gap: Bool { startMissing || missing > ownSteers }

        public init(requestID: String, sessionKey: String = "", highest: Int = 0, mirror: Bool = false, by: String? = nil) {
            self.requestID = requestID
            self.sessionKey = sessionKey
            self.highest = highest
            self.mirror = mirror
            self.by = by
            self.truncated = false
        }
    }

    public enum Admission: Equatable, Sendable {
        /// Already applied, or of a turn that has ended.
        case drop
        /// Apply it; the turn as it stands (for `end`: as it ended).
        case apply(Turn?)
    }

    /// Turns that ended are remembered this long (by count), so a late
    /// duplicate is dropped.
    public static let rememberEnded = 64

    public private(set) var running: [String: Turn] = [:]
    private var ended: [String] = []

    public init() {}

    public mutating func admit(requestID: String, sessionKey: String = "", kind: Kind, live: LiveFields?) -> Admission {
        guard let seq = live?.seq, !requestID.isEmpty else { return .apply(nil) }
        if ended.contains(requestID) { return .drop }
        let live = live ?? LiveFields()
        var turn = running[requestID]
            ?? Turn(requestID: requestID, sessionKey: sessionKey, mirror: live.mirror, by: live.by)
        guard seq > turn.highest else { return .drop }
        if turn.sessionKey.isEmpty { turn.sessionKey = sessionKey }
        // Catch-up merges deltas (its seq jumps on purpose); the first
        // frame seen must be the start.
        if turn.highest == 0 {
            if kind != .start { turn.startMissing = true }
        } else if seq > turn.highest + 1, !live.catchup, !turn.afterCatchup {
            turn.missing += seq - turn.highest - 1
        }
        turn.highest = seq
        turn.afterCatchup = live.catchup
        if live.mirror { turn.mirror = true }
        if kind == .start {
            turn.truncated = live.truncated
            if let by = live.by { turn.by = by }
        }
        if kind == .end {
            running.removeValue(forKey: requestID)
            ended.append(requestID)
            if ended.count > Self.rememberEnded { ended.removeFirst(ended.count - Self.rememberEnded) }
            return .apply(turn)
        }
        running[requestID] = turn
        return .apply(turn)
    }

    /// A numbered frame that names no request (an approval prompt carries
    /// the turn's `seq` but not its `request_id`): it belongs to the turn
    /// running in its session.
    public mutating func admit(inSession sessionKey: String, kind: Kind, live: LiveFields?) -> Admission {
        guard live?.seq != nil, let turn = self.turn(inSession: sessionKey) else { return .apply(nil) }
        return admit(requestID: turn.requestID, sessionKey: sessionKey, kind: kind, live: live)
    }

    /// The turn running in a session, if any (the newest).
    public func turn(inSession sessionKey: String) -> Turn? {
        guard !sessionKey.isEmpty else { return nil }
        return running.values.filter { $0.sessionKey == sessionKey }.max { $0.highest < $1.highest }
    }

    /// A message this device sent was folded into the turn running in its
    /// session (`command_response` `steered`): that turn's count skips
    /// the folded message's number here, and that is not a gap.
    public mutating func steered(inSession sessionKey: String) {
        guard let turn = self.turn(inSession: sessionKey) else { return }
        running[turn.requestID]?.ownSteers += 1
    }

    /// The mirrored turn running among some requests, if any (the newest).
    public func mirror(_ requestIDs: Set<String>) -> Turn? {
        running.values.filter { $0.mirror && requestIDs.contains($0.requestID) }.max { $0.highest < $1.highest }
    }

    /// A new connection: a running turn is caught up again from its start.
    public mutating func connectionLost() { running = [:] }

    public mutating func reset() { self = LiveTurns() }
}

/// The turns this device started and that have not ended, kept across a
/// reconnect: the gateway then sends such a turn as a mirror (its
/// starting connection is gone), and it is still this device's own turn,
/// spoken and relayed to the watch as before. Cleared with the identity.
public struct OwnTurns: Equatable, Sendable {
    public static let capacity = 32

    public private(set) var requestIDs: [String] = []

    public init() {}

    /// A message sent from here (its request may start a turn).
    public mutating func sent(_ requestID: String) {
        guard !requestID.isEmpty else { return }
        requestIDs.removeAll { $0 == requestID }
        requestIDs.append(requestID)
        if requestIDs.count > Self.capacity { requestIDs.removeFirst(requestIDs.count - Self.capacity) }
    }

    public func contains(_ requestID: String?) -> Bool {
        guard let requestID, !requestID.isEmpty else { return false }
        return requestIDs.contains(requestID)
    }

    /// The turn ended (or was stopped, or failed).
    public mutating func ended(_ requestID: String?) {
        guard let requestID else { return }
        requestIDs.removeAll { $0 == requestID }
    }

    /// Whether a turn frame is another device's turn: marked `mirror` and
    /// not a request sent from here.
    public func isOthers(_ requestID: String?, live: LiveFields?) -> Bool {
        live?.mirror == true && !contains(requestID)
    }

    public mutating func reset() { requestIDs = [] }
}

/// What a mirrored turn says about itself.
public enum MirrorText {
    /// The device a turn runs on.
    public static func runningOn(_ by: String?) -> String {
        guard let by = clean(by) else { return "Running on another device" }
        return "Running on \(by)"
    }

    /// The notice for a stopped turn. `here`: this device stopped it.
    public static func stopped(by: String?, here: Bool) -> String {
        if here { return "Stopped." }
        guard let by = clean(by) else { return "Stopped on another device." }
        return "Stopped on \(by)."
    }

    /// How long after sending a stop a stopped turn counts as stopped here.
    public static let stopWindow: TimeInterval = 15

    /// Whether this device stopped the turn: it sent a stop for that very
    /// thread just now, and the turn's `by` (who stopped it) is this
    /// app's client name or unknown.
    public static func stoppedHere(by: String?, ownName: String?, stopSentAt: Date?, now: Date = Date()) -> Bool {
        guard let sent = stopSentAt, now.timeIntervalSince(sent) < stopWindow, now >= sent else { return false }
        guard let stopper = clean(by) else { return true }
        return stopper == clean(ownName)
    }

    /// The one notice a stopped turn gets: none when it was stopped here
    /// (the stop's own answer says so), else who stopped it.
    public static func stopNotice(by: String?, here: Bool) -> String? {
        here ? nil : stopped(by: by, here: false)
    }

    /// A catch-up that misses the turn's beginning.
    public static let truncated = "Joined while it was running; the start of this reply comes when it ends."

    /// The size a catch-up cuts a tool event's args and result to (bytes,
    /// at a character boundary, so up to three less).
    public static let toolFieldMax = 2048

    /// A tool event's args or result as a catch-up gave them: a field the
    /// gateway cut (`truncated` on the event, and the field at the cut
    /// size) says so; the thread history has the whole result.
    public static func cut(_ text: String?, truncated: Bool) -> String? {
        guard truncated, let text, text.utf8.count > toolFieldMax - 4 else { return text }
        return text + "\n\u{2026} cut to 2 KiB here; the thread history has it whole"
    }

    /// A client name as shown (it is another device's own words).
    public static func clean(_ by: String?) -> String? {
        let name = (by ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return String(name.prefix(64))
    }
}

/// What became of a message sent while a turn was running.
public enum SteerNote {
    public static let waiting = "Waiting for the running turn"

    public static func text(command: String) -> String? {
        switch command {
        case "queued": return waiting
        case "steered": return "Added to the running turn"
        case "dropped": return "Dropped: the turn was stopped"
        default: return nil
        }
    }
}

/// Plain send or "Interrupt and send".
public enum SendChoice {
    /// "Interrupt and send" is offered only on a live connection, while a
    /// turn runs in the thread (here or on another device), and only for
    /// text that would interrupt: not an empty message box (the gateway
    /// refuses an empty interrupt; Stop stops without one), not a slash
    /// command and not an approval reply (the gateway handles those as
    /// themselves and stops nothing).
    public static func offersInterrupt(live: Bool, busy: Bool, busyElsewhere: Bool, text: String) -> Bool {
        live && (busy || busyElsewhere) && interrupts(text)
    }

    /// The `mode` a message goes with: `interrupt` only on a live
    /// connection and only for text that interrupts.
    public static func mode(interrupt: Bool, live: Bool, text: String) -> String? {
        interrupt && live && interrupts(text) ? ChatMode.interrupt : nil
    }

    /// The Send button's name while a turn runs: a live gateway adds the
    /// message to the running turn; otherwise it waits behind it.
    public static func sendLabel(running: Bool, live: Bool) -> String {
        guard running else { return "Send" }
        return live ? "Add to the running turn" : "Send (waits for the running turn)"
    }

    /// Text that an interrupt carries: a message, not a command or an
    /// approval reply.
    public static func interrupts(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !SlashCommands.isCommand(trimmed) && ApprovalReply.parse(trimmed) == nil
    }
}

/// An approval reply as the gateway reads it ("yes AB12CD", "no ab12cd",
/// "/approve AB12CD"): a code of six letters and digits, mixed.
public enum ApprovalReply {
    public static func parse(_ text: String) -> (approve: Bool, code: String)? {
        let pattern = #"^\s*/?(yes|y|approve|no|n|deny|reject|cancel)[\s:_-]+([A-Za-z0-9]{6})\s*[.!]?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let verbRange = Range(match.range(at: 1), in: text), let codeRange = Range(match.range(at: 2), in: text)
        else { return nil }
        let code = String(text[codeRange])
        guard code.contains(where: \.isLetter), code.contains(where: \.isNumber) else { return nil }
        let verb = text[verbRange].lowercased()
        return (["yes", "y", "approve"].contains(verb), code.uppercased())
    }

    /// The reply a card sends.
    public static func text(approve: Bool, code: String) -> String {
        (approve ? "yes " : "no ") + code
    }
}
