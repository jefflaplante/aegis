import AegisCore
import Foundation
import os
#if os(iOS)
import UIKit
#endif
#if os(iOS) && canImport(HealthKit)
import HealthKit
#endif

/// Health sync on this iPhone: reads Apple Health (read only) and hands it
/// to the uploader it was started with (the gateway's vitals plugin). Off until the owner switches it on in
/// Config, category by category.
///
/// The work is `HealthSyncEngine` (AegisCore). This owns what only the
/// app can do: asking permission, being woken when the health store
/// changes, and deciding when history may be sent.
@MainActor
public final class HealthSync: ObservableObject {
    public static let shared = HealthSync()

    /// What the Health sync screen shows.
    @Published public private(set) var status = HealthSyncStatus()
    /// The demo: invented figures, nothing read and nothing sent.
    @Published public private(set) var demo = false

    private var engine: HealthSyncEngine?
    private var started = false
    /// Whose readings are sent. Nil: the gateway has not said who is signed
    /// in, and nothing is read. Each person has their own switches (off
    /// until they turn them on) and their own positions in Health.
    private var person: RecordsPerson? = .original
    private var makeUploader: ((RecordsPerson) -> HealthUploader)?
    private var lastForegroundSync = Date.distantPast
    private static let log = Logger(subsystem: "dev.aegis.client", category: "health")

    /// A background wake is given this long before the system is told the
    /// work is done, finished or not.
    static let wakeLimit: TimeInterval = 20
    /// No more history is started this long into a wake.
    static let wakeBudget: TimeInterval = 12

    /// Whether this device has a Health sync screen: an iPhone with a
    /// health store (or the demo on one), and for Aegis Health an iPad.
    public var available: Bool { engine != nil || (demo && Self.reads) }

