#if os(iOS)
import AegisCore
import AegisTraining
import Foundation
import HealthKit

/// The workout behind a Training session on an iPhone.
///
/// Starting a session opens Aegis on the paired watch, which runs a
/// strength workout and mirrors it here: heart rate comes in every few
/// seconds, Pause and Resume reach the watch, and at Finish the watch
/// saves the workout to Health with its heart rate and energy. With no
/// watch (none paired, the app not on it, or no answer in ten seconds)
/// this iPhone saves the workout itself at Finish, and heart rate is the
/// latest Health has.
///
/// Either way the session's heart rate, over it and over each set, is
/// worked out here from the beats measured while it ran.
@MainActor
public final class PhoneWorkout: NSObject, WorkoutSession {
    public static let shared = PhoneWorkout()

    private let health = HKHealthStore()

    public private(set) var heartRate: Double? {
        didSet { if heartRate != oldValue { changed?() } }
    }
    public var changed: (() -> Void)?
    public var commanded: ((WorkoutCommand) -> Void)?

    private var sessionID: String?
    private var startedAt: Date?
    private var beats: [(at: Date, bpm: Double)] = []
    private var sets: [(id: String, at: Date)] = []
    private var pausedAt: Date?
    /// Where the session stands, for the watch: sent when it changes and
    /// again when the watch's workout reaches this iPhone.
    private var status: WorkoutStatus?

    /// The watch's workout, mirrored here.
    private var mirrored: HKWorkoutSession?
    /// What the watch said its workout came to, once it has.
    private var watchResult: WorkoutResult?
    private var waiting: CheckedContinuation<WorkoutResult?, Never>?
    /// This iPhone's own record, when no watch runs the workout.
    private var builder: HKWorkoutBuilder?
    private var heartQuery: HKAnchoredObjectQuery?

    /// How long the watch has to start its workout before this iPhone
    /// keeps the record itself.
    private static let watchWait: Duration = .seconds(10)
    /// How long Finish waits for the watch to say the workout is saved.
    private static let saveWait: Duration = .seconds(30)
    /// A heart rate from Health older than this is not shown.
    private static let stale: TimeInterval = 15 * 60

    static var configuration: HKWorkoutConfiguration {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        return configuration
    }

    /// At launch: a watch workout mirrored while the app was not running
    /// reaches it.
    public func prepare() {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        health.workoutSessionMirroringStartHandler = { session in
            let box = MirroredSessionBox(session)
            Task { @MainActor in PhoneWorkout.shared.adopt(box.session) }
        }
    }

    // MARK: WorkoutSession

    public func begin(sessionID: String, at: Date) {
        guard HKHealthStore.isHealthDataAvailable(), self.sessionID != sessionID else { return }
        let carried = mirrored
        reset()
        mirrored = carried
        self.sessionID = sessionID
        startedAt = at
        guard mirrored == nil else { return }
        Task { await start(sessionID: sessionID, at: at) }
    }

    public func setLogged(id: String, at: Date) {
        sets.append((id, at))
    }

    public func pause(at: Date) {
        pausedAt = at
        mirrored?.pause()
    }

