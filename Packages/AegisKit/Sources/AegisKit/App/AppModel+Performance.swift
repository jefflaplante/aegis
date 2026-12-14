import AegisCore
import Foundation
import os

/// What the model keeps to measure itself (`Perf`): the turns streaming
/// now, the text waiting for its flush, and the last few finished turns
/// for the Diagnostics view. Nothing here is published: measuring a frame
/// never redraws anything.
@MainActor
final class PerfState {
    var timeline = StreamTimeline()
    /// The signpost interval of each turn under way, while one is being
    /// recorded.
    var turnIntervals: [String: OSSignpostIntervalState] = [:]
    /// When the oldest streamed text now waiting arrived (0: none waits),
    /// and how many deltas wait with it.
    var waitingSince: UInt64 = 0
    var waitingDeltas = 0
    /// When each request still waiting for its answer was sent, on the
    /// registry's clock (beside `RequestClock`, which keeps the time of
    /// day for its timeouts).
    var requestSent: [String: UInt64] = [:]
    /// The request an answer just arrived for, and when it was sent.
    var answered: (requestID: String, sent: UInt64)?
}

extension AppModel {
    // MARK: The stream

    /// Every frame on its way to its thread (`route`): the stream's frames
    /// are timed, the rest pass. A delta costs the turn found among the
    /// few under way and, where the gateway stamps its frames, one
    /// histogram observation.
    func perfObserve(_ frame: Inbound) {
        switch frame {
        case .streamDelta(let f):
            let now = Perf.registry.now()
            let delta = perf.timeline.delta(
                f.requestID, gatewayMS: f.timing?.tMS, replay: f.live?.catchup == true, now: now, into: Perf.registry)
            if delta.first { Perf.event(Perf.stream, "FirstText", ms: delta.firstTextMS ?? 0) }
        case .streamStart(let f):
            let waited = perf.timeline.started(
                f.requestID, timing: f.timing, replay: f.live?.catchup == true, now: Perf.registry.now(),
                into: Perf.registry)
            if Perf.stream.isEnabled {
                if let earlier = perf.turnIntervals[f.requestID] { Perf.stream.endInterval("StreamTurn", earlier, "restarted") }
                perf.turnIntervals[f.requestID] = Perf.stream.beginInterval(
                    "StreamTurn", id: Perf.stream.makeSignpostID(), "send_to_start_ms=\(waited ?? 0)")
            }
        case .streamEnd(let f):
            let record = perf.timeline.ended(
                f.requestID, gatewayMS: f.timing?.tMS, now: Perf.registry.now(), into: Perf.registry)
            if let state = perf.turnIntervals.removeValue(forKey: f.requestID) {
                Perf.stream.endInterval(
                    "StreamTurn", state,
                    "deltas=\(record?.deltas ?? 0) client_ms=\(record?.clientMS ?? 0) gateway_ms=\(record?.gatewayMS ?? 0) worst_jitter_ms=\(record?.worstJitterMS ?? 0)")
            }
        default:
            break
        }
    }

    /// A message is being handed to the socket.
    func perfSent(_ requestID: String) {
        perf.timeline.sent(requestID, now: Perf.registry.now())
    }

    /// The connection's state changed: turns under way are no longer
    /// followed once it is not online.
    func perfConnection(_ state: ConnectionState) {
        guard state != .online else { return }
        perf.timeline.connectionLost()
        for state in perf.turnIntervals.values { Perf.stream.endInterval("StreamTurn", state, "connection lost") }
        perf.turnIntervals.removeAll()
        perf.waitingSince = 0
        perf.waitingDeltas = 0
    }

    /// Streamed text was added to what waits for the next flush.
    func perfDeltaWaits() {
        if perf.waitingSince == 0 { perf.waitingSince = Perf.registry.now() }
        perf.waitingDeltas += 1
    }

    /// A flush with text in it begins: how long the oldest of it waited.
    func perfFlushBegan() -> Perf.Token {
        if perf.waitingSince != 0 { Perf.registry.record(.streamFlushWait, since: perf.waitingSince) }
        return Perf.begin(.streamFlush)
    }

    /// The flush put its text in its rows and the transcript published.
    func perfFlushEnded(_ token: Perf.Token, bytes: Int) {
        Perf.registry.record(.streamFlushDeltas, Double(perf.waitingDeltas))
        Perf.end(token, size: bytes, count: perf.waitingDeltas)
        perf.waitingSince = 0
        perf.waitingDeltas = 0
    }

    // MARK: History

    /// A request that waits for an answer is being sent.
    func perfRequestSent(_ requestID: String) {
        perf.requestSent[requestID] = Perf.registry.now()
    }

    /// An answer arrived for a tracked request: when it was sent is kept
    /// for whoever applies the answer next (`perfHistoryApplied`).
    func perfRequestAnswered(_ requestID: String) {
        perf.answered = perf.requestSent.removeValue(forKey: requestID).map { (requestID, $0) }
    }

    /// A request failed or ran out of time, or (nil) the connection went
    /// and none is waited for.
    func perfRequestsOver(_ requestID: String?) {
        if let requestID { perf.requestSent[requestID] = nil } else { perf.requestSent.removeAll() }
    }

    /// A history page's rows are in the transcript.
    func perfHistoryApplied(_ page: ThreadHistoryIn) {
        defer { perf.answered = nil }
        Perf.registry.record(.historyPageRows, Double(page.messages.count))
        guard let answered = perf.answered, answered.requestID == page.requestID else { return }
        let elapsed = Perf.registry.record(.historyPage, since: answered.sent)
        Perf.event(Perf.history, "HistoryPage", ms: elapsed, count: page.messages.count)
    }

    /// After a reconnect: how many threads were read again, of those that
    /// could have been.
    func perfCatchUp(read: Int, of candidates: Int) {
        Perf.count(.historyCatchUpThreads, read, label: .read)
        Perf.count(.historyCatchUpThreads, candidates - read, label: .skipped)
        Perf.event(Perf.history, "CatchUp", count: read)
    }

    // MARK: The interface

    /// Another thread is coming on screen.
    func perfThreadSwitch(to id: String) {
        MainThreadWatch.shared.threadSwitchBegan(threadSwipeEntry?.id == id ? .swipe : .select)
    }

    // MARK: Diagnostics

    /// The last few finished turns, newest first.
    var diagnosticTurns: [TurnRecord] { perf.timeline.recent.reversed() }

    /// Forgets every measurement.
    func resetDiagnostics() {
        Perf.registry.reset()
        perf.timeline.clearRecent()
    }

    /// The metrics as text, then the last turns. The turns' ids are the
    /// gateway's trace ids, said to be correlation ids where they appear;
    /// nothing else here names anything.
    nonisolated static func diagnosticsText(_ snapshot: MetricsSnapshot, turns: [TurnRecord]) -> String {
        var text = snapshot.text
        if !turns.isEmpty {
            text += "# last turns, newest first; correlation_id is the gateway's trace_id, to find the turn in its logs\n"
            text += turns.map { "turn \($0.line)" }.joined(separator: "\n") + "\n"
        }
        return text
    }
}
