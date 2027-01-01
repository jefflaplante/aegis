import CryptoKit
import XCTest

@testable import AegisTraining

/// What a client's progress file holds, who can open it, and what is done
/// with one that is not as it should be. All of it invented.
final class ProgressFileTests: XCTestCase {
    private let trainer = P256.KeyAgreement.PrivateKey()
    private var trainerKey: Data { trainer.publicKey.x963Representation }

    /// A client who follows a programme of two days, with everything about
    /// them that must not be sent written wherever it can be.
    private func client() -> (TrainerLink, TrainingSnapshot) {
        var squat = Fixture.squat
        squat.name = "SECRET squat"
        squat.notes = "SECRET knee"
        let made = Exercise(id: "mine", name: "SECRET machine at SECRET gym", kind: .weightReps)
        var curl = Fixture.curl
        curl.name = "SECRET curl"
        let routine = Routine(id: "my-a", name: "SECRET day", items: [RoutineItem(exerciseID: squat.id, sets: [SetTarget(reps: 5)])])
        func session(_ id: String, _ routine: String?, _ day: Int) -> SessionRecord {
            var out = Fixture.session(id, routine: routine, day: day)
            out.note = "SECRET note"
            out.hkWorkoutUUID = "SECRET-HK"
            (out.hrAvg, out.hrMin, out.hrMax, out.energyKcal) = (131.6, 77, 171.2, 777)
            return out
        }
        var sets = [
            Fixture.set("s1", session: "one", day: 2, exercise: squat, weight: 185, reps: 5),
            Fixture.set("s2", session: "one", day: 2, exercise: made, ord: 2, weight: 60, reps: 12),
            Fixture.set("s3", session: "one", day: 2, exercise: curl, ord: 3, weight: 25, reps: 10),
            Fixture.set("s4", session: "two", day: 4, exercise: squat, weight: 190, reps: 5),
            Fixture.set("s5", session: "own", day: 5, exercise: squat, weight: 777, reps: 1),
        ]
        for i in sets.indices { (sets[i].note, sets[i].hrAvg, sets[i].hrPeak) = ("SECRET", 140, 177) }
        sets[0].rpe = 8.5
        sets.append(Fixture.set("s6", session: "two", day: 4, exercise: squat, ord: 2, weight: 777, reps: 1))
        sets[5].deleted = true
        let snapshot = TrainingSnapshot(
            exercises: [squat, made, curl], routines: [routine],
            sessions: [session("two", "my-a", 4), session("one", "my-a", 2), session("own", nil, 5), session("other", "my-own", 6)],
            sets: sets, catalog: [CatalogEntry(exercise: Fixture.curl)])
        let link = TrainerLink(trainer: trainerKey, slot: "slot-1", programmes: [
            .init(
                id: "prog", name: "Strength Base",
                versions: [.init(number: 1, since: Fixture.at(1)), .init(number: 2, since: Fixture.at(3))],
                days: [.init(theirs: "their-a", mine: "my-a", items: [], name: "A", note: "")], exercises: [squat.id: "their-squat"]),
        ], shares: true)
        return (link, snapshot)
    }

    private func report(heart: Bool = false) -> (ProgressReport, TrainerLink) {
        var (link, snapshot) = client()
        link.heart = heart
        return (link.report(snapshot, now: Fixture.at(7), calendar: Fixture.utc), link)
    }

    private func file(_ report: ProgressReport, _ link: TrainerLink) throws -> Data {
        try ProgressFile.seal(report, from: XCTUnwrap(link.signingKey), to: link.trainer)
    }

    // MARK: What is in it

