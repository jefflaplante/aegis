import Foundation

// A streamed reply measured: how long it took to start, to show its first
// text and to end, and how evenly its frames arrived. Where the gateway
// stamps its frames (`GatewayTiming`), the two clocks are compared by
// intervals only: the gateway's is milliseconds since its process started
// and says nothing about the time of day.

/// The gateway's tracing fields on a turn's stream frames. Both are
/// optional and absent on a gateway that does not send them.
public struct GatewayTiming: Equatable, Sendable {
    /// `trace_id`, on the frame that starts a streamed reply: an opaque
    /// random id that the gateway's logs carry too.
    public var traceID: String?
    /// `t_ms`, on `stream_start`, each `stream_delta` and `stream_end`:
    /// milliseconds on the gateway's monotonic clock since it started.
    public var tMS: Int?

    public init(traceID: String? = nil, tMS: Int? = nil) {
        self.traceID = traceID
        self.tMS = tMS
    }

    /// Ids longer than this are not ids.
    static let traceIDLimit = 128

    /// An id is 1 to 128 of the characters A-Z, a-z, 0-9, "_" and "-".
    /// Anything else is not kept: an id is shown and copied as it came.
    static func isTraceID(_ text: String) -> Bool {
        let bytes = text.utf8
        guard !bytes.isEmpty, bytes.count <= traceIDLimit else { return false }
        return bytes.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x5F || byte == 0x2D
        }
    }

    enum CodingKeys: String, CodingKey {
        case traceID = "trace_id"
        case tMS = "t_ms"
    }

    /// Reads the fields from a frame. Anything of the wrong shape (a
    /// number for the id or one with other characters, text or a negative
    /// number for the time) reads as absent and never fails the frame. Nil
    /// when the frame has neither.
    ///
    /// A key is asked for before it is decoded: a delta carries `t_ms` and
    /// no `trace_id`, and decoding a key that is not there makes and
    /// throws an error for every one of them.
    public static func read(from decoder: Decoder) -> GatewayTiming? {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else { return nil }
        let hasID = c.contains(.traceID)
        let hasTime = c.contains(.tMS)
        guard hasID || hasTime else { return nil }
        var timing = GatewayTiming()
        if hasID, let id = try? c.decode(String.self, forKey: .traceID), isTraceID(id) {
            timing.traceID = id
        }
        if hasTime {
            if let whole = try? c.decode(Int.self, forKey: .tMS) {
                timing.tMS = whole >= 0 ? whole : nil
            } else if let fraction = try? c.decode(Double.self, forKey: .tMS), fraction >= 0, fraction < 1e15 {
                timing.tMS = Int(fraction)
            }
        }
        return timing.traceID == nil && timing.tMS == nil ? nil : timing
    }
}

/// Stream frames that carry the gateway's tracing fields.
public protocol GatewayTimed {
    var timing: GatewayTiming? { get set }
}

/// How much later a frame arrived than the gateway's own spacing of it
/// and the one before: (this device's receive interval) minus (the
/// gateway's send interval). Positive is delivery delay or queueing on the
/// way; negative is a held frame catching up.
public struct FrameJitter: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        /// Nothing to compare: the first stamped frame, or one without a
        /// stamp.
        case none
        /// Milliseconds, signed.
        case jitter(Double)
        /// The gateway's clock went backwards (it restarted): the interval
        /// is not measured, and the next one starts from this frame.
        case reset
    }

    private var lastClient: UInt64?
    private var lastGateway: Int?

    public init() {}

    /// `clientNanos`: this device's monotonic clock when the frame was
    /// received. `gatewayMS`: the frame's `t_ms`.
    public mutating func observe(clientNanos: UInt64, gatewayMS: Int?) -> Step {
        guard let gatewayMS else {
            // A frame without a stamp breaks the chain.
            lastClient = nil
            lastGateway = nil
            return .none
        }
        defer {
            lastClient = clientNanos
            lastGateway = gatewayMS
        }
        guard let lastClient, let lastGateway else { return .none }
        guard gatewayMS >= lastGateway else { return .reset }
        guard clientNanos >= lastClient else { return .none }
        let received = Double(clientNanos - lastClient) / 1_000_000
        return .jitter(received - Double(gatewayMS - lastGateway))
    }
}

