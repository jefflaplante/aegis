import Combine
import Foundation

/// Keeps the timer and its settings between launches.
public struct FocusStore {
    static let timerKey = "aegis.focus.timer.v1"
    static let settingsKey = "aegis.focus.settings.v1"

    /// Nil keeps nothing (the demo).
    let defaults: UserDefaults?

    public init(defaults: UserDefaults?) { self.defaults = defaults }

    private func read<Value: Decodable>(_ key: String) -> Value? {
        defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private func write<Value: Encodable>(_ value: Value, _ key: String) {
        guard let defaults, let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }

    /// Anything unreadable is a fresh timer, never a failure.
    func settings() -> FocusSettings { read(Self.settingsKey) ?? FocusSettings() }
    func timer(_ settings: FocusSettings) -> FocusTimer { read(Self.timerKey) ?? FocusTimer(settings: settings) }
    func save(_ settings: FocusSettings) { write(settings, Self.settingsKey) }
    func save(_ timer: FocusTimer) { write(timer, Self.timerKey) }
}

/// Something outside the timer's own views that follows it: the Live
/// Activity, the alarm.
@MainActor
public protocol FocusSurface: AnyObject {
    /// The timer changed (not for each second that passes), or the app was
    /// just started.
    func focusChanged(_ timer: FocusTimer, settings: FocusSettings)
    /// Returns once what was asked for is done: a button outside the app
    /// may have woken it for this only.
    func settled() async
}

/// This device's focus timer. Nothing of it is sent anywhere.
@MainActor
public final class FocusModel: ObservableObject {
    /// The app's one timer.
    public static let shared = FocusModel(store: FocusStore(
        defaults: ProcessInfo.processInfo.arguments.contains("--demo") ? nil : .standard))

    @Published public private(set) var timer: FocusTimer
    @Published public private(set) var settings: FocusSettings

    /// The end was reached while the app was there to see it, or was found
    /// to have passed when it came back.
    public var onDone: ((FocusTimer) -> Void)?

    private let store: FocusStore
    private let clock: () -> Date
    private var surfaces: [FocusSurface] = []
    private var end: Task<Void, Never>?

    public init(store: FocusStore, clock: @escaping () -> Date = Date.init) {
        self.store = store
        self.clock = clock
        let settings = store.settings()
        var timer = store.timer(settings)
        timer.settle(at: clock())
        self.settings = settings
        self.timer = timer
        store.save(timer)
        waitForEnd()
    }

    /// Adds a surface and shows it where the timer is, so what an earlier
    /// launch left behind is put right.
    public func attach(_ surface: FocusSurface) {
        surfaces.append(surface)
        surface.focusChanged(timer, settings: settings)
    }

    // MARK: Actions

    public func toggle() {
        if timer.isDone {
            startNext()
        } else {
            change { $0.isRunning ? $0.pause(at: $1) : $0.start(at: $1) }
        }
    }

    public func reset() { change { [settings] in $0.reset(at: $1, settings: settings) } }
    public func skip() { change { [settings] in $0.skip(at: $1, settings: settings) } }
    public func startNext() { change { [settings] in $0.startNext(at: $1, settings: settings) } }
    public func extend() { change { $0.extend(at: $1) } }
    public func stop() { change { [settings] in $0.stop(at: $1, settings: settings) } }
    public func select(_ phase: FocusPhase) { change { [settings] timer, _ in timer.select(phase, settings: settings) } }

    public func update(_ settings: FocusSettings) {
        guard settings != self.settings else { return }
        self.settings = settings
        store.save(settings)
        change(always: true) { timer, _ in timer.apply(settings) }
    }

    /// Looks at the clock again: the app came to the front, or the end is
    /// due.
    public func refresh() { change { $0.settle(at: $1) } }

    /// Every surface has caught up.
    public func settled() async {
        for surface in surfaces { await surface.settled() }
    }

    /// The demo's states, for screenshots.
    public func show(_ timer: FocusTimer) {
        guard store.defaults == nil else { return }
        change { shown, _ in shown = timer }
    }

    private func change(always: Bool = false, _ work: (inout FocusTimer, Date) -> Void) {
        var next = timer
        work(&next, clock())
        guard next != timer || always else { return }
        let finished = next.isDone && !timer.isDone
        timer = next
        store.save(next)
        waitForEnd()
        for surface in surfaces { surface.focusChanged(next, settings: settings) }
        if finished { onDone?(next) }
    }

    /// Sleeps until the end. The continuous clock counts the time the
    /// device was asleep, so an end that passed then is seen on waking.
    private func waitForEnd() {
        end?.cancel()
        end = nil
        guard let endsAt = timer.endsAt else { return }
        let wait = max(0, endsAt.timeIntervalSince(clock()))
        end = Task { [weak self] in
            try? await Task.sleep(
                until: .now + .milliseconds(Int64((wait * 1000).rounded(.up)) + 1), tolerance: .milliseconds(20),
                clock: .continuous)
            guard !Task.isCancelled, let self else { return }
            // The clock was set back meanwhile: wait for the rest.
            self.refresh()
            if self.timer.isRunning { self.waitForEnd() }
        }
    }
}

/// What a button outside the app (the Live Activity, the alarm, a
/// notification) can ask of the timer.
public enum FocusAction: String, Sendable {
    case toggle, stop, next
}

public enum FocusLiveControl {
    @MainActor
    public static func perform(_ action: FocusAction, on given: FocusModel? = nil) async {
        let model = given ?? .shared
        model.refresh()
        switch action {
        // A pause pressed as the time ran out is not "start the break".
        case .toggle: if !model.timer.isDone { model.toggle() }
        case .stop: model.stop()
        // Pressed twice, or once the next phase is under way: nothing.
        case .next: if model.timer.isDone { model.startNext() }
        }
        await model.settled()
    }
}
