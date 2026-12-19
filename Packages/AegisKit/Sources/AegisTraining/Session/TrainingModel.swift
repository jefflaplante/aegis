import AegisCore
import Foundation
import SwiftUI

/// Where the pane is.
public enum TrainingRoute: Hashable, Sendable {
    case session
    case summary(sessionID: String)
    case history
    case sessionDetail(sessionID: String)
    case exerciseDetail(exerciseID: String)
    case programme
    case routineEditor(routineID: String?)
    case exercises
    case exerciseEditor(exerciseID: String?)
    case sync
}

/// What the Training pane shows and does. Everything is read from the
/// store on this device and written back to it, and nothing here waits for
/// a network: a sync, when one is attached, runs beside it and the pane
/// only shows where it stands.
@MainActor
public final class TrainingModel: ObservableObject {
    public let store: TrainingStore
    /// True for the demo: an invented store in memory.
    public let isDemo: Bool

    @Published public private(set) var snapshot = TrainingSnapshot()
    /// The session that is running, if any.
    @Published public private(set) var plan: SessionPlan?
    /// The screens open over Training, the last one in view.
    @Published public var path: [TrainingRoute] = []
    /// The last thing that could not be saved, in words.
    @Published public var problem: String?
    /// Where the sync with the server stands.
    @Published public private(set) var syncStatus = SyncStatus()
    /// A sync is going on now.
    @Published public private(set) var isSyncing = false
    /// False: this build or this mode has no server to sync with (the
    /// demo, a Mac).
    public var canSync: Bool { sync != nil }

    private var sync: TrainingSync?

    private let now: @Sendable () -> Date
    private var surfaces: [RestSurface]
    private let workout: WorkoutSession
    private var restWatch: Task<Void, Never>?

    public init(
        store: TrainingStore, isDemo: Bool = false, surfaces: [RestSurface] = [], workout: WorkoutSession? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.isDemo = isDemo
        self.surfaces = surfaces
        self.workout = workout ?? NoWorkoutSession()
        self.now = now
        reload()
        self.workout.changed = { [weak self] in self?.objectWillChange.send() }
        self.workout.commanded = { [weak self] command in self?.obey(command) }
        plan = try? store.activePlan()
        // A rest that ran out while the app was away.
        if plan?.isPaused == false, let rest = plan?.rest, rest.isOver(now: now()) { plan?.rest = nil }
        // A session that was running when the app was closed: its workout
        // picks up again (the watch's, if it is still going).
        if let plan {
            self.workout.begin(sessionID: plan.sessionID, at: plan.startedAt)
            self.workout.show(plan.workoutStatus(in: snapshot))
        }
    }

    /// The store the app uses: a file in Application Support, or, for the
    /// demo, invented content in memory. Falls back to an empty store in
    /// memory when the file cannot be opened, and says so.
    /// `fixture`: an empty store is filled with the demo's invented
    /// sessions, all of them queued to send (for trying the sync against
    /// a test gateway in the simulator).
    public static func standard(demo: Bool, fixture: Bool = false, workout: WorkoutSession? = nil) -> TrainingModel {
        if demo, let store = try? TrainingStore() {
            try? TrainingDemo.load(into: store)
            // No notification in the demo: it would ask for permission.
            return TrainingModel(store: store, isDemo: true, surfaces: liveSurfaces(notifications: false))
        }
        do {
            let store = try TrainingStore(url: TrainingStore.defaultURL())
            if fixture, try store.snapshot().exercises.isEmpty {
                try TrainingDemo.load(into: store)
                try store.queueEverythingForSync()
            }
            return TrainingModel(store: store, surfaces: liveSurfaces(notifications: true), workout: workout)
        } catch {
            // In memory so the pane still opens; nothing would be kept.
            let model = TrainingModel(store: (try? TrainingStore()) ?? Self.emptyStore, surfaces: [])
            model.problem = "The training store could not be opened. Nothing logged now will be kept."
            return model
        }
    }

