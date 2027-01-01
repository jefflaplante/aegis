import CryptoKit
import Foundation

/// Routines one person sends to another, as a file: in Messages, by
/// AirDrop, by mail. It stands on its own, for the two have nothing in
/// common but the app: not a server, not the ids of their exercises.
///
/// It holds routines and the exercises they name, never a session, a set
/// that was done or a record. What is read from a file was written by
/// someone else: `init(data:)` keeps only what the store and the server
/// take (the limits are `reps`' own), and nothing is added to the
/// programme before its owner has seen it and said so.
public struct SharedProgramme: Equatable, Sendable {
    public static let pathExtension = "aegisprogramme"
    static let format = "aegis-programme"
    static let version = 1
    /// Far more than any programme needs.
    public static let longestFile = 1 << 20

    /// What the sender called it.
    public var name: String
    /// Everything `routines` name, under the sender's ids.
    public var exercises: [Exercise]
    /// In the order they come round in. Their ids are the sender's.
    public var routines: [Routine]
    /// Weekdays that have a routine of their own ("mon" to "sun").
    public var days: [String: String]
    /// Set when it comes from a trainer. An app from before this reads the
    /// rest and adds it as any programme.
    public var trainer: Trainer?

    /// What a trainer's app puts with a programme, so that whoever follows
    /// it can send back how it goes. It names nobody.
    public struct Trainer: Equatable, Sendable {
        /// The programme, the same in each of its versions.
        public var programmeID: String
        /// From 1, one more each time it is sent changed.
        public var version: Int
        /// The trainer's public key (P-256, X9.63): progress is sealed to it.
        public var key: Data
        /// Made for the one client this file was prepared for. The first
        /// progress file that carries it is theirs.
        public var slot: String
        /// Sessions a week, and for how many weeks, when the trainer said.
        public var perWeek: Int?
        public var weeks: Int?
        /// The trainer would like heart rate too. The client still decides.
        public var asksHeart = false

        public init(
            programmeID: String, version: Int, key: Data, slot: String, perWeek: Int? = nil, weeks: Int? = nil, asksHeart: Bool = false
        ) {
            (self.programmeID, self.version, self.key, self.slot) = (programmeID, version, key, slot)
            (self.perWeek, self.weeks, self.asksHeart) = (perWeek, weeks, asksHeart)
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        case unreadable, newer, empty

        public var message: String {
            switch self {
            case .unreadable: return "This file could not be read as a programme. Ask for it to be sent again."
            case .newer: return "This programme was sent from a newer version of the app. Update this one, then open it again."
            case .empty: return "There are no routines in this file."
            }
        }
    }

    // MARK: Sending

    /// The routines of `ids` as they are sent. Notes and fixed weights are
    /// the sender's own business and stay behind unless asked for: a set
    /// with a fixed weight then asks for what was lifted last time.
    public init(
        name: String, routineIDs ids: [String], in snapshot: TrainingSnapshot, notes: Bool = false, weights: Bool = false
    ) {
        self.name = name
        routines = ids.compactMap { id in
            guard var routine = snapshot.routine(id) else { return nil }
            // An exercise that is not here has no name to send.
            routine.items = routine.items.filter { snapshot.exercise($0.exerciseID) != nil }.map { item in
                var item = item
                if !notes { item.note = nil }
                if !weights { item.sets = item.sets.map(Self.withoutWeight) }
                return item
            }
            if !notes { routine.note = "" }
            return routine
        }
        var seen: Set<String> = []
        exercises = routines.flatMap(\.items).compactMap { item in
            guard seen.insert(item.exerciseID).inserted, var exercise = snapshot.exercise(item.exerciseID) else { return nil }
            if !notes { exercise.notes = "" }
            return exercise
        }
        let sent = Set(routines.map(\.id))
        days = snapshot.schedule.pins.filter { sent.contains($0.value) }
    }

    private static func withoutWeight(_ set: SetTarget) -> SetTarget {
        var set = set
        if set.weightRule == .fixed { set.weightRule = .last }
        set.weight = nil
        set.unit = nil
        return set
    }

    /// Whether any of these routines names a weight, or carries a note.
    public static func holds(routineIDs ids: [String], in snapshot: TrainingSnapshot) -> (weights: Bool, notes: Bool) {
        let all = SharedProgramme(name: "", routineIDs: ids, in: snapshot, notes: true, weights: true)
        return (
            all.routines.contains { $0.items.contains { $0.sets.contains { $0.weight != nil } } },
            all.routines.contains { !$0.note.isEmpty || $0.items.contains { !($0.note ?? "").isEmpty } }
                || all.exercises.contains { !$0.notes.isEmpty })
    }

