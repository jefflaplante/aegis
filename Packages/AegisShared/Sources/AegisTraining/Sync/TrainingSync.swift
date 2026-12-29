import AegisCore
import Foundation

/// Why a request to the server did not come back with an answer. The
/// cases are the gateway's ingest path's: what cannot succeed if sent
/// again is told apart from what can.
public enum SyncTransportError: Error, Equatable, Sendable {
    /// No gateway address or token on this device.
    case notConfigured
    /// The server will not take this body, and sending it again cannot
    /// help (400, 422).
    case refused(String)
    /// The body is over what the gateway takes in one request (413).
    case tooLarge
    /// The token may not upload (401, 403).
    case notAllowed
    /// The gateway has no plugin that takes training records (404).
    case noPlugin
    /// Too many requests: wait this many seconds (429).
    case busy(retryAfter: Double)
    /// The gateway could not be reached, or could not answer just now
    /// (no network, 502, 503). The request may or may not have been
    /// stored: it is sent again, and the server takes a repeat as nothing
    /// new.
    case unreachable(String)

    public var message: String {
        switch self {
        case .notConfigured: return "No gateway is set up in Config."
        case .refused(let reason): return HostApp.words("The server refused the upload: \(reason)", local: "The records could not be kept: \(reason)")
        case .tooLarge: return "The upload is larger than the gateway takes."
        case .notAllowed: return "The gateway does not take training records from this device. Whoever runs it can check the device's token role."
        case .noPlugin: return "The gateway has no reps plugin that takes training records."
        case .busy: return "The gateway is busy. Trying again shortly."
        case .unreachable(let reason): return HostApp.words("The gateway could not be reached: \(reason)", local: "The training store did not answer: \(reason)")
        }
    }

    /// Worth trying again by itself, later.
    var retries: Bool {
        switch self {
        case .busy, .unreachable: return true
        case .notConfigured, .refused, .tooLarge, .notAllowed, .noPlugin: return false
        }
    }
}

/// Carries one request to the server's `sync` and brings back its answer.
/// The app supplies it (the gateway's `POST /api/plugins/reps/ingest`); a
/// test supplies its own.
public protocol SyncTransport: Sendable {
    func post(_ body: Data) async throws -> Data
}

/// What one run of the sync came to.
public struct SyncRun: Equatable, Sendable {
    public var requests = 0
    public var acked = 0
    public var refused = 0
    public var programmeApplied = false
    /// Sessions of the server's history written here.
    public var historySessions = 0
    /// Nil: every request was answered.
    public var failure: SyncTransportError?
    /// Sync is switched off, or another run was already going.
    public var skipped = false
}