    /// An iPad's health store is a copy of the iPhone's. Sent to one
    /// gateway by both, every reading would arrive twice; kept in the app
    /// it is the only one there.
    private static var reads: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .phone || HostApp.isLocal
        #else
        return false
        #endif
    }

    // MARK: Launch

    /// Called first thing at launch, also when the system starts the app
    /// in the background because the health store changed: the observers
    /// must be in place before that wake is delivered.
    ///
    /// `uploader` makes what sends a person's readings: the gateway's
    /// vitals plugin, which AegisKit fills in (`start()` there). Nothing
    /// here sends anything.
    public func start(for person: RecordsPerson? = .original, uploader: @escaping (RecordsPerson) -> HealthUploader) {
        guard !started else { return }
        started = true
        self.person = person
        makeUploader = uploader
        #if os(iOS)
        guard Self.reads else { return }
        makeEngine()
        guard engine != nil || person == nil else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.cameToFront() }
        }
        // The health store cannot be read while the phone is locked: what
        // was locked out is read as soon as it is unlocked.
        center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.unlocked() }
        }
        #endif
    }

    /// Someone else is signed in. The sync of the person before stops
    /// where it is: what the gateway had acknowledged is noted in their
    /// own state, and the rest is read again when they are back.
    public func setPerson(_ person: RecordsPerson?) {
        guard person != self.person else { return }
        self.person = person
        guard started, !demo else { return }
        #if os(iOS)
        guard Self.reads else { return }
        if let engine { Task { await engine.retire() } }
        engine = nil
        status = HealthSyncStatus()
        #if canImport(HealthKit)
        if person == nil { observe(HealthSyncState()) }
        #endif
        lastForegroundSync = .distantPast
        makeEngine()
        #endif
    }

    #if os(iOS)
    private func makeEngine() {
        guard let person, let uploader = makeUploader?(person) else { return }
        let metric = Locale.current.measurementSystem != .us
        if HealthFixture.requested {
            engine = HealthSyncEngine(
                source: HealthFixture.source(now: Date()), uploader: uploader,
                store: HealthStateMemory(), metric: metric)
        } else {
            #if canImport(HealthKit)
            guard HKHealthStore.isHealthDataAvailable(), let file = try? HealthStateFile.standard(for: person) else { return }
            let store = healthStore ?? HKHealthStore()
            healthStore = store
            // Before anything asynchronous: the observers for what is on.
            let saved = file.load()
            status = HealthSyncStatus(state: saved)
            observe(saved)
            engine = HealthSyncEngine(
                source: HealthKitSource(store: store, person: person), uploader: uploader, store: file, metric: metric)
            #endif
        }
        guard let engine else { return }
        Task { [weak self] in
            await engine.onChange { status in
                Task { @MainActor in self?.took(status, of: person) }
            }
        }
    }
    #endif

    private func took(_ next: HealthSyncStatus, of person: RecordsPerson) {
        guard !demo, person == self.person else { return }
        status = next
        #if os(iOS) && canImport(HealthKit)
        observe(next.state)
        #endif
    }

    // MARK: What the screen sets

    public func setEnabled(_ on: Bool) {
        if demo {
            status.state.enabled = on
            return
        }
        guard let engine else { return }
        Task {
            await engine.setEnabled(on)
            guard on else { return }
            // Not `activeCategories`: the screen's copy of the state may
            // not say "enabled" yet, and would then name no category.
            await self.authorize(self.chosen)
            await engine.sync(self.options(manual: false))
        }
    }

    /// Turning a category on opens the iOS permission sheet for just its
    /// types (the first time), then sends what there is.
    public func setCategory(_ category: HealthCategory, on: Bool) {
        if demo {
            if on { status.state.categories.insert(category.rawValue) } else { status.state.categories.remove(category.rawValue) }
            return
        }
        guard let engine else { return }
        Task {
            await engine.setCategory(category, on: on)
            guard on else { return }
            await self.authorize([category])
            await engine.sync(self.options(manual: false))
        }
    }

    public func setHistory(_ history: HealthHistory) {
        if demo {
            status.state.history = history
            return
        }
        guard let engine else { return }
        Task {
            await engine.setHistory(history)
            await engine.sync(self.options(manual: false))
        }
    }

    /// Also asks again for what is on: iOS shows its sheet only for types
    /// it has not asked about, so this is the way back when a sheet was
    /// missed.
    public func uploadNow() {
        guard !demo, let engine else { return }
        Task {
            await self.authorize(self.chosen)
            await engine.sync(self.options(manual: true))
        }
    }

    /// After a merge or its undo wrote to vitals: vitals is asked, also
    /// with nothing new to send, and the categories it says have changed
    /// are read from Apple Health and sent again. What Health does not
    /// give (it looks empty without permission) is never sent as deleted.
    public func readAgain() {
        guard !demo, status.state.enabled, let engine else { return }
        Task { await engine.sync(self.options(manual: true)) }
    }

    /// The categories switched on here, whether or not sync is enabled yet.
    private var chosen: [HealthCategory] {
        HealthCategory.allCases.filter { status.state.isOn($0) && !status.state.serverOff.contains($0.rawValue) }
    }

    // MARK: When it runs

    /// History is sent only with the app in front or the phone charging.
    private func options(manual: Bool, only: Set<String>? = nil) -> HealthSyncOptions {
        #if os(iOS)
        let front = UIApplication.shared.applicationState == .active
        let battery = UIDevice.current.batteryState
        let charging = battery == .charging || battery == .full
        return HealthSyncOptions(
            backfill: front || charging, manual: manual, background: !front,
            deadline: front ? nil : Date().addingTimeInterval(Self.wakeBudget), only: only)
        #else
        return HealthSyncOptions(backfill: true, manual: manual, only: only)
        #endif
    }

    private func cameToFront() {
        guard let engine, status.state.enabled, !demo else { return }
        // Coming back twice in a minute reads once.
        guard Date().timeIntervalSince(lastForegroundSync) > 60 else { return }
        lastForegroundSync = Date()
        Task { await engine.sync(self.options(manual: false)) }
    }

    /// The gateway said whose this device is, and takes their readings:
    /// what waited for that is sent now, without the once-a-minute rule.
    public func uploadsAllowed() {
        lastForegroundSync = .distantPast
        cameToFront()
    }

    private func unlocked() {
        guard let engine, !demo else { return }
        Task { await engine.retryPending(self.options(manual: false)) }
    }

    // MARK: Demo

    /// Fills the screen with invented figures. Nothing is read or sent.
    public func loadDemo(now: Date = Date()) {
        demo = true
        var state = HealthSyncState()
        state.enabled = true
        state.categories = Set(HealthCategory.allCases.map(\.rawValue))
        state.history = .year
        state.lastSeen = [
            "steps": now.addingTimeInterval(-6 * 60),
            "heart_rate": now.addingTimeInterval(-60),
            "sleep": now.addingTimeInterval(-7.5 * 3600),
            "workouts": now.addingTimeInterval(-31 * 3600),
            "weight": now.addingTimeInterval(-7 * 3600),
        ]
        let runs = [
            HealthSyncRun(at: now, records: 131, connectSeconds: 1.2, uploadSeconds: 0.4, background: true),
            HealthSyncRun(at: now.addingTimeInterval(-3600), records: 84, connectSeconds: 0.0, uploadSeconds: 0.3, background: false),
            HealthSyncRun(at: now.addingTimeInterval(-2 * 3600), records: 212, connectSeconds: 1.6, uploadSeconds: 0.6, background: true),
        ]
        state.lastUpload = runs[0]
        state.recent = runs
        status = HealthSyncStatus(state: state)
    }

    // MARK: Permission and wakes (HealthKit)

    private func authorize(_ categories: [HealthCategory]) async {
        #if os(iOS) && canImport(HealthKit)
        guard let healthStore, !categories.isEmpty else { return }
        let types = categories.reduce(into: Set<HKObjectType>()) { $0.formUnion(HealthKitTypes.readTypes($1)) }
        // One sheet at a time: a request made while another sheet is up
        // can come back at once without having asked. Switching several
        // categories on quickly queues their sheets.
        let before = authorizing
        let request = Task { @MainActor in
            await before?.value
            // Read only. iOS shows its sheet the first time a type is
            // asked for and never says what was answered.
            try? await healthStore.requestAuthorization(toShare: [], read: types)
        }
        authorizing = request
        await request.value
        #endif
    }

    private var authorizing: Task<Void, Never>?

    #if os(iOS) && canImport(HealthKit)
    private var healthStore: HKHealthStore?
    private var observers: [String: HKObserverQuery] = [:]
    private var woken: Set<String> = []
    private var completions: [() -> Void] = []
    private var wake: Task<Void, Never>?

    /// Keeps one observer per type that is on, with background delivery:
    /// at once for a night, a workout or a weighing, hourly for the rest.
    private func observe(_ state: HealthSyncState) {
        guard let healthStore else { return }
        let active = Set(state.activeCategories)
        for type in HealthCatalog.types {
            guard let sampleType = HealthKitTypes.sampleType(type) else { continue }
            let wanted = active.contains(type.category)
            if wanted, observers[type.name] == nil {
                let name = type.name
                let query = HKObserverQuery(sampleType: sampleType, predicate: nil) { [weak self] _, done, _ in
                    // The system stops waking an app that does not answer:
                    // `done` is called on every path, also after an error.
                    guard let self else {
                        done()
                        return
                    }
                    Task { @MainActor in self.wokeFor(name, done: done) }
                }
                observers[name] = query
                healthStore.execute(query)
                healthStore.enableBackgroundDelivery(for: sampleType, frequency: type.immediate ? .immediate : .hourly) { _, _ in }
            } else if !wanted, let query = observers.removeValue(forKey: type.name) {
                healthStore.stop(query)
                healthStore.disableBackgroundDelivery(for: sampleType) { _, _ in }
            }
        }
    }

    /// Several types change together (and every observer fires once at
    /// launch): they are gathered for a moment and read in one run.
    private func wokeFor(_ name: String, done: @escaping () -> Void) {
        woken.insert(name)
        completions.append(done)
        guard wake == nil else { return }
        wake = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self else { return }
            let names = self.woken
            let finish = self.completions
            self.woken = []
            self.completions = []
            self.wake = nil
            await self.runWake(names, finish: finish)
        }
    }

    private func runWake(_ names: Set<String>, finish: [() -> Void]) async {
        let once = Once { finish.forEach { $0() } }
        guard let engine, status.state.enabled else {
            once.fire()
            return
        }
        let began = Date()
        let options = options(manual: false, only: names)
        // Told done at the limit whatever happens: an upload still going
        // then is acknowledged (or not) on the next wake.
        Task {
            try? await Task.sleep(nanoseconds: UInt64(Self.wakeLimit * 1_000_000_000))
            once.fire()
        }
        await engine.sync(options)
        once.fire()
        Self.log.info("wake types \(names.count) background \(options.background) took \(Date().timeIntervalSince(began), format: .fixed(precision: 2))s")
    }
    #endif
}

/// Runs its work the first time it is fired, and never again.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var work: (() -> Void)?

    init(_ work: @escaping () -> Void) {
        self.work = work
    }

    func fire() {
        let run = lock.withLock { () -> (() -> Void)? in
            defer { work = nil }
            return work
        }
        run?()
    }
}
