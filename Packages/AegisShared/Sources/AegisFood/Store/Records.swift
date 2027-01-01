import Foundation

// The food log's records, in the shape fuel (the Conduit plugin) keeps
// and syncs them. A field fuel leaves out when empty is optional here, so
// a record read from the server and one made on this phone encode alike.

/// Nutrient amounts by fuel's keys ("kcal", "protein", "carbs", "fat",
/// "fiber", "vitamin_c", ...). Energy in kcal, the rest in each key's unit.
public typealias Nutrients = [String: Double]

public extension Dictionary where Key == String, Value == Double {
    var kcal: Double { self["kcal"] ?? 0 }
    var protein: Double { self["protein"] ?? 0 }
    var carbs: Double { self["carbs"] ?? 0 }
    var fat: Double { self["fat"] ?? 0 }

    func scaled(_ factor: Double) -> Nutrients { mapValues { FoodMath.round2($0 * factor) } }

    /// As `scaled`, to a ten-thousandth: a supplement's figures can be
    /// small in their unit (EPA in grams, boron in milligrams), and fuel
    /// keeps them so.
    func finely(_ factor: Double = 1) -> Nutrients { mapValues { FoodMath.round4($0 * factor) } }

    func adding(_ other: Nutrients) -> Nutrients {
        merging(other) { FoodMath.round2($0 + $1) }
    }

    /// Whether any vitamin or mineral figure is here.
    var hasMicros: Bool { keys.contains { NutrientInfo.micros.contains($0) } }
}

/// A nutrient fuel knows: its key, name and unit.
public struct NutrientInfo: Equatable, Sendable {
    public let key: String
    public let label: String
    public let unit: String
    public let micro: Bool
    /// The key this one is a part of, for a figure kept only because an
    /// upper limit counts that part (folic acid of folate, retinol of
    /// vitamin A) or two are shown as one (EPA and DHA).
    public var partOf: String?

    public static let all: [NutrientInfo] = [
        .init(key: "kcal", label: "Energy", unit: "kcal", micro: false),
        .init(key: "protein", label: "Protein", unit: "g", micro: false),
        .init(key: "carbs", label: "Carbohydrate", unit: "g", micro: false),
        .init(key: "fat", label: "Fat", unit: "g", micro: false),
        .init(key: "fiber", label: "Fiber", unit: "g", micro: false),
        .init(key: "sugar", label: "Sugar", unit: "g", micro: false),
        // Counted in energy at 7 kcal a gram.
        .init(key: "alcohol_g", label: "Alcohol", unit: "g", micro: false),
        .init(key: "sat_fat", label: "Saturated fat", unit: "g", micro: false),
        .init(key: "mono_fat", label: "Monounsaturated fat", unit: "g", micro: false),
        .init(key: "poly_fat", label: "Polyunsaturated fat", unit: "g", micro: false),
        .init(key: "cholesterol", label: "Cholesterol", unit: "mg", micro: false),
        .init(key: "caffeine", label: "Caffeine", unit: "mg", micro: false),
        .init(key: "water", label: "Water", unit: "ml", micro: false),
        .init(key: "sodium", label: "Sodium", unit: "mg", micro: true),
        .init(key: "potassium", label: "Potassium", unit: "mg", micro: true),
        .init(key: "calcium", label: "Calcium", unit: "mg", micro: true),
        .init(key: "iron", label: "Iron", unit: "mg", micro: true),
        .init(key: "magnesium", label: "Magnesium", unit: "mg", micro: true),
        .init(key: "phosphorus", label: "Phosphorus", unit: "mg", micro: true),
        .init(key: "zinc", label: "Zinc", unit: "mg", micro: true),
        .init(key: "copper", label: "Copper", unit: "mg", micro: true),
        .init(key: "manganese", label: "Manganese", unit: "mg", micro: true),
        .init(key: "selenium", label: "Selenium", unit: "ug", micro: true),
        .init(key: "iodine", label: "Iodine", unit: "ug", micro: true),
        .init(key: "chromium", label: "Chromium", unit: "ug", micro: true),
        .init(key: "molybdenum", label: "Molybdenum", unit: "ug", micro: true),
        .init(key: "chloride", label: "Chloride", unit: "mg", micro: true),
        .init(key: "vitamin_a", label: "Vitamin A", unit: "ug", micro: true),
        .init(key: "vitamin_c", label: "Vitamin C", unit: "mg", micro: true),
        .init(key: "vitamin_d", label: "Vitamin D", unit: "ug", micro: true),
        .init(key: "vitamin_e", label: "Vitamin E", unit: "mg", micro: true),
        .init(key: "vitamin_k", label: "Vitamin K", unit: "ug", micro: true),
        .init(key: "thiamin", label: "Thiamin", unit: "mg", micro: true),
        .init(key: "riboflavin", label: "Riboflavin", unit: "mg", micro: true),
        .init(key: "niacin", label: "Niacin", unit: "mg", micro: true),
        .init(key: "vitamin_b6", label: "Vitamin B6", unit: "mg", micro: true),
        .init(key: "folate", label: "Folate", unit: "ug", micro: true),
        .init(key: "vitamin_b12", label: "Vitamin B12", unit: "ug", micro: true),
        .init(key: "biotin", label: "Biotin", unit: "ug", micro: true),
        .init(key: "pantothenic_acid", label: "Pantothenic acid", unit: "mg", micro: true),
        .init(key: "choline", label: "Choline", unit: "mg", micro: true),
        .init(key: "boron", label: "Boron", unit: "mg", micro: true),
        .init(key: "ala", label: "Omega-3 ALA", unit: "g", micro: true),
        .init(key: "epa", label: "EPA", unit: "g", micro: true, partOf: "omega3"),
        .init(key: "dha", label: "DHA", unit: "g", micro: true, partOf: "omega3"),
        .init(key: "epa_dha", label: "EPA + DHA, not split", unit: "g", micro: true, partOf: "omega3"),
        .init(key: "folic_acid", label: "Folic acid", unit: "ug", micro: false, partOf: "folate"),
        .init(key: "retinol", label: "Retinol", unit: "ug", micro: false, partOf: "vitamin_a"),
    ]

