import Foundation

/// Gathers the text of streaming replies so the interface is redrawn a few
/// dozen times a second and not once per token. Text is kept per request
/// until it is drained: at once when nothing was shown for a while (the
/// first words of a reply are not held back), otherwise when the interval
/// since the last drain is over. Whoever holds this drains it before
/// anything else touches a reply, so text and other frames keep their order.
///
/// The drain that is due is the holder's to run (a timer). A timer runs
/// when its thread is free, which is not when text arrives in a burst: so
/// text that arrives after the time a drain was due asks for it at once
/// (`flushNow`), and waiting text is held past its time only while nothing
/// arrives at all.
///
/// `Owner` is where a request's text goes (the thread's transcript); it is
/// handed back with the text.
public struct StreamCoalescer<Owner> {
    public struct Chunk {
        public let requestID: String
        public let owner: Owner
        public let text: String
    }

    /// What to do after adding text.
    public enum Step: Equatable {
        /// Drain now.
        case flushNow
        /// Drain after this many seconds.
        case flush(after: TimeInterval)
        /// Nothing: a drain is already due.
        case wait
    }

    /// At most one drain per interval: 40 ms is 25 a second.
    public static var defaultInterval: TimeInterval { 0.04 }

    public let interval: TimeInterval
    private var pending: [String: (owner: Owner, text: String)] = [:]
    private var order: [String] = []
    private var lastDrain: Date?
    /// When the drain that is due was asked for; nil when none is.
    private var dueAt: Date?

    public init(interval: TimeInterval = StreamCoalescer.defaultInterval) {
        self.interval = interval
    }

    public var isEmpty: Bool { order.isEmpty }

    public mutating func add(_ text: String, requestID: String, owner: Owner, now: Date) -> Step {
        guard !text.isEmpty else { return .wait }
        // Text already waiting has a drain due.
        let due = !order.isEmpty
        if pending[requestID] == nil {
            pending[requestID] = (owner, text)
            order.append(requestID)
        } else {
            pending[requestID]?.text.append(text)
        }
        if due {
            // The drain's time has come and it has not run: now.
            if let dueAt, now >= dueAt { return .flushNow }
            return .wait
        }
        guard let lastDrain else { return .flushNow }
        let since = now.timeIntervalSince(lastDrain)
        // A clock set back does not hold text longer than one interval.
        if since >= interval || since < 0 { return .flushNow }
        dueAt = now.addingTimeInterval(interval - since)
        return .flush(after: interval - since)
    }

    /// Everything waiting, each request's text in one piece, in the order
    /// the requests first had text.
    public mutating func drain(now: Date) -> [Chunk] {
        guard !order.isEmpty else { return [] }
        let chunks = order.compactMap { id in
            pending[id].map { Chunk(requestID: id, owner: $0.owner, text: $0.text) }
        }
        pending.removeAll()
        order.removeAll()
        dueAt = nil
        lastDrain = now
        return chunks
    }
}

/// How long streamed text waited for its flush, and how late the flush
/// was. Times are monotonic nanoseconds (`MetricsRegistry.now`), handed in.
///
/// Only text starts the wait: a delta with none, a tool event or any other
/// frame does not. The wait runs from the first text of a batch arriving
/// to its flush beginning. The flush has a time it is due at (at once, or
/// what is left of the redraw interval); what it began after that is how
/// late it was: the timer running late, or the main thread busy with
/// something else.
public struct StreamFlushClock: Sendable {
    /// One flush that had text in it.
    public struct Flush: Equatable, Sendable {
        /// First text waiting to the flush beginning.
        public var waitMS: Double
        /// The flush beginning after it was due; 0 when on time or early
        /// (another frame asked for it first).
        public var lateMS: Double
        /// `stream_delta` frames with text gathered into it.
        public var deltas: Int
    }

    private var since: UInt64 = 0
    private var dueAt: UInt64 = 0
    private var has = false
    /// Deltas with text that wait. Counted by whoever adds text
    /// (`counted`), so a delta costs an increment.
    public private(set) var deltas = 0

    public init() {}

    /// Text waits already: the next delta is only counted.
    public var waiting: Bool { has }

    /// One more delta with text joined what waits.
    public mutating func counted() {
        deltas += 1
    }

    /// The first text of a batch arrived at `now`; its flush is due
    /// `dueIn` seconds later (0: at once). Nothing changes when text
    /// waits already: the batch keeps its start and its time.
    public mutating func began(now: UInt64, dueIn: Double) {
        guard !has else { return }
        has = true
        since = now
        let nanos = max(0, dueIn) * 1_000_000_000
        dueAt = now &+ UInt64(min(nanos, 3.6e12))
    }

    /// The flush begins at `now`. Nil when no text was waiting.
    public mutating func flushed(now: UInt64) -> Flush? {
        defer { reset() }
        guard has else { return nil }
        return Flush(
            waitMS: MetricsRegistry.milliseconds(from: since, to: now),
            lateMS: now > dueAt ? MetricsRegistry.milliseconds(from: dueAt, to: now) : 0,
            deltas: deltas)
    }

    /// Nothing waits (the connection dropped).
    public mutating func reset() {
        has = false
        since = 0
        dueAt = 0
        deltas = 0
    }
}