/// A finished turn as the diagnostics view lists it.
public struct TurnRecord: Equatable, Sendable {
    /// The gateway's `trace_id`: a correlation id for its logs. Kept in
    /// memory for the last few turns only, and never part of the metrics.
    public var traceID: String?
    public var deltas: Int
    /// stream_start to stream_end here, in milliseconds.
    public var clientMS: Double?
    /// The same on the gateway's clock; nil without stamps or after a
    /// restart mid-turn.
    public var gatewayMS: Double?
    /// Send to first text, for a turn this device sent.
    public var firstTextMS: Double?
    public var worstJitterMS: Double?
    public var clockReset: Bool
    /// Hitches of the main thread while the turn streamed
    /// (`StreamTimeline.hitch`), and the longest of them.
    public var hitches: Int
    public var worstHitchMS: Double?

    public init(
        traceID: String? = nil, deltas: Int, clientMS: Double? = nil, gatewayMS: Double? = nil,
        firstTextMS: Double? = nil, worstJitterMS: Double? = nil, clockReset: Bool = false, hitches: Int = 0,
        worstHitchMS: Double? = nil
    ) {
        self.traceID = traceID
        self.deltas = deltas
        self.clientMS = clientMS
        self.gatewayMS = gatewayMS
        self.firstTextMS = firstTextMS
        self.worstJitterMS = worstJitterMS
        self.clockReset = clockReset
        self.hitches = hitches
        self.worstHitchMS = worstHitchMS
    }
}

/// Follows the turns streaming now and records their numbers.
public struct StreamTimeline: Sendable {
    /// What a delta was, for whoever also marks it elsewhere (signposts).
    public struct Delta: Equatable, Sendable {
        /// The turn's first text: milliseconds since its message was sent,
        /// when this device sent it.
        public var first = false
        public var firstTextMS: Double?
        public var jitterMS: Double?
    }

    /// Finished turns kept for the diagnostics view.
    public static let recentLimit = 8
    /// Turns followed at once; the oldest is forgotten beyond this (a
    /// message that never got a reply).
    static let activeLimit = 16

    private struct Turn: Sendable {
        var requestID: String
        var traceID: String?
        var sentAt: UInt64?
        var startedAt: UInt64?
        var firstTextMS: Double?
        var deltas = 0
        var firstGateway: Int?
        var lastGateway: Int?
        var jitter = FrameJitter()
        var worstJitter: Double?
        var clockReset = false
        var hitches = 0
        var worstHitch: Double?
        /// Sent again from its start after a reconnect or a late join:
        /// the frames come in a burst and time nothing.
        var replayed = false
    }

    private var turns: [Turn] = []
    /// Newest last.
    public private(set) var recent: [TurnRecord] = []
    /// When each of `recent` ended, on the clock its frames were timed by.
    private var recentEnded: [UInt64] = []

    public init() {}

    /// The few turns under way are searched by comparing ids: no hashing
    /// of the id for every delta.
    private func index(_ requestID: String) -> Int? {
        var index = turns.count - 1
        while index >= 0 {
            if turns[index].requestID == requestID { return index }
            index -= 1
        }
        return nil
    }

    private mutating func turn(_ requestID: String) -> Int {
        if let index = index(requestID) { return index }
        if turns.count >= Self.activeLimit { turns.removeFirst() }
        turns.append(Turn(requestID: requestID))
        return turns.count - 1
    }

    /// This device handed a message to the socket.
    public mutating func sent(_ requestID: String, now: UInt64) {
        let index = turn(requestID)
        turns[index].sentAt = now
    }

    /// `stream_start`. Returns the milliseconds since the message was
    /// sent, when this device sent it. `replay`: part of a catch-up.
    @discardableResult
    public mutating func started(
        _ requestID: String, timing: GatewayTiming?, replay: Bool, now: UInt64, into registry: MetricsRegistry
    ) -> Double? {
        let index = turn(requestID)
        if turns[index].startedAt != nil || replay {
            // Sent again from its start: what was measured no longer holds.
            turns[index].replayed = true
        }
        turns[index].startedAt = now
        if let id = timing?.traceID { turns[index].traceID = id }
        guard !turns[index].replayed else { return nil }
        observe(index, gatewayMS: timing?.tMS, now: now, into: registry)
        guard let sent = turns[index].sentAt else { return nil }
        let waited = MetricsRegistry.milliseconds(from: sent, to: now)
        registry.record(.streamSendToStart, waited)
        return waited
    }

