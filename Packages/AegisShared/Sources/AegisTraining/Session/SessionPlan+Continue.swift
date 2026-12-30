import Foundation

extension SessionPlan {
    /// A session that was finished and is being gone on with. Kept in the
    /// plan, so it holds across a restart of the app.
    public struct Continued: Codable, Equatable, Sendable {
        /// When it was taken up again.
        public var at: Date
        /// The end it had, as written: put back when nothing more is done.
        public var endedAt: String
        /// Seconds trained before that end.
        public var trainedS: TimeInterval

        public init(at: Date, endedAt: String, trainedS: TimeInterval) {
            self.at = at
            self.endedAt = endedAt
            self.trainedS = trainedS
        }
    }

    /// Where the workout that measures the session starts: a session gone
    /// on with has one in Health already for what came before.
    public var workoutStart: Date { continued?.at ?? startedAt }

    /// Sets logged since the session was taken up again.
    public var setsSinceContinued: [PlanSet] {
        guard let continued else { return [] }
        return items.flatMap(\.sets).filter { ($0.loggedAt ?? .distantPast) >= continued.at }
    }

    /// A finished session's plan, to go on with it. `kept`: the plan it
    /// was finished with, when this device still has it (today's skips,
    /// swaps and order come back with it). Without one the plan is the
    /// routine's as it stands now. Either way the logged sets are the
    /// records', so a set corrected, added or removed since is as it was
    /// left. The time in between counts as a pause.
    static func again(
        _ session: SessionRecord, kept: SessionPlan?, in snapshot: TrainingSnapshot, now: Date
    ) -> SessionPlan {
        let ended = session.ended ?? now
        let length = max(0, ended.timeIntervalSince(session.started))
        let kept = kept.flatMap { $0.sessionID == session.id && $0.routineID == session.routineID ? $0 : nil }
        let trained = min(length, kept?.elapsed(now: ended) ?? length)

        var plan = kept ?? start(
            routine: snapshot.routine(session.routineID), sessionID: session.id, in: snapshot, now: session.started)
        plan.startedAt = session.started
        plan.rest = nil
        plan.pausedAt = nil
        plan.currentSetID = nil
        // The set to come follows a break, not a rest.
        plan.lastLoggedAt = nil
        plan.pausedS = max(0, now.timeIntervalSince(session.started) - trained)
        plan.continued = Continued(at: now, endedAt: session.endedAt ?? TrainingTime.string(ended), trainedS: trained)
        plan.take(snapshot.setsByExercise(in: session.id).flatMap(\.sets), in: snapshot, fallback: ended)

        if kept == nil {
            // The sets still to do go on from the weight last lifted today.
            for i in plan.items.indices {
                for j in plan.items[i].sets.indices where !plan.items[i].sets[j].isLogged {
                    let set = plan.items[i].sets[j]
                    guard let before = plan.items[i].sets.last(where: { $0.isLogged && $0.kind == set.kind }) else { continue }
                    plan.items[i].sets[j].weight = before.weight
                    plan.items[i].sets[j].unit = before.unit
                }
            }
        }
        return plan
    }

