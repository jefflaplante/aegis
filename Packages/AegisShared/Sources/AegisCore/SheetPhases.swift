import Foundation

/// The opening of a plugin's sheet, timed from the tap to the sheet being
/// drawn, in parts that say where a slow one was: this device before the
/// request left, the way there and back, the answer waiting for the main
/// thread, or the drawing. As `RequestPhases` does for a history page.
///
/// One sheet is opened at a time, so one is followed: asking for another
/// ends the one before. Asked, handled and drawn are on the main actor;
/// sent and received are stamped by the socket's own tasks. Times are
/// monotonic nanoseconds. The request id is kept only while the sheet is
/// opening; nothing here says which sheet it was.
public final class SheetPhases: @unchecked Sendable {
    public enum Outcome: String, Equatable, Sendable {
        case opened, failed
        case noAnswer = "no_answer"
        /// Closed, or another asked for, before it was drawn.
        case closed

        var label: MetricLabel {
            switch self {
            case .opened: return .opened
            case .failed: return .failed
            case .noAnswer: return .noAnswer
            case .closed: return .closed
            }
        }
    }

    /// What happened while a sheet whose answer was taken up had not been
    /// built with it: who was late, the word that something changed or the
    /// building.
    public struct Wait: Equatable, Sendable {
        /// Times the model said it changed, the answer's own included.
        public var changes = 0
        /// Times the whole interface was built.
        public var redraws = 0
        /// Times the sheet's view was built and still had no contents: as
        /// if nothing had been answered (`stale`), or knowing the sheet
        /// and not finding its contents (`missing`).
        public var stale = 0
        public var missing = 0
        /// The last of `changes` to the sheet built with its contents.
        /// Small after a long wait: that change is what ended it. As long
        /// as the wait: nothing was lost and the building came late.
        public var lastChangeMS: Double?

        public init(changes: Int = 0, redraws: Int = 0, stale: Int = 0, missing: Int = 0, lastChangeMS: Double? = nil) {
            self.changes = changes
            self.redraws = redraws
            self.stale = stale
            self.missing = missing
            self.lastChangeMS = lastChangeMS
        }
    }

    /// One opening that is over. A part it did not get to is nil.
    public struct Record: Equatable, Sendable {
        /// When the tap was handled, by the wall clock: what to look for in
        /// the gateway's log.
        public var at: Date
        /// How long the app had been running then, sleep not counted.
        public var uptimeS: Double
        public var outcome: Outcome
        /// The system's stamp on the click or key to the app handling it.
        /// Nil where that is not known.
        public var tapWaitMS: Double?
        public var queueMS: Double?
        public var roundTripMS: Double?
        public var mainWaitMS: Double?
        /// The answer taken up to the sheet's view being built with what it
        /// holds, and to that being in the window. An opening that has the
        /// one and not the other, or neither, had its answer and did not
        /// show it.
        public var buildMS: Double?
        public var drawMS: Double?
        /// What went on between the answer taken up and the view built with
        /// it. Nil where the answer was not taken up.
        public var wait: Wait?
        /// For one that was given up on: how long after that its answer was
        /// read after all.
        public var lateMS: Double?
        /// Tap handled to the end: the four parts above it together for a
        /// sheet that opened.
        public var totalMS: Double
        public var bytes: Int?