    public static let micros: Set<String> = Set(all.filter(\.micro).map(\.key))
    public static func info(_ key: String) -> NutrientInfo? { all.first { $0.key == key } }
}

public struct Serving: Codable, Equatable, Sendable {
    public var label: String
    public var grams: Double
    public init(label: String, grams: Double) {
        self.label = label
        self.grams = grams
    }
}

/// One serving of a drink food: how much is poured and how strong it is.
public struct DrinkServing: Codable, Equatable, Sendable {
    public var ml: Double
    /// % alcohol by volume.
    public var abv: Double
    /// The kind it was built as (a `BottleKind` id); nil when it was not
    /// built from one.
    public var kind: String?
    /// The food's carbohydrate is the kind's typical figure, not one from
    /// this bottle's label. Needs `kind`.
    public var carbsEstimated: Bool?

    enum CodingKeys: String, CodingKey {
        case ml, abv, kind
        case carbsEstimated = "carbs_estimated"
    }

    public init(ml: Double, abv: Double, kind: String? = nil, carbsEstimated: Bool? = nil) {
        self.ml = ml
        self.abv = abv
        self.kind = kind
        self.carbsEstimated = carbsEstimated
    }
}

public struct Food: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var brand: String?
    /// mine, usda, off or agent.
    public var source: String
    public var sourceRef: String?
    public var barcode: String?
    public var serving: [Serving]
    public var per100g: Nutrients
    /// meat, shellfish, fish, gelatin, unknown.
    public var flags: [String]
    /// Marks a drink food and gives one serving of it. Its figures per
    /// 100 g carry `alcohol_g` like any other nutrient.
    public var drink: DrinkServing?
    /// The carbohydrate figure was missing and counted as 0.
    public var partial: Bool?
    public var confirmed: Bool
    public var archived: Bool?
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, name, brand, source, barcode, serving, flags, drink, partial, confirmed, archived
        case sourceRef = "source_ref"
        case per100g = "per_100g"
        case updatedAt = "updated_at"
    }

    public init(
        id: String = FoodID.new(), name: String, brand: String? = nil, source: String = "mine", sourceRef: String? = nil,
        barcode: String? = nil, serving: [Serving] = [], per100g: Nutrients, flags: [String] = [], drink: DrinkServing? = nil,
        partial: Bool? = nil, confirmed: Bool = true, archived: Bool? = nil, updatedAt: String = ""
    ) {
        self.id = id
        self.name = name
        self.brand = brand
        self.source = source
        self.sourceRef = sourceRef
        self.barcode = barcode
        self.serving = serving
        self.per100g = per100g
        self.flags = flags
        self.drink = drink
        self.partial = partial
        self.confirmed = confirmed
        self.archived = archived
        self.updatedAt = updatedAt
    }

    public func nutrients(grams: Double) -> Nutrients { per100g.scaled(grams / 100) }
}

