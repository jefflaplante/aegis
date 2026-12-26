#if os(watchOS)
import AegisCore
import Foundation
import HealthKit
import WatchKit

/// The workout behind a Training session started on the iPhone. The
/// iPhone opens this app with a strength workout's configuration; the
/// watch runs it, mirrors it to the iPhone, sends heart rate as it is
/// measured, and when the iPhone says the session is over saves the
/// workout to Health (heart rate, energy) and says what it came to.
@MainActor
public final class WatchWorkout: NSObject, ObservableObject {
    public static let shared = WatchWorkout()

    @Published public private(set) var running = false
    @Published public private(set) var paused = false
    @Published public private(set) var heartRate: Double?
    @Published public private(set) var fault: String?
    /// Where the iPhone's session stands. Nil until it says.
    @Published public private(set) var status: WorkoutStatus?

    private let health = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    /// The iPhone threw the session away: so is the workout.
    private var discard = false
    private var endAt: Date?

    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    /// Called once a workout is running here, by the app: it makes the
    /// Action button log sets.
    public var onStarted: (() -> Void)?

    /// Asks the iPhone's session to log the set, pause or resume. False:
    /// no session to ask.
    @discardableResult
    public func command(_ command: WorkoutCommand) -> Bool {
        guard session != nil else {
            WKInterfaceDevice.current().play(.failure)
            return false
        }
        send(.command(command))
        // Felt, so a press of the Action button needs no look at the screen.
        switch command {
        case .logSet: WKInterfaceDevice.current().play(.success)
        case .pause: WKInterfaceDevice.current().play(.stop)
        case .resume: WKInterfaceDevice.current().play(.start)
        case .finish: WKInterfaceDevice.current().play(.success)
        case .setLoad: WKInterfaceDevice.current().play(.click)
        }
        return true
    }

    /// The iPhone asked for a workout. One at a time: a second ask while
    /// one runs is the same session, picked up again.
    public func start(_ configuration: HKWorkoutConfiguration) {
        guard session == nil else { return }
        Task { await begin(configuration) }
    }

    /// The app was relaunched with a workout still running.
    public func recover() {
        health.recoverActiveWorkoutSession { session, _ in
            guard let session else { return }
            let box = WorkoutSessionBox(session)
            Task { @MainActor in
                WatchWorkout.shared.adopt(box.session)
                WatchWorkout.shared.onStarted?()
            }
        }
    }

