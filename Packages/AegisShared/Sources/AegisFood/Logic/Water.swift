import Foundation

// Plain water: the day's goal, how far along the day's pace is, the
// reminders that pace drives, and the glasses tapped on a widget before
// the app has logged them. Water is not food: it has no energy, and a day
// with only water is not a logged day.

/// fuel's water settings as the phone uses them, with fuel's defaults:
/// 100 US fl oz a day, a 16 fl oz glass, reminders on from 09:00 to 21:00
/// at most every two hours.
public struct WaterSettings: Codable, Equatable, Sendable {
    public var goalMl: Double = 2957
    public var glassMl: Double = 473
    public var nudge = true
    /// The reminder window, in minutes after midnight. The day's pace runs
    /// across it: nothing is due before it, all of the goal after it.
    public var fromMinutes = 9 * 60
    public var toMinutes = 21 * 60
    public var everyMinutes = 120
    /// ml when true, US fl oz when false (fuel's `units`).
    public var metric = false
    /// When a day of the log ends, in minutes after midnight.
    public var dayEnd = DayEnd.standard

    public init() {}

    public init(
        goalMl: Double, glassMl: Double, nudge: Bool, fromMinutes: Int, toMinutes: Int, everyMinutes: Int, metric: Bool, dayEnd: Int
    ) {
        self.goalMl = goalMl
        self.glassMl = glassMl
        self.nudge = nudge
        self.fromMinutes = fromMinutes
        self.toMinutes = toMinutes
        self.everyMinutes = everyMinutes
        self.metric = metric
        self.dayEnd = dayEnd
    }

    /// fuel's bounds for each setting.
    public static let goalRange = 250.0...8000.0
    public static let glassRange = 30.0...Water.maxMl
    public static let everyRange = 30...480
    /// The window is at least an hour.
    public static let shortestWindow = 60

    /// "HH:MM" as minutes after midnight, 00:00 to 23:59.
    public static func clock(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1].count == 2, let h = Int(parts[0]), let m = Int(parts[1]), (0...23).contains(h), (0...59).contains(m)
        else { return nil }
        return h * 60 + m
    }

    public static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    /// The small step the log sheet and a reminder offer: 8 fl oz or
    /// 250 ml.
    public var smallMl: Double { metric ? 250 : 8 * WaterFormat.mlPerFlOz }
    /// The large step a reminder offers: 16 fl oz or 500 ml.
    public var largeMl: Double { metric ? 500 : 16 * WaterFormat.mlPerFlOz }

    /// How much of the goal should be in by a moment: an even share of
    /// it across the window, as fuel works it. Before the day's end the
    /// clock belongs to the day before, whose window is over.
    public func pace(at moment: Date, zone: TimeZone = .current) -> Double {
        guard toMinutes > fromMinutes, goalMl > 0 else { return 0 }
        let c = FoodTime.calendar(zone).dateComponents([.hour, .minute], from: moment)
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        if m < dayEnd { return goalMl }
        if m <= fromMinutes { return 0 }
        if m >= toMinutes { return goalMl }
        return goalMl * Double(m - fromMinutes) / Double(toMinutes - fromMinutes)
    }
}

/// Water amounts in the owner's units.
public enum WaterFormat {
    public static let mlPerFlOz = 29.5735

    /// "48" (fl oz) or "1420" (ml), whole.
    public static func figure(_ ml: Double, metric: Bool) -> String {
        let value = metric ? ml : ml / mlPerFlOz
        return FoodFormat.whole(value.rounded())
    }

    public static func unit(metric: Bool) -> String { metric ? "ml" : "oz" }

    /// "48 oz" or "1,420 ml".
    public static func amount(_ ml: Double, metric: Bool) -> String { "\(figure(ml, metric: metric)) \(unit(metric: metric))" }

    /// "48 of 100 oz".
    public static func progress(_ ml: Double, goal: Double, metric: Bool) -> String {
        "\(figure(ml, metric: metric)) of \(figure(goal, metric: metric)) \(unit(metric: metric))"
    }

    /// "+8 oz", "+250 ml".
    public static func add(_ ml: Double, metric: Bool) -> String { "+\(amount(ml, metric: metric))" }

    /// Spoken: "48 of 100 fluid ounces".
    public static func spoken(_ ml: Double, goal: Double, metric: Bool) -> String {
        "\(figure(ml, metric: metric)) of \(figure(goal, metric: metric)) \(metric ? "millilitres" : "fluid ounces")"
    }
}