public struct MealItem: Codable, Equatable, Sendable {
    public var foodID: String
    public var grams: Double
    enum CodingKeys: String, CodingKey {
        case foodID = "food_id"
        case grams
    }
    public init(foodID: String, grams: Double) {
        self.foodID = foodID
        self.grams = grams
    }
}

public struct Meal: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var rev: Int
    public var items: [MealItem]
    /// How many servings the items make.
    public var servings: Double
    public var note: String?
    public var archived: Bool?
    public var updatedAt: String
    public var updatedBy: String?

    enum CodingKeys: String, CodingKey {
        case id, name, rev, items, servings, note, archived
        case updatedAt = "updated_at"
        case updatedBy = "updated_by"
    }

    public init(
        id: String = FoodID.new(), name: String, rev: Int = 0, items: [MealItem], servings: Double = 1, note: String? = nil,
        archived: Bool? = nil, updatedAt: String = "", updatedBy: String? = nil
    ) {
        self.id = id
        self.name = name
        self.rev = rev
        self.items = items
        self.servings = servings
        self.note = note
        self.archived = archived
        self.updatedAt = updatedAt
        self.updatedBy = updatedBy
    }
}

public struct EntryItem: Codable, Equatable, Sendable {
    public var foodID: String
    public var name: String
    public var grams: Double
    public var nutrients: Nutrients
    enum CodingKeys: String, CodingKey {
        case foodID = "food_id"
        case name, grams, nutrients
    }
    public init(foodID: String, name: String, grams: Double, nutrients: Nutrients) {
        self.foodID = foodID
        self.name = name
        self.grams = grams
        self.nutrients = nutrients
    }
}

/// One thing eaten. It carries its own figures (and, for a meal, its
/// ingredients as logged), so a later edit of the meal or food never
/// changes a day already logged.
public struct Entry: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// The day of the log it counts toward, YYYY-MM-DD: the local date,
    /// or the one before it when logged earlier than the day's end.
    public var day: String
    public var at: String
    /// food, meal or quick.
    public var kind: String
    public var foodID: String?
    public var mealID: String?
    public var mealRev: Int?
    public var grams: Double?
    public var servings: Double?
    public var items: [EntryItem]?
    public var name: String
    public var nutrients: Nutrients
    public var estimate: Bool?
    /// device, agent, tile, cli or copy.
    public var source: String
    public var copiedFrom: String?
    public var deleted: Bool?
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, day, at, kind, grams, servings, items, name, nutrients, estimate, source, deleted
        case foodID = "food_id"
        case mealID = "meal_id"
        case mealRev = "meal_rev"
        case copiedFrom = "copied_from"
        case updatedAt = "updated_at"
    }

    public init(
        id: String = FoodID.new(), day: String, at: String, kind: String, foodID: String? = nil, mealID: String? = nil,
        mealRev: Int? = nil, grams: Double? = nil, servings: Double? = nil, items: [EntryItem]? = nil, name: String,
        nutrients: Nutrients, estimate: Bool? = nil, source: String = "device", copiedFrom: String? = nil,
        deleted: Bool? = nil, updatedAt: String = ""
    ) {
        self.id = id
        self.day = day
        self.at = at
        self.kind = kind
        self.foodID = foodID
        self.mealID = mealID
        self.mealRev = mealRev
        self.grams = grams
        self.servings = servings
        self.items = items
        self.name = name
        self.nutrients = nutrients
        self.estimate = estimate
        self.source = source
        self.copiedFrom = copiedFrom
        self.deleted = deleted
        self.updatedAt = updatedAt
    }

    public var isDeleted: Bool { deleted ?? false }
    public var isEstimate: Bool { estimate ?? false }
    /// Whether this line is a drink: 2 g of alcohol or more.
    public var isDrink: Bool { nutrients.isDrink }
}

