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
    /// How recovered each muscle group is.
    case recovery
    case exerciseEditor(exerciseID: String?)
    case sync
    /// Sending routines to someone: one, or (nil) those of the rotation.
    case share(routineID: String?)
    /// A programme someone sent, before it is added (`received`).
    case received
    /// Sending a trainer how it goes, and every line that is sent.
    case progress(trainer: Data)
    case progressLines(trainer: Data)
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

    @Published public private(set) var snapshot = TrainingSnapshot() { didSet { estimate = nil } }
    /// `recovery` as it was last worked out, and for which minute.
    private var estimate: (minute: Int, recovery: MuscleRecovery)?
    /// The session that is running, if any.
    @Published public private(set) var plan: SessionPlan?
    /// The screens open over Training, the last one in view.
    @Published public var path: [TrainingRoute] = []
    /// The last thing that could not be saved, in words.
    @Published public var problem: String?
    /// Where the sync with the server stands.
    @Published public private(set) var syncStatus = SyncStatus()
    /// The set logged last, for the toast that offers Undo and effort.
    /// Nil once it is undone, or the session is over.
    @Published public private(set) var lastLogged: SetRecord?
    /// The session just finished, while its summary can still undo it.
    @Published public private(set) var finished: Finished?
    /// A programme that was opened from outside the app and not added yet.
    @Published public private(set) var received: Result<SharedProgramme, SharedProgramme.Failure>?
    /// The trainers whose programmes are followed here.
    @Published public private(set) var trainers: [TrainerLink] = []
    /// Tells the owner once a week that there is progress to send. Nil:
    /// this model has no business outside the app (the demo, a client's).
    var reminder: ProgressReminder?
    /// The progress file made last, ready to send: its screens show this
    /// one, and not what another one would say.
    @Published var progressMade: ProgressMade?
    /// Demo only: a screen of the session to open on (`--demo-training`).
    @Published public var demoScreen: String?

    /// A session finished with one tap. For `undoWindow` seconds (or until
    /// the summary is left) it can be taken back: only then is the workout
    /// ended and the session sent.
    public struct Finished: Equatable, Sendable {
        public var plan: SessionPlan
        public var at: Date
        /// The workout is ended and the session sent: Undo is gone.
        public var committed: Bool
    }

    /// How long Undo stays on the summary.
    public static let undoWindow: TimeInterval = 60
    private var commitTask: Task<Void, Never>?
    /// A sync is going on now.
    @Published public private(set) var isSyncing = false
    /// False: this build or this mode has no server to sync with (the
    /// demo).
    public var canSync: Bool { sync != nil }
    /// The sync's other end is reps inside this app (Aegis Health), not a
    /// server: the pane then names no server, shows no sync line and no
    /// Sync screen, and never asks to choose between two versions.
    public var syncInApp = false
    /// A client's training or the trainer's own programs, and not what
    /// the owner does: nothing is logged here, no session is changed, and
    /// nothing of it leaves the store for the phone's other parts.
    public internal(set) var isClient = false
    /// False on the Mac: the programme, the exercises and the history are
    /// kept there, and no session is ever run.
    public var logsSessions = true
    /// There is a server that holds what is logged here.
    public var hasServer: Bool { canSync && !syncInApp }

    private var sync: TrainingSync?

    let now: @Sendable () -> Date
    private var surfaces: [RestSurface]
    private let workout: WorkoutSession
    /// The end of a workout that is still being saved (the watch can take
    /// half a minute), and what the workout is to be told once it is: a
    /// session begun meanwhile would otherwise end with the one before it.
    private var ending: Task<Void, Never>?
    private var held: [@MainActor () -> Void] = []
    private var endings = 0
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
            self.workout.begin(sessionID: plan.sessionID, at: plan.workoutStart)
            self.workout.show(plan.workoutStatus(in: snapshot))
        }
    }

    /// The store the app uses: a file in Application Support, or, for the
    /// demo, invented content in memory. Falls back to an empty store in
    /// memory when the file cannot be opened, and says so.
    /// `fixture`: an empty store is filled with the demo's invented
    /// sessions, all of them queued to send (for trying the sync against
    /// a test gateway in the simulator).
    public static func standard(
        demo: Bool, fixture: Bool = false, person: RecordsPerson = .original, workout: WorkoutSession? = nil
    ) -> TrainingModel {
        if demo, let store = try? TrainingStore() {
            try? TrainingDemo.load(into: store)
            // No notification in the demo: it would ask for permission.
            return TrainingModel(store: store, isDemo: true, surfaces: liveSurfaces(notifications: false))
        }
        do {
            let store = try TrainingStore(url: TrainingStore.defaultURL(for: person))
            if fixture, try store.snapshot().exercises.isEmpty {
                try TrainingDemo.load(into: store)
                try store.queueEverythingForSync()
            }
            let model = TrainingModel(store: store, surfaces: liveSurfaces(notifications: true), workout: workout)
            model.reminder = ProgressReminder()
            return model
        } catch {
            // In memory so the pane still opens; nothing would be kept.
            let model = TrainingModel(store: (try? TrainingStore()) ?? Self.emptyStore, surfaces: [])
            model.problem = "The training store could not be opened. Nothing logged now will be kept."
            return model
        }
    }

    /// No one's pane: the gateway has not said who is signed in. Empty,
    /// in memory, with no server.
    public static func nobody() -> TrainingModel {
        TrainingModel(store: (try? TrainingStore()) ?? emptyStore)
    }

    /// Someone else is signed in and gets a model of their own. A session
    /// that is running stays in this person's store, paused, and is there
    /// when they are back; its workout, its rest and its place on the Lock
    /// Screen end now, so nothing of it is measured or shown for the next
    /// person. (Its workout is not saved to Health: when the session goes
    /// on, a new one covers it from its start.) A finish still open to undo
    /// is final.
    public func retire() {
        commitFinish()
        restWatch?.cancel()
        workout.changed = nil
        workout.commanded = nil
        if plan != nil {
            pause()
            tellWorkout { $0.discard() }
        }
        for surface in surfaces {
            surface.restEnded()
            surface.sessionChanged(nil)
        }
        surfaces = []
        sync = nil
    }

    /// Takes a session's Live Activity and rest notification down when
    /// they were left by an earlier run of the app and no model was made
    /// in this one.
    public static func clearSurfaces() {
        for surface in liveSurfaces(notifications: true) {
            surface.restEnded()
            surface.sessionChanged(nil)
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
        surfaces.append(RestActivityController())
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
    /// What the back button of the screen in view does.
    func leaveScreen() {
        switch route {
        case .session: home()
        case .summary: leaveSummary()
        case .received: closeReceived()
        default: back()
        }
    }
    func leaveSummary() {
        commitFinish()
        if path.count > 1 { back() } else { home() }
    }
    /// The session's screen has no session left to show: back to the pane,
    /// unless another screen (its summary) has taken its place already.
    func leaveEndedSession() { if plan == nil, route == .session { home() } }
    public var clock: Date { now() }

    // MARK: Reading

    public func reload() {
        do {
            // Every screen is drawn again for what is published: nothing
            // is when a sync brought nothing new.
            let (read, status) = (try store.snapshot(), try store.syncStatus())
            if read != snapshot { snapshot = read }
            let links = try store.trainerLinks()
            if links != trainers { trainers = links }
            if status != syncStatus { syncStatus = status }
        } catch {
            problem = "The training store could not be read."
        }
    }

    public var settings: TrainingSettings { snapshot.settings }

    /// How recovered each muscle group is, worked out once a minute and
    /// after each change. Nil in Aegis Health, which does not show it yet.
    public var recovery: MuscleRecovery? {
        guard !syncInApp, !isClient else { return nil }
        let at = now(), minute = Int(at.timeIntervalSince1970 / 60)
        if let estimate, estimate.minute == minute { return estimate.recovery }
        let recovery = MuscleRecovery(snapshot, now: at)
        estimate = (minute, recovery)
        return recovery
    }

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

    func attempt(_ what: String, _ work: () throws -> Void) {
        do {
            try work()
            if problem != nil { problem = nil }
        } catch {
            problem = "\(what) could not be saved."
        }
        reload()
    }

    private func keep(_ plan: SessionPlan?) {
        self.plan = plan
        store.keepActivePlan(plan)
        if let plan {
            let status = plan.workoutStatus(in: snapshot)
            tellWorkout { $0.show(status) }
        }
        let live = plan?.liveState(in: snapshot)
        for surface in surfaces { surface.sessionChanged(live) }
    }

    /// Tells the workout something now, or, while the one before is still
    /// being saved, straight after that.
    private func tellWorkout(_ what: @escaping @MainActor (WorkoutSession) -> Void) {
        guard ending != nil else { return what(workout) }
        held.append { [workout] in what(workout) }
    }

    // MARK: Session

    /// Starts a session from a routine (nil: an open session, exercises
    /// added as they are done). One at a time: with a session running,
    /// this opens it.
    public func start(_ routine: Routine?) {
        guard logsSessions else { return }
        if plan == nil {
            let at = now()
            let new = SessionPlan.start(routine: routine, in: snapshot, now: at)
            attempt("The session") {
                try store.save(SessionRecord(
                    id: new.sessionID, routineID: routine?.id, routineRev: routine?.rev, startedAt: TrainingTime.string(at),
                    device: .phone), now: at)
            }
            tellWorkout { $0.begin(sessionID: new.sessionID, at: at) }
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

    /// A weight typed on the keypad, for the set in hand.
    public func setWeight(_ weight: Double) {
        guard var plan else { return }
        plan.setWeight(weight)
        keep(plan)
    }

    public func setReps(_ reps: Int) {
        guard var plan else { return }
        plan.setReps(reps)
        keep(plan)
    }

    /// A set's pill was tapped: that set is the one to do.
    public func select(setID: String) {
        guard var plan else { return }
        plan.select(setID: setID)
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
        if plan.isPaused { tellWorkout { $0.resume(at: at) } }
        plan.resume(now: at)
        guard let logged = plan.log(exercise: currentExercise, now: at) else { return }
        attempt("The set") { try store.save(logged.record, now: at) }
        lastLogged = logged.record
        keep(plan)
        tellWorkout { $0.setLogged(id: logged.record.id, at: at) }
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

    /// Takes back the set just logged: it is removed, and in hand again
    /// with its figures.
    public func undoLastSet() {
        guard var plan, let last = lastLogged, plan.sessionID == last.sessionID else { return }
        attempt("The removal") { try store.removeSet(id: last.id, now: now()) }
        plan.unlog(setID: last.id)
        lastLogged = nil
        keep(plan)
        announceRest()
    }

    /// The effort of the set just logged, from the toast. Tapping the
    /// chip that is lit clears it.
    public func rateLast(_ rpe: Double) {
        // As it is stored now: it may have been corrected since.
        guard let id = lastLogged?.id else { return }
        guard var last = (try? store.set(id: id)) ?? nil, !last.deleted else {
            lastLogged = nil
            return
        }
        last.rpe = last.rpe == rpe ? nil : rpe
        update(last)
    }

    /// The toast was put away.
    public func dismissLastLogged() { lastLogged = nil }

    /// What the watch asked for, done as if tapped here.
    func obey(_ command: WorkoutCommand) {
        guard plan != nil else { return }
        switch command {
        case .logSet: if plan?.current != nil { logSet() }
        case .pause: pause()
        case .resume: resume()
        case .finish: finish()
        case .setLoad(let weight, let reps):
            guard var plan, plan.current != nil else { return }
            if currentExercise?.kind != .timed { plan.setWeight(weight) }
            plan.setReps(reps)
            keep(plan)
        }
    }

    /// A button on the Lock Screen or in the Dynamic Island.
    public func live(_ action: TrainingLiveControl.Action) {
        guard plan?.current != nil else { return }
        switch action {
        case .logSet: logSet()
        case .weightDown: stepWeight(-1)
        case .repsDown: stepReps(-1)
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
        tellWorkout { $0.pause(at: at) }
    }

    public func resume() {
        guard var plan, plan.isPaused else { return }
        let at = now()
        plan.resume(now: at)
        keep(plan)
        announceRest()
        tellWorkout { $0.resume(at: at) }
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

    /// An exercise of Up next, done now: the one in hand comes next.
    public func doNow(_ itemID: String) {
        guard var plan else { return }
        plan.doNow(itemID)
        keep(plan)
    }

    /// Puts an exercise off to the end (its machine is busy).
    public func later(_ itemID: String) {
        guard var plan else { return }
        plan.later(itemID)
        keep(plan)
    }

    /// Exercises typed with their numbers ("dips 3x10, curls 3x12 30"):
    /// each found among the owner's exercises or the standard movements
    /// (taken as theirs), else made. `now`: the first in hand, the others
    /// after it; else all at the end. Answers how many were added.
    @discardableResult
    public func addTyped(_ rows: [PlanChange.Row], now doNow: Bool) -> Int {
        guard var plan else { return 0 }
        var added = 0
        var place: SessionPlan.Place = doNow ? .now : .end
        var lastID: String?
        for row in rows {
            let exercise: Exercise
            if let found = PlanChange.resolve(row.name, in: snapshot, now: now()) {
                if found.fromCatalog {
                    save(found.exercise)
                }
                exercise = snapshot.exercise(found.exercise.id) ?? found.exercise
            } else {
                let made = Exercise(name: row.name.prefix(1).uppercased() + row.name.dropFirst(), updatedAt: TrainingTime.string(now()))
                save(made)
                exercise = snapshot.exercise(made.id) ?? made
            }
            let id = plan.add(exercise, sets: row.sets, reps: row.reps, weight: row.weight, where: place, in: snapshot)
            // The ones after the first follow it, in the order typed.
            if doNow, let lastID, let from = plan.items.firstIndex(where: { $0.id == id }),
               let anchor = plan.items.firstIndex(where: { $0.id == lastID }) {
                let item = plan.items.remove(at: from)
                plan.items.insert(item, at: min(anchor + 1, plan.items.count))
            }
            lastID = id
            if doNow { place = .afterCurrent }
            added += 1
        }
        keep(plan)
        return added
    }

    /// The bar an exercise is loaded on (the plate sheet's choice). Kept
    /// on the exercise, in `bar_weight`, so it travels with it.
    public func setBar(exerciseID: String, weight: Double, unit: WeightUnit) {
        guard var exercise = snapshot.exercise(exerciseID) else { return }
        guard exercise.barWeight != weight || exercise.barUnit != unit else { return }
        exercise.barWeight = weight
        exercise.barUnit = unit
        exercise.updatedAt = TrainingTime.string(now())
        save(exercise)
        if let plan { keep(plan) }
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

    public func swap(_ itemID: String, to exercise: Exercise, weight: Double? = nil) {
        guard var plan else { return }
        plan.swap(itemID, to: exercise, weight: weight, in: snapshot)
        keep(plan)
    }

    /// Swaps the exercise in hand for an alternative, today only. A
    /// standard movement is taken as the owner's first.
    public func swap(_ itemID: String, to alternative: Alternative) {
        var exercise = alternative.exercise
        if alternative.fromCatalog, snapshot.exercise(exercise.id) == nil {
            save(exercise)
            exercise = snapshot.exercise(exercise.id) ?? exercise
        }
        let weight = alternative.weight.map { Weights.convert($0, from: alternative.unit, to: plan?.items.first { $0.id == itemID }?.sets.first?.unit ?? alternative.unit) }
        swap(itemID, to: exercise, weight: weight)
    }

    /// Throws the running session away, logged sets and all: nothing is
    /// kept here, sent, or saved to Health. A session that had been
    /// finished before goes back to how it was then.
    public func abandon() {
        guard let plan else { return }
        restWatch?.cancel()
        if plan.continued != nil {
            putBack(plan)
            path = []
            return
        }
        for surface in surfaces { surface.restEnded() }
        attempt("The session") { try store.removeSession(id: plan.sessionID, now: now()) }
        tellWorkout { $0.discard() }
        keep(nil)
        path = []
        requestSync()
    }

    /// One tap, no question: the session ends and its summary shows, with
    /// Undo. The workout is ended and the session sent when Undo goes
    /// (`commitFinish`). With nothing logged nothing is kept.
    public func finish() {
        guard let plan else { return }
        let at = now()
        restWatch?.cancel()
        for surface in surfaces { surface.restEnded() }
        lastLogged = nil
        commitFinish()
        // Gone on with and nothing more done: it ended when it ended.
        if plan.continued != nil, plan.setsSinceContinued.isEmpty {
            putBack(plan)
            path = [.summary(sessionID: plan.sessionID)]
            return
        }
        if plan.loggedCount == 0 {
            attempt("The session") { try store.discardEmptySession(id: plan.sessionID, now: at) }
            tellWorkout { $0.discard() }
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
        // For going on with it later. Not a record: without it the plan is
        // made from the routine again.
        try? store.saveFinishedPlan(plan)
        keep(nil)
        finished = Finished(plan: plan, at: at, committed: false)
        path = [.summary(sessionID: plan.sessionID)]
        commitTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.undoWindow * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.commitFinish()
        }
    }

    /// Undo is over: the workout ends (Health) and the session is sent.
    public func commitFinish() {
        guard var done = finished, !done.committed else { return }
        commitTask?.cancel()
        commitTask = nil
        done.committed = true
        finished = done
        requestSync()
        remindOfProgress()
        let plan = done.plan
        let at = done.at
        // One end at a time, each after what was asked before it. The model
        // is held until it is done: it may have been retired.
        let before = ending
        let told = held
        held = []
        endings += 1
        let mine = endings
        ending = Task { [self] in
            await before?.value
            for tell in told { tell() }
            // Later: heart rate and the Health workout land here.
            if let measured = await workout.end(at: at) {
                apply(measured, to: plan, endedAt: at)
                requestSync()
            }
            guard mine == endings else { return }
            ending = nil
            let waiting = held
            held = []
            for tell in waiting { tell() }
        }
    }

    /// Takes the finish back: the session runs again where it was.
    public func undoFinish() {
        guard let done = finished, !done.committed, plan == nil else { return }
        commitTask?.cancel()
        commitTask = nil
        attempt("The session") {
            guard var session = try store.session(id: done.plan.sessionID) else { return }
            session.endedAt = nil
            try store.save(session, now: now())
        }
        finished = nil
        keep(done.plan)
        path = [.session]
        announceRest()
    }

    /// How long after its end a session can be gone on with. Later than
    /// that a set done now belongs to a session of its own day, and one
    /// that was forgotten is added in the session's screen.
    public static let continueWindow: TimeInterval = 12 * 3600

    /// Whether `sessionID` is over and can be gone on with now. One
    /// session at a time: not while another runs.
    public func canContinue(_ sessionID: String) -> Bool {
        guard logsSessions, plan == nil, let session = snapshot.session(sessionID), !session.deleted, session.device != .imported,
              let ended = session.ended else { return false }
        return now().timeIntervalSince(ended) < Self.continueWindow
    }

    /// The session that ended last, while it can be gone on with.
    public var continuable: SessionRecord? {
        snapshot.finished.filter { canContinue($0.id) }.max { ($0.ended ?? .distantPast) < ($1.ended ?? .distantPast) }
    }

    /// Goes on with a finished session: it runs again under its id, with
    /// what was logged and what was left to do. The time since its end
    /// counts as a pause, and Health gets a second workout for what is
    /// done from here.
    public func continueSession(_ sessionID: String) {
        if let done = finished, !done.committed {
            if done.plan.sessionID == sessionID { return undoFinish() }
            commitFinish()
        }
        guard canContinue(sessionID), let session = snapshot.session(sessionID) else { return }
        let at = now()
        let again = SessionPlan.again(
            session, kept: (try? store.finishedPlan(sessionID: sessionID)) ?? nil, in: snapshot, now: at)
        attempt("The session") {
            guard var session = try store.session(id: sessionID) else { return }
            session.endedAt = nil
            try store.save(session, now: at)
        }
        guard problem == nil else { return }
        finished = nil
        lastLogged = nil
        tellWorkout { $0.begin(sessionID: sessionID, at: at) }
        keep(again)
        path = [.session]
        announceRest()
    }

    /// Ends a session gone on with as if it had not been: the sets logged
    /// since are removed, its end is the one it had, and the workout begun
    /// for the rest of it is not saved.
    private func putBack(_ plan: SessionPlan) {
        guard let continued = plan.continued else { return }
        for surface in surfaces { surface.restEnded() }
        lastLogged = nil
        let at = now()
        attempt("The session") {
            for set in plan.setsSinceContinued { try store.removeSet(id: set.id, now: at) }
            guard var session = try store.session(id: plan.sessionID) else { return }
            session.endedAt = continued.endedAt
            try store.save(session, now: at)
        }
        tellWorkout { $0.discard() }
        keep(nil)
        requestSync()
    }

    /// The planned sets that were not logged, logged as planned after
    /// all ("I did them"). Their time is the finish's.
    public func logUnloggedAsPlanned() {
        guard var done = finished else { return }
        let at = done.at
        let records: [SetRecord] = done.plan.unloggedSets.compactMap { item, set in
            guard let index = item.sets.firstIndex(where: { $0.id == set.id }) else { return nil }
            let timed = snapshot.exercise(item.exerciseID)?.kind == .timed
            return SetRecord(
                id: set.id, sessionID: done.plan.sessionID, exerciseID: item.exerciseID, ord: index + 1, kind: set.kind,
                weight: set.weight, unit: set.unit, reps: timed ? nil : set.reps, seconds: timed ? set.reps : nil,
                doneAt: TrainingTime.string(at), device: .phone)
        }
        guard !records.isEmpty else { return }
        attempt("The sets") { for record in records { try store.save(record, now: at) } }
        for i in done.plan.items.indices where !done.plan.items[i].skipped {
            for j in done.plan.items[i].sets.indices where !done.plan.items[i].sets[j].isLogged {
                done.plan.items[i].sets[j].loggedAt = at
            }
        }
        finished = done
        if done.committed { requestSync() }
    }

    /// The summary is closed: nothing more to undo.
    public func closeSummary() {
        commitFinish()
        if case .summary = route { if path.count > 1 { back() } else { home() } }
    }

    private func apply(_ measured: WorkoutMeasurements, to plan: SessionPlan, endedAt: Date) {
        attempt("The workout") {
            guard var session = try store.session(id: plan.sessionID) else { return }
            var measured = measured
            if let continued = plan.continued {
                if let earlier = session.hkWorkoutUUID, let new = measured.hkWorkoutUUID, earlier != new {
                    try store.addEarlierWorkout(earlier, sessionID: session.id)
                }
                measured = measured.joined(
                    to: session, firstS: continued.trainedS, secondS: plan.elapsed(now: endedAt) - continued.trainedS)
            }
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
        if lastLogged?.id == set.id { lastLogged = set }
        if var plan, plan.sessionID == set.sessionID {
            plan.reflect(set)
            keep(plan)
        }
    }

    /// Removes a set: a tombstone, so the removal can be sent on.
    public func remove(_ set: SetRecord) {
        attempt("The removal") { try store.removeSet(id: set.id, now: now()) }
        if lastLogged?.id == set.id { lastLogged = nil }
        if var plan, plan.sessionID == set.sessionID {
            plan.forget(setID: set.id)
            keep(plan)
        }
    }

    /// Removes a finished session and its sets. The server is told, when
    /// it has heard of the session. Not for the session that is running.
    public func removeSession(_ sessionID: String) {
        guard plan?.sessionID != sessionID else { return }
        let last = (try? store.session(id: sessionID))??.hkWorkoutUUID
        let saved = ((try? store.takeEarlierWorkouts(sessionID: sessionID)) ?? []) + [last].compactMap { $0 }
        attempt("The removal") { try store.removeSession(id: sessionID, now: now()) }
        // Its workout in Health goes with it, one for each time it ran.
        for uuid in saved { workout.removeSaved(workoutUUID: uuid) }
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

    /// Shows a programme someone sent. Nothing is added until its owner
    /// says so. A running session stays as it is, under it.
    public func receive(_ programme: Result<SharedProgramme, SharedProgramme.Failure>) {
        received = programme
        path.removeAll { $0 == .received }
        path.append(.received)
    }

    /// The received programme is put away, added or not.
    public func closeReceived() {
        received = nil
        path.removeAll { $0 == .received }
    }

    /// Adds the chosen routines of the received programme and the
    /// exercises they need. False: nothing was written.
    @discardableResult
    public func addReceived(routineIDs: Set<String>, placement: ProgrammeArrival.Placement) -> Bool {
        guard case .success(let programme)? = received, !routineIDs.isEmpty,
              ProgrammeArrival.fits(routineIDs.count, placement, in: snapshot) else { return false }
        let records = ProgrammeArrival(programme, in: snapshot)
            .records(programme, routineIDs: routineIDs, placement: placement, in: snapshot)
        attempt("The programme") { try store.add(records, now: now()) }
        guard problem == nil else { return false }
        closeReceived()
        // The library shows the programme itself.
        if !logsSessions { home() } else if route != .programme { open(.programme) }
        requestSync()
        return true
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
