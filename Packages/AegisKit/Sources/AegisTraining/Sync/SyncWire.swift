import Foundation

// What goes to the server's `sync` tool and what comes back. The names are
// the server's (`reps`). It reads a record strictly (an unknown field is
// refused), so a record is sent as the store keeps it and nothing more;
// what it answers is read loosely, so a value this version does not know
// costs one field and not the whole answer.

/// The server's routines, exercises and schedule at one revision.
public struct SyncProgramme: Equatable, Sendable {
    public var rev: Int
    public var exercises: [Exercise]
    public var routines: [Routine]
    public var schedule: Schedule

    public init(rev: Int, exercises: [Exercise] = [], routines: [Routine] = [], schedule: Schedule = Schedule()) {
        self.rev = rev
        self.exercises = exercises
        self.routines = routines
        self.schedule = schedule
    }
}

/// What the server answered to one batch.
public struct SyncAnswer: Equatable, Sendable {
    /// The id of the server's store. A different one is a different store.
    public var store: String
    public var acked: [String]
    /// Record id and the reason, in the server's order.
    public var refused: [Refusal]
    public var programmeRev: Int
    /// Present when the server's programme is newer than the one named in
    /// the request.
    public var programme: SyncProgramme?
    public var serverTime: String?

    public struct Refusal: Equatable, Sendable {
        public var id: String
        public var reason: String
        public init(id: String, reason: String) {
            self.id = id
            self.reason = reason
        }
    }

    public init(
        store: String = "", acked: [String] = [], refused: [Refusal] = [], programmeRev: Int = 0,
        programme: SyncProgramme? = nil, serverTime: String? = nil
    ) {
        self.store = store
        self.acked = acked
        self.refused = refused
        self.programmeRev = programmeRev
        self.programme = programme
        self.serverTime = serverTime
    }

    /// Reads the server's answer. Nil: not an answer to a sync.
    public static func decode(_ data: Data) -> SyncAnswer? {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data), wire.acked != nil || wire.refused != nil else {
            return nil
        }
        return SyncAnswer(
            store: wire.store ?? "", acked: wire.acked ?? [],
            refused: (wire.refused ?? []).map { Refusal(id: $0.id ?? "", reason: $0.reason ?? "refused") },
            programmeRev: wire.programme_rev ?? 0, programme: wire.programme?.model, serverTime: wire.server_time)
    }

    // swiftlint:disable identifier_name
    private struct Wire: Decodable {
        var store: String?
        var acked: [String]?
        var refused: [WireRefusal]?
        var programme_rev: Int?
        var programme: WireProgramme?
        var server_time: String?
    }

    private struct WireRefusal: Decodable {
        var id: String?
        var reason: String?
    }

    private struct WireProgramme: Decodable {
        var rev: Int?
        var exercises: [WireExercise]?
        var routines: [WireRoutine]?
        var schedule: WireSchedule?

        var model: SyncProgramme {
            SyncProgramme(
                rev: rev ?? 0, exercises: (exercises ?? []).compactMap(\.model), routines: (routines ?? []).compactMap(\.model),
                schedule: Schedule(
                    rotation: schedule?.rotation ?? [], pins: Schedule.namedPins(schedule?.pins ?? [:]), rev: schedule?.rev ?? 0))
        }
    }

    private struct WireExercise: Decodable {
        var id: String?
        var name: String?
        var equipment: String?
        var muscles: [String]?
        var kind: String?
        var per_side: Bool?
        var default_rest_s: Int?
        var step: Double?
        var step_unit: String?
        var bar_weight: Double?
        var bar_unit: String?
        var notes: String?
        var archived: Bool?
        var source_ref: String?
        var updated_at: String?

        var model: Exercise? {
            guard let id, !id.isEmpty else { return nil }
            // The server writes "none" as zero or as empty text.
            let step = step.flatMap { $0 > 0 ? $0 : nil }
            let bar = bar_weight.flatMap { $0 > 0 ? $0 : nil }
            return Exercise(
                id: id, name: name ?? "", equipment: Equipment(rawValue: equipment ?? "") ?? .other, muscles: muscles ?? [],
                kind: ExerciseKind(rawValue: kind ?? "") ?? .weightReps, perSide: per_side ?? false,
                defaultRestS: default_rest_s.flatMap { $0 > 0 ? $0 : nil }, step: step,
                stepUnit: step == nil ? nil : WeightUnit(rawValue: step_unit ?? ""), barWeight: bar,
                barUnit: bar == nil ? nil : WeightUnit(rawValue: bar_unit ?? ""), notes: notes ?? "", archived: archived ?? false,
                sourceRef: (source_ref ?? "").isEmpty ? nil : source_ref, updatedAt: updated_at ?? "")
        }
    }

    private struct WireRoutine: Decodable {
        var id: String?
        var name: String?
        var rev: Int?
        var items: [RoutineItem]?
        var note: String?
        var archived: Bool?
        var updated_at: String?
        var updated_by: String?

        var model: Routine? {
            guard let id, !id.isEmpty else { return nil }
            let items = (items ?? []).map { item -> RoutineItem in
                var item = item
                if let rest = item.restS, rest <= 0 { item.restS = nil }
                if item.note?.isEmpty == true { item.note = nil }
                return item
            }
            return Routine(
                id: id, name: name ?? "", rev: rev ?? 0, items: items, note: note ?? "", archived: archived ?? false,
                updatedAt: updated_at ?? "", updatedBy: UpdatedBy(rawValue: updated_by ?? "") ?? .cli)
        }
    }

    private struct WireSchedule: Decodable {
        var rotation: [String]?
        var pins: [String: String]?
        var rev: Int?
    }
    // swiftlint:enable identifier_name
}

/// A record as the server's `sync` takes it: the stored record with its
/// `type`, and for a routine or the schedule the server revision the
/// change was made on.
enum SyncRecordBody {
    static func object<T: Encodable>(_ value: T, type: RecordType, extra: [String: Any] = [:]) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(value),
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        object["type"] = type.rawValue
        for (key, value) in extra { object[key] = value }
        return object
    }
}
