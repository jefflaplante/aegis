import Foundation

/// A trainer's programme against what is followed here already. A new
/// version changes the routines it is about in place, so what was lifted
/// in them stays with them.
public struct TrainerArrival: Equatable, Sendable {
    public enum Standing: Equatable, Sendable {
        case new
        case update(from: Int)
        /// This version is here, or a later one.
        case here(Int)
    }

    public enum Change: Equatable, Sendable {
        case added, same
        case changed([String])
        /// The trainer changed it and so did the owner: both, in words,
        /// each against what the trainer sent before.
        case crossed(mine: [String], theirs: [String])
        /// The trainer took it out.
        case dropped
    }

    public struct Day: Equatable, Identifiable, Sendable {
        /// The trainer's id.
        public var id: String
        /// As the trainer sends it, in the owner's exercises. For one that
        /// was dropped, the owner's own.
        public var routine: Routine
        /// The owner's routine it is about.
        public var mine: Routine?
        public var change: Change
    }

    public let standing: Standing
    public let days: [Day]
    public let movements: [String: ProgrammeArrival.Movement]

    private let programme: SharedProgramme
    private let from: SharedProgramme.Trainer
    private let link: TrainerLink?
    private let followed: TrainerLink.Followed?

    /// Nil when the programme is not a trainer's.
    public init?(_ programme: SharedProgramme, links: [TrainerLink], in snapshot: TrainingSnapshot) {
        guard let from = programme.trainer else { return nil }
        (self.programme, self.from) = (programme, from)
        link = links.first { $0.trainer == from.key }
        followed = link?.programmes.first { $0.id == from.programmeID }

        // What an exercise of theirs became the last time, it still is.
        var found = ProgrammeArrival(programme, in: snapshot).movements
        let before = Dictionary((followed?.exercises ?? [:]).map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        for exercise in programme.exercises {
            if let own = before[exercise.id].flatMap(snapshot.exercise), own.kind == exercise.kind {
                found[exercise.id] = .init(exercise: own, origin: .yours)
            }
        }
        movements = found

        guard let followed else {
            standing = .new
            days = programme.routines.map { Day(id: $0.id, routine: Self.mapped($0, found), mine: nil, change: .added) }
            return
        }
        standing = from.version > followed.version ? .update(from: followed.version) : .here(followed.version)
        var out: [Day] = programme.routines.map { theirs in
            let sent = Self.mapped(theirs, found)
            guard let day = followed.days.last(where: { $0.theirs == theirs.id }), let mine = snapshot.routine(day.mine) else {
                return Day(id: theirs.id, routine: sent, mine: nil, change: .added)
            }
            let theirsChanged = sent.items != day.items, mineChanged = mine.items != day.items || mine.archived
            if theirsChanged, mineChanged, mine.items != sent.items || mine.archived {
                let words = mine.archived ? ["You archived it."] : Programme.diff(from: day.items, to: mine.items, in: snapshot)
                return Day(
                    id: theirs.id, routine: sent, mine: mine,
                    change: .crossed(mine: words, theirs: Self.words(day.items, sent.items, found, snapshot)))
            }
            if theirsChanged {
                return Day(id: theirs.id, routine: sent, mine: mine, change: .changed(Self.words(day.items, sent.items, found, snapshot)))
            }
            if day.name != sent.name { return Day(id: theirs.id, routine: sent, mine: mine, change: .changed(["Now called \(sent.name)."])) }
            if day.note != sent.note { return Day(id: theirs.id, routine: sent, mine: mine, change: .changed(["The note on it changed."])) }
            return Day(id: theirs.id, routine: sent, mine: mine, change: day.dropped ? .changed(["Back in the programme."]) : .same)
        }
        let sent = Set(programme.routines.map(\.id))
        for day in followed.days where !day.dropped && !sent.contains(day.theirs) {
            if let mine = snapshot.routine(day.mine) { out.append(Day(id: day.theirs, routine: mine, mine: mine, change: .dropped)) }
        }
        days = out
    }

    /// The days that need the owner's word.
    public var crossed: [Day] { days.filter { if case .crossed = $0.change { return true } else { return false } } }

    private static func mapped(_ routine: Routine, _ movements: [String: ProgrammeArrival.Movement]) -> Routine {
        var routine = routine
        routine.items = routine.items.compactMap { item in
            guard let movement = movements[item.exerciseID] else { return nil }
            var item = item
            item.exerciseID = movement.exercise.id
            return item
        }
        return routine
    }

    /// Exercises that are not here yet have a name too.
    private static func words(
        _ old: [RoutineItem], _ new: [RoutineItem], _ movements: [String: ProgrammeArrival.Movement], _ snapshot: TrainingSnapshot
    ) -> [String] {
        var with = TrainingSnapshot(exercises: snapshot.exercises)
        with.exercises += movements.values.map(\.exercise).filter { snapshot.exercise($0.id) == nil }
        return Programme.diff(from: old, to: new, in: with)
    }

    /// What to write. `theirs`: of the crossed days, those that become the
    /// trainer's; the others stay the owner's.
    public func records(
        theirs: Set<String>, shares: Bool, placement: ProgrammeArrival.Placement, in snapshot: TrainingSnapshot, now: Date
    ) -> (records: ProgrammeArrival.Records, updates: [Routine], link: TrainerLink) {
        var link = self.link ?? TrainerLink(trainer: from.key, slot: from.slot)
        link.slot = from.slot
        if shares { link.startSharing() }
        var followed = self.followed ?? .init(id: from.programmeID, name: programme.name, versions: [], days: [], exercises: [:])
        (followed.name, followed.perWeek, followed.weeks) = (programme.name, from.perWeek, from.weeks)
        followed.asksHeart = from.asksHeart ? true : nil
        followed.versions.append(.init(number: from.version, since: now))
        for (theirs, movement) in movements { followed.exercises[movement.exercise.id] = theirs }

        var added: [Routine] = [], updates: [Routine] = [], schedule = snapshot.schedule
        let before = followed.days.filter { !$0.dropped }.map(\.mine)
        // Kept out of the rotation the first time, it stays out.
        let turns = self.followed == nil ? placement != .aside : before.contains(where: schedule.rotation.contains) || before.isEmpty
        if self.followed == nil, placement == .instead { schedule = Schedule(rev: schedule.rev) }
        for day in days {
            let at = followed.days.lastIndex { $0.theirs == day.id }
            if day.change == .dropped, let at {
                followed.days[at].dropped = true
                schedule.rotation.removeAll { $0 == followed.days[at].mine }
                schedule.pins = schedule.pins.filter { $0.value != followed.days[at].mine }
                continue
            }
            guard var mine = day.mine, let at else {
                let new = Routine(name: day.routine.name, items: day.routine.items, note: day.routine.note)
                added.append(new)
                followed.days.append(.init(theirs: day.id, mine: new.id, items: new.items, name: new.name, note: new.note))
                if turns {
                    // After the programme's own days, not after the owner's.
                    let last = schedule.rotation.lastIndex { id in followed.days.contains { $0.mine == id && $0.theirs != day.id } }
                    schedule.rotation.insert(new.id, at: last.map { $0 + 1 } ?? schedule.rotation.endIndex)
                    for (weekday, routine) in programme.days where routine == day.id && schedule.pins[weekday] == nil {
                        if placement == .instead || self.followed != nil { schedule.pins[weekday] = new.id }
                    }
                }
                continue
            }
            let old = followed.days[at]
            if mine.name == old.name { mine.name = day.routine.name }
            if mine.note == old.note { mine.note = day.routine.note }
            var takes = false
            switch day.change {
            case .changed: takes = true
            case .crossed: takes = theirs.contains(day.id)
            default: break
            }
            if takes { (mine.items, mine.archived) = (day.routine.items, false) }
            if mine != day.mine { updates.append(mine) }
            if old.dropped, turns, !schedule.rotation.contains(mine.id) { schedule.rotation.append(mine.id) }
            followed.days[at] = .init(
                theirs: day.id, mine: mine.id, items: day.routine.items, name: day.routine.name, note: day.routine.note)
        }

        let used = Set((added + updates).flatMap(\.items).map(\.exerciseID))
        var exercises: [Exercise] = []
        for theirs in programme.exercises {
            guard let movement = movements[theirs.id], used.contains(movement.exercise.id),
                  movement.origin != .yours || movement.exercise.archived, !exercises.contains(where: { $0.id == movement.exercise.id })
            else { continue }
            var exercise = movement.exercise
            exercise.archived = false
            exercises.append(exercise)
        }
        if let at = link.programmes.firstIndex(where: { $0.id == followed.id }) { link.programmes[at] = followed } else { link.programmes.append(followed) }
        return (.init(exercises: exercises, routines: added, schedule: schedule == snapshot.schedule ? nil : schedule), updates, link)
    }

    /// Whether the rotation has room for what is added.
    public func fits(_ placement: ProgrammeArrival.Placement, in snapshot: TrainingSnapshot) -> Bool {
        ProgrammeArrival.fits(days.filter { $0.change == .added }.count, standing == .new ? placement : .after, in: snapshot)
    }
}