    /// Makes the plan's logged sets those of `records`, in order.
    private mutating func take(_ records: [SetRecord], in snapshot: TrainingSnapshot, fallback: Date) {
        func logged(_ record: SetRecord, target: String) -> PlanSet {
            PlanSet(
                id: record.id, kind: record.kind, target: target, weight: record.weight ?? 0, unit: record.unit,
                reps: record.reps ?? record.seconds ?? 0, rpe: record.rpe, loggedAt: record.done ?? fallback)
        }
        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var placed: Set<String> = []
        for i in items.indices {
            items[i].sets = items[i].sets.compactMap { set in
                if let record = byID[set.id] {
                    placed.insert(record.id)
                    return logged(record, target: set.target)
                }
                // Logged here and removed since.
                return set.isLogged ? nil : set
            }
        }
        items.removeAll { $0.sets.isEmpty }

        for record in records where !placed.contains(record.id) {
            let mine = items.indices.filter { items[$0].exerciseID == record.exerciseID }
            // In the place of a planned set of its kind, else one more.
            if let i = mine.first(where: { items[$0].sets.contains { !$0.isLogged && $0.kind == record.kind } }),
               let j = items[i].sets.firstIndex(where: { !$0.isLogged && $0.kind == record.kind }) {
                items[i].sets[j] = logged(record, target: items[i].sets[j].target)
            } else if let i = mine.last {
                let place = (items[i].sets.lastIndex(where: \.isLogged) ?? -1) + 1
                items[i].sets.insert(logged(record, target: ""), at: place)
            } else {
                let rest = snapshot.exercise(record.exerciseID)?.defaultRestS ?? snapshot.settings.defaultRestS
                items.append(PlanItem(
                    id: TrainingID.make(), exerciseID: record.exerciseID, skipped: false,
                    sets: [logged(record, target: "")], restS: rest))
            }
        }
        if let id = currentItemID, !items.contains(where: { $0.id == id && $0.isOpen }) { currentItemID = nil }
    }
}

extension WorkoutMeasurements {
    /// These figures are of the second part of a session whose first part
    /// is already written on `session`: energy adds up, the average is
    /// weighed by the time trained in each, and what this part did not
    /// measure stays as it was.
    func joined(to session: SessionRecord, firstS: TimeInterval, secondS: TimeInterval) -> WorkoutMeasurements {
        var whole = self
        whole.hkWorkoutUUID = hkWorkoutUUID ?? session.hkWorkoutUUID
        if let before = session.energyKcal { whole.energyKcal = before + (energyKcal ?? 0) }
        if let before = session.hrAvg {
            let (first, second) = (max(0, firstS), max(0, secondS))
            if let after = hrAvg, first + second > 0 {
                whole.hrAvg = ((before * first + after * second) / (first + second)).rounded()
            } else {
                whole.hrAvg = hrAvg ?? before
            }
        }
        whole.hrMin = [session.hrMin, hrMin].compactMap { $0 }.min()
        whole.hrMax = [session.hrMax, hrMax].compactMap { $0 }.max()
        return whole
    }
}

extension TrainingStore {
    // This device's own notes, never sent.
    private static let finishedPlanKey = "finished_plan"
    private static func earlierWorkoutsKey(_ sessionID: String) -> String { "earlier_workouts/\(sessionID)" }

    /// The plan of the session finished last, for going on with it.
    public func saveFinishedPlan(_ plan: SessionPlan) throws {
        try db.write { db in try Self.setSyncState(Self.finishedPlanKey, Self.encode(plan), db) }
    }

    public func finishedPlan(sessionID: String) throws -> SessionPlan? {
        try db.read { db in
            let plan = try Self.syncState(Self.finishedPlanKey, db).flatMap { Self.decode(SessionPlan.self, $0) }
            return plan?.sessionID == sessionID ? plan : nil
        }
    }

    /// A session gone on with has a workout in Health for each part, and
    /// its record names the last. The others, so that removing the session
    /// removes them too.
    public func addEarlierWorkout(_ uuid: String, sessionID: String) throws {
        try db.write { db in
            let key = Self.earlierWorkoutsKey(sessionID)
            var all = try Self.syncState(key, db).flatMap { Self.decode([String].self, $0) } ?? []
            guard !all.contains(uuid) else { return }
            all.append(uuid)
            try Self.setSyncState(key, Self.encode(all), db)
        }
    }

    /// The earlier workouts of a session that is being removed.
    public func takeEarlierWorkouts(sessionID: String) throws -> [String] {
        try db.write { db in
            let key = Self.earlierWorkoutsKey(sessionID)
            let all = try Self.syncState(key, db).flatMap { Self.decode([String].self, $0) } ?? []
            try Self.setSyncState(key, nil, db)
            return all
        }
    }
}