public struct DayMark: Codable, Equatable, Sendable {
    public var day: String
    public var complete: Bool
    /// user or auto.
    public var completedBy: String?
    public var note: String?
    enum CodingKeys: String, CodingKey {
        case day, complete, note
        case completedBy = "completed_by"
    }
    public init(day: String, complete: Bool, completedBy: String? = "user", note: String? = nil) {
        self.day = day
        self.complete = complete
        self.completedBy = completedBy
        self.note = note
    }
}

public struct Schedule: Codable, Equatable, Sendable {
    /// morning, midday, evening, bed.
    public var slots: [String]
    /// all, training, rest, or weekdays like "mon,wed,fri".
    public var days: String
    public init(slots: [String], days: String = "all") {
        self.slots = slots
        self.days = days
    }
}

/// A record that a supplement was taken. A slot with no dose was not
/// taken; nothing is ever guessed.
public struct Dose: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var supplementID: String
    public var day: String
    public var slot: String
    public var at: String
    public var count: Double
    /// tap, device, agent or cli.
    public var source: String
    public var deleted: Bool?

    enum CodingKeys: String, CodingKey {
        case id, day, slot, at, count, source, deleted
        case supplementID = "supplement_id"
    }

    public init(
        id: String = FoodID.new(), supplementID: String, day: String, slot: String, at: String, count: Double = 1,
        source: String = "device", deleted: Bool? = nil
    ) {
        self.id = id
        self.supplementID = supplementID
        self.day = day
        self.slot = slot
        self.at = at
        self.count = count
        self.source = source
        self.deleted = deleted
    }

    public var isDeleted: Bool { deleted ?? false }
}

/// One drink of plain water, by volume. Kept apart from the food log:
/// it carries no energy, and a day with only water is not a logged day of
/// food. Synced both ways; a removal stays removed.
public struct Water: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// The day of the log it counts toward, as for an entry.
    public var day: String
    public var at: String
    /// Above 0, at most 2000.
    public var ml: Double
    /// device (this phone, its widgets and reminders), tile, agent or cli.
    public var source: String
    public var deleted: Bool?

    public init(id: String = FoodID.new(), day: String, at: String, ml: Double, source: String = "device", deleted: Bool? = nil) {
        self.id = id
        self.day = day
        self.at = at
        self.ml = ml
        self.source = source
        self.deleted = deleted
    }

    public var isDeleted: Bool { deleted ?? false }
    /// The most one record holds, as fuel takes it.
    public static let maxMl = 2000.0
}

/// A body weight reading, sent on to fuel.
public struct WeightReading: Codable, Equatable, Sendable {
    public var id: String
    public var at: String
    public var kg: Double
    public var source: String
    public var deleted: Bool?
    public init(id: String, at: String, kg: Double, source: String = "health", deleted: Bool? = nil) {
        self.id = id
        self.at = at
        self.kg = kg
        self.source = source
        self.deleted = deleted
    }
}

public struct WaistReading: Codable, Equatable, Sendable {
    public var id: String
    public var at: String
    public var cm: Double
    public var deleted: Bool?
    public init(id: String, at: String, cm: Double, deleted: Bool? = nil) {
        self.id = id
        self.at = at
        self.cm = cm
        self.deleted = deleted
    }
}