    public func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(File(
            format: Self.format, version: Self.version, name: name,
            exercises: exercises.map {
                File.Movement(
                    id: $0.id, name: $0.name, equipment: $0.equipment.rawValue, muscles: $0.muscles, kind: $0.kind.rawValue,
                    perSide: $0.perSide, restS: $0.defaultRestS, notes: $0.notes.isEmpty ? nil : $0.notes)
            },
            routines: routines.map {
                File.Day(id: $0.id, name: $0.name, note: $0.note.isEmpty ? nil : $0.note, items: $0.items)
            },
            days: days.isEmpty ? nil : days,
            trainer: trainer.map {
                File.From(
                    programme: $0.programmeID, version: $0.version, key: $0.key.base64EncodedString(), slot: $0.slot,
                    perWeek: $0.perWeek, weeks: $0.weeks, heart: $0.asksHeart ? true : nil)
            }))
    }

    /// "Upper Lower.aegisprogramme": the name, without what a file name
    /// cannot hold.
    public var fileName: String {
        let kept = name.map { $0.isLetter || $0.isNumber || " -_()".contains($0) ? $0 : " " }
        let words = String(kept).split(separator: " ").joined(separator: " ")
        return "\(words.isEmpty ? "Programme" : String(words.prefix(60))).\(Self.pathExtension)"
    }