    public func resume(at: Date) {
        if let builder, let since = pausedAt, at > since {
            let events = [
                HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: since, duration: 0), metadata: nil),
                HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: at, duration: 0), metadata: nil),
            ]
            builder.addWorkoutEvents(events) { _, _ in }
        }
        pausedAt = nil
        mirrored?.resume()
    }

    public func end(at: Date) async -> WorkoutMeasurements? {
        guard let startedAt else { return nil }
        if let since = pausedAt { resume(at: max(since, at)) }
        var measured = WorkoutMeasurements.heart(beats, start: startedAt, end: at, sets: sets)
        if let mirrored {
            send(.end(at: at, discard: false), to: mirrored)
            let result = watchResult == nil ? await waitForWatch() : watchResult
            measured.hkWorkoutUUID = result?.uuid
            measured.energyKcal = result?.energyKcal
        } else if let watchResult {
            // The watch ended its workout on its own.
            measured.hkWorkoutUUID = watchResult.uuid
            measured.energyKcal = watchResult.energyKcal
        } else if let builder {
            do {
                try await builder.endCollection(at: at)
                measured.hkWorkoutUUID = try await builder.finishWorkout()?.uuid.uuidString
            } catch {
                builder.discardWorkout()
            }
        }
        reset()
        status = nil
        return measured
    }

    public func show(_ status: WorkoutStatus) {
        guard status != self.status else { return }
        self.status = status
        if let mirrored { send(.status(status), to: mirrored) }
    }

    public func removeSaved(workoutUUID: String) {
        guard HKHealthStore.isHealthDataAvailable(), let uuid = UUID(uuidString: workoutUUID) else { return }
        let health = self.health
        let query = HKSampleQuery(
            sampleType: HKObjectType.workoutType(), predicate: HKQuery.predicateForObject(with: uuid), limit: 1,
            sortDescriptors: nil
        ) { _, samples, _ in
            // Only what Aegis saved can be deleted; anything else stays.
            guard let workout = samples?.first else { return }
            health.delete(workout) { _, _ in }
        }
        health.execute(query)
    }

    public func discard() {
        if let mirrored { send(.end(at: Date(), discard: true), to: mirrored) }
        builder?.discardWorkout()
        reset()
        status = nil
    }

    // MARK: Starting

    private func start(sessionID: String, at: Date) async {
        guard await authorize(), self.sessionID == sessionID, mirrored == nil else { return }
        let launched = await withCheckedContinuation { continuation in
            health.startWatchApp(with: Self.configuration) { launched, _ in continuation.resume(returning: launched) }
        }
        if launched { try? await Task.sleep(for: Self.watchWait) }
        guard self.sessionID == sessionID, mirrored == nil, watchResult == nil else { return }
        await startHere(at: at)
    }

    private func authorize() async -> Bool {
        let read: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
        do {
            try await health.requestAuthorization(toShare: [HKObjectType.workoutType()], read: read)
            return true
        } catch {
            return false
        }
    }

    /// No watch: this iPhone records the workout, and shows the heart rate
    /// Health has.
    private func startHere(at: Date) async {
        let builder = HKWorkoutBuilder(healthStore: health, configuration: Self.configuration, device: .local())
        do {
            try await builder.beginCollection(at: at)
        } catch {
            return
        }
        self.builder = builder
        followHealthHeartRate(since: at)
    }

    private func followHealthHeartRate(since: Date) {
        let type = HKQuantityType(.heartRate)
        let predicate = HKQuery.predicateForSamples(withStart: since.addingTimeInterval(-Self.stale), end: nil)
        let handler: @Sendable (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, Error?) -> Void = {
            _, samples, _, _, _ in
            let read = (samples ?? []).compactMap { $0 as? HKQuantitySample }.map {
                (at: $0.endDate, bpm: $0.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())))
            }
            Task { @MainActor in PhoneWorkout.shared.heard(read, fromHealth: true) }
        }
        let query = HKAnchoredObjectQuery(
            type: type, predicate: predicate, anchor: nil, limit: HKObjectQueryNoLimit, resultsHandler: handler)
        query.updateHandler = handler
        health.execute(query)
        heartQuery = query
    }

    // MARK: The watch

    private func adopt(_ session: HKWorkoutSession) {
        mirrored = session
        session.delegate = self
        watchResult = nil
        // The watch measures now: this iPhone's own record is not needed.
        builder?.discardWorkout()
        builder = nil
        if let heartQuery { health.stop(heartQuery) }
        heartQuery = nil
        if pausedAt != nil { session.pause() }
        if let status { send(.status(status), to: session) }
    }

    private func received(_ message: WorkoutMessage) {
        switch message {
        case .heart(let bpm, let at):
            heard([(at, bpm)], fromHealth: false)
        case .ended(let result):
            watchResult = result
            mirrored = nil
            finishWaiting(result)
        case .failed:
            mirrored = nil
            finishWaiting(nil)
            if let sessionID, let startedAt, builder == nil, waiting == nil {
                Task {
                    guard self.sessionID == sessionID else { return }
                    await self.startHere(at: startedAt)
                }
            }
        case .command(let command):
            commanded?(command)
        case .end, .status:
            break
        }
    }

    private func heard(_ read: [(at: Date, bpm: Double)], fromHealth: Bool) {
        guard sessionID != nil, !read.isEmpty else { return }
        beats.append(contentsOf: read)
        guard let latest = beats.max(by: { $0.at < $1.at }) else { return }
        heartRate = Date().timeIntervalSince(latest.at) < Self.stale ? latest.bpm.rounded() : nil
    }

    private func send(_ message: WorkoutMessage, to session: HKWorkoutSession) {
        guard let data = WorkoutMessage.encode(message) else { return }
        session.sendToRemoteWorkoutSession(data: data) { _, _ in }
    }

    private func waitForWatch() async -> WorkoutResult? {
        await withCheckedContinuation { continuation in
            waiting = continuation
            Task {
                try? await Task.sleep(for: Self.saveWait)
                self.finishWaiting(nil)
            }
        }
    }

    private func finishWaiting(_ result: WorkoutResult?) {
        let continuation = waiting
        waiting = nil
        continuation?.resume(returning: result)
    }

    private func reset() {
        finishWaiting(nil)
        if let heartQuery { health.stop(heartQuery) }
        heartQuery = nil
        builder = nil
        mirrored = nil
        watchResult = nil
        sessionID = nil
        startedAt = nil
        beats = []
        sets = []
        pausedAt = nil
        heartRate = nil
    }
}

extension PhoneWorkout: HKWorkoutSessionDelegate {
    public nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState,
        date: Date
    ) {}

    public nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {}

    public nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let messages = data.compactMap(WorkoutMessage.decode)
        Task { @MainActor in
            for message in messages { PhoneWorkout.shared.received(message) }
        }
    }

    public nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {}
}

/// Carries a session HealthKit hands over on its own queue to the main actor.
private struct MirroredSessionBox: @unchecked Sendable {
    let session: HKWorkoutSession
    init(_ session: HKWorkoutSession) { self.session = session }
}
#endif