/// A vitamin or mineral amount another app wrote to Apple Health.
public struct IntakeExt: Codable, Equatable, Sendable {
    public var id: String
    public var day: String
    public var nutrient: String
    public var amount: Double
    public var unit: String
    public var sourceName: String
    public var deleted: Bool?
    enum CodingKeys: String, CodingKey {
        case id, day, nutrient, amount, unit, deleted
        case sourceName = "source_name"
    }
    public init(id: String, day: String, nutrient: String, amount: Double, unit: String, sourceName: String, deleted: Bool? = nil) {
        self.id = id
        self.day = day
        self.nutrient = nutrient
        self.amount = amount
        self.unit = unit
        self.sourceName = sourceName
        self.deleted = deleted
    }
}

public struct Target: Codable, Equatable, Sendable {
    public var id: String?
    public var fromDay: String?
    public var avgKcal: Double
    public var trainingKcal: Double?
    public var restKcal: Double?
    public var proteinG: Double
    public var fatG: Double
    public var carbsTrainingG: Double?
    public var carbsRestG: Double?
    public var expenditure: Double?
    public var source: String?

    enum CodingKeys: String, CodingKey {
        case id, expenditure, source
        case fromDay = "from_day"
        case avgKcal = "avg_kcal"
        case trainingKcal = "training_kcal"
        case restKcal = "rest_kcal"
        case proteinG = "protein_g"
        case fatG = "fat_g"
        case carbsTrainingG = "carbs_training_g"
        case carbsRestG = "carbs_rest_g"
    }

    public init(avgKcal: Double, proteinG: Double, fatG: Double) {
        self.avgKcal = avgKcal
        self.proteinG = proteinG
        self.fatG = fatG
    }

    /// Carbs at this energy: what is left once protein and fat are paid for.
    public func carbs(atKcal kcal: Double) -> Double {
        max(0, (kcal - 4 * proteinG - 9 * fatG) / 4).rounded()
    }

    /// Carbs on the average day.
    public var carbsAverageG: Double { carbs(atKcal: avgKcal) }

    /// Training and rest days get their own energy, and it is not the
    /// average's.
    public var splitsDays: Bool {
        guard let training = trainingKcal, let rest = restKcal, training > 0, rest > 0 else { return false }
        return training.rounded() != avgKcal.rounded() || rest.rounded() != avgKcal.rounded()
    }
}

/// The target for one day.
public struct DayTarget: Codable, Equatable, Sendable {
    public var kcal: Double
    public var proteinG: Double
    public var fatG: Double
    public var carbsG: Double
    public var training: Bool
    enum CodingKeys: String, CodingKey {
        case kcal, training
        case proteinG = "protein_g"
        case fatG = "fat_g"
        case carbsG = "carbs_g"
    }
    public init(kcal: Double, proteinG: Double, fatG: Double, carbsG: Double, training: Bool = false) {
        self.kcal = kcal
        self.proteinG = proteinG
        self.fatG = fatG
        self.carbsG = carbsG
        self.training = training
    }
}

/// fuel's settings, as its sync answer carries them.
public struct FoodSettings: Codable, Equatable, Sendable {
    /// us (lb, in) or metric (kg, cm).
    public var units: String
    /// none, pescatarian or vegetarian.
    public var diet: String
    public var tz: String?
    public var trainingDays: String?
    public var checkinWeekday: String?
    public var proteinGPerKg: Double?
    public var sex: String?
    public var heightCm: Double?
    public var birthYear: Int?
    public var activity: Double?
    /// Grams of alcohol in one standard drink, 5 to 30. fuel's default is 14.
    public var stdDrinkG: Double?
    /// carbs_then_fat or off.
    public var alcoholRoom: String?
    /// When a day of the log ends, "HH:MM" from 00:00 to 12:00.
    public var dayEnd: String?
    /// Whether what the assistant reads includes drinks, as in force:
    /// fuel answers with its own switch, or, until that is set, with
    /// whether the assistant reads the log at all.
    public var agentReadDrinks: Bool?
    /// Whether the assistant may bring drinks up unasked.
    public var agentMentionDrinks: Bool?
    /// Whether the assistant may add to the log. Set in fuel, shown here.
    public var agentLog: Bool?
    /// Whether the assistant may read the log, and whether turns nobody
    /// is watching may.
    public var agentRead: Bool?
    public var unattended: Bool?
    /// Water: the day's goal and one glass, in ml, and the phone's
    /// reminders to drink (on, between two times of day "HH:MM", at most
    /// once every so many minutes). Absent until fuel sends them; the
    /// `water` accessor gives fuel's defaults then.
    public var waterGoalMl: Double?
    public var waterGlassMl: Double?
    public var waterNudge: Bool?
    public var waterNudgeFrom: String?
    public var waterNudgeTo: String?
    public var waterNudgeEveryMin: Int?