    private static var emptyStore: TrainingStore {
        // An in-memory SQLite database cannot fail to open in practice.
        // swiftlint:disable:next force_try
        try! TrainingStore()
    }

    private static func liveSurfaces(notifications: Bool) -> [RestSurface] {
        var surfaces: [RestSurface] = []
        #if os(iOS) && canImport(ActivityKit)
        surfaces.append(RestActivityController(sessionID: { "" }))
        #endif
        #if canImport(UserNotifications) && !os(macOS)
        if notifications { surfaces.append(RestNotifier()) }
        #endif
        return surfaces
    }

    public var route: TrainingRoute? { path.last }
    public func open(_ route: TrainingRoute) { path.append(route) }
    public func back() { if !path.isEmpty { path.removeLast() } }
    public func home() { path.removeAll() }
    public var clock: Date { now() }

    // MARK: Reading

    public func reload() {
        do {
            snapshot = try store.snapshot()
            syncStatus = try store.syncStatus()
        } catch {
            problem = "The training store could not be read."
        }
    }

    public var settings: TrainingSettings { snapshot.settings }
    /// The routine that comes up next and why: today's pin, else the
    /// rotation's turn.
    public var next: Programme.Next? { Programme.next(in: snapshot, now: now()) }
    public var nextRoutine: Routine? { next?.routine }

    /// Beats per minute now, while a workout session measures it. Nil:
    /// not known.
    public var heartRate: Double? { workout.heartRate }

    /// Routines the assistant or the server changed that have not been
    /// looked at yet, newest first.
    public var programmeChanges: [ProgrammeChange] { Programme.changes(in: snapshot, now: now()) }

    /// Where a session's records are: this device, the server, Health.
    public func saved(_ sessionID: String) -> SessionSaved {
        (try? store.saved(sessionID: sessionID)) ?? SessionSaved()
    }

    /// The exercise of the set in hand.
    public var currentExercise: Exercise? {
        guard let plan, let current = plan.current else { return nil }
        return snapshot.exercise(plan.items[current.item].exerciseID)
    }

    private func attempt(_ what: String, _ work: () throws -> Void) {
        do {
            try work()
            problem = nil
        } catch {
            problem = "\(what) could not be saved."
        }
        reload()
    }

    private func keep(_ plan: SessionPlan?) {
        self.plan = plan
        try? store.saveActivePlan(plan)
        if let plan { workout.show(plan.workoutStatus(in: snapshot)) }
    }

    // MARK: Session

    /// Starts a session from a routine (nil: an open session, exercises
    /// added as they are done). One at a time: with a session running,
    /// this opens it.
    public func start(_ routine: Routine?) {
        if plan == nil {
            let at = now()
            let new = SessionPlan.start(routine: routine, in: snapshot, now: at)
            attempt("The session") {
                try store.save(SessionRecord(
                    id: new.sessionID, routineID: routine?.id, routineRev: routine?.rev, startedAt: TrainingTime.string(at),
                    device: .phone), now: at)
            }
            workout.begin(sessionID: new.sessionID, at: at)
            keep(new)
        }
        if route != .session { path = [.session] }
    }

    public func stepWeight(_ steps: Int) {
        guard var plan, let current = plan.current else { return }
        let unit = plan.items[current.item].sets[current.set].unit
        plan.stepWeight(steps, step: currentExercise?.step(in: unit) ?? unit.defaultStep)
        keep(plan)
    }

    public func stepReps(_ steps: Int) {
        guard var plan else { return }
        // A timed set moves five seconds at a time.
        plan.stepReps(currentExercise?.kind == .timed ? steps * 5 : steps)
        keep(plan)
    }

    public func setRPE(_ rpe: Double?) {
        guard var plan else { return }
        plan.setRPE(rpe)
        keep(plan)
    }

    /// One tap: the set in hand is written as it stands, the rest starts.
    /// Logging a set while paused carries on with the session.
    public func logSet() {
        guard var plan else { return }
        let at = now()
        if plan.isPaused { workout.resume(at: at) }
        plan.resume(now: at)
        guard let logged = plan.log(exercise: currentExercise, now: at) else { return }
        attempt("The set") { try store.save(logged.record, now: at) }
        keep(plan)
        workout.setLogged(id: logged.record.id, at: at)
        announceRest()
    }

