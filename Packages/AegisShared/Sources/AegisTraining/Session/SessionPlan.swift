import AegisCore
import Foundation

/// One set of the session that is running: planned until it is logged.
public struct PlanSet: Codable, Equatable, Identifiable, Sendable {
    /// The id the set record takes when it is logged.
    public var id: String
    public var kind: SetKind
    /// What the routine asked for ("5", "8-12"); empty for a set added today.
    public var target: String
    public var weight: Double
    public var unit: WeightUnit
    /// Reps, or seconds for a timed exercise.
    public var reps: Int
    public var rpe: Double?
    public var loggedAt: Date?

    public var isLogged: Bool { loggedAt != nil }
}

/// One exercise of the session that is running.
public struct PlanItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var exerciseID: String
    /// The exercise the routine named, when another was done in its place today.
    public var swappedFrom: String?
    public var skipped: Bool
    public var sets: [PlanSet]
    public var restS: Int
    public var group: String?
    public var note: String?
    /// The prefill was raised over last time's: every rep was got.
    public var raised: Raise?

    public var logged: Int { sets.filter(\.isLogged).count }
    public var isDone: Bool { !sets.isEmpty && sets.allSatisfy(\.isLogged) }
    /// Still has something to do.
    public var isOpen: Bool { !skipped && sets.contains { !$0.isLogged } }
    public var nextSetIndex: Int? { sets.firstIndex { !$0.isLogged } }
}

/// The session that is running: the routine as it is being done today
/// (jumps, skips, swaps and additions do not touch the routine itself) and
/// the rest timer. Kept on this device so a session survives the app
/// being closed; only the logged sets become records.
public struct SessionPlan: Codable, Equatable, Sendable {
    public var sessionID: String
    public var routineID: String?
    public var routineName: String
    public var startedAt: Date
    public var items: [PlanItem]
    /// The exercise in hand. Nil: the first with something left.
    public var currentItemID: String?
    public var rest: RestTimer?
    /// When the last set was logged, for `rest_before_s`.
    public var lastLoggedAt: Date?
    /// When the session was paused; nil while it runs.
    public var pausedAt: Date?
    /// Seconds spent paused in pauses that are over.
    public var pausedS: TimeInterval?
    /// A set of the exercise in hand picked out of turn (its pill was
    /// tapped). Nil: the first not logged.
    public var currentSetID: String?
    /// Set when the session had been finished and is being gone on with.
    public var continued: Continued?

    // MARK: Building

    public static func start(
        routine: Routine?, sessionID: String = TrainingID.make(), in snapshot: TrainingSnapshot, now: Date
    ) -> SessionPlan {
        var plan = SessionPlan(
            sessionID: sessionID, routineID: routine?.id, routineName: routine?.name ?? "Open session", startedAt: now,
            items: [])
        for item in routine?.items ?? [] {
            guard let exercise = snapshot.exercise(item.exerciseID) else { continue }
            plan.items.append(Self.item(for: exercise, targets: item.sets, routineItem: item, in: snapshot, sessionID: sessionID))
        }
        return plan
    }

    /// Three work sets, for an exercise the routine does not have.
    static let adHocTargets = [SetTarget](repeating: SetTarget(kind: .work), count: 3)

