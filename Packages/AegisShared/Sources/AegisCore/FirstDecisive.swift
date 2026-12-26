import Foundation

/// Waits on a sequence of values for the first one that settles a question,
/// instead of looking at the latest value on a timer.
public enum FirstDecisive {
    /// The first answer `decide` gives for a value of `values`, or nil when
    /// none came within `timeout` seconds, the sequence ended or failed, or
    /// the calling task was cancelled. The caller decides what nil means,
    /// usually by looking at the latest value once more.
    ///
    /// `decide` returns nil for a value that settles nothing (still
    /// connecting, say) and the wait goes on. It runs off the caller's
    /// actor, in the task that reads the sequence: hence `@Sendable`, and
    /// an answer that can be handed back. The sequence is handed over to
    /// that task for good (`sending`), so one that is not `Sendable` (a
    /// publisher's `values`) can be waited on; the caller makes it for this
    /// call and does not touch it again.
    public static func outcome<Values: AsyncSequence, Outcome: Sendable>(
        in values: sending Values, timeout: TimeInterval,
        decide: @escaping @Sendable (Values.Element) -> Outcome?
    ) async -> Outcome? {
        let reading = Task<Outcome?, Never> {
            do {
                for try await value in values {
                    if let outcome = decide(value) { return outcome }
                }
            } catch {}
            return nil
        }
        // The timeout ends the reading by cancelling it: a sequence that
        // honours cancellation (a publisher's values, an AsyncStream) then
        // ends, and the reading answers nil.
        let timer = Task {
            let nanoseconds = UInt64(max(0, timeout) * 1_000_000_000)
            guard (try? await Task.sleep(nanoseconds: nanoseconds)) != nil else { return }
            reading.cancel()
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            await reading.value
        } onCancel: {
            reading.cancel()
        }
    }
}