/// One reminder to drink, as the phone keeps it pending.
public struct WaterNudge: Equatable, Sendable {
    public var at: Date
    /// The day of the log it is about.
    public var day: String
    public var body: String

    public var id: String { WaterNudgePlan.prefix + String(Int(at.timeIntervalSince1970)) }
}

/// When to remind the owner to drink. A pure plan: the app and the widget
/// extension hand it what is logged and the settings, and keep what it
/// says pending with the system.
public enum WaterNudgePlan {
    public static let category = "FOOD_WATER"
    public static let smallAction = "FOOD_WATER_SMALL"
    public static let largeAction = "FOOD_WATER_LARGE"
    public static let prefix = "food.water."
    /// The most kept pending. iOS keeps 64 for the app: supplements take
    /// up to 56 (`ReminderPlan.budget`) and a rest timer one.
    public static let budget = 6

    /// The reminders from `now` on, at most `budget`.
    ///
    /// Each day, only inside its window. A reminder at a moment goes only
    /// when what is logged by then is behind the day's pace at that moment
    /// by half a glass or more; none once the goal is met. They are
    /// `everyMinutes` apart at least: today's first comes that long after
    /// the last water logged (or the window's start), and never before
    /// now; another day's first that long after its window starts.
    /// `loggedToday` and `lastLog` are of the day of the log `now` is in.
    public static func schedule(
        now: Date, loggedToday: Double, lastLog: Date?, settings: WaterSettings, zone: TimeZone = .current
    ) -> [WaterNudge] {
        guard settings.nudge, settings.toMinutes > settings.fromMinutes, settings.goalMl > 0 else { return [] }
        let every = TimeInterval(max(settings.everyMinutes, WaterSettings.everyRange.lowerBound) * 60)
        let calendar = FoodTime.calendar(zone)
        let today = FoodTime.logDay(now, dayEnd: settings.dayEnd, zone: zone)
        var out: [WaterNudge] = []
        for offset in 0..<3 {
            let day = FoodTime.addDays(today, offset, zone: zone)
            guard let midnight = FoodTime.date(day: day, zone: zone),
                let from = calendar.date(byAdding: .minute, value: settings.fromMinutes, to: midnight),
                let to = calendar.date(byAdding: .minute, value: settings.toMinutes, to: midnight)
            else { continue }
            let logged = offset == 0 ? loggedToday : 0
            if logged >= settings.goalMl { continue }
            var at = from.addingTimeInterval(every)
            if offset == 0 {
                if let lastLog, lastLog.addingTimeInterval(every) > at { at = lastLog.addingTimeInterval(every) }
                // Never in the past: a missed one is not made up.
                if at <= now { at = now.addingTimeInterval(60) }
            }
            while at <= to, out.count < budget {
                let pace = settings.pace(at: at, zone: zone)
                if pace - logged >= settings.glassMl / 2 {
                    out.append(WaterNudge(at: at, day: day, body: body(logged: logged, pace: pace, settings: settings)))
                    at = at.addingTimeInterval(every)
                } else {
                    // Not behind yet: look again a quarter of the gap on.
                    at = at.addingTimeInterval(max(every / 4, 15 * 60))
                }
            }
            if out.count >= budget { break }
        }
        return out
    }

    /// "48 of 100 oz so far, about 20 oz behind the day's pace."
    public static func body(logged: Double, pace: Double, settings: WaterSettings) -> String {
        let behind = max(0, pace - logged)
        return "\(WaterFormat.progress(logged, goal: settings.goalMl, metric: settings.metric)) so far, about "
            + "\(WaterFormat.amount(behind, metric: settings.metric)) behind the day's pace."
    }
}

/// A glass tapped on a widget, the Lock Screen or Control Center, kept in
/// the container the app shares with its extension until the app logs it.
public struct WaterTap: Codable, Equatable, Identifiable, Sendable {
    /// The id of the water record it becomes, so taking it twice logs it
    /// once.
    public var id: String
    public var at: Date
    public var ml: Double
    /// Whose log it goes to (`FoodGlance.person`).
    public var person: String?

    public init(ml: Double, at: Date, id: String = FoodID.new(), person: String? = nil) {
        self.person = person
        self.id = id
        self.at = at
        self.ml = ml
    }
}

