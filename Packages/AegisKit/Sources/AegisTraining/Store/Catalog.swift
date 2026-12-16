import Foundation

/// A standard movement the server offers (`reps`' catalog). It is not one
/// of the owner's exercises until it is picked: picking saves it as an
/// exercise with the entry's id, so two devices that pick the same
/// movement make one exercise.
public struct CatalogEntry: Codable, Equatable, Identifiable, Sendable {
    /// The entry's own fields, in the shape of an exercise.
    public var exercise: Exercise
    /// Other names people search by ("rdl").
    public var aliases: [String]

    public var id: String { exercise.id }
    public var name: String { exercise.name }

    public init(exercise: Exercise, aliases: [String] = []) {
        self.exercise = exercise
        self.aliases = aliases
    }

    /// The owner's exercise this entry becomes when it is picked.
    public var adopted: Exercise {
        var exercise = exercise
        exercise.notes = ""
        exercise.archived = false
        return exercise
    }
}

/// A first weight for a catalog movement the owner has never logged,
/// worked out by the server from the closest exercise they do.
public struct StartWeight: Codable, Equatable, Sendable {
    public var catalogID: String
    public var weight: Double
    public var unit: WeightUnit
    /// The exercise it was worked from, and the weight that was last
    /// worked at.
    public var fromExerciseID: String
    public var fromName: String
    public var fromWeight: Double

    public init(
        catalogID: String, weight: Double, unit: WeightUnit = .lb, fromExerciseID: String = "", fromName: String = "",
        fromWeight: Double = 0
    ) {
        self.catalogID = catalogID
        self.weight = weight
        self.unit = unit
        self.fromExerciseID = fromExerciseID
        self.fromName = fromName
        self.fromWeight = fromWeight
    }

    enum CodingKeys: String, CodingKey {
        case weight, unit
        case catalogID = "catalog_id"
        case fromExerciseID = "from_exercise_id"
        case fromName = "from_name"
        case fromWeight = "from_weight"
    }

    /// "Start 145 lb · from Bench Press 185".
    public var line: String {
        var text = "Start \(Fmt.weight(weight, unit))"
        if !fromName.isEmpty {
            text += " · from \(fromName)"
            if fromWeight > 0 { text += " \(Fmt.number(fromWeight))" }
        }
        return text
    }
}
