import CryptoKit
import Foundation

/// What a client's progress files say, put together. Each file covers
/// everything up to the day it was made, or everything since a day it
/// names, so the files of one phone are laid over each other in the order
/// they were made and the order they arrived in does not matter.
enum ClientHistory {
    /// A file that was opened, and the phone that signed it.
    struct File: Equatable, Sendable {
        var phone: String
        var report: ProgressReport
    }

    struct Session: Equatable, Sendable {
        var id: String
        var phone: String
        var programme: String
        var version: Int
        var routine: String
        var day: String
        /// Its place among the sessions of its file.
        var place: Int
        var minutes: Int
        var hrAvg: Int?
        var hrMax: Int?
        var sets: [Set]

        /// The same training, whichever phone tells of it.
        var content: Content { Content(routine: routine, day: day, sets: sets) }
    }

    struct Set: Hashable, Sendable {
        var movement: ProgressReport.Movement
        var kind: SetKind
        var weight: Double?
        var unit: WeightUnit?
        var reps: Int?
        var seconds: Int?
        var rpe: Double?
    }

    struct Content: Hashable, Sendable {
        var routine: String
        var day: String
        var sets: [Set]
    }

    /// Oldest first. A session that two phones tell of is there once: a
    /// client who moved to a new phone may have sent it from both. A file does
    /// not tell the hour, so on the day they moved, the old phone's come first.
    static func sessions(_ files: [File]) -> [Session] {
        var out: [Session] = [], seen: [Content: String] = [:]
        var phones: [String] = []
        for file in files where !phones.contains(file.phone) { phones.append(file.phone) }
        for phone in phones {
            var held: [Session] = []
            for file in files.filter({ $0.phone == phone }).sorted(by: { $1.report.isLater(than: $0.report) }) {
                if let from = file.report.from { held.removeAll { $0.day >= from } } else { held = [] }
                held += file.report.sessions.enumerated().map { session($1, $0, file) }
            }
            for session in held {
                if let other = seen[session.content], other != phone { continue }
                seen[session.content] = phone
                out.append(session)
            }
        }
        let met = Dictionary(uniqueKeysWithValues: phones.enumerated().map { ($1, $0) })
        return out.sorted { ($0.day, met[$0.phone] ?? 0, $0.place, $0.id) < ($1.day, met[$1.phone] ?? 0, $1.place, $1.id) }
    }

    /// The files that still say something: those no later file of the same
    /// phone covers whole. The others can go.
    static func needed(_ files: [File]) -> [Bool] {
        files.indices.map { at in
            !files.indices.contains { other in
                guard files[other].phone == files[at].phone, files[other].report.isLater(than: files[at].report) else { return false }
                guard let from = files[other].report.from else { return true }
                return files[at].report.from.map { from <= $0 } ?? false
            }
        }
    }

    private static func session(_ session: ProgressReport.Session, _ place: Int, _ file: File) -> Session {
        Session(
            id: name(file.phone, session.id), phone: file.phone, programme: file.report.programmes[session.programme].id,
            version: session.version, routine: session.routine, day: session.day, place: place, minutes: session.minutes,
            hrAvg: session.hrAvg, hrMax: session.hrMax,
            sets: session.sets.map {
                Set(movement: file.report.exercises[$0.exercise], kind: $0.kind, weight: $0.weight, unit: $0.unit,
                    reps: $0.reps, seconds: $0.seconds, rpe: $0.rpe)
            })
    }

    /// No phone can name another's session.
    private static func name(_ phone: String, _ id: String) -> String {
        String(ClientID.hex(Data(SHA256.hash(data: Data("\(phone) \(id)".utf8)))).prefix(32))
    }

    /// How what is known changes with new files.
    struct Difference: Equatable, Sendable {
        var new = 0
        /// Sets and days that were put right.
        var corrected = 0
        /// Sessions the client took out.
        var removed = 0
        var isNothing: Bool { new + corrected + removed == 0 }
    }

    static func difference(_ old: [Session], _ new: [Session]) -> Difference {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let after = Swift.Set(new.map(\.id))
        var out = Difference()
        for session in new {
            guard let was = before[session.id] else { out.new += 1; continue }
            if was.content != session.content || was.minutes != session.minutes { out.corrected += 1 }
        }
        out.removed = old.filter { !after.contains($0.id) }.count
        return out
    }

    /// The sessions as the client's store keeps them. A file tells the day
    /// and not the time, so each begins at noon, and its sets follow each
    /// other through the minutes it took.
    static func records(
        _ sessions: [Session], in snapshot: TrainingSnapshot, zone: TimeZone = .current
    ) -> (exercises: [Exercise], sessions: [SessionRecord], sets: [SetRecord]) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var exercises: [String: Exercise] = [:]
        var records: [SessionRecord] = [], sets: [SetRecord] = []
        var onDay: [String: Int] = [:]
        for session in sessions {
            let parts = session.day.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, let noon = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
            else { continue }
            // Two on a day, in the order they were done.
            let start = noon.addingTimeInterval(Double(onDay[session.day, default: 0]))
            onDay[session.day, default: 0] += 1
            let length = Double(max(session.minutes, 1) * 60)
            records.append(SessionRecord(
                id: session.id, routineID: session.routine, startedAt: TrainingTime.string(start, zone: zone),
                endedAt: TrainingTime.string(start.addingTimeInterval(length), zone: zone),
                hrAvg: session.hrAvg.map(Double.init), hrMax: session.hrMax.map(Double.init)))
            var ords: [String: Int] = [:]
            for (at, set) in session.sets.enumerated() {
                let exercise = exercise(set.movement, snapshot)
                if snapshot.exercise(exercise.id) == nil { exercises[exercise.id] = exercise }
                ords[exercise.id, default: 0] += 1
                let done = start.addingTimeInterval((length * Double(at + 1) / Double(session.sets.count + 1)).rounded(.down))
                sets.append(SetRecord(
                    id: "\(session.id)-\(at + 1)", sessionID: session.id, exerciseID: exercise.id, ord: ords[exercise.id] ?? 1, kind: set.kind,
                    weight: set.weight, unit: set.unit ?? .lb, reps: set.reps, seconds: set.seconds, rpe: set.rpe,
                    doneAt: TrainingTime.string(done, zone: zone)))
            }
        }
        return (exercises.values.sorted { $0.id < $1.id }, records, sets)
    }

    /// The exercise a movement is in the client's store.
    private static func exercise(_ movement: ProgressReport.Movement, _ snapshot: TrainingSnapshot) -> Exercise {
        if let id = movement.id {
            return snapshot.exercise(id) ?? Exercise(id: id, name: "Exercise no longer in the program", equipment: .other, kind: movement.kind)
        }
        if let standard = movement.standard {
            return snapshot.exercise(standard) ?? snapshot.catalog.first { $0.id == standard }?.adopted
                ?? Exercise(id: standard, name: movement.name ?? "Standard exercise", equipment: .other, kind: movement.kind)
        }
        let id = "own-\(movement.kind.rawValue)"
        return snapshot.exercise(id) ?? Exercise(id: id, name: "An exercise of their own", equipment: .other, kind: movement.kind)
    }
}