    /// Writes the file where the share sheet can take it from. The one
    /// before it goes: nothing that was shared is kept.
    public func write(in folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("Programme")) throws -> URL {
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName)
        try data().write(to: url, options: .atomic)
        return url
    }

    // MARK: Receiving

    public static func isProgramme(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == pathExtension
    }

    /// Reads a file that was opened from outside the app. The system's
    /// copy of it, in this app's Inbox, is deleted.
    public static func read(_ url: URL) -> Result<SharedProgramme, Failure> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            if url.deletingLastPathComponent().lastPathComponent == "Inbox" { try? FileManager.default.removeItem(at: url) }
        }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= longestFile,
              let data = try? Data(contentsOf: url) else { return .failure(.unreadable) }
        return Result { try SharedProgramme(data: data) }.mapError { $0 as? Failure ?? .unreadable }
    }

    public init(data: Data) throws {
        guard data.count <= Self.longestFile, let head = try? JSONDecoder().decode(Head.self, from: data),
              head.format == Self.format else { throw Failure.unreadable }
        guard head.version <= Self.version else { throw Failure.newer }
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { throw Failure.unreadable }

        var movements: [String: Exercise] = [:]
        for movement in file.exercises.prefix(400) {
            guard let name = Self.line(movement.name, 120), !movement.id.isEmpty else { continue }
            movements[movement.id] = Exercise(
                id: movement.id, name: name, equipment: movement.equipment.flatMap(Equipment.init) ?? .other,
                muscles: (movement.muscles ?? []).prefix(12).compactMap { Self.line($0, 40) },
                kind: movement.kind.flatMap(ExerciseKind.init) ?? .weightReps, perSide: movement.perSide ?? false,
                defaultRestS: movement.restS.map(Self.rest), notes: Self.text(movement.notes, 2000))
        }
        var ids: Set<String> = []
        routines = file.routines.prefix(30).compactMap { day in
            guard let name = Self.line(day.name, 120), ids.insert(day.id).inserted else { return nil }
            let items = day.items.filter { movements[$0.exerciseID] != nil }.prefix(40).map(Self.checked)
            return items.isEmpty ? nil : Routine(id: day.id, name: name, items: Array(items), note: Self.text(day.note, 2000))
        }
        guard !routines.isEmpty else { throw Failure.empty }
        var seen: Set<String> = []
        exercises = routines.flatMap(\.items).compactMap { seen.insert($0.exerciseID).inserted ? movements[$0.exerciseID] : nil }
        let here = Set(routines.map(\.id))
        days = (file.days ?? [:]).filter { Schedule.weekdays.contains($0.key) && here.contains($0.value) }
        name = Self.line(file.name ?? "", 120) ?? routines[0].name
        trainer = file.trainer.flatMap(Self.checked)
    }

    /// One that is not whole is left out: the programme is then an ordinary
    /// one, and nothing can be sent to whoever made it.
    private static func checked(_ from: File.From) -> Trainer? {
        guard isID(from.programme), isID(from.slot), (1...100_000).contains(from.version),
              let key = Data(base64Encoded: from.key), (try? P256.KeyAgreement.PublicKey(x963Representation: key)) != nil
        else { return nil }
        return Trainer(
            programmeID: from.programme, version: from.version, key: key, slot: from.slot,
            perWeek: from.perWeek.flatMap { (1...14).contains($0) ? $0 : nil },
            weeks: from.weeks.flatMap { (1...104).contains($0) ? $0 : nil }, asksHeart: from.heart ?? false)
    }

    /// An id as the apps make them: nothing in it that a path, a query or
    /// a page could take for something else.
    static func isID(_ text: String) -> Bool {
        (1...64).contains(text.utf8.count) && text.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
        }
    }

    private static func rest(_ seconds: Int) -> Int { min(max(seconds, 0), 3600) }

    private static func checked(_ item: RoutineItem) -> RoutineItem {
        var item = item
        item.restS = item.restS.map(rest)
        item.group = item.group.flatMap { line($0, 16) }
        let note = text(item.note, 500)
        item.note = note.isEmpty ? nil : note
        item.sets = item.sets.prefix(20).map { set in
            var set = set
            let reps = { (n: Int) in min(max(n, 0), 1000) }
            (set.reps, set.repsMin, set.repsMax) = (set.reps.map(reps), set.repsMin.map(reps), set.repsMax.map(reps))
            if let low = set.repsMin, let high = set.repsMax, low > high { (set.repsMin, set.repsMax) = (high, low) }
            if let weight = set.weight, !(0...5000).contains(weight) || set.unit == nil { set.weight = nil }
            if set.weight == nil { set.unit = nil }
            if let pct = set.pct, !(pct > 0 && pct <= 150) { set.pct = nil }
            if (set.weightRule == .fixed && set.weight == nil) || (set.weightRule == .pct1RM && set.pct == nil) {
                set.weightRule = .last
            }
            return set
        }
        return item
    }

    /// One line of someone else's text: no control or direction marks, no
    /// breaks, at most `limit` bytes (the server counts bytes). Nil when
    /// nothing is left.
    static func line(_ text: String, _ limit: Int) -> String? {
        let words = clean(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let out = clip(words, limit)
        return out.isEmpty ? nil : out
    }

    private static func text(_ text: String?, _ limit: Int) -> String {
        clip(clean(text ?? "").trimmingCharacters(in: .whitespacesAndNewlines), limit)
    }

    private static func clean(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control where scalar != "\n" && scalar != "\t": continue
            // The joiner inside an emoji is a format mark that is needed.
            case .format where scalar != "\u{200D}": continue
            default: out.append(scalar)
            }
        }
        return String(out)
    }

    private static func clip(_ text: String, _ limit: Int) -> String {
        var out = text
        while out.utf8.count > limit { out.removeLast() }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: The file

    private struct Head: Decodable {
        var format: String
        var version: Int
    }

    private struct File: Codable {
        struct Movement: Codable {
            var id: String
            var name: String
            var equipment: String?
            var muscles: [String]?
            var kind: String?
            var perSide: Bool?
            var restS: Int?
            var notes: String?

            enum CodingKeys: String, CodingKey {
                case id, name, equipment, muscles, kind, notes
                case perSide = "per_side"
                case restS = "default_rest_s"
            }
        }

        struct Day: Codable {
            var id: String
            var name: String
            var note: String?
            var items: [RoutineItem]
        }

        struct From: Codable {
            var programme: String
            var version: Int
            var key: String
            var slot: String
            var perWeek: Int?
            var weeks: Int?
            var heart: Bool?

            enum CodingKeys: String, CodingKey {
                case programme, version, key, slot, weeks, heart
                case perWeek = "per_week"
            }
        }

        var format: String
        var version: Int
        var name: String?
        var exercises: [Movement]
        var routines: [Day]
        var days: [String: String]?
        var trainer: From?

        init(
            format: String, version: Int, name: String?, exercises: [Movement], routines: [Day], days: [String: String]?,
            trainer: From?
        ) {
            (self.format, self.version, self.name) = (format, version, name)
            (self.exercises, self.routines, self.days, self.trainer) = (exercises, routines, days, trainer)
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            format = try c.decode(String.self, forKey: .format)
            version = try c.decode(Int.self, forKey: .version)
            name = try c.decodeIfPresent(String.self, forKey: .name)
            exercises = try c.decode([Movement].self, forKey: .exercises)
            routines = try c.decode([Day].self, forKey: .routines)
            days = try c.decodeIfPresent([String: String].self, forKey: .days)
            // A strange one does not spoil the programme.
            trainer = try? c.decodeIfPresent(From.self, forKey: .trainer)
        }
    }
}