    private func begin(_ configuration: HKWorkoutConfiguration) async {
        let share: Set<HKSampleType> = [HKObjectType.workoutType(), HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
        let read: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
        do {
            try await health.requestAuthorization(toShare: share, read: read)
            let session = try HKWorkoutSession(healthStore: health, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: health, workoutConfiguration: configuration)
            adopt(session)
            let at = Date()
            session.startActivity(with: at)
            try await builder.beginCollection(at: at)
            try await session.startMirroringToCompanionDevice()
            fault = nil
            onStarted?()
        } catch {
            fault = "The workout could not start: \(error.localizedDescription)"
            if let session {
                send(.failed(fault ?? ""))
                session.end()
            }
            reset()
        }
    }

    private func adopt(_ session: HKWorkoutSession) {
        self.session = session
        let builder = session.associatedWorkoutBuilder()
        self.builder = builder
        session.delegate = self
        builder.delegate = self
        running = true
        paused = session.state == .paused
    }

    // MARK: From the iPhone

    fileprivate func received(_ message: WorkoutMessage) {
        if case .status(let status) = message {
            self.status = status
            watchRest(status)
            return
        }
        guard case .end(let at, let discard) = message, let session else { return }
        self.discard = discard
        endAt = at
        // Stopped, not ended: the mirror stays up until the result is sent.
        session.stopActivity(with: min(at, Date()))
    }

    fileprivate func changed(to state: HKWorkoutSessionState, at date: Date) {
        paused = state == .paused
        guard state == .stopped, let session, let builder else { return }
        Task {
            var result = WorkoutResult(uuid: nil, energyKcal: nil)
            do {
                try await builder.endCollection(at: endAt ?? date)
                if discard {
                    builder.discardWorkout()
                } else {
                    let workout = try await builder.finishWorkout()
                    result.uuid = workout?.uuid.uuidString
                    result.energyKcal = workout?.statistics(for: HKQuantityType(.activeEnergyBurned))?
                        .sumQuantity()?.doubleValue(for: .kilocalorie())
                }
            } catch {
                fault = "The workout could not be saved."
            }
            send(.ended(result))
            session.end()
            reset()
        }
    }

    fileprivate func collected(_ statistics: HKStatistics?) {
        guard let quantity = statistics?.mostRecentQuantity() else { return }
        let bpm = quantity.doubleValue(for: Self.bpm)
        heartRate = bpm.rounded()
        send(.heart(bpm: bpm, at: statistics?.mostRecentQuantityDateInterval()?.end ?? Date()))
    }

    /// Two taps on the wrist when the rest is up. The workout keeps this
    /// app running with the wrist down, so a timer here is enough.
    private var restAlarm: Task<Void, Never>?
    private var alarmedRest: Date?

    private func watchRest(_ status: WorkoutStatus) {
        guard let ends = status.restEnds, !status.isPaused, ends > Date() else {
            restAlarm?.cancel()
            restAlarm = nil
            return
        }
        guard ends != alarmedRest else { return }
        alarmedRest = ends
        restAlarm?.cancel()
        restAlarm = Task { [weak self] in
            try? await Task.sleep(for: .seconds(ends.timeIntervalSinceNow))
            guard !Task.isCancelled, self?.running == true else { return }
            WKInterfaceDevice.current().play(.notification)
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.notification)
        }
    }

    private func send(_ message: WorkoutMessage) {
        guard let session, let data = WorkoutMessage.encode(message) else { return }
        session.sendToRemoteWorkoutSession(data: data) { _, _ in }
    }

    private func reset() {
        session = nil
        builder = nil
        running = false
        paused = false
        heartRate = nil
        status = nil
        restAlarm?.cancel()
        restAlarm = nil
        alarmedRest = nil
        discard = false
        endAt = nil
    }
}

extension WatchWorkout: HKWorkoutSessionDelegate {
    public nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        Task { @MainActor in WatchWorkout.shared.changed(to: toState, at: date) }
    }

    public nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let text = error.localizedDescription
        Task { @MainActor in WatchWorkout.shared.fault = text }
    }

    public nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let messages = data.compactMap(WorkoutMessage.decode)
        Task { @MainActor in
            for message in messages { WatchWorkout.shared.received(message) }
        }
    }
}

extension WatchWorkout: HKLiveWorkoutBuilderDelegate {
    public nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    public nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let type = HKQuantityType(.heartRate)
        guard collectedTypes.contains(type) else { return }
        let statistics = StatisticsBox(workoutBuilder.statistics(for: type))
        Task { @MainActor in WatchWorkout.shared.collected(statistics.value) }
    }
}

/// Opens the workout the iPhone asks for. Set as the app's delegate.
public final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    public func handleActiveWorkoutRecovery() {
        Task { @MainActor in WatchWorkout.shared.recover() }
    }

    public func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        let box = ConfigurationBox(workoutConfiguration)
        Task { @MainActor in WatchWorkout.shared.start(box.value) }
    }
}

// HealthKit's objects, carried from its queues to the main actor.
private struct WorkoutSessionBox: @unchecked Sendable {
    let session: HKWorkoutSession
    init(_ session: HKWorkoutSession) { self.session = session }
}

private struct StatisticsBox: @unchecked Sendable {
    let value: HKStatistics?
    init(_ value: HKStatistics?) { self.value = value }
}

private struct ConfigurationBox: @unchecked Sendable {
    let value: HKWorkoutConfiguration
    init(_ value: HKWorkoutConfiguration) { self.value = value }
}
#endif
