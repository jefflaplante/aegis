import Foundation

/// What a client's progress file says: this list of fields and no other.
/// It is built up from nothing, never cut down from a record, so a field
/// that reps gains later is not in it until someone puts it here.
///
/// Days and no times; no name, note, device, place, body weight or Apple
/// Health id; no session outside the trainer's programmes; no exercise
/// name the client made up. Each file covers everything so far, so one
/// that is lost leaves no gap and one that comes twice changes nothing.
public struct ProgressReport: Codable, Equatable, Sendable {
    public struct Programme: Codable, Equatable, Sendable {
        public var id: String
        public var version: Int
    }

    /// An exercise, by the trainer's own id when it is one of the
    /// programme's, or as the standard movement it is. Neither: one the
    /// client made, of which only the way it is counted is told.
    public struct Movement: Codable, Equatable, Hashable, Sendable {
        public var id: String?
        public var standard: String?
        /// The standard movement's own name, never the client's for it.
        public var name: String?
        public var kind: ExerciseKind
    }

    public struct Session: Codable, Equatable, Sendable {
        /// Made from the client's own id so that it is the same in every
        /// file to this trainer, and like nothing another trainer gets.
        public var id: String
        /// Its place in `programmes`, and the version that was followed.
        public var programme: Int
        public var version: Int
        /// The trainer's id of the routine.
        public var routine: String
        /// "2026-03-02".
        public var day: String
        public var minutes: Int
        public var hrAvg: Int?
        public var hrMax: Int?
        public var sets: [Set]

        enum CodingKeys: String, CodingKey {
            case id, version, routine, day, minutes, sets
            case programme = "program"
            case hrAvg = "hr_avg"
            case hrMax = "hr_max"
        }
    }

    public struct Set: Codable, Equatable, Sendable {
        /// Its exercise's place in `exercises`.
        public var exercise: Int
        public var kind: SetKind
        public var weight: Double?
        public var unit: WeightUnit?
        public var reps: Int?
        public var seconds: Int?
        public var rpe: Double?

        enum CodingKeys: String, CodingKey {
            case rpe
            case exercise = "e"
            case kind = "k"
            case weight = "w"
            case unit = "u"
            case reps = "r"
            case seconds = "s"
        }
    }

    /// The one-time code of the programme file this began with.
    public var slot: String
    /// The day it was made, and its number: of two files the later is the
    /// one with the later day, then the higher number.
    public var made: String
    public var number: Int
    /// The first day it covers, when sessions before it did not fit.
    public var from: String?
    public var programmes: [Programme]
    public var exercises: [Movement]
    /// Oldest first.
    public var sessions: [Session]

    enum CodingKeys: String, CodingKey {
        case slot, made, number, from, exercises, sessions
        case programmes = "programs"
    }

    /// Whether this one says more than `other`, a file of the same client.
    public func isLater(than other: ProgressReport) -> Bool { (made, number) > (other.made, other.number) }

    // MARK: Reading

    static let mostSessions = 6000, mostSets = 200, mostExercises = 400, mostProgrammes = 100

    /// Takes a report out of bytes someone else made. One thing out of
    /// place and none of it is taken.
    static func read(_ data: Data) -> ProgressReport? {
        guard let report = try? JSONDecoder().decode(ProgressReport.self, from: data), report.isSound else { return nil }
        return report
    }

    var isSound: Bool {
        guard SharedProgramme.isID(slot), Self.isDay(made), (1...1_000_000).contains(number), from.map(Self.isDay) ?? true,
              (1...Self.mostProgrammes).contains(programmes.count), exercises.count <= Self.mostExercises,
              sessions.count <= Self.mostSessions,
              programmes.allSatisfy({ SharedProgramme.isID($0.id) && (1...100_000).contains($0.version) }),
              Swift.Set(programmes.map(\.id)).count == programmes.count,
              Swift.Set(sessions.map(\.id)).count == sessions.count
        else { return false }
        return exercises.allSatisfy(isSound) && sessions.allSatisfy(isSound)
    }

    private func isSound(_ movement: Movement) -> Bool {
        (movement.id.map(SharedProgramme.isID) ?? true) && (movement.standard.map(SharedProgramme.isID) ?? true)
            && (movement.name.map { SharedProgramme.line($0, 120) == $0 } ?? true)
            && (movement.standard == nil) == (movement.name == nil)
    }

    private func isSound(_ session: Session) -> Bool {
        let heart = 20...260
        return SharedProgramme.isID(session.id) && SharedProgramme.isID(session.routine) && Self.isDay(session.day)
            && programmes.indices.contains(session.programme) && (1...100_000).contains(session.version)
            && (0...1440).contains(session.minutes) && session.sets.count <= Self.mostSets
            && (session.hrAvg.map(heart.contains) ?? true) && (session.hrMax.map(heart.contains) ?? true)
            && session.sets.allSatisfy { set in
                exercises.indices.contains(set.exercise) && (set.weight.map { (0...5000).contains($0) && set.unit != nil } ?? true)
                    && (set.reps.map((0...1000).contains) ?? true) && (set.seconds.map((0...86_400).contains) ?? true)
                    && (set.rpe.map((0...10).contains) ?? true)
            }
    }

    /// A day of the calendar, written "2026-03-02".
    static func isDay(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard text.utf8.count == 10, parts.map(\.utf8.count) == [4, 2, 2], parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]), (2000...2200).contains(year)
        else { return false }
        return DateComponents(calendar: Calendar(identifier: .gregorian), year: year, month: month, day: day).isValidDate
    }
}