    static func item(
        for exercise: Exercise, targets: [SetTarget], routineItem: RoutineItem?, in snapshot: TrainingSnapshot,
        sessionID: String
    ) -> PlanItem {
        let last = Programme.lastSets(exerciseID: exercise.id, in: snapshot, excluding: sessionID)
        let best = Records.records(exerciseID: exercise.id, in: snapshot).best1RM
        let bestKg = best.map { $0.value * $0.unit.kilograms }
        var counts: [SetKind: Int] = [:]
        var sets = targets.map { target -> PlanSet in
            let index = counts[target.kind, default: 0]
            counts[target.kind] = index + 1
            let fill = Programme.prefill(
                target: target, index: index, exercise: exercise, last: last, best1RMKg: bestKg, settings: snapshot.settings)
            let reps = exercise.kind == .timed ? (last.first { $0.kind == target.kind }?.seconds ?? max(fill.reps, 30)) : fill.reps
            return PlanSet(
                id: TrainingID.make(), kind: target.kind, target: routineItem == nil ? "" : target.repsText,
                weight: fill.weight, unit: fill.unit, reps: reps)
        }
        // A set with no reps to go on (no target, not done before) starts
        // from the set before it, else from last time's work sets.
        if exercise.kind != .timed {
            let lastReps = last.first { $0.kind == .work && ($0.reps ?? 0) > 0 }?.reps
                ?? last.first { ($0.reps ?? 0) > 0 }?.reps
            for index in sets.indices where sets[index].reps == 0 {
                let before = sets[..<index].last { $0.reps > 0 }?.reps
                // Nothing at all: ten, as for an exercise added today.
                sets[index].reps = before ?? lastReps ?? 10
            }
        }
        // Every rep got last time: a step more weight, or a rep more.
        var raised: Raise?
        if routineItem != nil, let raise = Progression.raise(targets: targets, exercise: exercise, last: last) {
            Progression.apply(raise, to: &sets, targets: targets)
            raised = raise
        }
        // Never done, and nothing else names a weight: begin at the one
        // the server worked out from the closest exercise the owner does.
        if last.isEmpty, exercise.kind != .timed, sets.allSatisfy({ $0.weight == 0 }),
           let start = ExerciseSearch.start(for: exercise.id, in: snapshot) {
            for index in sets.indices where sets[index].kind != .warmup {
                sets[index].weight = start.weight
                sets[index].unit = start.unit
            }
        }
        return PlanItem(
            id: TrainingID.make(), exerciseID: exercise.id, skipped: false, sets: sets,
            restS: routineItem?.restS ?? exercise.defaultRestS ?? snapshot.settings.defaultRestS,
            group: routineItem?.group, note: routineItem?.note, raised: raised)
    }

    // MARK: Where things stand

    /// The exercise and set in hand.
    public var current: (item: Int, set: Int)? {
        if let id = currentItemID, let index = items.firstIndex(where: { $0.id == id }), items[index].isOpen,
           let set = items[index].nextSetIndex {
            if let picked = currentSetID, let chosen = items[index].sets.firstIndex(where: { $0.id == picked && !$0.isLogged }) {
                return (index, chosen)
            }
            return (index, set)
        }
        guard let index = items.firstIndex(where: \.isOpen), let set = items[index].nextSetIndex else { return nil }
        return (index, set)
    }

    public var loggedCount: Int { items.reduce(0) { $0 + $1.logged } }

    /// Sets to do today: skipped exercises count only what was logged.
    public var plannedCount: Int { items.reduce(0) { $0 + ($1.skipped ? $1.logged : $1.sets.count) } }

    public var progress: Double {
        plannedCount == 0 ? 0 : Double(loggedCount) / Double(plannedCount)
    }

    /// Exercises still to come after the one in hand, in the order they
    /// will be done.
    public var upNext: [PlanItem] {
        guard let current else { return [] }
        let after = items[(current.item + 1)...].filter(\.isOpen)
        let before = items[..<current.item].filter(\.isOpen)
        return Array(after + before)
    }

    /// "Row, set 2 of 3" for what comes after the set in hand is logged.
    public func nextLine(in snapshot: TrainingSnapshot) -> String? {
        guard let current else { return nil }
        let item = items[current.item]
        let set = item.sets[current.set]
        let name = snapshot.exerciseName(item.exerciseID)
        let weight = set.weight > 0 ? "\(Fmt.weight(set.weight, set.unit)) x \(set.reps)" : "x \(set.reps)"
        return "\(name), set \(current.set + 1) of \(item.sets.count): \(weight)"
    }

