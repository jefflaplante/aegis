import AegisCore
import Foundation
import SwiftUI

// What a conversation about one client is given, and what it may give
// back. The conversation itself is the app's; whoever holds it gets one
// client's training from here and nothing else.

extension TrainerTools {
    /// Whether each client has a conversation with the coach. Its own
    /// switch, off until it is turned on: a client's training leaves the
    /// device only with it.
    public static let coachKey = "aegis.trainer.coach"
}

extension TrainerStore {
    /// Where a client's conversations are, and the copy of their training
    /// that is read for them. In no backup, and deleted with the client.
    public static let coach = "Coach"

    public func coachFolder(of clientID: String) -> URL {
        folder(of: clientID).appendingPathComponent(Self.coach, isDirectory: true)
    }

    /// Those of every client under `root`.
    public static func coachFolders(in root: URL) -> [URL] {
        let clients = root.appendingPathComponent("Clients", isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: clients.path)) ?? []).sorted()
            .map { clients.appendingPathComponent($0, isDirectory: true).appendingPathComponent(coach, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

extension TrainerModel {
    /// The client whose page is open, or whose program.
    public var clientInView: TrainerClient? {
        for route in path.reversed() {
            switch route {
            case .client(let id): return client(id)
            case .program(let id), .send(let id): return client(program(id)?.clientID)
            case .newProgram(let id): return client(id)
            case .arrival: return nil
            }
        }
        return nil
    }

    /// What a conversation about a client works on: {name, about, tz,
    /// records}. The name is there to be kept back from all that is sent.
    /// Nil: no such client, or their training cannot be read.
    public func coaching(_ clientID: String) -> Data? {
        guard let client = client(clientID) else { return nil }
        let program = current(of: clientID)
        guard let records = try? training(of: clientID).store.everyRecord(rotation: program?.days ?? []) else { return nil }
        return try? JSONSerialization.data(withJSONObject: [
            "name": client.name, "about": about(client, program), "tz": TimeZone.current.identifier, "records": records,
        ])
    }

    /// Where the client's program stands, for a conversation about them
    /// that reads their training elsewhere.
    /// The days of the program they are on are named in it: their store has
    /// those of every program, and no order.
    public func standing(of clientID: String) -> String? {
        guard let client = client(clientID) else { return nil }
        let program = current(of: clientID)
        let days = program.map { self.days(of: $0) } ?? []
        guard !days.isEmpty else { return about(client, program) }
        return about(client, program) + " Its days, in order: " + days.map { "\($0.name) (id \($0.id))" }.joined(separator: ", ") + "."
    }

    /// What taking a suggested day would change in the program as it is
    /// now, in the words of a change that was sent. Nil: it says nothing.
    public func suggested(_ answer: Data, for clientID: String) -> [String]? {
        guard client(clientID) != nil, let given = SyncAnswer.decode(answer)?.programme, !given.routines.isEmpty else { return nil }
        let held = training(of: clientID).snapshot
        var with = TrainingSnapshot(exercises: held.exercises)
        with.exercises += given.exercises.filter { held.exercise($0.id) == nil }
        return given.routines.flatMap { day -> [String] in
            guard let old = held.routine(day.id) else { return ["New day: \(day.name)."] + Programme.diff(from: [], to: day.items, in: with) }
            return (old.name == day.name ? [] : ["Was called \(old.name)."]) + Programme.diff(from: old.items, to: day.items, in: with)
        }
    }

    /// Where the client's program stands, in a few sentences.
    private func about(_ client: TrainerClient, _ program: TrainerProgram?) -> String {
        var parts: [String] = []
        if let program {
            let figures = ClientFigures(
                training(of: client.id).snapshot, program: program, lastFile: client.lastFile.flatMap(TrainerDates.date), now: now())
            var line = "Their program is \(program.name)"
            if let week = figures.week { line += ", week \(week)\(figures.weeks.map { " of \($0)" } ?? "")" }
            if let planned = program.perWeek { line += ", \(planned) sessions a week planned" }
            parts.append(line)
            if let sent = program.lastSent, let on = sent.sent {
                parts.append("They were sent version \(sent.number) on \(TrainingTime.string(on).prefix(10))")
                if nextVersion(program) != sent.number { parts.append("The trainer has changed it since, and not sent that yet") }
            } else {
                parts.append("It was not sent to them yet")
            }
        } else {
            parts.append("They have no program yet")
        }
        parts.append(client.lastFile.map { "Their last file was made on \($0)" } ?? "No file came from them yet")
        return parts.joined(separator: ". ") + "."
    }

    /// Takes a day the trainer accepted in the conversation: a changed one
    /// into its place, a new one to the end of the program. `answer` has
    /// the shape of an answer to a sync. False: it was not saved.
    @discardableResult
    public func take(_ answer: Data, for clientID: String) -> Bool {
        guard client(clientID) != nil, let given = SyncAnswer.decode(answer)?.programme, !given.routines.isEmpty else { return false }
        let model = training(of: clientID)
        let done = attempt("The change") {
            let held = model.snapshot
            try model.store.add(.init(exercises: given.exercises.filter { held.exercise($0.id) == nil }, routines: [], schedule: nil), now: now())
            for routine in given.routines {
                try model.store.save(routine, by: .agent, now: now())
                guard held.routine(routine.id) == nil else { continue }
                var program = current(of: clientID) ?? TrainerProgram(clientID: clientID, name: "Program", perWeek: 1)
                program.days.append(routine.id)
                try store.save(program)
                reload()
            }
        }
        model.reload()
        return done
    }
}

extension TrainingStore {
    /// Everything that is here, as the records a sync sends, without what
    /// was removed. `rotation` stands in for the schedule.
    func everyRecord(rotation: [String]) throws -> [[String: Any]] {
        let all = try snapshot()
        let held = Set(all.sessions.filter { !$0.deleted }.map(\.id)), routines = Set(all.routines.map(\.id))
        var out: [[String: Any]?] = all.exercises.map { SyncRecordBody.object($0, type: .exercise) }
        out += all.routines.map { SyncRecordBody.object($0, type: .routine, extra: ["base_rev": 0]) }
        out.append(SyncRecordBody.object(
            Schedule(rotation: rotation.filter(routines.contains)), type: .schedule, extra: ["id": Schedule.recordID, "base_rev": 0]))
        out += all.sessions.filter { !$0.deleted }.map { SyncRecordBody.object($0, type: .session) }
        out += try allSets().filter { !$0.deleted && held.contains($0.sessionID) }.map { SyncRecordBody.object($0, type: .set) }
        return out.compactMap { $0 }
    }
}

/// How a client's page opens the conversation about them, where the app
/// has one.
public struct ClientCoachAction {
    let title: String
    let action: (String) -> Void

    public init(title: String, action: @escaping (String) -> Void) { (self.title, self.action) = (title, action) }
}

extension EnvironmentValues {
    @Entry public var clientCoach: ClientCoachAction?
    /// The app's own sidebar lists the clients, so the page of one has no
    /// list to go back to.
    @Entry var clientsListed = false
}
