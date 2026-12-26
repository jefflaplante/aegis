import AegisCore
import AegisScene
import Foundation

/// The requests paged history and memos wait on, and the lines typed here
/// that wait for history to confirm them.
extension AppModel {
    // MARK: Lines the gateway took

    /// The gateway took the message sent with `requestID` (its turn
    /// started, or it was queued or folded into the running one): from now
    /// on it waits for history to confirm it. Until then it is a line of
    /// this device only, and stays one if it fails, is refused, or is
    /// consumed without being stored (an approval answered by text).
    func gatewayTook(_ requestID: String, userMessageID: String?) {
        let id = UserLineState.lineID(requestID)
        for index in threads.indices {
            guard let at = threads[index].items.firstIndex(where: { $0.id == id }) else { continue }
            guard let userMessageID, !userMessageID.isEmpty else {
                if threads[index].items[at].messageID == nil { threads[index].items[at].local = true }
                return
            }
            // The gateway named its stored row: confirmed by id now. A page
            // of history read between the send and this frame already
            // holds that message, and showed it as a row of its own (the
            // line had no stored id to match by): that row goes, and the
            // line typed here stays where it was typed.
            var rows = threads[index].items
            rows.removeAll { $0.messageID == userMessageID && $0.id != id }
            if let line = rows.firstIndex(where: { $0.id == id }) {
                rows[line].messageID = userMessageID
                rows[line].local = false
                rows[line].expectedMessageID = nil
            }
            threads[index].items = rows
            return
        }
    }

    // MARK: Waiting for answers

    /// Sends a request that waits for an answer: one that cannot be sent,
    /// or gets none within `RequestClock.timeout`, fails at once so what
    /// waits on it stops waiting and the user can ask again.
    func sendTracked<T: Encodable & Sendable>(_ request: T, requestID: String) {
        guard connection == .online, let gateway else {
            requestFailed(requestID, code: "offline", message: "Not connected to the gateway.")
            return
        }
        requestClock.sent(requestID, at: Date())
        perfRequestAsked(requestID)
        armRequestClock()
        Task { [weak self] in
            do {
                // Said by the socket's own task, not after the hop back
                // here: a busy main actor is not part of the round trip.
                try await gateway.send(request, sent: { Perf.requests.sent(requestID, now: Perf.registry.now()) })
            } catch {
                self?.sendFailed(requestID)
            }
        }
    }

    private func sendFailed(_ requestID: String) {
        guard requestClock.answered(requestID) else { return }
        requestFailed(requestID, code: "offline", message: "It could not be sent.")
    }

    /// An answer or an error arrived for a request. `timed`: whoever
    /// applies the answer records how long it took (a history page).
    func requestAnswered(_ requestID: String, timed: Bool = false) {
        if !timed { perfRequestsOver(requestID) }
        requestClock.answered(requestID)
    }

    /// Whatever waits on the request stops waiting.
    func requestFailed(_ requestID: String, code: String, message: String) {
        perfRequestsOver(requestID)
        if historyFailed(requestID, code: code, message: message) { return }
        if fullReadFailed(requestID, message: message) { return }
        memoList.failed(requestID: requestID, message: message)
    }

    /// One timer for every request waiting, armed for the next deadline.
    private func armRequestClock() {
        guard requestClockTask == nil else { return }
        requestClockTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                guard let deadline = self.requestClock.nextDeadline else { break }
                let wait = max(0.5, deadline.timeIntervalSinceNow)
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard !Task.isCancelled else { return }
                for requestID in self.requestClock.expired(at: Date()) {
                    self.requestFailed(requestID, code: "timeout", message: "The gateway did not answer.")
                }
            }
            self?.requestClockTask = nil
        }
    }

    /// The connection is gone: nothing is waited on any more (the pagers
    /// and lists forget their requests themselves).
    func requestsLost() {
        requestClock.removeAll()
        perfRequestsOver(nil)
        requestClockTask?.cancel()
        requestClockTask = nil
    }
}