    /// Where the session stands, for a watch to show.
    public func workoutStatus(in snapshot: TrainingSnapshot) -> WorkoutStatus {
        var exercise: String?
        var setNumber = 0
        var sets = 0
        var load: String?
        var status = WorkoutStatus(
            routine: routineName, exercise: nil, set: 0, sets: 0, load: nil,
            next: upNext.first.map { snapshot.exerciseName($0.exerciseID) }, logged: loggedCount, planned: plannedCount,
            clockStart: clockStart, pausedElapsed: isPaused ? elapsed(now: pausedAt ?? startedAt) : nil, restEnds: rest?.endAt)
        if let current {
            let item = items[current.item]
            let set = item.sets[current.set]
            exercise = snapshot.exerciseName(item.exerciseID)
            setNumber = current.set + 1
            sets = item.sets.count
            load = set.weight > 0 ? "\(Fmt.weight(set.weight, set.unit)) × \(set.reps)" : "× \(set.reps)"
            let timed = snapshot.exercise(item.exerciseID)?.kind == .timed
            status.weight = timed ? nil : set.weight
            status.reps = set.reps
            status.unit = timed ? nil : set.unit.rawValue
            status.step = snapshot.exercise(item.exerciseID)?.step(in: set.unit) ?? set.unit.defaultStep
            status.setLine = setLine(item: item, set: current.set)
        }
        status.exercise = exercise
        status.set = setNumber
        status.sets = sets
        status.load = load
        return status
    }

    /// "set 3 of 3", or "warm-up" for one.
    public func setLine(item: PlanItem, set index: Int) -> String {
        if item.sets[index].kind == .warmup { return "warm-up" }
        let work = item.sets.filter { $0.kind != .warmup }
        let number = item.sets[...index].filter { $0.kind != .warmup }.count
        return "set \(number) of \(work.count)"
    }

    /// The set in hand for the Lock Screen.
    public func liveState(in snapshot: TrainingSnapshot) -> LiveSessionState {
        var state = LiveSessionState(
            routine: routineName, exercise: nil, setLine: "", weight: 0, unit: .lb, reps: 0, timed: false, step: 5,
            restStart: rest?.startedAt, restEnd: rest?.endAt, next: nil, logged: loggedCount, planned: plannedCount,
            paused: isPaused)
        if let current {
            let item = items[current.item]
            let set = item.sets[current.set]
            let exercise = snapshot.exercise(item.exerciseID)
            state.exercise = snapshot.exerciseName(item.exerciseID)
            state.setLine = setLine(item: item, set: current.set)
            state.weight = set.weight
            state.unit = set.unit
            state.reps = set.reps
            state.timed = exercise?.kind == .timed
            state.step = exercise?.step(in: set.unit) ?? set.unit.defaultStep
        }
        if let after = upNext.first, let set = after.sets.first(where: { !$0.isLogged && $0.kind != .warmup }) ?? after.sets.first {
            let figure = set.weight > 0 ? "\(Fmt.number(set.weight)) × \(set.reps)" : "× \(set.reps)"
            state.next = "\(snapshot.exerciseName(after.exerciseID)) · \(figure)"
        }
        return state
    }

    // MARK: Pausing

    public var isPaused: Bool { pausedAt != nil }

    /// Time trained so far: the clock stands still while paused.
    public func elapsed(now: Date) -> TimeInterval {
        max(0, (pausedAt ?? now).timeIntervalSince(startedAt) - (pausedS ?? 0))
    }

    /// Where a running clock counts from: the start, moved on by the time
    /// spent paused.
    public var clockStart: Date { startedAt.addingTimeInterval(pausedS ?? 0) }

    /// Stops the session clock and the rest where they are.
    public mutating func pause(now: Date) {
        guard pausedAt == nil else { return }
        pausedAt = now
    }

    /// Starts the clocks again. A rest that was running picks up with the
    /// time it had left.
    public mutating func resume(now: Date) {
        guard let since = pausedAt else { return }
        let paused = max(0, now.timeIntervalSince(since))
        pausedS = (pausedS ?? 0) + paused
        pausedAt = nil
        if let rest {
            self.rest = RestTimer(startedAt: rest.startedAt.addingTimeInterval(paused), endAt: rest.endAt.addingTimeInterval(paused))
        }
        lastLoggedAt = lastLoggedAt?.addingTimeInterval(paused)
    }

    // MARK: Changing the set in hand