    enum CodingKeys: String, CodingKey {
        case units, diet, tz, sex, activity, unattended
        case waterGoalMl = "water_goal_ml"
        case waterGlassMl = "water_glass_ml"
        case waterNudge = "water_nudge"
        case waterNudgeFrom = "water_nudge_from"
        case waterNudgeTo = "water_nudge_to"
        case waterNudgeEveryMin = "water_nudge_every_min"
        case agentLog = "agent_log"
        case agentRead = "agent_read"
        case stdDrinkG = "std_drink_g"
        case alcoholRoom = "alcohol_room"
        case dayEnd = "day_end"
        case agentReadDrinks = "agent_read_drinks"
        case agentMentionDrinks = "agent_mention_drinks"
        case trainingDays = "training_days"
        case checkinWeekday = "checkin_weekday"
        case proteinGPerKg = "protein_g_per_kg"
        case heightCm = "height_cm"
        case birthYear = "birth_year"
    }

    public init(units: String = "us", diet: String = "pescatarian", trainingDays: String? = "mon,wed,fri") {
        self.units = units
        self.diet = diet
        self.trainingDays = trainingDays
    }

    /// The flags this diet leaves out.
    public var avoided: Set<String> {
        switch diet {
        case "pescatarian": return ["meat", "shellfish", "gelatin"]
        case "vegetarian": return ["meat", "shellfish", "fish", "gelatin"]
        default: return []
        }
    }

    public func conflicts(_ flags: [String]) -> [String] { flags.filter { avoided.contains($0) } }

    /// Grams of alcohol in a standard drink: the setting, or 14.
    public var standardDrinkG: Double {
        guard let g = stdDrinkG, Alcohol.stdDrinkRange.contains(g) else { return Alcohol.stdDrinkG }
        return g
    }

    /// When a day of the log ends, in minutes after midnight: the
    /// setting, or 04:00.
    public var dayEndMinutes: Int { dayEnd.flatMap(DayEnd.parse) ?? DayEnd.standard }

    /// Whether a day's carbohydrate and fat targets are shown lower to
    /// make room for its alcohol.
    public var makesRoom: Bool { (alcoholRoom ?? "carbs_then_fat") != "off" }

    /// Whether the assistant reads drinks, as fuel last said. Off until
    /// this phone has synced.
    public var agentReadsDrinks: Bool { agentReadDrinks ?? false }

    /// The water settings, with fuel's defaults for any not sent.
    public var water: WaterSettings {
        let d = WaterSettings()
        let from = waterNudgeFrom.flatMap(WaterSettings.clock) ?? d.fromMinutes
        let to = waterNudgeTo.flatMap(WaterSettings.clock) ?? d.toMinutes
        let window = to > from
        return WaterSettings(
            goalMl: waterGoalMl.flatMap { $0 > 0 ? $0 : nil } ?? d.goalMl,
            glassMl: waterGlassMl.flatMap { $0 > 0 ? $0 : nil } ?? d.glassMl,
            nudge: waterNudge ?? d.nudge,
            fromMinutes: window ? from : d.fromMinutes, toMinutes: window ? to : d.toMinutes,
            everyMinutes: waterNudgeEveryMin.flatMap { $0 > 0 ? $0 : nil } ?? d.everyMinutes,
            metric: units == "metric", dayEnd: dayEndMinutes)
    }
}