        /// For the copied text: numbers and a fixed word, nothing else.
        public var line: String {
            func ms(_ name: String, _ value: Double?) -> String? {
                value.map { "\(name)=" + String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), $0) }
            }
            return [
                "at=" + at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)),
                "up_s=\(Int(uptimeS))", "outcome=\(outcome.rawValue)", ms("tap_wait_ms", tapWaitMS),
                ms("queue_ms", queueMS), ms("round_trip_ms", roundTripMS), ms("main_wait_ms", mainWaitMS),
                ms("build_ms", buildMS), ms("draw_ms", drawMS), ms("total_ms", totalMS),
                ms("answer_late_ms", lateMS), bytes.map { "bytes=\($0)" },
                wait.map { "changes=\($0.changes) redraws=\($0.redraws) stale=\($0.stale) missing=\($0.missing)" },
                ms("last_change_ms", wait?.lastChangeMS),
            ].compactMap { $0 }.joined(separator: " ")
        }
    }

    /// Openings kept for the copied text.
    static let recentLimit = 10

    private struct Entry {
        var requestID: String
        var at: Date
        var uptimeS: Double
        var tapWaitMS: Double?
        var asked: UInt64
        var sent: UInt64?
        var received: UInt64?
        var handled: UInt64?
        var built: UInt64?
        var bytes: Int?
        var wait = Wait()
        var lastChange: UInt64?
    }

    private let registry: MetricsRegistry
    private let lock = NSLock()
    private var current: Entry?
    private var kept: [Record] = []
    /// The last one given up on, for an answer that comes after all.
    private var givenUp: (requestID: String, at: Date, now: UInt64)?

    public init(registry: MetricsRegistry = .shared) { self.registry = registry }

    /// The last openings that are over, oldest first.
    public var recent: [Record] { lock.withLock { kept } }

    public func clearRecent() { lock.withLock { kept = [] } }

    /// The tap was handled and the request is about to be sent.
    public func asked(_ requestID: String, now: UInt64, at: Date, uptimeS: Double, tapWaitMS: Double? = nil) {
        end(nil, .closed, now: now)
        lock.withLock {
            current = Entry(requestID: requestID, at: at, uptimeS: uptimeS, tapWaitMS: tapWaitMS, asked: now)
        }
    }

    /// The socket took the request's frame.
    public func sent(_ requestID: String, now: UInt64) {
        lock.withLock {
            if current?.requestID == requestID, current?.sent == nil { current?.sent = now }
        }
    }

    /// The answer's frame was read from the socket. One that was given up
    /// on is told how late it was; nothing for any other that is not
    /// waited for.
    public func received(_ requestID: String, now: UInt64, bytes: Int) {
        lock.withLock {
            if let late = givenUp, late.requestID == requestID {
                givenUp = nil
                if let index = kept.lastIndex(where: { $0.outcome == .noAnswer && $0.at == late.at }) {
                    kept[index].lateMS = MetricsRegistry.milliseconds(from: late.now, to: now)
                    kept[index].bytes = bytes
                }
                return
            }
            guard current?.requestID == requestID, current?.received == nil else { return }
            current?.received = now
            current?.bytes = bytes
        }
    }

    /// The main actor took the answer up.
    public func handled(_ requestID: String, now: UInt64) {
        lock.withLock {
            if current?.requestID == requestID, current?.handled == nil { current?.handled = now }
        }
    }

    /// The sheet's view was built with what the answer holds. Called each
    /// time it is; the first counts.
    public func built(_ requestID: String, now: UInt64) {
        lock.withLock {
            if current?.requestID == requestID, current?.handled != nil, current?.built == nil { current?.built = now }
        }
    }

    /// The model said it changed, the whole interface was built, or the
    /// sheet's view was built without contents. Counted while an answer
    /// that was taken up is not built.
    public func changed(now: UInt64) {
        whileWaiting { $0.wait.changes += 1; $0.lastChange = now }
    }

    public func redrawn() { whileWaiting { $0.wait.redraws += 1 } }

    public func builtEmpty(knowsSheet: Bool) {
        whileWaiting { if knowsSheet { $0.wait.missing += 1 } else { $0.wait.stale += 1 } }
    }

    private func whileWaiting(_ note: (inout Entry) -> Void) {
        lock.withLock {
            guard var entry = current, entry.handled != nil, entry.built == nil else { return }
            note(&entry)
            current = entry
        }
    }

    /// The opening is over; nil: whichever is under way. Nothing for one
    /// that is not followed (any more).
    public func end(_ requestID: String?, _ outcome: Outcome, now: UInt64) {
        let record: Record? = lock.withLock {
            guard let entry = current, requestID == nil || entry.requestID == requestID else { return nil }
            current = nil
            let record = Self.record(entry, outcome, now: now)
            kept.append(record)
            if outcome == .noAnswer { givenUp = (entry.requestID, entry.at, now) }
            if kept.count > Self.recentLimit { kept.removeFirst() }
            return record
        }
        guard let record else { return }
        registry.add(.sheetOpens, label: outcome.label)
        if let bytes = record.bytes { registry.record(.sheetOpenBytes, Double(bytes)) }
        // The times are of sheets that opened: each has every part, and the
        // four add up to the whole.
        guard outcome == .opened else { return }
        registry.record(.sheetOpen, record.totalMS)
        for (metric, value) in [
            (Metric.sheetOpenTapWait, record.tapWaitMS), (.sheetOpenQueue, record.queueMS),
            (.sheetOpenRoundTrip, record.roundTripMS), (.sheetOpenMainWait, record.mainWaitMS),
            (.sheetOpenBuild, record.buildMS), (.sheetOpenDraw, record.drawMS),
        ] {
            if let value { registry.record(metric, value) }
        }
    }

    /// A moment that was not seen takes the one after it, as in
    /// `RequestPhases`: the socket says it took a frame after the fact, and
    /// the answer may have been read by then.
    private static func record(_ entry: Entry, _ outcome: Outcome, now: UInt64) -> Record {
        let end = max(now, entry.asked)
        var record = Record(
            at: entry.at, uptimeS: entry.uptimeS, outcome: outcome, tapWaitMS: entry.tapWaitMS,
            totalMS: MetricsRegistry.milliseconds(from: entry.asked, to: end), bytes: entry.bytes)
        let handled = entry.handled.map { min(max($0, entry.asked), end) }
        let received = (entry.received ?? handled).map { min(max($0, entry.asked), handled ?? end) }
        let sent = (entry.sent ?? received).map { min(max($0, entry.asked), received ?? end) }
        if let sent { record.queueMS = MetricsRegistry.milliseconds(from: entry.asked, to: sent) }
        if let sent, let received { record.roundTripMS = MetricsRegistry.milliseconds(from: sent, to: received) }
        if let received, let handled { record.mainWaitMS = MetricsRegistry.milliseconds(from: received, to: handled) }
        if let handled, let built = entry.built {
            record.buildMS = MetricsRegistry.milliseconds(from: handled, to: min(built, end))
        }
        if handled != nil {
            record.wait = entry.wait
            if let last = entry.lastChange, let built = entry.built {
                record.wait?.lastChangeMS = MetricsRegistry.milliseconds(from: last, to: max(last, built))
            }
        }
        if let handled, outcome == .opened { record.drawMS = MetricsRegistry.milliseconds(from: handled, to: end) }
        return record
    }
}