    /// Moves the weight of the set in hand by `steps` steps. The sets
    /// after it that had the same weight follow.
    public mutating func stepWeight(_ steps: Int, step: Double) {
        guard let current else { return }
        let old = items[current.item].sets[current.set].weight
        // Off the step's grid (187 with a step of 5), the first press
        // goes to the grid: up to 190, down to 185.
        let ratio = step > 0 ? old / step : old
        let unitStep = step > 0 ? step : 1
        let onGrid = abs(ratio - ratio.rounded()) < 1e-6
        let places: Double
        if onGrid {
            places = ratio.rounded() + Double(steps)
        } else if steps > 0 {
            places = ratio.rounded(.up) + Double(steps - 1)
        } else {
            places = ratio.rounded(.down) + Double(steps + 1)
        }
        setWeight(max(0, places * unitStep))
    }

    /// Puts a weight on the set in hand. The sets after it of the same
    /// kind that had the same weight follow.
    public mutating func setWeight(_ weight: Double) {
        guard let current else { return }
        let old = items[current.item].sets[current.set].weight
        let new = max(0, weight)
        let kind = items[current.item].sets[current.set].kind
        items[current.item].sets[current.set].weight = new
        for index in items[current.item].sets.indices[current.set...] {
            let set = items[current.item].sets[index]
            if !set.isLogged, set.kind == kind, set.weight == old { items[current.item].sets[index].weight = new }
        }
    }

    /// Puts a number of reps (or seconds) on the set in hand.
    public mutating func setReps(_ reps: Int) {
        guard let current else { return }
        items[current.item].sets[current.set].reps = max(0, reps)
    }

    /// Makes a set of the exercise in hand the one to do next.
    public mutating func select(setID: String) {
        guard let current, items[current.item].sets.contains(where: { $0.id == setID && !$0.isLogged }) else { return }
        currentSetID = setID
    }

    public mutating func stepReps(_ steps: Int) {
        guard let current else { return }
        items[current.item].sets[current.set].reps = max(0, items[current.item].sets[current.set].reps + steps)
    }

    /// Tapping the chip that is lit clears it.
    public mutating func setRPE(_ rpe: Double?) {
        guard let current else { return }
        let now = items[current.item].sets[current.set].rpe
        items[current.item].sets[current.set].rpe = now == rpe ? nil : rpe
    }

    // MARK: Logging

    public struct Logged: Equatable, Sendable {
        public var record: SetRecord
        /// Seconds of rest that started, 0 for none (mid superset, or the
        /// session is done).
        public var restS: Int
    }

    /// Logs the set in hand as it stands and moves on. The rest timer
    /// that was running is replaced.
    public mutating func log(exercise: Exercise?, now: Date) -> Logged? {
        guard let current else { return nil }
        var item = items[current.item]
        var set = item.sets[current.set]
        set.loggedAt = now
        item.sets[current.set] = set
        items[current.item] = item

        let timed = exercise?.kind == .timed
        let record = SetRecord(
            id: set.id, sessionID: sessionID, exerciseID: item.exerciseID,
            ord: current.set + 1, kind: set.kind, weight: set.weight, unit: set.unit,
            reps: timed ? nil : set.reps, seconds: timed ? set.reps : nil, rpe: set.rpe,
            doneAt: TrainingTime.string(now),
            restBeforeS: lastLoggedAt.map { max(0, Int(now.timeIntervalSince($0).rounded())) })
        lastLoggedAt = now
        currentSetID = nil
        // The sets still to do that had nothing to start from start from
        // this one.
        for index in item.sets.indices where !item.sets[index].isLogged && item.sets[index].kind == set.kind {
            if item.sets[index].reps == 0 { item.sets[index].reps = set.reps }
            if item.sets[index].weight == 0, set.weight > 0 { item.sets[index].weight = set.weight }
        }
        items[current.item] = item

        // In a superset, a set of each exercise in turn; the rest comes
        // when the round is over.
        var restS = item.restS
        var next: Int?
        if let group = item.group, !group.isEmpty {
            let members = items.indices.filter { items[$0].group == group && items[$0].isOpen }
            if let after = members.first(where: { $0 > current.item }) {
                next = after
                restS = 0
            } else if let first = members.first {
                next = first
            }
        } else if item.isOpen {
            next = current.item
        }
        if next == nil {
            next = items.indices.first { $0 > current.item && items[$0].isOpen } ?? items.indices.first { items[$0].isOpen }
        }
        currentItemID = next.map { items[$0].id }
        if next == nil { restS = 0 }
        rest = RestTimer.start(seconds: restS, now: now)
        return Logged(record: record, restS: rest == nil ? 0 : restS)
    }

