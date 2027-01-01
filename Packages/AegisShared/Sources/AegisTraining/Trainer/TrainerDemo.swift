import CryptoKit
import Foundation

/// Invented clients for the sample data and the demo. They are made the
/// way real ones are: a program goes out as a file, and a phone's signed
/// file comes back.
@MainActor
enum TrainerDemo {
    static func load(into desk: TrainerModel) {
        let days = Programme.rotation(in: desk.mine.snapshot).prefix(3).map(\.id)
        guard desk.clients.isEmpty, !days.isEmpty else { return }
        add("Maya Torres", "Strength Base", days, weeks: 6, missing: [7], gain: 0.012, effort: 7.5, seed: 11, desk)
        add("Theo Lindqvist", "First Twelve", Array(days.prefix(2)), weeks: 3, missing: [3], gain: 0.004, effort: 9.5, seed: 12, desk)
        // Sent a program, and nothing came back yet.
        if let waiting = desk.addClient(name: ""), let program = desk.addProgram(name: "Strength Base", for: waiting.id, from: .mine(days)) {
            send(program, ago: 2, desk)
        }
        _ = desk.addProgram(name: "Strength Base", for: nil, from: .mine(days))
        desk.discardArrival()
        desk.path = []
    }

    private static func send(_ program: TrainerProgram, ago days: Double, _ desk: TrainerModel) {
        guard desk.makeFile(program.id) != nil, var made = desk.program(program.id), !made.versions.isEmpty else { return }
        made.versions[0].made = desk.now().addingTimeInterval(-days * 86_400)
        made.versions[0].sent = made.versions[0].made
        desk.save(made)
    }

    private static func add(
        _ name: String, _ title: String, _ days: [String], weeks: Int, missing: [Int], gain: Double, effort: Double, seed: UInt64,
        _ desk: TrainerModel
    ) {
        guard let client = desk.addClient(name: name), var program = desk.addProgram(name: title, for: client.id, from: .mine(days)) else { return }
        (program.perWeek, program.weeks) = (days.count, 12)
        desk.save(program)
        send(program, ago: Double(weeks * 7 + 1), desk)
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        let now = desk.now()
        let start = calendar.date(byAdding: .day, value: -7 * (weeks - 1), to: calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now) ?? now
        let routines = desk.days(of: program), snapshot = desk.training(of: client.id).snapshot
        var movements: [ProgressReport.Movement] = [], sessions: [ProgressReport.Session] = []
        for at in 0..<(weeks * routines.count) where !missing.contains(at) {
            let day = calendar.date(byAdding: .day, value: (at / routines.count) * 7 + (at % routines.count) * 2, to: start) ?? now
            guard day <= now else { continue }
            let routine = routines[at % routines.count]
            var sets: [ProgressReport.Set] = []
            for (place, item) in routine.items.enumerated() {
                let movement = ProgressReport.Movement(id: item.exerciseID, kind: snapshot.exercise(item.exerciseID)?.kind ?? .weightReps)
                if !movements.contains(movement) { movements.append(movement) }
                let base = Double([135, 115, 50, 30, 45, 40, 35][min(place, 6)] + Int(seed) % 3 * 10)
                let weight = ((base * (1 + gain * Double(at))) / 2.5).rounded() * 2.5
                for (n, target) in item.sets.enumerated() {
                    sets.append(.init(
                        exercise: movements.firstIndex(of: movement) ?? 0, kind: target.kind, weight: target.kind == .warmup ? weight / 2 : weight,
                        unit: .lb, reps: target.reps ?? target.repsMin ?? 8, seconds: nil,
                        rpe: target.kind == .warmup ? nil : min(effort + Double(n % 2) * 0.5, 10)))
                }
            }
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            sessions.append(.init(
                id: "s\(at)", programme: 0, version: 1, routine: routine.id,
                day: String(format: "%04d-%02d-%02d", parts.year ?? 2026, parts.month ?? 1, parts.day ?? 1), minutes: 48 + at * 7 % 15, sets: sets))
        }
        guard let last = sessions.last, let key = try? desk.store.key(make: true)?.publicKey.x963Representation,
              let data = try? ProgressFile.seal(
                ProgressReport(
                    slot: client.slot, made: last.day, number: 1, programmes: [.init(id: program.fileID, version: 1)], exercises: movements,
                    sessions: sessions),
                from: P256.Signing.PrivateKey(), to: key)
        else { return }
        desk.receive(.success(data))
        desk.assign(to: client.id)
    }
}
