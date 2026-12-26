import AegisCore
import Foundation

/// Invented readings for trying the upload in the simulator, where the
/// health store is empty:
///
///     AEGIS_TEST_TOKEN=<token> Aegis --test-gateway=http://localhost:18990 --health-fixture
///
/// Taken only together with a test gateway (`TestGateway`), so made-up
/// figures can never be sent to the gateway the app is really set up
/// with. Nothing here comes from a person.
public enum HealthFixture {
    static let flag = "--health-fixture"

    static var requested: Bool {
        FitnessHooks.sampleHealth || (FitnessHooks.testGateway() && ProcessInfo.processInfo.arguments.contains(flag))
    }

    /// Three days of readings up to `now`.
    static func source(now: Date, calendar: Calendar = .current) -> HealthMemorySource {
        let source = HealthMemorySource(calendar: calendar)
        let today = calendar.startOfDay(for: now)
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            today.addingTimeInterval(Double(day) * 86_400 + Double(hour) * 3600 + Double(minute) * 60)
        }
        func add(_ type: String, _ start: Date, _ end: Date? = nil, value: Double? = nil, stage: String? = nil, source kind: String = "watch") {
            guard (end ?? start) <= now else { return }
            source.add(type, start, end, value: value, stage: stage, source: kind)
        }
        for day in -2...0 {
            for hour in 7...21 {
                let wave = Double((hour * 37 + (day + 2) * 11) % 100)
                add("steps", at(day, hour, 5), at(day, hour, 50), value: 180 + wave * 6)
                add("distance_walk_run", at(day, hour, 5), at(day, hour, 50), value: 140 + wave * 4.5)
                add("active_energy", at(day, hour, 5), at(day, hour, 50), value: 12 + wave * 0.4)
                if hour % 5 == 0 { add("flights", at(day, hour, 20), value: 2) }
                if hour == 17 { add("exercise_min", at(day, hour, 0), at(day, hour, 30), value: 24 + Double(day + 2) * 3) }
                if hour >= 9, hour <= 18 { add("stand_hours", at(day, hour, 0), at(day, hour + 1, 0), value: 1) }
                for minute in [10, 30, 50] {
                    add("heart_rate", at(day, hour, minute), value: 58 + wave * 0.3 + Double(minute) * 0.2)
                }
            }
            add("resting_hr", at(day, 6, 40), value: 54 + Double(day + 2))
            add("walking_hr", at(day, 18, 0), value: 96 + Double(day + 2) * 2)
            add("hrv_sdnn", at(day, 3, 0), value: 44 + Double(day + 2) * 2.5)
            add("spo2", at(day, 2, 30), value: 96.5 + Double(day + 2) * 0.5)
            add("resp_rate", at(day, 2, 30), value: 14.2 + Double(day + 2) * 0.3)
            add("wrist_temp", at(day, 4, 0), value: 36.1 + Double(day + 2) * 0.1)
            add("weight", at(day, 7, 5), value: 70.9 - Double(day + 2) * 0.2, source: "other")
            add("body_fat", at(day, 7, 5), value: 18.6 - Double(day + 2) * 0.1, source: "other")
            // The night that ends on this day.
            add("sleep", at(day - 1, 23, 10), at(day, 0, 40), stage: "core")
            add("sleep", at(day, 0, 40), at(day, 1, 50), stage: "deep")
            add("sleep", at(day, 1, 50), at(day, 3, 30), stage: "core")
            add("sleep", at(day, 3, 30), at(day, 4, 20), stage: "rem")
            add("sleep", at(day, 4, 20), at(day, 4, 30), stage: "awake")
            add("sleep", at(day, 4, 30), at(day, 6, 35), stage: "core")
        }
        add("vo2max", at(-1, 17, 40), value: 43.8)
        add("bp_systolic", at(-1, 8, 0), value: 118, source: "other")
        add("bp_diastolic", at(-1, 8, 0), value: 76, source: "other")
        source.addWorkout("outdoor_run", at(-1, 17, 5), minutes: 32, energy: 310)
        let zone = calendar.timeZone
        source.ringDays = (-2...0).map { day in
            let date = at(day, 12)
            return HealthBatch.Rings(
                day: HealthStamp.day(date, offsetSeconds: zone.secondsFromGMT(for: date)),
                move: 380 + Double(day + 2) * 40, moveGoal: 500,
                exercise: 24 + Double(day + 2) * 3, exerciseGoal: 30,
                stand: 9 + Double(day + 2), standGoal: 12)
        }
        return source
    }
}