    /// `stream_delta`.
    @discardableResult
    public mutating func delta(
        _ requestID: String, gatewayMS: Int?, replay: Bool, now: UInt64, into registry: MetricsRegistry
    ) -> Delta {
        guard let index = index(requestID) else { return Delta() }
        turns[index].deltas += 1
        if replay { turns[index].replayed = true }
        guard !turns[index].replayed else { return Delta() }
        var result = Delta()
        result.jitterMS = observe(index, gatewayMS: gatewayMS, now: now, into: registry)
        if turns[index].deltas == 1 {
            result.first = true
            if let sent = turns[index].sentAt {
                let waited = MetricsRegistry.milliseconds(from: sent, to: now)
                registry.record(.streamFirstText, waited)
                turns[index].firstTextMS = waited
                result.firstTextMS = waited
            }
        }
        return result
    }

    /// `stream_end`: the turn's totals are recorded and it joins `recent`.
    /// Nil for a turn that was not being followed.
    @discardableResult
    public mutating func ended(
        _ requestID: String, gatewayMS: Int?, now: UInt64, into registry: MetricsRegistry
    ) -> TurnRecord? {
        guard let index = index(requestID) else { return nil }
        if !turns[index].replayed { observe(index, gatewayMS: gatewayMS, now: now, into: registry) }
        let turn = turns.remove(at: index)
        var record = TurnRecord(
            traceID: turn.traceID, deltas: turn.deltas, clientMS: nil, gatewayMS: nil, firstTextMS: turn.firstTextMS,
            worstJitterMS: turn.worstJitter, clockReset: turn.clockReset, hitches: turn.hitches,
            worstHitchMS: turn.worstHitch)
        registry.record(.streamDeltasPerTurn, Double(turn.deltas))
        if !turn.replayed {
            if let started = turn.startedAt {
                let lasted = MetricsRegistry.milliseconds(from: started, to: now)
                registry.record(.streamDuration, lasted)
                record.clientMS = lasted
            }
            if !turn.clockReset, let first = turn.firstGateway, let last = turn.lastGateway, last >= first {
                registry.record(.streamGatewayDuration, Double(last - first))
                record.gatewayMS = Double(last - first)
            }
            if let worst = turn.worstJitter { registry.record(.streamJitterWorst, worst) }
        }
        recent.append(record)
        recentEnded.append(now)
        if recent.count > Self.recentLimit {
            recentEnded.removeFirst(recent.count - Self.recentLimit)
            recent.removeFirst(recent.count - Self.recentLimit)
        }
        return record
    }

    /// A reply streams now: a `stream_start` arrived and its `stream_end`
    /// has not.
    public var streaming: Bool { turns.contains { $0.startedAt != nil } }

    /// The turns streaming now, as far as they have come, oldest first. A
    /// hitch counted in `main_hitch_streaming_ms` is on one of these or on
    /// a turn of `recent`: with them the two counts can be added up. A
    /// reply in a thread that is not on screen is one of them too.
    public var underWay: [TurnRecord] {
        turns.filter { $0.startedAt != nil }.map {
            TurnRecord(
                traceID: $0.traceID, deltas: $0.deltas, firstTextMS: $0.firstTextMS, worstJitterMS: $0.worstJitter,
                clockReset: $0.clockReset, hitches: $0.hitches, worstHitchMS: $0.worstHitch)
        }
    }