/// Sends what the store has queued and takes the programme back.
///
/// A record leaves the queue only when the server names it as stored. A
/// request that gets no answer is sent again later with whatever is
/// queued then; the server stores a record by its id, so a repeat changes
/// nothing. One run at a time: a second call while one is going asks it
/// to go round once more.
public actor TrainingSync {
    private let store: TrainingStore
    private let transport: SyncTransport
    private let device: String?
    private let batchSize: Int
    private let autoRetry: Bool
    private let now: @Sendable () -> Date
    /// Read on every request: the zone can change while the app runs.
    private let timeZone: @Sendable () -> TimeZone
    private let onChange: @Sendable () -> Void

    /// Seconds before each retry, in place of the usual ones (tests).
    private let retryDelays: [Double]?

    private var running = false
    private var again = false
    private var againByHand = false
    private var failures = 0
    private var retry: Task<Void, Never>?

    /// The most requests one run makes.
    static let maxRounds = 500

    public init(
        store: TrainingStore, transport: SyncTransport, device: String? = nil, batchSize: Int = 200,
        autoRetry: Bool = true, now: @escaping @Sendable () -> Date = { Date() },
        timeZone: @escaping @Sendable () -> TimeZone = { .current },
        onChange: @escaping @Sendable () -> Void = {}, retryDelays: [Double]? = nil
    ) {
        self.retryDelays = retryDelays
        self.store = store
        self.transport = transport
        self.device = device
        self.batchSize = max(1, batchSize)
        self.autoRetry = autoRetry
        self.now = now
        self.timeZone = timeZone
        self.onChange = onChange
    }

    /// Seconds to wait before trying again after this many failures in a row.
    public static func retryDelay(afterFailures failures: Int) -> Double {
        let steps: [Double] = [5, 15, 60, 300]
        return steps[min(max(failures, 1), steps.count) - 1]
    }

    /// Runs a sync. `byHand` (Sync now) also sends again what the server
    /// refused before.
    @discardableResult
    public func sync(byHand: Bool = false) async -> SyncRun {
        if running {
            again = true
            againByHand = againByHand || byHand
            return SyncRun(skipped: true)
        }
        running = true
        retry?.cancel()
        retry = nil
        var run = await once(byHand: byHand)
        while again {
            let hand = againByHand
            again = false
            againByHand = false
            let next = await once(byHand: hand)
            run.requests += next.requests
            run.acked += next.acked
            run.refused += next.refused
            run.programmeApplied = run.programmeApplied || next.programmeApplied
            run.historySessions += next.historySessions
            run.failure = next.failure
        }
        running = false
        if let failure = run.failure, failure.retries {
            failures += 1
            if autoRetry {
                var wait = retryDelays.map { $0[min(failures, $0.count) - 1] } ?? Self.retryDelay(afterFailures: failures)
                if case .busy(let after) = failure { wait = max(wait, after) }
                retry = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    await self?.retryNow()
                }
            }
        } else {
            failures = 0
        }
        onChange()
        return run
    }

    /// The retry's own run. The retry is forgotten first: a run cancels
    /// the retry that is waiting, and this one is no longer waiting.
    private func retryNow() async {
        retry = nil
        await sync()
    }

    private func once(byHand: Bool) async -> SyncRun {
        var run = SyncRun()
        guard (try? store.settings().syncEnabled) == true else {
            run.skipped = true
            return run
        }
        var retryRefused = byHand
        var limit = batchSize
        for _ in 0..<Self.maxRounds {
            guard let name = try? device ?? store.syncDeviceName(),
                  let batch = try? store.syncBatch(
                      device: name, limit: limit, retryRefused: retryRefused, timeZone: timeZone()) else {
                run.failure = .unreachable("the training store could not be read")
                return run
            }
            retryRefused = false
            let data: Data
            do {
                run.requests += 1
                data = try await transport.post(batch.body)
            } catch let error as SyncTransportError {
                switch error {
                case .tooLarge where batch.entries.count > 1:
                    // Half as many, and again.
                    limit = max(1, batch.entries.count / 2)
                    continue
                case .tooLarge, .refused:
                    // The same body would be refused again.
                    let reason: String
                    if case .refused(let said) = error { reason = said } else { reason = HostApp.words("larger than the gateway takes", local: "too large to keep") }
                    try? store.refuse(batch, reason: reason)
                    run.refused += batch.entries.count
                    if batch.entries.isEmpty {
                        run.failure = error
                        try? store.setSyncProblem(error.message)
                        return run
                    }
                    continue
                default:
                    run.failure = error
                    // No gateway at all is not a problem to show: the pane
                    // says it is on this device only.
                    try? store.setSyncProblem(error == .notConfigured ? nil : error.message)
                    return run
                }
            } catch {
                run.failure = .unreachable(error.localizedDescription)
                try? store.setSyncProblem(run.failure?.message)
                return run
            }
            guard let answer = SyncAnswer.decode(data) else {
                run.failure = .unreachable("the answer could not be read")
                try? store.setSyncProblem(run.failure?.message)
                return run
            }
            guard let outcome = try? store.apply(answer, to: batch, now: now()) else {
                run.failure = .unreachable("the answer could not be stored")
                return run
            }
            run.acked += outcome.acked
            run.refused += outcome.refused
            run.programmeApplied = run.programmeApplied || outcome.programmeApplied
            run.historySessions += outcome.historySessions
            if batch.entries.count < limit, !outcome.needsPull, !outcome.historyMore { break }
            // Between pages the pane shows how far it has got, and
            // whatever else waits on this actor gets its turn.
            onChange()
            await Task.yield()
        }
        return run
    }
}
