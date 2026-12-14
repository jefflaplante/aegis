import Foundation

/// A request that waits for an answer, timed in three parts: on the device
/// before it is on the socket, the round trip, and the answer waiting to
/// be applied. One number for all three cannot say whether a slow page was
/// the device, the way there and back, or the main thread.
///
/// The four moments are taken where they happen. Asked and applied are on
/// the main actor; sent and received are not (the socket's own tasks), so
/// that a busy main actor shows up in the first and the last part and not
/// in the round trip. Times are monotonic nanoseconds
/// (`MetricsRegistry.now`), handed in. Request ids are kept only while the
/// request waits and are never part of a metric.
public final class RequestPhases: @unchecked Sendable {
    public struct Phases: Equatable, Sendable {
        /// Asked for to written to the socket: the hop off the main actor,
        /// encoding, and the socket taking the frame.
        public var queueMS: Double
        /// Written to the socket to the answer's frame read from it: the
        /// way there, the gateway's work and its queue, the way back.
        public var roundTripMS: Double
        /// The answer's frame read to its rows being in the transcript:
        /// decoding, waiting for the main actor behind whatever it was
        /// doing, and the merge.
        public var applyMS: Double
        /// Asked for to applied: the three together.
        public var totalMS: Double
    }

    /// Requests followed at once; the oldest is forgotten beyond this.
    static let limit = 64

    private struct Entry {
        var asked: UInt64
        var sent: UInt64?
        var received: UInt64?
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    public init() {}

    /// The request is about to be handed to the socket.
    public func asked(_ requestID: String, now: UInt64) {
        lock.withLock {
            if entries.count >= Self.limit, entries[requestID] == nil,
               let oldest = entries.min(by: { $0.value.asked < $1.value.asked })?.key {
                entries[oldest] = nil
            }
            entries[requestID] = Entry(asked: now)
        }
    }

    /// The socket took the request's frame.
    public func sent(_ requestID: String, now: UInt64) {
        lock.withLock {
            if entries[requestID]?.sent == nil { entries[requestID]?.sent = now }
        }
    }

    /// The answer's frame was read from the socket. Costs a lookup for an
    /// answer nobody follows.
    public func received(_ requestID: String, now: UInt64) {
        lock.withLock {
            if entries[requestID]?.received == nil { entries[requestID]?.received = now }
        }
    }

    /// The answer is applied: the request's parts, and it is forgotten.
    /// Nil for a request that was not followed.
    ///
    /// A moment that was not seen takes the one after it, so the parts
    /// always add up to the whole: an answer read before the socket said
    /// the request was written (it says so after the fact) has no round
    /// trip to tell apart from the queue.
    public func applied(_ requestID: String, now: UInt64) -> Phases? {
        guard let entry = lock.withLock({ entries.removeValue(forKey: requestID) }) else { return nil }
        let end = max(now, entry.asked)
        let received = min(max(entry.received ?? end, entry.asked), end)
        let sent = min(max(entry.sent ?? received, entry.asked), received)
        return Phases(
            queueMS: MetricsRegistry.milliseconds(from: entry.asked, to: sent),
            roundTripMS: MetricsRegistry.milliseconds(from: sent, to: received),
            applyMS: MetricsRegistry.milliseconds(from: received, to: end),
            totalMS: MetricsRegistry.milliseconds(from: entry.asked, to: end))
    }

    /// The request failed, ran out of time or was answered by something
    /// that is not measured; nil: the connection went and none waits.
    public func forget(_ requestID: String?) {
        lock.withLock {
            if let requestID { entries[requestID] = nil } else { entries.removeAll() }
        }
    }

    /// Requests followed now.
    public var count: Int { lock.withLock { entries.count } }
}
