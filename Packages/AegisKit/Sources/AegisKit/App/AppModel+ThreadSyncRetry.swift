import AegisCore
import Foundation

/// Asking the gateway for its thread list again: after a revision gap, when
/// it could not send it, and while a promised list has not come.
extension AppModel {
    func requestThreadSync() {
        guard connection == .online, let gateway, !demoMode,
              Date().timeIntervalSince(threadRound.lastSyncRequest) > 1 else { return }
        threadRound.lastSyncRequest = Date()
        let rev = threadBoard.rev
        Task { try? await gateway.send(ThreadSyncOut(rev: rev)) }
    }

    /// The gateway could not send its list (A3, or a bare `unavailable`).
    func scheduleThreadSyncRetry(suggestedMs: Int?) {
        scheduleThreadSync(after: ThreadSyncGate.retryDelay(attempt: threadRound.retryAttempt, suggestedMs: suggestedMs))
    }

    /// Asks for the list again after `delay`, then again with backoff for
    /// as long as this connection has none. After a few unanswered tries
    /// the user is told once that messages are waiting.
    func scheduleThreadSync(after delay: TimeInterval) {
        threadSyncRetry?.cancel()
        threadSyncRetry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, self.connection == .online, !self.threadRound.snapshotThisConnection else { return }
            self.threadRound.lastSyncRequest = .distantPast
            self.requestThreadSync()
            self.threadRound.retryAttempt += 1
            if self.threadRound.retryAttempt == ThreadSyncGate.watchdogWarnAfter {
                self.pushNotice("The gateway has not sent its thread list; messages are waiting.")
            }
            self.scheduleThreadSync(after: ThreadSyncGate.watchdogDelay(attempt: self.threadRound.retryAttempt))
        }
    }
}
