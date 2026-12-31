import AegisCore
import AegisScene
import Foundation
import os
#if canImport(AppKit)
import AppKit
#endif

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
    /// The streamed text now waiting for its flush: since when, when the
    /// flush is due, and how many deltas wait (AegisCore).
    var flushClock = StreamFlushClock()
    /// What the flush under way gathered.
    var flushing: StreamFlushClock.Flush?
    /// When the model was made, which is when the app was launched.
    let launched = Perf.registry.now()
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

    /// A reply stopped streaming without a `stream_end` (stopped, failed):
    /// its turn is no longer followed, and nothing is recorded for it.
    func perfTurnDropped(_ requestID: String) {
        guard perf.timeline.dropped(requestID) else { return }
        if let state = perf.turnIntervals.removeValue(forKey: requestID) {
            Perf.stream.endInterval("StreamTurn", state, "no stream_end")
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
        perf.flushClock.reset()
        perf.flushing = nil
    }

    /// Streamed text was added to what waits for the next flush, which
    /// `step` says is due now, after a delay, or already asked for. The
    /// clock is read for the first text of a batch only.
    func perfDeltaWaits(_ step: StreamCoalescer<Transcript>.Step) {
        if !perf.flushClock.waiting {
            var dueIn = 0.0
            if case .flush(let delay) = step { dueIn = delay }
            perf.flushClock.began(now: Perf.registry.now(), dueIn: dueIn)
        }
        perf.flushClock.counted()
    }

    /// A flush with text in it begins: how long the first of it waited,
    /// and how long after it was due.
    func perfFlushBegan() -> Perf.Token {
        perf.flushing = perf.flushClock.flushed(now: Perf.registry.now())
        if let flush = perf.flushing {
            Perf.registry.record(.streamFlushWait, flush.waitMS)
            Perf.registry.record(.streamFlushLate, flush.lateMS)
        }
        return Perf.begin(.streamFlush)
    }

    /// The flush put its text in its rows and the transcript published.
    func perfFlushEnded(_ token: Perf.Token, bytes: Int) {
        let deltas = perf.flushing?.deltas ?? 0
        perf.flushing = nil
        Perf.registry.record(.streamFlushDeltas, Double(deltas))
        Perf.end(token, size: bytes, count: deltas)
    }

    // MARK: History

    /// A request that waits for an answer is being sent (`RequestPhases`:
    /// the socket says when it took it, and when the answer was read).
    func perfRequestAsked(_ requestID: String) {
        Perf.requests.asked(requestID, now: Perf.registry.now())
    }

    /// A request failed, ran out of time or was answered by something
    /// that is not timed, or (nil) the connection went and none is waited
    /// for.
    func perfRequestsOver(_ requestID: String?) {
        Perf.requests.forget(requestID)
    }

    /// A history page's rows are in the transcript: the whole of it, and
    /// its three parts.
    func perfHistoryApplied(_ page: ThreadHistoryIn) {
        Perf.registry.record(.historyPageRows, Double(page.messages.count))
        HangTrail.shared.note("history page of \(page.messages.count) rows put in; the thread on screen has \(items.count)")
        guard let phases = Perf.requests.applied(page.requestID, now: Perf.registry.now()) else { return }
        Perf.registry.record(.historyPage, phases.totalMS)
        Perf.registry.record(.historyPageQueue, phases.queueMS)
        Perf.registry.record(.historyPageRoundTrip, phases.roundTripMS)
        Perf.registry.record(.historyPageApply, phases.applyMS)
        Perf.event(Perf.history, "HistoryPage", ms: phases.totalMS, count: page.messages.count)
    }

    /// After a reconnect: how many threads were read again, of those that
    /// could have been.
    func perfCatchUp(read: Int, of candidates: Int) {
        Perf.count(.historyCatchUpThreads, read, label: .read)
        Perf.count(.historyCatchUpThreads, candidates - read, label: .skipped)
        Perf.event(Perf.history, "CatchUp", count: read)
    }

    // MARK: Sheets

    /// A sheet is being asked for (`SheetPhases`: the socket says when it
    /// took the request, and when the answer was read).
    func perfSheetAsked(_ requestID: String) {
        let now = Perf.registry.now()
        Perf.sheets.asked(
            requestID, now: now, at: Date(), uptimeS: MetricsRegistry.milliseconds(from: perf.launched, to: now) / 1000,
            tapWaitMS: Self.tapWaitMS(now: now))
    }

    /// How long ago the click or key being handled was made, by the
    /// system's stamp on it, so that one that waited behind a busy main
    /// thread shows. Mac only: UIKit does not say which event is handled.
    private static func tapWaitMS(now: UInt64) -> Double? {
        #if canImport(AppKit)
        guard let event = NSApp?.currentEvent, [.leftMouseUp, .keyDown].contains(event.type) else { return nil }
        // The last event stays the current one: an old one is not the tap.
        let wait = Double(now) / 1_000_000 - event.timestamp * 1000
        return wait >= 0 && wait < 10_000 ? wait : nil
        #else
        return nil
        #endif
    }

    /// The answer that was waited for is being taken up: a refusal ends
    /// there, a sheet when its contents are in the window (`perfSheetShown`).
    func perfSheetHandled(_ frame: SurfaceSheetIn) {
        let id = frame.requestID, now = Perf.registry.now()
        guard frame.ok, frame.sheetID != nil else {
            Perf.sheets.end(id, frame.code == "no_answer" ? .noAnswer : .failed, now: now)
            return
        }
        Perf.sheets.handled(id, now: now)
    }

    /// The contents of the sheet that was asked for by `requestID` are in
    /// the window: it is open at the end of this pass of the main run loop,
    /// which commits them.
    func perfSheetShown(_ requestID: String) {
        MainThreadWatch.shared.atEndOfPass { Perf.sheets.end(requestID, .opened, now: Perf.registry.now()) }
    }

    // MARK: The interface

    /// The main thread was kept for `ms` by a pass of its run loop that
    /// began at `start`: counted apart when a reply was streaming.
    func perfHitch(_ ms: Double, passFrom start: UInt64) {
        if perf.timeline.hitch(ms, passFrom: start, into: Perf.registry) {
            Perf.event(Perf.ui, "MainHitchStreaming", ms: ms)
        }
    }

    /// Another thread is coming on screen.
    func perfThreadSwitch(to id: String) {
        let rows = threads.first(where: { $0.id == id })?.items.count ?? 0
        HangTrail.shared.note("thread chosen, \(rows) rows in it, \(threads.count) threads open\(busy ? ", a reply under way" : "")")
        MainThreadWatch.shared.threadSwitchBegan(threadSwipeEntry?.id == id ? .swipe : .select)
    }

    // MARK: Diagnostics

    /// The last few finished turns, newest first.
    var diagnosticTurns: [TurnRecord] { perf.timeline.recent.reversed() }

    /// The replies streaming now, in any thread.
    var diagnosticTurnsUnderWay: [TurnRecord] { perf.timeline.underWay }

    /// Forgets every measurement.
    func resetDiagnostics() {
        Perf.registry.reset()
        perf.timeline.clearRecent()
        Perf.sheets.clearRecent()
    }

    /// The metrics as text, then the last sheets opened and the last turns. The turns' ids are the
    /// gateway's trace ids, said to be correlation ids where they appear;
    /// nothing else here names anything.
    nonisolated static func diagnosticsText(
        _ snapshot: MetricsSnapshot, turns: [TurnRecord], underWay: [TurnRecord] = [],
        sheets: [SheetPhases.Record] = []
    ) -> String {
        var text = snapshot.text
        if !sheets.isEmpty {
            text += "# last sheets opened, newest first; at is when the tap was handled, to find it in the gateway's log\n"
            text += sheets.reversed().map { "sheet \($0.line)" }.joined(separator: "\n") + "\n"
        }
        if !underWay.isEmpty {
            text += "# replies streaming now, in any thread; their hitches so far are in main_hitch_streaming_ms too\n"
            text += underWay.map { "turn_under_way \($0.line)" }.joined(separator: "\n") + "\n"
        }
        if !turns.isEmpty {
            text += "# last turns, newest first; correlation_id is the gateway's trace_id, to find the turn in its logs\n"
            text += turns.map { "turn \($0.line)" }.joined(separator: "\n") + "\n"
        }
        return text
    }
}
