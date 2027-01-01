import CryptoKit
import Foundation

/// The client's side of one trainer: the programmes of theirs that are
/// followed, and the key pair made for them alone. It is kept with the
/// training it is about, so it moves to a new phone with a backup.
public struct TrainerLink: Codable, Equatable, Identifiable, Sendable {
    /// One of the trainer's programmes, as it was added here.
    public struct Followed: Codable, Equatable, Sendable {
        /// A version, and when it was added.
        public struct Version: Codable, Equatable, Sendable {
            public var number: Int
            public var since: Date
        }

        /// A routine of the programme and the owner's own that it became.
        public struct Day: Codable, Equatable, Sendable {
            public var theirs: String
            public var mine: String
            /// What the trainer sent last, in the owner's exercises: where
            /// the routine differs from it, the owner changed it.
            public var items: [RoutineItem]
            public var name: String
            public var note: String
            /// Not in the programme any more. Its sessions still are.
            public var dropped = false
        }

        public var id: String
        public var name: String
        public var versions: [Version]
        public var days: [Day]
        /// The owner's exercise to the trainer's.
        public var exercises: [String: String]
        public var perWeek: Int?
        public var weeks: Int?
        /// The trainer asked for heart rate as well.
        public var asksHeart: Bool?

        public var version: Int { versions.map(\.number).max() ?? 1 }

        func version(at date: Date) -> Int {
            (versions.last { $0.since <= date } ?? versions.first)?.number ?? 1
        }
    }

    /// The trainer's public key. Two trainers are two links.
    public var trainer: Data
    public var slot: String
    /// The private half of the key that signs for this trainer only. Nil
    /// until the owner chooses to share.
    public var signer: Data?
    public var programmes: [Followed]
    /// How many files were made.
    public var files = 0
    public var lastShared: Date?
    /// Average and top heart rate go too. Off unless the owner says.
    public var heart = false
    /// A weekly reminder to send a file.
    public var reminds = false

    public var id: Data { trainer }
    public var shares: Bool { signer != nil }

    public init(trainer: Data, slot: String, programmes: [Followed] = [], shares: Bool = false) {
        (self.trainer, self.slot, self.programmes) = (trainer, slot, programmes)
        if shares { startSharing() }
    }

    /// The same key again when sharing was on before: the trainer then
    /// still knows who it is.
    public mutating func startSharing() {
        if signer == nil { signer = P256.Signing.PrivateKey().rawRepresentation }
    }

    var signingKey: P256.Signing.PrivateKey? { signer.flatMap { try? P256.Signing.PrivateKey(rawRepresentation: $0) } }

    /// What the trainer sees of whose files these are.
    public var client: ClientID? { signingKey.map { ClientID(publicKey: $0.publicKey.x963Representation) } }

    /// The programme a routine of the owner's belongs to.
    public func followed(routineID: String?) -> Followed? {
        routineID.flatMap { id in programmes.first { $0.days.contains { $0.mine == id } } }
    }

    // MARK: The report

    /// What the next file would say, from what is in the store now.
    public func report(_ snapshot: TrainingSnapshot, now: Date, calendar: Calendar = .current) -> ProgressReport {
        let salt = signingKey?.publicKey.x963Representation ?? Data()
        var movements: [ProgressReport.Movement] = [], places: [ProgressReport.Movement: Int] = [:]
        let sessions: [ProgressReport.Session] = snapshot.sessions.compactMap { session in
            guard !session.deleted, let ended = session.ended, let at = programmes.firstIndex(where: { programme in
                programme.days.contains { $0.mine == session.routineID }
            }), let day = programmes[at].days.first(where: { $0.mine == session.routineID }) else { return nil }
            let sets: [ProgressReport.Set] = snapshot.setsByExercise(in: session.id).flatMap(\.sets).filter(\.counts).prefix(ProgressReport.mostSets).map { set in
                let movement = self.movement(set.exerciseID, programmes[at], snapshot)
                let place = places[movement] ?? movements.count
                if place == movements.count {
                    places[movement] = place
                    movements.append(movement)
                }
                let weight = set.weight.map { min(max($0, 0), 5000) }
                return ProgressReport.Set(
                    exercise: place, kind: set.kind, weight: weight, unit: weight == nil ? nil : set.unit,
                    reps: set.reps.map { min(max($0, 0), 1000) }, seconds: set.seconds.map { min(max($0, 0), 86_400) },
                    rpe: set.rpe.map { min(max($0, 0), 10) })
            }
            guard !sets.isEmpty else { return nil }
            let beats = { (rate: Double?) in heart ? rate.map { Int(min(max($0, 20), 260).rounded()) } : nil }
            return ProgressReport.Session(
                id: Self.name(session.id, salt), programme: at, version: programmes[at].version(at: session.started),
                routine: day.theirs, day: Self.day(session, calendar),
                minutes: min(max(Int((ended.timeIntervalSince(session.started) / 60).rounded()), 0), 1440),
                hrAvg: beats(session.hrAvg), hrMax: beats(session.hrMax), sets: sets)
        }
        // By day and not by time: two on one day stay in the order done.
        let order = Dictionary(snapshot.sessions.map { (Self.name($0.id, salt), $0.started) }, uniquingKeysWith: { a, _ in a })
        return ProgressReport(
            slot: slot, made: Self.day(now, calendar), number: files + 1, from: nil,
            programmes: programmes.map { .init(id: $0.id, version: $0.version) }, exercises: movements,
            sessions: sessions.sorted { (order[$0.id] ?? .distantPast) < (order[$1.id] ?? .distantPast) }
                .suffix(ProgressReport.mostSessions))
    }

    private func movement(_ id: String, _ programme: Followed, _ snapshot: TrainingSnapshot) -> ProgressReport.Movement {
        let kind = snapshot.exercise(id)?.kind ?? .weightReps
        if let theirs = programme.exercises[id] { return .init(id: theirs, kind: kind) }
        // By its id: a movement the owner gave a name of their own is sent
        // under the standard one.
        if let standard = snapshot.catalog.first(where: { $0.id == id }), standard.exercise.kind == kind,
           SharedProgramme.isID(standard.id), SharedProgramme.line(standard.name, 120) == standard.name {
            return .init(standard: standard.id, name: standard.name, kind: kind)
        }
        return .init(kind: kind)
    }

    /// The day as it was where the session began.
    private static func day(_ session: SessionRecord, _ calendar: Calendar) -> String {
        let written = String(session.startedAt.prefix(10))
        return ProgressReport.isDay(written) ? written : day(session.started, calendar)
    }

    private static func day(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 2000, parts.month ?? 1, parts.day ?? 1)
    }

    private static func name(_ id: String, _ salt: Data) -> String {
        ClientID.hex(Data(HMAC<SHA256>.authenticationCode(for: Data(id.utf8), using: SymmetricKey(data: salt))).prefix(16))
    }
}

/// Who a progress file is from, as far as a file can say: the key it is
/// signed with.
public struct ClientID: Codable, Hashable, Sendable {
    /// 32 hex digits of the public key's SHA-256.
    public let id: String

    public init(publicKey: Data) { id = Self.hex(Data(SHA256.hash(data: publicKey)).prefix(16)) }

    /// "7F3K": enough to tell clients apart on a screen, never used to
    /// match a file. Letters that look like figures are not in it.
    public var code: String {
        let letters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
        let number = Int(id.prefix(5), radix: 16) ?? 0
        return String([15, 10, 5, 0].map { letters[(number >> $0) & 31] })
    }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}