/// A day's carbohydrate and fat targets as shown once room is made for
/// its alcohol, as fuel's sync answer carries them. The stored target is
/// unchanged.
public struct DayRoom: Codable, Equatable, Sendable {
    /// The day of the log it is for.
    public var day: String
    public var alcoholKcal: Double
    public var carbsG: Double
    public var fatG: Double
    /// What came off each.
    public var fromCarbsG: Double
    public var fromFatG: Double

    enum CodingKeys: String, CodingKey {
        case day
        case alcoholKcal = "alcohol_kcal"
        case carbsG = "carbs_g"
        case fatG = "fat_g"
        case fromCarbsG = "from_carbs_g"
        case fromFatG = "from_fat_g"
    }

    public init(day: String, alcoholKcal: Double, carbsG: Double, fatG: Double, fromCarbsG: Double, fromFatG: Double) {
        self.day = day
        self.alcoholKcal = alcoholKcal
        self.carbsG = carbsG
        self.fatG = fatG
        self.fromCarbsG = fromCarbsG
        self.fromFatG = fromFatG
    }
}

public struct Phase: Codable, Equatable, Sendable {
    public var id: String
    /// cut, maintain, bulk or recomp.
    public var kind: String
    public var startDay: String
    public var endDay: String?
    public var startTrendKg: Double?
    public var goalKg: Double?
    public var ratePctWeek: Double
    /// coached or manual.
    public var style: String
    public var shiftTraining: Bool
    public var proteinG: Double
    public var fatFloorG: Double

    enum CodingKeys: String, CodingKey {
        case id, kind, style
        case startDay = "start_day"
        case endDay = "end_day"
        case startTrendKg = "start_trend_kg"
        case goalKg = "goal_kg"
        case ratePctWeek = "rate_pct_week"
        case shiftTraining = "shift_training"
        case proteinG = "protein_g"
        case fatFloorG = "fat_floor_g"
    }
}

public struct Proposed: Codable, Equatable, Sendable {
    public var was: Target
    public var now: Target
    public var expenditure: Double
    public var provisional: Bool
    public var held: String?
    public var trendKg: Double
    public var phaseKind: String
    public var predictedDeltaKg: Double
    public var predictedKeepKg: Double

    enum CodingKeys: String, CodingKey {
        case was, now, expenditure, provisional, held
        case trendKg = "trend_kg"
        case phaseKind = "phase_kind"
        case predictedDeltaKg = "predicted_delta_kg"
        case predictedKeepKg = "predicted_keep_kg"
    }
}

/// The weekly check-in: a proposed target beside the current one. The
/// owner accepts it or keeps what they have.
public struct Checkin: Codable, Equatable, Sendable {
    public var id: String
    public var weekStart: String
    public var proposed: Proposed
    public var state: String
    enum CodingKeys: String, CodingKey {
        case id, proposed, state
        case weekStart = "week_start"
    }
}

public struct ExpenditureNow: Codable, Equatable, Sendable {
    public var day: String
    public var kcal: Double?
    public var known: Bool
    public var provisional: Bool
    public var held: String?
    public var trendKg: Double?
    enum CodingKeys: String, CodingKey {
        case day, kcal, known, provisional, held
        case trendKg = "trend_kg"
    }
}

/// One search result from fuel.
public struct Hit: Codable, Equatable, Identifiable, Sendable {
    /// meal, food (the owner's) or ref (a reference food not yet used).
    public var kind: String
    public var id: String
    public var name: String
    public var food: Food?
    public var meal: Meal?
    public var nutrients: Nutrients?
    public var grams: Double?
    public var servings: Double?
    public var uses: Int?
    public var conflicts: [String]?
}

public enum FoodID {
    /// A random UUID, lower case, as fuel writes them.
    public static func new() -> String { UUID().uuidString.lowercased() }
}

public enum Slot {
    public static let all = ["morning", "midday", "evening", "bed"]
    public static func label(_ slot: String) -> String {
        switch slot {
        case "morning": return "Morning"
        case "midday": return "Midday"
        case "evening": return "Evening"
        case "bed": return "Bed"
        default: return slot.capitalized
        }
    }
}

