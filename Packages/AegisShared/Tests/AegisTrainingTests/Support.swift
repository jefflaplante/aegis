import Foundation
import XCTest
@testable import AegisTraining

/// Invented fixtures. Every figure here is made up.
enum Fixture {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// 2 March 2026 is a Monday.
    static func at(_ day: Int, _ hour: Int = 18, _ minute: Int = 0, month: Int = 3) -> Date {
        utc.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    static func stamp(_ date: Date) -> String { TrainingTime.string(date, zone: utc.timeZone) }

    static let squat = Exercise(id: "ex-squat", name: "Back Squat", equipment: .barbell, step: 5, barWeight: 45)
    static let press = Exercise(id: "ex-press", name: "Overhead Press", equipment: .barbell, step: 2.5, barWeight: 45)
    static let curl = Exercise(id: "ex-curl", name: "Dumbbell Curl", equipment: .dumbbell, step: 2.5)
    static let pushdown = Exercise(id: "ex-pushdown", name: "Triceps Pushdown", equipment: .cable)
    static let plank = Exercise(id: "ex-plank", name: "Plank", equipment: .bodyweight, kind: .timed)

    static func session(_ id: String, routine: String? = nil, day: Int, finished: Bool = true) -> SessionRecord {
        SessionRecord(
            id: id, routineID: routine, routineRev: routine == nil ? nil : 1, startedAt: stamp(at(day)),
            endedAt: finished ? stamp(at(day, 19)) : nil)
    }

    static func set(
        _ id: String, session: String, day: Int, exercise: Exercise = squat, ord: Int = 1, kind: SetKind = .work,
        weight: Double, unit: WeightUnit = .lb, reps: Int, minute: Int = 0
    ) -> SetRecord {
        SetRecord(
            id: id, sessionID: session, exerciseID: exercise.id, ord: ord, kind: kind, weight: weight, unit: unit, reps: reps,
            doneAt: stamp(at(day, 18, minute + ord)))
    }
}
