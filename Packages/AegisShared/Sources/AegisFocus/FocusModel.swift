import Combine
import Foundation

/// Keeps the timer and its settings between launches.
public struct FocusStore {
    static let timerKey = "aegis.focus.timer.v1"
    static let settingsKey = "aegis.focus.settings.v1"
    static let awayKey = "aegis.focus.rings-elsewhere.v1"

    /// Nil keeps nothing (the demo).
    public let defaults: UserDefaults?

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
    func rings() -> Bool { defaults?.bool(forKey: Self.awayKey) != true }
    func save(rings: Bool) { defaults?.set(!rings, forKey: Self.awayKey) }

    /// The app's own. The demo keeps nothing, and a run against a test
    /// gateway keeps its timer apart from the person's.
    public static func standard(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> FocusStore {
        if arguments.contains("--demo") { return FocusStore(defaults: nil) }
        if arguments.contains(where: { $0.hasPrefix("--test-gateway=") }) {
            return FocusStore(defaults: UserDefaults(suiteName: "aegis.test-gateway"))
        }
        return FocusStore(defaults: .standard)
    }
}

/// Something outside the timer's own views that follows it: the Live
/// Activity, the alarm.
@MainActor
public protocol FocusSurface: AnyObject {
    /// The timer changed (not for each second that passes), or the app was
    /// just started. `rings`: this device says when time is up.
    func focusChanged(_ timer: FocusTimer, settings: FocusSettings, rings: Bool)
    /// Returns once what was asked for is done: a button outside the app
    /// may have woken it for this only.
    func settled() async
}

/// The focus timer. It works by itself; where a gateway shares it between
/// the person's devices, FocusSync (AegisKit) hears of each edit (`onEdit`)
/// and brings in what another device did (`adopt`).
@MainActor
public final class FocusModel: ObservableObject {
    /// The app's one timer.
    public static let shared = FocusModel(store: .standard())

    @Published public private(set) var timer: FocusTimer
    @Published public private(set) var settings: FocusSettings

    /// The end was reached while the app was there to see it, or was found
    /// to have passed when it came back.
    public var onDone: ((FocusTimer) -> Void)?

    /// This device controlled the timer last, so it is the one to ring. The
    /// person's other devices show the end silently.
    public private(set) var rings: Bool
    /// The person did something here.
    public var onEdit: ((FocusAct) -> Void)?
    /// Said behind the gear while the timer is not shared as it could be.
    @Published public var syncNote: String?

    public let store: FocusStore
    public let clock: () -> Date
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
        rings = store.rings()
        store.save(timer)
        waitForEnd()
    }

    /// Adds a surface and shows it where the timer is, so what an earlier
    /// launch left behind is put right.
    public func attach(_ surface: FocusSurface) {
        surfaces.append(surface)
        surface.focusChanged(timer, settings: settings, rings: rings)
    }

    // MARK: Actions

    public func toggle() {
        if timer.isDone {
            startNext()
        } else {
            change(timer.isRunning ? .pause : .start) { $0.isRunning ? $0.pause(at: $1) : $0.start(at: $1) }
        }
    }

    public func reset() { change(.reset) { [settings] in $0.reset(at: $1, settings: settings) } }
    public func skip() { change(.skip) { [settings] in $0.skip(at: $1, settings: settings) } }
    public func startNext() { change(.next) { [settings] in $0.startNext(at: $1, settings: settings) } }
    public func extend() { change(.extend) { $0.extend(at: $1) } }
    public func stop() { change(.stop) { [settings] in $0.stop(at: $1, settings: settings) } }
    public func select(_ phase: FocusPhase) { change(.select(phase)) { [settings] timer, _ in timer.select(phase, settings: settings) } }

    public func update(_ settings: FocusSettings) {
        guard settings != self.settings else { return }
        // The switches are this device's own; only lengths are shared.
        let shared = settings.withLengths(of: self.settings) != settings
        self.settings = settings
        store.save(settings)
        change(shared ? .lengths : nil, always: true) { timer, _ in timer.apply(settings) }
    }

    /// Takes over what another device made of the timer. No edit is
    /// reported, and an end this device has seen already is not said again.
    public func adopt(_ timer: FocusTimer, lengths: FocusSettings, rings: Bool) {
        var next = timer
        next.settle(at: clock())
        let settings = self.settings.withLengths(of: lengths)
        guard next != self.timer || settings != self.settings || rings != self.rings else { return }
        if settings != self.settings {
            self.settings = settings
            store.save(settings)
        }
        commit(next, rings: rings)
    }

    /// Another device controls the timer now, whatever it made of it.
    public func hush() {
        if rings { commit(timer, rings: false) }
    }

    /// Looks at the clock again: the app came to the front, or the end is
    /// due.
    public func refresh() { change(nil) { $0.settle(at: $1) } }

    /// Every surface has caught up.
    public func settled() async {
        for surface in surfaces { await surface.settled() }
    }

    /// The demo's states, for screenshots.
    public func show(_ timer: FocusTimer) {
        guard store.defaults == nil else { return }
        change(nil) { shown, _ in shown = timer }
    }

    private func change(_ edit: FocusEdit?, always: Bool = false, _ work: (inout FocusTimer, Date) -> Void) {
        let now = clock()
        var settled = timer
        settled.settle(at: now)
        var next = settled
        work(&next, now)
        guard next != timer || always else { return }
        // A pause pressed as the time ran out did nothing.
        let act = next != settled || always ? edit.map { FocusAct($0, in: settled.phase, at: now) } : nil
        commit(next, rings: act != nil || rings)
        if let act { onEdit?(act) }
    }

    private func commit(_ next: FocusTimer, rings: Bool) {
        let finished = next.isDone && !timer.isDone
        self.rings = rings
        timer = next
        store.save(next)
        store.save(rings: rings)
        waitForEnd()
        for surface in surfaces { surface.focusChanged(next, settings: settings, rings: rings) }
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
