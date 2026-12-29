import Foundation

// Caffeine from the food log, and what the widgets draw from. The figures
// are fuel's: half of a dose is gone every five hours, the day's limit is
// 400 mg, and under 50 mg counts as clear.

/// Caffeine taken at one moment.
public struct CaffeineDose: Codable, Equatable, Sendable {
    public var at: Date
    /// The day of the log it counts toward.
    public var day: String
    public var mg: Double

    public init(at: Date, day: String, mg: Double) {
        self.at = at
        self.day = day
        self.mg = mg
    }
}

/// Where caffeine stands at one moment.
public struct CaffeineState: Equatable, Sendable {
    /// Taken on the day of the log, in mg.
    public var today: Double
    /// An estimate of what is still in the body, in mg.
    public var left: Double
    /// When that estimate falls under `Caffeine.low`. Nil when it is
    /// already there.
    public var lowAt: Date?

    public init(today: Double, left: Double, lowAt: Date?) {
        self.today = today
        self.left = left
        self.lowAt = lowAt
    }

    public var over: Bool { today > Caffeine.dayLimit }
}

public enum Caffeine {
    public static let key = "caffeine"
    public static let halfLifeHours = 5.0
    /// A day's limit, in mg.
    public static let dayLimit = 400.0
    /// Under this much left, in mg, it is counted as clear.
    public static let low = 50.0
    /// Doses older than this many hours are left out.
    public static let windowHours = 48.0

    /// The doses of the last 48 hours (and any logged for later), oldest
    /// first: every entry of the log that carries caffeine, and every
    /// supplement taken whose dose does.
    public static func doses(in snapshot: FoodSnapshot, now: Date) -> [CaffeineDose] {
        let from = now.addingTimeInterval(-windowHours * 3600)
        var out: [CaffeineDose] = []
        for entry in snapshot.entries where !entry.isDeleted {
            guard let mg = entry.nutrients[key], mg > 0, let at = FoodTime.date(stamp: entry.at), at >= from else { continue }
            out.append(CaffeineDose(at: at, day: entry.day, mg: mg))
        }
        let supplements = snapshot.supplementsByID
        for dose in snapshot.doses where !dose.isDeleted {
            guard let per = supplements[dose.supplementID]?.perDose(on: dose.day)[key], per * dose.count > 0,
                let at = FoodTime.date(stamp: dose.at), at >= from
            else { continue }
            out.append(CaffeineDose(at: at, day: dose.day, mg: per * dose.count))
        }
        return out.sorted { ($0.at, $0.mg) < ($1.at, $1.mg) }
    }

    /// What is left of the doses at a moment: `mg * 0.5^(hours / 5)` for
    /// each one taken by then and within the window.
    public static func left(_ doses: [CaffeineDose], at moment: Date) -> Double {
        doses.reduce(0) { sum, dose in
            let hours = moment.timeIntervalSince(dose.at) / 3600
            guard hours >= 0, hours <= windowHours else { return sum }
            return sum + dose.mg * pow(0.5, hours / halfLifeHours)
        }
    }

    /// When what is left falls under `low` and stays there: counted from
    /// the last dose, when one is logged for later than `moment`. Nil
    /// when it is under already.
    public static func lowAt(_ doses: [CaffeineDose], from moment: Date) -> Date? {
        let start = max(moment, doses.map(\.at).max() ?? moment)
        let amount = left(doses, at: start)
        guard amount >= low else { return nil }
        return start.addingTimeInterval(halfLifeHours * log2(amount / low) * 3600)
    }

    public static func total(_ doses: [CaffeineDose], on day: String) -> Double {
        doses.reduce(0) { $1.day == day ? $0 + $1.mg : $0 }
    }
}

/// A day against its targets.
public struct MacroState: Equatable, Sendable {
    public var target: MacroFigures?
    public var logged: MacroFigures

    public init(target: MacroFigures?, logged: MacroFigures) {
        self.target = target
        self.logged = logged
    }

    /// What is left of each figure. Under zero when it is passed.
    public var left: MacroFigures? { target.map { $0 - logged } }
}

/// What the food widgets draw from: written by the app whenever the log
/// changes, read by the widgets, which work out the figures for the
/// moment each of their entries is shown.
public struct FoodGlance: Codable, Equatable, Sendable {
    public static let file = "food.json"
    /// How many days of targets are kept, today first, so the widgets
    /// stay right for a while when the app is not opened.
    public static let days = 7

    /// When a day of the log ends, in minutes after midnight.
    public var dayEnd: Int
    public var doses: [CaffeineDose]
    /// By day of the log.
    public var targets: [String: MacroFigures]
    /// By day of the log. A day with nothing logged is not here.
    public var logged: [String: MacroFigures]
    /// Water by day, and its settings. Nil in a file from before water.
    public var water: WaterGlance?
    /// Whose log this is (`RecordsPerson.tag`). A tap on a widget carries
    /// it, so it is logged to the same person whoever is signed in then.
    public var person: String?

    public init(dayEnd: Int, doses: [CaffeineDose] = [], targets: [String: MacroFigures] = [:], logged: [String: MacroFigures] = [:]) {
        self.dayEnd = dayEnd
        self.doses = doses
        self.targets = targets
        self.logged = logged
    }

    public func day(at moment: Date, zone: TimeZone = .current) -> String {
        FoodTime.logDay(moment, dayEnd: dayEnd, zone: zone)
    }

    public func caffeine(at moment: Date, zone: TimeZone = .current) -> CaffeineState {
        CaffeineState(
            today: Caffeine.total(doses, on: day(at: moment, zone: zone)), left: Caffeine.left(doses, at: moment),
            lowAt: Caffeine.lowAt(doses, from: moment))
    }

    /// The day's figures. A day past the ones kept takes the last
    /// target that is.
    public func macros(at moment: Date, zone: TimeZone = .current) -> MacroState {
        let day = day(at: moment, zone: zone)
        let target = targets[day] ?? targets.keys.filter { $0 < day }.max().flatMap { targets[$0] }
        return MacroState(target: target, logged: logged[day] ?? .zero)
    }

    /// When the day of the log that holds `moment` ends.
    public func dayEnds(after moment: Date, zone: TimeZone = .current) -> Date? {
        let next = FoodTime.addDays(day(at: moment, zone: zone), 1, zone: zone)
        return FoodTime.date(day: next, zone: zone)?.addingTimeInterval(Double(dayEnd) * 60)
    }
}
