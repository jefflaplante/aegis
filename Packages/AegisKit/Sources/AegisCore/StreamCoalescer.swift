import Foundation

/// Gathers the text of streaming replies so the interface is redrawn a few
/// dozen times a second and not once per token. Text is kept per request
/// until it is drained: at once when nothing was shown for a while (the
/// first words of a reply are not held back), otherwise when the interval
/// since the last drain is over. Whoever holds this drains it before
/// anything else touches a reply, so text and other frames keep their order.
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
        if due { return .wait }
        guard let lastDrain else { return .flushNow }
        let since = now.timeIntervalSince(lastDrain)
        // A clock set back does not hold text longer than one interval.
        if since >= interval || since < 0 { return .flushNow }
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
        lastDrain = now
        return chunks
    }
}