    func testAReportHoldsTheProgrammesSessionsAndNothingElse() throws {
        let (report, _) = report()
        XCTAssertEqual(report.sessions.map(\.day), ["2026-03-02", "2026-03-04"])
        XCTAssertEqual(report.sessions.map(\.version), [1, 2])
        XCTAssertEqual(report.sessions.map(\.routine), ["their-a", "their-a"])
        XCTAssertEqual(report.sessions.map(\.minutes), [60, 60])
        XCTAssertEqual(report.exercises, [
            .init(id: "their-squat", kind: .weightReps), .init(kind: .weightReps),
            .init(standard: "ex-curl", name: "Dumbbell Curl", kind: .weightReps),
        ])
        XCTAssertEqual(report.sessions[0].sets[0], .init(exercise: 0, kind: .work, weight: 185, unit: .lb, reps: 5, rpe: 8.5))
        XCTAssertEqual(report.sessions[1].sets.count, 1)
        XCTAssertTrue(report.isSound)

        // A session's id is 32 hex digits under a key made for this run, so
        // any three figures can be in it by chance: looked at apart.
        var text = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        for id in report.sessions.map(\.id) {
            XCTAssertNotNil(id.wholeMatch(of: #/[0-9a-f]{32}/#), id)
            text = text.replacingOccurrences(of: id, with: "")
        }
        // Names, notes, the removed set, times, heart rate, the ids of the client's own.
        for hidden in ["SECRET", "777", "T18", "18:0", "131", "132", "171", "my-a", "\"one\"", "mine", "phone"] {
            XCTAssertFalse(text.contains(hidden), hidden)
        }
    }

    /// The list of fields. A new one is a decision, made here too.
    func testTheFieldsAreTheseAndNoOthers() throws {
        func keys(_ value: Any) -> Swift.Set<String> {
            if let map = value as? [String: Any] { return map.reduce(into: Swift.Set(map.keys)) { $0.formUnion(keys($1.value)) } }
            return (value as? [Any])?.reduce(into: []) { $0.formUnion(keys($1)) } ?? []
        }
        let all: Swift.Set = [
            "slot", "made", "number", "programs", "exercises", "sessions", "id", "version", "standard", "name", "kind", "program",
            "routine", "day", "minutes", "sets", "e", "k", "w", "u", "r", "rpe",
        ]
        XCTAssertEqual(keys(try JSONSerialization.jsonObject(with: JSONEncoder().encode(report().0))), all)
        XCTAssertEqual(keys(try JSONSerialization.jsonObject(with: JSONEncoder().encode(report(heart: true).0))), all.union(["hr_avg", "hr_max"]))
    }

    func testHeartRateGoesOnlyWhenAsked() {
        XCTAssertNil(report().0.sessions[0].hrAvg)
        XCTAssertEqual(report(heart: true).0.sessions[0].hrAvg, 132)
        XCTAssertEqual(report(heart: true).0.sessions[0].hrMax, 171)
    }

    func testTwoTrainersGetNothingTheyCouldCompare() {
        let ((a, one), (b, two)) = (report(), report())
        XCTAssertNotEqual(one.client, two.client)
        XCTAssertTrue(Swift.Set(a.sessions.map(\.id)).isDisjoint(with: b.sessions.map(\.id)))
        // The same link says the same each time.
        let snapshot = client().1
        XCTAssertEqual(one.report(snapshot, now: Fixture.at(7), calendar: Fixture.utc), one.report(snapshot, now: Fixture.at(7), calendar: Fixture.utc))
        XCTAssertEqual(one.client?.code.count, 4)
    }

    // MARK: Who can open it

    func testOnlyTheTrainerItIsForOpensIt() throws {
        let (report, link) = report()
        let data = try file(report, link)
        let opened = try ProgressFile.open(data, with: trainer)
        XCTAssertEqual(opened.report, report)
        XCTAssertEqual(opened.client, link.client)
        XCTAssertEqual(failure(data, P256.KeyAgreement.PrivateKey()), .notForYou)
        // Nothing outside ties two files together or says whose they are.
        let again = try file(report, link)
        XCTAssertNotEqual(data.dropFirst(16).prefix(24), again.dropFirst(16).prefix(24))
        for hidden in [trainerKey, Data("slot-1".utf8), Data("prog".utf8), try XCTUnwrap(link.signingKey).publicKey.x963Representation] {
            XCTAssertNil(data.range(of: hidden))
        }
    }

    private func failure(_ data: Data, _ key: P256.KeyAgreement.PrivateKey? = nil) -> ProgressFile.Failure? {
        do { _ = try ProgressFile.open(data, with: key ?? trainer); return nil } catch { return error as? ProgressFile.Failure }
    }

    func testADamagedOrForgedFileIsRefused() throws {
        let (report, link) = report()
        let data = try file(report, link)
        for at in Swift.stride(from: 0, to: data.count, by: 7) {
            var bad = data
            bad[at] ^= 1
            XCTAssertNotNil(failure(bad), "byte \(at)")
        }
        for length in [0, 5, 15, 16, 40, 105, 200, data.count - 1] { XCTAssertEqual(failure(data.prefix(length)), .unreadable, "\(length)") }
        XCTAssertEqual(failure(data + [0]), .unreadable)
        var newer = data
        newer[ProgressMark.magic.count] = 2
        XCTAssertEqual(failure(newer), .newer)
        XCTAssertEqual(failure(Data(count: ProgressMark.longestFile + 1)), .unreadable)
    }

    /// Another trainer who was sent a file cannot pass it on as if the
    /// client had sent it here: the signature names who it was for.
    func testAFileForOneTrainerCannotBeSealedForAnother() throws {
        let (report, link) = report()
        let other = P256.KeyAgreement.PrivateKey()
        let text = try JSONEncoder().encode(report)
        let signer = try XCTUnwrap(link.signingKey)
        let signature = try signer.signature(for: Data("aegis progress 1".utf8) + other.publicKey.x963Representation + text).rawRepresentation
        let salt = Data(count: 16)
        let mark = Data(HMAC<SHA256>.authenticationCode(for: salt, using: SymmetricKey(data: trainerKey))).prefix(8)
        let head = ProgressMark.magic + Data([1]) + salt + mark
        var sender = try HPKE.Sender(
            recipientKey: trainer.publicKey, ciphersuite: .P256_SHA256_AES_GCM_256, info: Data("aegis progress 1".utf8))
        let sealed = try sender.seal(signer.publicKey.x963Representation + signature + text, authenticating: head)
        XCTAssertEqual(failure(head + sender.encapsulatedKey + sealed), .unreadable)
    }

    // MARK: A strange report

    func testAReportOutOfBoundsIsNotTaken() throws {
        let good = report().0
        let changes: [(String, (inout ProgressReport) -> Void)] = [
            ("slot", { $0.slot = "../../etc" }), ("slot empty", { $0.slot = "" }), ("made", { $0.made = "2026-02-30" }),
            ("number", { $0.number = 0 }), ("no programme", { $0.programmes = [] }), ("place", { $0.sessions[0].programme = 9 }),
            ("day", { $0.sessions[0].day = "2026-03-02T18:00:00Z" }), ("exercise", { $0.sessions[0].sets[0].exercise = -1 }),
            ("weight", { $0.sessions[0].sets[0].weight = -5 }), ("unit", { $0.sessions[0].sets[0].unit = nil }),
            ("reps", { $0.sessions[0].sets[0].reps = 100_000 }), ("minutes", { $0.sessions[0].minutes = 99_999 }),
            ("twice", { $0.sessions.append($0.sessions[0]) }), ("name", { $0.exercises[2].name = "a\u{202E}b" }),
            ("name without one", { $0.exercises[1].name = "Something" }), ("routine", { $0.sessions[0].routine = "a b" }),
            ("sets", { $0.sessions[0].sets = Array(repeating: $0.sessions[0].sets[0], count: 201) }),
            ("heart", { $0.sessions[0].hrAvg = 999 }),
        ]
        XCTAssertNotNil(ProgressReport.read(try JSONEncoder().encode(good)))
        for (what, change) in changes {
            var bad = good
            change(&bad)
            XCTAssertNil(ProgressReport.read(try JSONEncoder().encode(bad)), what)
        }
    }

    // MARK: Size

    /// Twelve weeks of four sessions, and what happens past the limit.
    func testLongProgrammesFitAndTheLimitKeepsWholeDays() throws {
        let (_, link) = report()
        var long = report().0
        let day = long.sessions[0]
        long.sessions = (0..<48).map { n in
            var session = day
            session.id = "session-\(n)"
            session.day = String(format: "2026-%02d-%02d", 1 + n / 24, 1 + n % 24)
            session.sets = (0..<20).map { _ in day.sets[0] }
            return session
        }
        let data = try file(long, link)
        XCTAssertLessThan(data.count, 110_000)
        let short = try ProgressFile.seal(long, from: XCTUnwrap(link.signingKey), to: trainerKey, limit: 30_000)
        XCTAssertLessThanOrEqual(short.count, 30_000)
        let opened = try ProgressFile.open(short, with: trainer).report
        XCTAssertEqual(opened.from, opened.sessions.first?.day)
        XCTAssertEqual(opened.sessions.last, long.sessions.last)
        XCTAssertEqual(opened.sessions, Array(long.sessions.suffix(opened.sessions.count)))
        XCTAssertTrue(opened.isLater(than: { var old = opened; old.number -= 1; old.made = "2026-03-06"; return old }()))
    }

    // MARK: The trainer's part of a programme

    private func programme(_ trainer: SharedProgramme.Trainer?) -> SharedProgramme {
        var out = SharedProgramme(name: "Base", routineIDs: ["r"], in: TrainingSnapshot(
            exercises: [Fixture.squat], routines: [Routine(id: "r", name: "A", items: [RoutineItem(exerciseID: "ex-squat", sets: [SetTarget(reps: 5)])])]))
        out.trainer = trainer
        return out
    }

    func testAProgrammeCarriesItsTrainer() throws {
        let from = SharedProgramme.Trainer(programmeID: "prog", version: 3, key: trainerKey, slot: "abc-1", perWeek: 4, weeks: 12)
        XCTAssertEqual(try SharedProgramme(data: programme(from).data()).trainer, from)
        XCTAssertNil(try SharedProgramme(data: programme(nil).data()).trainer)
        XCTAssertFalse(String(decoding: try programme(nil).data(), as: UTF8.self).contains("trainer"))
    }

    /// The reader in the app that is out today takes the same fields and
    /// passes over the one it does not know.
    func testTodaysAppReadsItAsAnOrdinaryProgramme() throws {
        struct Today: Decodable {
            struct Movement: Decodable { var id: String; var name: String }
            struct Day: Decodable { var id: String; var name: String; var items: [RoutineItem] }
            var format: String, version: Int, name: String?, exercises: [Movement], routines: [Day], days: [String: String]?
        }
        let from = SharedProgramme.Trainer(programmeID: "prog", version: 3, key: trainerKey, slot: "abc-1")
        let read = try JSONDecoder().decode(Today.self, from: programme(from).data())
        XCTAssertEqual(read.version, 1)
        XCTAssertEqual(read.routines.map(\.name), ["A"])
    }

    func testAStrangeTrainerIsLeftOutAndTheProgrammeStays() throws {
        for bad in [
            SharedProgramme.Trainer(programmeID: "a b", version: 1, key: trainerKey, slot: "s"),
            .init(programmeID: "p", version: 0, key: trainerKey, slot: "s"), .init(programmeID: "p", version: 1, key: Data([1, 2]), slot: "s"),
            .init(programmeID: "p", version: 1, key: trainerKey, slot: "../s"),
        ] { XCTAssertNil(try SharedProgramme(data: programme(bad).data()).trainer) }
        let text = String(decoding: try programme(nil).data(), as: UTF8.self)
        let odd = text.replacingOccurrences(of: #""version":1"#, with: #""trainer":"x","version":1"#)
        let read = try SharedProgramme(data: Data(odd.utf8))
        XCTAssertNil(read.trainer)
        XCTAssertEqual(read.routines.count, 1)
    }

    func testThePreviewSaysWhatItIsAndNoMore() throws {
        let (report, link) = report()
        XCTAssertTrue(ProgressMark.page(of: try file(report, link)).contains("sealed"))
        XCTAssertTrue(ProgressMark.page(of: Data("hello".utf8)).contains("could not be read"))
    }
}