    public func addRest(_ seconds: Int = 30) {
        guard var plan, let rest = plan.rest else { return }
        plan.rest = rest.adding(seconds, now: plan.pausedAt ?? now())
        keep(plan)
        announceRest()
    }

    public func skipRest() {
        guard var plan, plan.rest != nil else { return }
        plan.rest = nil
        keep(plan)
        announceRest()
    }

    /// The rest ran out with the app open.
    public func restRanOut() {
        guard var plan, !plan.isPaused, let rest = plan.rest, rest.isOver(now: now()) else { return }
        plan.rest = nil
        keep(plan)
        for surface in surfaces { surface.restEnded() }
    }

    private func announceRest() {
        restWatch?.cancel()
        guard let plan, !plan.isPaused, let rest = plan.rest else {
            for surface in surfaces { surface.restEnded() }
            return
        }
        let exercise = plan.current.map { snapshot.exerciseName(plan.items[$0.item].exerciseID) } ?? plan.routineName
        let next = plan.nextLine(in: snapshot)
        for surface in surfaces { surface.restStarted(rest, exercise: exercise, next: next) }
        // With the app still running at the end, the timer clears itself.
        let wait = rest.remaining(now: now())
        restWatch = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, wait) * 1_000_000_000) + 200_000_000)
            guard !Task.isCancelled else { return }
            self?.restRanOut()
        }
    }

    /// What the watch asked for, done as if tapped here.
    func obey(_ command: WorkoutCommand) {
        guard plan != nil else { return }
        switch command {
        case .logSet: if plan?.current != nil { logSet() }
        case .pause: pause()
        case .resume: resume()
        }
    }

    /// Stops the session clock and the rest until `resume`. The rest
    /// leaves the Lock Screen and its notification is called off.
    public func pause() {
        guard var plan, !plan.isPaused else { return }
        let at = now()
        plan.pause(now: at)
        keep(plan)
        announceRest()
        workout.pause(at: at)
    }

    public func resume() {
        guard var plan, plan.isPaused else { return }
        let at = now()
        plan.resume(now: at)
        keep(plan)
        announceRest()
        workout.resume(at: at)
    }

    /// The exercises still to come, in a new order.
    public func reorder(upNext ids: [String]) {
        guard var plan else { return }
        plan.reorder(upNext: ids)
        keep(plan)
    }

    public func jump(to itemID: String) {
        guard var plan else { return }
        plan.jump(to: itemID)
        keep(plan)
    }

    public func skip(_ itemID: String) {
        guard var plan else { return }
        plan.skip(itemID)
        keep(plan)
    }

    public func addSet(to itemID: String) {
        guard var plan else { return }
        plan.addSet(to: itemID)
        keep(plan)
    }

    public func addExercise(_ exercise: Exercise) {
        guard var plan else { return }
        plan.add(exercise, in: snapshot)
        keep(plan)
    }

    public func swap(_ itemID: String, to exercise: Exercise) {
        guard var plan else { return }
        plan.swap(itemID, to: exercise, in: snapshot)
        keep(plan)
    }

    /// Ends the session and shows its summary. With nothing logged there
    /// is nothing to keep: the session is taken back.
    /// Throws the running session away, logged sets and all: nothing is
    /// kept here, sent, or saved to Health.
    public func abandon() {
        guard let plan else { return }
        restWatch?.cancel()
        for surface in surfaces { surface.restEnded() }
        attempt("The session") { try store.removeSession(id: plan.sessionID, now: now()) }
        workout.discard()
        keep(nil)
        path = []
        requestSync()
    }

    public func finish() {
        guard let plan else { return }
        let at = now()
        restWatch?.cancel()
        for surface in surfaces { surface.restEnded() }
        if plan.loggedCount == 0 {
            attempt("The session") { try store.discardEmptySession(id: plan.sessionID, now: at) }
            workout.discard()
            keep(nil)
            path = []
            requestSync()
            return
        }
        attempt("The session") {
            guard var session = try store.session(id: plan.sessionID) else { return }
            session.endedAt = TrainingTime.string(at)
            try store.save(session, now: at)
        }
        keep(nil)
        path = [.summary(sessionID: plan.sessionID)]
        requestSync()
        Task { [weak self] in
            // Later: heart rate and the Health workout land here.
            guard let self, let measured = await self.workout.end(at: at) else { return }
            self.apply(measured, to: plan.sessionID)
            self.requestSync()
        }
    }

    private func apply(_ measured: WorkoutMeasurements, to sessionID: String) {
        attempt("The workout") {
            guard var session = try store.session(id: sessionID) else { return }
            session.hkWorkoutUUID = measured.hkWorkoutUUID
            session.energyKcal = measured.energyKcal
            session.hrAvg = measured.hrAvg
            session.hrMin = measured.hrMin
            session.hrMax = measured.hrMax
            try store.save(session)
            for (id, heart) in measured.sets {
                guard var set = try store.set(id: id) else { continue }
                set.hrAvg = heart.avg
                set.hrPeak = heart.peak
                try store.save(set)
            }
        }
    }

    // MARK: Any session

    /// Corrects a set, in the running session or any other.
    public func update(_ set: SetRecord) {
        attempt("The set") { try store.save(set, now: now()) }
        if var plan, plan.sessionID == set.sessionID {
            plan.reflect(set)
            keep(plan)
        }
    }

    /// Removes a set: a tombstone, so the removal can be sent on.
    public func remove(_ set: SetRecord) {
        attempt("The removal") { try store.removeSet(id: set.id, now: now()) }
        if var plan, plan.sessionID == set.sessionID {
            plan.forget(setID: set.id)
            keep(plan)
        }
    }

    /// Removes a finished session and its sets. The server is told, when
    /// it has heard of the session. Not for the session that is running.
    public func removeSession(_ sessionID: String) {
        guard plan?.sessionID != sessionID else { return }
        let saved = (try? store.session(id: sessionID))??.hkWorkoutUUID
        attempt("The removal") { try store.removeSession(id: sessionID, now: now()) }
        // Its workout in Health goes with it.
        if let saved { workout.removeSaved(workoutUUID: saved) }
        path.removeAll { $0 == .sessionDetail(sessionID: sessionID) || $0 == .summary(sessionID: sessionID) }
        requestSync()
    }

    /// One more set in a session that is over: a set that was done and
    /// never logged. It starts as a copy of the exercise's last set in
    /// that session (for an exercise the session did not have, of its last
    /// set anywhere) and is written like any other set, so it is queued
    /// and sent. Answers the set for the caller to correct; nil for the
    /// session that is running (it has its own screen) or one that is gone.
    @discardableResult
    public func addSet(toSession sessionID: String, exerciseID: String) -> SetRecord? {
        guard plan?.sessionID != sessionID, let session = snapshot.session(sessionID),
              let exercise = snapshot.exercise(exerciseID) else { return nil }
        let at = now()
        let here = snapshot.sets(in: sessionID)
        let mine = here.filter { $0.exerciseID == exerciseID }.sorted { $0.ord < $1.ord }
        var set = SetRecord(sessionID: sessionID, exerciseID: exerciseID, ord: (mine.last?.ord ?? 0) + 1, device: .phone)
        if let last = mine.last {
            set.kind = last.kind == .warmup ? .work : last.kind
            (set.weight, set.unit, set.reps, set.seconds) = (last.weight, last.unit, last.reps, last.seconds)
            // Beside the set it copies, so the session reads in order.
            set.doneAt = last.doneAt
        } else {
            let before = Programme.lastSets(exerciseID: exerciseID, in: snapshot, excluding: sessionID)
            let fill = Programme.prefill(
                target: SetTarget(kind: .work), index: 0, exercise: exercise, last: before, best1RMKg: nil, settings: settings)
            set.unit = fill.unit
            if exercise.kind == .timed {
                set.seconds = before.first { $0.kind != .warmup }?.seconds ?? 30
            } else {
                set.weight = fill.weight
                set.reps = fill.reps > 0 ? fill.reps : 10
            }
            // After everything else of the session.
            set.doneAt = here.last?.doneAt ?? session.endedAt ?? session.startedAt
        }
        guard set.doneAt != nil else { return nil }
        attempt("The set") { try store.save(set, now: at) }
        requestSync()
        return snapshot.sets.first { $0.id == set.id }
    }

    public func setNote(_ note: String, sessionID: String) {
        guard let session = snapshot.session(sessionID), session.note != note else { return }
        var changed = session
        changed.note = note
        attempt("The note") { try store.save(changed, now: now()) }
    }

    /// Changes when a finished session began and ended, and the routine
    /// it is counted under (nil: none). The record is written whole under
    /// its id, the way the server takes a session, so it is queued and
    /// sent. Its sets are left as they are, with the times they were
    /// logged at.
    ///
    /// Answers why nothing was saved, in words; nil when it was (or when
    /// nothing differed). Not for the session that is running: its end is
    /// not known yet.
    @discardableResult
    public func editSession(_ sessionID: String, started: Date, ended: Date, routineID: String?) -> String? {
        guard plan?.sessionID != sessionID, var session = snapshot.session(sessionID), session.isFinished else {
            return "This session cannot be changed here."
        }
        let at = now()
        if let problem = SessionEdit.problem(started: started, ended: ended, now: at) { return problem }
        let before = session
        // A time that did not move keeps its text, and with it the offset
        // of the place it was logged in.
        if started != session.started { session.startedAt = TrainingTime.string(started) }
        if ended != session.ended { session.endedAt = TrainingTime.string(ended) }
        let routineID = routineID.flatMap { $0.isEmpty ? nil : $0 }
        if routineID != session.routineID {
            // The server keeps whatever routine a session names. Here it
            // is one of the owner's, at the revision it stands at now.
            if let routineID {
                guard let routine = snapshot.routine(routineID) else { return "That routine is no longer here." }
                session.routineRev = routine.rev
            } else {
                session.routineRev = nil
            }
            session.routineID = routineID
        }
        guard session != before else { return nil }
        // The sets go with a start that moved, by as much: a record's date
        // is the day its set was done, and it follows the session.
        let shift = session.started.timeIntervalSince(before.started)
        let moved: [SetRecord] = shift == 0 ? [] : snapshot.sets(in: sessionID).compactMap { set in
            guard let done = set.done else { return nil }
            var set = set
            set.doneAt = TrainingTime.string(done.addingTimeInterval(shift))
            return set
        }
        attempt("The session") {
            try store.save(session, now: at)
            for set in moved { try store.save(set, now: at) }
        }
        if problem != nil { return problem }
        requestSync()
        return nil
    }

    // MARK: Programme

    public func save(_ routine: Routine) {
        let isNew = snapshot.routine(routine.id) == nil
        attempt("The routine") {
            try store.save(routine, by: .device, now: now())
            if isNew {
                var schedule = try store.snapshot().schedule
                schedule.rotation.append(routine.id)
                try store.save(schedule, now: now())
            }
        }
        requestSync()
    }

    /// Puts a routine back to the version before the one it is at. The
    /// way any edit is written: as its next revision, queued and sent, and
    /// the version it replaces is kept, so a revert can itself be undone.
    /// Nothing happens when no earlier version is kept here.
    public func revert(_ routineID: String) {
        guard var routine = snapshot.routine(routineID), let before = Programme.previous(of: routine, in: snapshot) else { return }
        routine.items = before.items
        attempt("The routine") { try store.save(routine, by: .device, now: now()) }
        requestSync()
    }

    /// The owner has seen a change to a routine and keeps it: it is no
    /// longer shown as news. Nothing of the routine changes.
    public func keepChange(_ change: ProgrammeChange) {
        attempt("The choice") { try store.markSeen(routineID: change.routineID, rev: change.rev) }
    }

    public func moveInRotation(_ routineID: String, by offset: Int) {
        var schedule = snapshot.schedule
        guard let index = schedule.rotation.firstIndex(of: routineID) else { return }
        let target = index + offset
        guard schedule.rotation.indices.contains(target) else { return }
        schedule.rotation.swapAt(index, target)
        attempt("The rotation") { try store.save(schedule, now: now()) }
        requestSync()
    }

    public func setInRotation(_ routineID: String, _ included: Bool) {
        var schedule = snapshot.schedule
        schedule.rotation.removeAll { $0 == routineID }
        if included { schedule.rotation.append(routineID) }
        attempt("The rotation") { try store.save(schedule, now: now()) }
        requestSync()
    }

    /// Fixes a routine to a weekday ("mon" to "sun"), or with nil clears
    /// the day so the rotation decides it again. Pins are part of the
    /// schedule record: it is written and queued whole, as a change to the
    /// rotation is. A cleared day has no key at all, since the server
    /// refuses a schedule whose pin names no routine.
    public func setPin(_ weekday: String, routineID: String?) {
        guard Schedule.weekdays.contains(weekday) else { return }
        var schedule = snapshot.schedule
        if let routineID, !routineID.isEmpty {
            // Only a routine that is here: the server refuses the whole
            // schedule, rotation included, when a pin names one it lacks.
            guard snapshot.routine(routineID) != nil else { return }
            schedule.pins[weekday] = routineID
        } else {
            schedule.pins[weekday] = nil
        }
        guard schedule.pins != snapshot.schedule.pins else { return }
        attempt("The fixed day") { try store.save(schedule, now: now()) }
        requestSync()
    }

    public func save(_ exercise: Exercise) {
        attempt("The exercise") { try store.save(exercise, now: now()) }
        requestSync()
    }

    /// Takes a standard movement as one of the owner's exercises, the way
    /// a new exercise is saved: it is queued and goes with the next sync.
    /// Answers the exercise as the store holds it; nil when it could not
    /// be saved.
    @discardableResult
    public func adopt(_ entry: CatalogEntry) -> Exercise? {
        if let mine = snapshot.exercise(entry.id) { return mine }
        save(entry.adopted)
        return snapshot.exercise(entry.id)
    }

    public func save(_ settings: TrainingSettings) {
        guard settings != snapshot.settings else { return }
        let turnedOn = settings.syncEnabled && !snapshot.settings.syncEnabled
        attempt("The setting") { try store.save(settings) }
        if turnedOn { requestSync() }
    }

    // MARK: Sync

    /// Gives the pane a server to sync with. The transport is the app's:
    /// this module knows nothing of the gateway.
    public func attachSync(_ transport: SyncTransport, device: String? = nil) {
        guard !isDemo else { return }
        sync = TrainingSync(
            store: store, transport: transport, device: device, now: now,
            onChange: { [weak self] in Task { @MainActor in self?.reload() } })
    }

    /// Sends what is waiting and takes the programme back, beside
    /// whatever the pane is doing. `byHand` (Sync now) also tries again
    /// what the server refused.
    public func requestSync(byHand: Bool = false) {
        guard let sync, snapshot.settings.syncEnabled else { return }
        isSyncing = true
        Task { [weak self] in
            await sync.sync(byHand: byHand)
            self?.isSyncing = false
            self?.reload()
        }
    }

    /// Runs a sync and waits for it (tests, and a caller that wants the result).
    @discardableResult
    public func syncNow(byHand: Bool = false) async -> SyncRun {
        guard let sync else { return SyncRun(skipped: true) }
        isSyncing = true
        let run = await sync.sync(byHand: byHand)
        isSyncing = false
        reload()
        return run
    }

    /// A change made here crossed with one on the server. Keep mine sends
    /// it again on top of the server's; Take the server's drops it.
    public func resolve(_ conflict: SyncConflict, keepMine: Bool) {
        attempt("The choice") {
            try store.resolveConflict(type: conflict.type, recordID: conflict.recordID, keepMine: keepMine, now: now())
        }
        requestSync()
    }
}