/// When a day of the log ends, in minutes after midnight. Anything logged
/// earlier than that on the clock counts toward the day before.
public enum DayEnd {
    /// The calendar day: it ends at midnight.
    public static let midnight = 0
    /// 04:00, fuel's default.
    public static let standard = 4 * 60
    /// A day may end anywhere from 00:00 to 12:00.
    public static let range = 0...(12 * 60)

    /// Reads "HH:MM" as minutes after midnight, as fuel does.
    public static func parse(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2, parts.allSatisfy({ $0.allSatisfy(\.isASCII) }),
            let h = Int(parts[0]), let m = Int(parts[1]), h >= 0, (0...59).contains(m), range.contains(h * 60 + m)
        else { return nil }
        return h * 60 + m
    }

    public static func format(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
}

/// Days and stamps. A day is the owner's local date, YYYY-MM-DD.
public enum FoodTime {
    public static func calendar(_ zone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    public static func day(_ date: Date, zone: TimeZone = .current) -> String {
        let c = calendar(zone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The day of the log a moment counts toward: its local date, or the
    /// date before it when the local clock reads earlier than the day's
    /// end. It goes by the reading of the clock, not by hours elapsed, so
    /// it holds on the days a clock change makes 23 or 25 hours long.
    /// Weight and waist readings do not use this: they keep their
    /// calendar date.
    public static func logDay(_ date: Date, dayEnd: Int, zone: TimeZone = .current) -> String {
        let c = calendar(zone).dateComponents([.hour, .minute], from: date)
        let today = day(date, zone: zone)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0) < dayEnd ? addDays(today, -1, zone: zone) : today
    }

    /// Local midnight of a day.
    public static func date(day: String, zone: TimeZone = .current) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar(zone).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// The moment to log something onto a day of the log: `now` when it
    /// is that day; on another, its date at the clock time of `now`, or
    /// noon when that clock time is earlier than the day's end.
    public static func moment(on day: String, now: Date, dayEnd: Int, zone: TimeZone = .current) -> Date {
        guard logDay(now, dayEnd: dayEnd, zone: zone) != day, let midnight = date(day: day, zone: zone) else { return now }
        let cal = calendar(zone)
        let c = cal.dateComponents([.hour, .minute], from: now)
        var (h, m) = (c.hour ?? 12, c.minute ?? 0)
        if h * 60 + m < dayEnd { (h, m) = (12, 0) }
        return cal.date(bySettingHour: h, minute: m, second: 0, of: midnight) ?? midnight
    }

    public static func addDays(_ day: String, _ n: Int, zone: TimeZone = .current) -> String {
        guard let date = date(day: day, zone: zone), let moved = calendar(zone).date(byAdding: .day, value: n, to: date)
        else { return day }
        return self.day(moved, zone: zone)
    }

    /// RFC 3339 with the zone's offset.
    public static func stamp(_ date: Date, zone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = zone
        let text = formatter.string(from: date)
        return text.hasSuffix("Z") ? String(text.dropLast()) + "+00:00" : text
    }

    /// Every entry of the log is read through here when its usual foods are
    /// counted, and making a formatter costs many times what using one does.
    private static let whole = ISO8601DateFormatter()
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    public static func date(stamp: String) -> Date? { whole.date(from: stamp) ?? fractional.date(from: stamp) }

    /// mon, tue, ... for a day.
    public static func weekday(_ day: String, zone: TimeZone = .current) -> String {
        guard let date = date(day: day, zone: zone) else { return "" }
        return ["sun", "mon", "tue", "wed", "thu", "fri", "sat"][calendar(zone).component(.weekday, from: date) - 1]
    }
}

public enum FoodMath {
    public static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    public static func round4(_ v: Double) -> Double { (v * 10_000).rounded() / 10_000 }
    public static let kgPerLb = 0.45359237
    public static let cmPerIn = 2.54
    /// Energy in a kilogram of body weight change, as fuel counts it.
    public static let kcalPerKg = 7700.0
}