/// The glasses tapped that the app has not logged yet.
public struct WaterTaps: Codable, Equatable, Sendable {
    public static let file = "water-taps.json"
    /// How long after a tap the widget offers to take it back.
    public static let undoSeconds: TimeInterval = 120

    public var taps: [WaterTap]

    public init(taps: [WaterTap] = []) { self.taps = taps }

    public mutating func add(ml: Double, at: Date, id: String = FoodID.new(), person: String? = nil) {
        taps.append(WaterTap(ml: ml, at: at, id: id, person: person))
    }

    /// One person's taps, and everyone else's.
    public func of(_ person: String?) -> WaterTaps { WaterTaps(taps: taps.filter { $0.person == person }) }
    public func except(_ person: String?) -> WaterTaps { WaterTaps(taps: taps.filter { $0.person != person }) }

    /// The person's latest tap, while it can still be taken back.
    public func undoable(at moment: Date, person: String? = nil) -> WaterTap? {
        guard let last = of(person).taps.max(by: { $0.at < $1.at }) else { return nil }
        let age = moment.timeIntervalSince(last.at)
        return age >= 0 && age < Self.undoSeconds ? last : nil
    }

    /// Takes the latest tap back. False when there is none young enough.
    @discardableResult
    public mutating func undo(at moment: Date, person: String? = nil) -> Bool {
        guard let last = undoable(at: moment, person: person) else { return false }
        taps.removeAll { $0.id == last.id }
        return true
    }

    /// When the offer to take the latest tap back ends, if it has not.
    public func undoEnds(after moment: Date, person: String? = nil) -> Date? {
        undoable(at: moment, person: person).map { $0.at.addingTimeInterval(Self.undoSeconds) }
    }
}

/// What the water widgets draw from, inside `FoodGlance`.
public struct WaterGlance: Codable, Equatable, Sendable {
    /// ml by day of the log. A day with none is not here.
    public var byDay: [String: Double] = [:]
    /// When water was last logged, for the reminders.
    public var lastAt: Date?
    public var settings = WaterSettings()

    public init(byDay: [String: Double] = [:], lastAt: Date? = nil, settings: WaterSettings = WaterSettings()) {
        self.byDay = byDay
        self.lastAt = lastAt
        self.settings = settings
    }
}

/// The water of the day a moment is in.
public struct WaterState: Equatable, Sendable {
    public var ml: Double
    public var goalMl: Double
    public var glassMl: Double
    public var paceMl: Double
    public var metric: Bool

    public var share: Double { goalMl > 0 ? ml / goalMl : 0 }
    public var met: Bool { ml >= goalMl }
    /// How far behind the pace, 0 when on it or ahead.
    public var behindMl: Double { max(0, paceMl - ml) }
}

extension FoodGlance {
    /// The water of the day `moment` is in. Nil when the app has written
    /// none (an older file).
    public func water(at moment: Date, zone: TimeZone = .current) -> WaterState? {
        guard let water else { return nil }
        let day = day(at: moment, zone: zone)
        return WaterState(
            ml: water.byDay[day] ?? 0, goalMl: water.settings.goalMl, glassMl: water.settings.glassMl,
            paceMl: water.settings.pace(at: moment, zone: zone), metric: water.settings.metric)
    }

    /// The glance with glasses the app has not logged yet counted in.
    public func adding(glasses taps: [WaterTap], zone: TimeZone = .current) -> FoodGlance {
        guard var water, !taps.isEmpty else { return self }
        var glance = self
        for tap in taps {
            let day = day(at: tap.at, zone: zone)
            water.byDay[day, default: 0] += tap.ml
            if water.lastAt.map({ $0 < tap.at }) ?? true { water.lastAt = tap.at }
        }
        glance.water = water
        return glance
    }

    /// The reminders to keep pending, as of `now`, from this glance.
    public func waterNudges(now: Date, zone: TimeZone = .current) -> [WaterNudge] {
        guard let water else { return [] }
        let today = day(at: now, zone: zone)
        let last = water.lastAt.flatMap { day(at: $0, zone: zone) == today ? $0 : nil }
        return WaterNudgePlan.schedule(
            now: now, loggedToday: water.byDay[today] ?? 0, lastLog: last, settings: water.settings, zone: zone)
    }
}