    // MARK: Today's changes

    public mutating func jump(to itemID: String) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[index].skipped = false
        currentItemID = itemID
        currentSetID = nil
    }

    /// Does an exercise now: it takes the place of the one in hand, which
    /// comes straight after it.
    public mutating func doNow(_ itemID: String) {
        guard let from = items.firstIndex(where: { $0.id == itemID }) else { return }
        var item = items.remove(at: from)
        item.skipped = false
        let place = current.map { $0.item } ?? items.count
        items.insert(item, at: min(place, items.count))
        currentItemID = itemID
        currentSetID = nil
    }

    /// The exercise that comes after `itemID` once it is put off: the
    /// first of Up next that is not it.
    private func following(_ itemID: String) -> String? {
        upNext.first { $0.id != itemID }?.id
    }

    /// Puts an exercise off until the end of the session (its machine is
    /// busy). The one after it comes up if it was in hand.
    public mutating func later(_ itemID: String) {
        guard let from = items.firstIndex(where: { $0.id == itemID }) else { return }
        let inHand = current.map { items[$0.item].id } == itemID
        let next = following(itemID)
        let item = items.remove(at: from)
        items.append(item)
        if inHand { currentItemID = next ?? itemID }
        currentSetID = nil
    }

    /// Takes back a logged set: it is to do again, and in hand.
    public mutating func unlog(setID: String) {
        for i in items.indices {
            guard let j = items[i].sets.firstIndex(where: { $0.id == setID }) else { continue }
            // A new id: the one logged is now a removal on its way to the
            // server, and is not written again.
            let fresh = TrainingID.make()
            items[i].sets[j].id = fresh
            items[i].sets[j].loggedAt = nil
            items[i].sets[j].rpe = nil
            items[i].skipped = false
            currentItemID = items[i].id
            currentSetID = fresh
            rest = nil
        }
    }

    /// Sets the effort of a set already logged (the toast's chips).
    public mutating func setRPE(_ rpe: Double?, setID: String) {
        for i in items.indices {
            guard let j = items[i].sets.firstIndex(where: { $0.id == setID }) else { continue }
            items[i].sets[j].rpe = rpe
        }
    }

    /// Puts the exercises still to come in the order given, after the one
    /// in hand. Exercises that are done or skipped go before it, in the
    /// order they were, so the ones to come are the rest of the list.
    /// Ids that are not still to come are ignored; one that is left out
    /// keeps its turn after those named.
    public mutating func reorder(upNext ids: [String]) {
        guard let current else { return }
        let inHand = items[current.item]
        let open = items.filter { $0.isOpen && $0.id != inHand.id }
        let named = ids.compactMap { id in open.first { $0.id == id } }
        let namedIDs = Set(named.map(\.id))
        let unnamed = open.filter { !namedIDs.contains($0.id) }
        let closed = items.filter { !$0.isOpen && $0.id != inHand.id }
        items = closed + [inHand] + named + unnamed
        currentItemID = inHand.id
    }

    /// Leaves an exercise out today. What was logged of it stays.
    public mutating func skip(_ itemID: String) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        let inHand = current.map { items[$0.item].id } == itemID
        let next = following(itemID)
        items[index].skipped = true
        if inHand || currentItemID == itemID { currentItemID = next }
        currentSetID = nil
    }

    /// Exercises left out today, in order.
    public var skippedItems: [PlanItem] { items.filter(\.skipped) }

    /// Planned sets not logged, of the exercises not left out.
    public var unloggedSets: [(item: PlanItem, set: PlanSet)] {
        items.filter { !$0.skipped }.flatMap { item in item.sets.filter { !$0.isLogged }.map { (item, $0) } }
    }

    /// One more set of an exercise, like its last.
    public mutating func addSet(to itemID: String) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        let template = items[index].sets.last
        items[index].sets.append(PlanSet(
            id: TrainingID.make(), kind: template?.kind == .warmup ? .work : (template?.kind ?? .work), target: "",
            weight: template?.weight ?? 0, unit: template?.unit ?? .lb, reps: template?.reps ?? 0))
        items[index].skipped = false
    }

    /// An exercise the routine does not have, after the one in hand.
    public mutating func add(_ exercise: Exercise, in snapshot: TrainingSnapshot) {
        _ = add(exercise, sets: nil, reps: nil, weight: nil, where: .afterCurrent, in: snapshot)
    }

    /// Where an exercise added today goes.
    public enum Place: Sendable {
        /// Straight after the one in hand.
        case afterCurrent
        /// In hand now; the one that was comes after it.
        case now
        /// At the end.
        case end
    }

    /// An exercise the routine does not have, with the sets, reps and
    /// weight typed for it (nil: three sets, as last time). Answers its id.
    @discardableResult
    public mutating func add(
        _ exercise: Exercise, sets: Int?, reps: Int?, weight: Double?, where place: Place, in snapshot: TrainingSnapshot
    ) -> String {
        let targets = sets.map { [SetTarget](repeating: SetTarget(kind: .work), count: max(1, $0)) } ?? Self.adHocTargets
        var item = Self.item(for: exercise, targets: targets, routineItem: nil, in: snapshot, sessionID: sessionID)
        for index in item.sets.indices {
            if let reps { item.sets[index].reps = reps }
            if let weight { item.sets[index].weight = weight }
        }
        if item.sets.allSatisfy({ $0.reps == 0 }), exercise.kind != .timed {
            for index in item.sets.indices { item.sets[index].reps = 10 }
        }
        let hadCurrent = current != nil
        switch place {
        case .afterCurrent:
            items.insert(item, at: current.map { $0.item + 1 } ?? items.count)
            if !hadCurrent || items.count == 1 { currentItemID = item.id }
        case .end:
            items.append(item)
            if !hadCurrent { currentItemID = item.id }
        case .now:
            items.insert(item, at: current.map { $0.item } ?? items.count)
            currentItemID = item.id
            currentSetID = nil
        }
        return item.id
    }

    /// Another exercise in this one's place, today only. Sets already
    /// logged stay with the exercise they were done on.
    /// `weight`: what the new exercise starts at (an estimate); nil keeps
    /// its own prefill. The reps of the plan are kept either way.
    public mutating func swap(_ itemID: String, to exercise: Exercise, weight: Double? = nil, in snapshot: TrainingSnapshot) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        let old = items[index]
        guard old.exerciseID != exercise.id else { return }
        let open = old.sets.filter { !$0.isLogged }
        let targets = open.map { SetTarget(kind: $0.kind) }
        var new = Self.item(
            for: exercise, targets: targets.isEmpty ? Self.adHocTargets : targets, routineItem: nil, in: snapshot,
            sessionID: sessionID)
        new.swappedFrom = old.swappedFrom ?? old.exerciseID
        new.restS = old.restS
        new.group = old.group
        for (offset, set) in open.enumerated() where new.sets.indices.contains(offset) {
            new.sets[offset].target = set.target
            // Same sets, same reps: only the movement changes.
            if set.reps > 0 || new.sets[offset].reps == 0 { new.sets[offset].reps = set.reps }
            if let weight, new.sets[offset].kind != .warmup { new.sets[offset].weight = weight }
        }
        if old.logged == 0 {
            items[index] = new
        } else {
            items[index].sets = old.sets.filter(\.isLogged)
            items.insert(new, at: index + 1)
        }
        if currentItemID == itemID || currentItemID == nil { currentItemID = new.id }
        currentSetID = nil
    }

    /// A logged set was corrected: the plan shows the same figures.
    public mutating func reflect(_ record: SetRecord) {
        for i in items.indices {
            guard let j = items[i].sets.firstIndex(where: { $0.id == record.id }) else { continue }
            items[i].sets[j].weight = record.weight ?? 0
            items[i].sets[j].unit = record.unit
            items[i].sets[j].reps = record.reps ?? record.seconds ?? 0
            items[i].sets[j].rpe = record.rpe
            items[i].sets[j].kind = record.kind
        }
    }

    /// A logged set was removed: it leaves the plan too.
    public mutating func forget(setID: String) {
        for i in items.indices { items[i].sets.removeAll { $0.id == setID } }
    }
}