    /// The main thread was kept for `ms` by one pass of its run loop,
    /// which began at `start` (on the clock the frames are timed by) and
    /// is ending now. True when the pass overlaps a streamed reply: a turn
    /// between its `stream_start` and its `stream_end` now, which started
    /// before the pass or in it, or one whose `stream_end` came in the
    /// pass. Then it is recorded as `main_hitch_streaming_ms` and counted
    /// on each of those turns.
    ///
    /// Called for a hitch only, which is rare: a delta costs nothing here.
    @discardableResult
    public mutating func hitch(_ ms: Double, passFrom start: UInt64, into registry: MetricsRegistry) -> Bool {
        var overlaps = false
        for index in turns.indices where turns[index].startedAt != nil {
            overlaps = true
            turns[index].hitches += 1
            if ms > (turns[index].worstHitch ?? -1) { turns[index].worstHitch = ms }
        }
        // The newest are last: stop at the first that ended before the pass.
        var index = recent.count - 1
        while index >= 0, recentEnded[index] >= start {
            overlaps = true
            recent[index].hitches += 1
            if ms > (recent[index].worstHitchMS ?? -1) { recent[index].worstHitchMS = ms }
            index -= 1
        }
        if overlaps { registry.record(.mainHitchStreaming, ms) }
        return overlaps
    }

    /// The turn's stream is over without a `stream_end`: it was stopped
    /// (the gateway sends no `stream_end` for a cancelled request) or
    /// failed. It is no longer followed and nothing of it is recorded: a
    /// reply cut short has no duration to compare with a whole one, and a
    /// turn left here would count as streaming, with every later hitch
    /// taken for one of its own, until the connection dropped. True when
    /// it was followed. Frames of it that still arrive are not counted.
    @discardableResult
    public mutating func dropped(_ requestID: String) -> Bool {
        guard let index = index(requestID) else { return false }
        turns.remove(at: index)
        return true
    }

    /// The connection dropped: turns under way end elsewhere, or come
    /// again as a catch-up.
    public mutating func connectionLost() {
        turns.removeAll()
    }

    /// Forgets the finished turns (the diagnostics view's Reset).
    public mutating func clearRecent() {
        recent.removeAll()
        recentEnded.removeAll()
    }

    /// One stamped frame of a turn: its jitter against the frame before,
    /// recorded when the frame was late (an early one is a held frame
    /// catching up, already counted as the delay of the one before).
    @discardableResult
    private mutating func observe(_ index: Int, gatewayMS: Int?, now: UInt64, into registry: MetricsRegistry) -> Double? {
        let step = turns[index].jitter.observe(clientNanos: now, gatewayMS: gatewayMS)
        if let gatewayMS {
            if turns[index].firstGateway == nil { turns[index].firstGateway = gatewayMS }
            turns[index].lastGateway = gatewayMS
        }
        switch step {
        case .none:
            return nil
        case .reset:
            turns[index].clockReset = true
            registry.add(.streamClockResets)
            return nil
        case .jitter(let signed):
            let late = max(0, signed)
            registry.record(.streamJitter, late)
            if late > (turns[index].worstJitter ?? -1) { turns[index].worstJitter = late }
            return late
        }
    }
}

extension TurnRecord {
    /// One line for the diagnostics view and its copied text. The id is
    /// named for what it is: a correlation id, not a measurement.
    public var line: String {
        var parts = ["correlation_id=\(traceID ?? "none")", "deltas=\(deltas)"]
        if let clientMS { parts.append("client_ms=\(MetricsSnapshot.number(clientMS))") }
        if let gatewayMS { parts.append("gateway_ms=\(MetricsSnapshot.number(gatewayMS))") }
        if let firstTextMS { parts.append("first_text_ms=\(MetricsSnapshot.number(firstTextMS))") }
        if let worstJitterMS { parts.append("worst_jitter_ms=\(MetricsSnapshot.number(worstJitterMS))") }
        if clockReset { parts.append("gateway_clock_reset=1") }
        parts.append("hitches=\(hitches)")
        if let worstHitchMS { parts.append("worst_hitch_ms=\(MetricsSnapshot.number(worstHitchMS))") }
        return parts.joined(separator: " ")
    }
}

extension Inbound {
    /// The frame's type as a fixed label for metrics.
    public var metricLabel: MetricLabel {
        switch self {
        case .streamStart: return .streamStart
        case .streamDelta: return .streamDelta
        case .streamEnd: return .streamEnd
        case .toolEvent: return .toolEvent
        case .entityState: return .entityState
        case .surfaceOp: return .surfaceOp
        case .threadHistory: return .threadHistory
        case .threadOp: return .threadOp
        case .sessionInfo: return .sessionInfo
        default: return .otherFrame
        }
    }
}
