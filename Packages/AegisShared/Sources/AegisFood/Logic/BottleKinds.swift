import Foundation

// A bottle nothing knows: a drink built from its kind and its strength,
// kept as one of the owner's foods under its barcode so the next scan
// finds it. The kind gives the usual pour and the carbohydrate a drink of
// that kind carries; only the strength on the bottle has to be typed.

/// A kind of drink a food can be built as: fuel's `DrinkKind`.
public struct BottleKind: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// spirit, wine, beer or liqueur.
    public var group: String
    /// Carbohydrate in 100 g of the drink.
    public var carbsPer100g: Double
    /// The figure holds for every drink of the kind (a distilled spirit
    /// carries none at any strength). Otherwise it is the kind's typical
    /// figure and a bottle can differ.
    public var exact: Bool
    /// What the form starts from: the usual strength, % by volume.
    public var abv: Double
    /// One usual pour.
    public var ml: Double
    /// The USDA FoodData Central food the carbohydrate figure is from.
    public var fdcID: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, group, exact, abv, ml
        case carbsPer100g = "carbs_per_100g"
        case fdcID = "fdc_id"
    }

    public init(id: String, name: String, group: String, carbsPer100g: Double, exact: Bool = false, abv: Double, ml: Double, fdcID: Int? = nil) {
        self.id = id
        self.name = name
        self.group = group
        self.carbsPer100g = carbsPer100g
        self.exact = exact
        self.abv = abv
        self.ml = ml
        self.fdcID = fdcID
    }

    /// The groups, in the order the picker shows them.
    public static let groups = ["spirit", "wine", "beer", "liqueur"]

    public static func groupLabel(_ group: String) -> String { group.prefix(1).uppercased() + group.dropFirst() }

    private static func spirit(_ id: String, _ name: String) -> BottleKind {
        BottleKind(id: id, name: name, group: "spirit", carbsPer100g: 0, exact: true, abv: 40, ml: 44, fdcID: 174_815)
    }

    /// The kinds on offer with no gateway to ask. fuel's table is the
    /// source (`internal/store/drinkkinds.go`, read through its `query`
    /// op `drink_kinds`): this is a copy of it, figure for figure, and the
    /// list fuel answers with replaces it whenever the phone has one. Each
    /// carbohydrate figure is USDA FoodData Central, SR Legacy, per 100 g,
    /// from the food `fdcID` names.
    public static let bundled: [BottleKind] = [
        spirit("bourbon", "Bourbon"),
        spirit("whiskey", "Whiskey"),
        spirit("scotch", "Scotch"),
        spirit("rye", "Rye"),
        spirit("vodka", "Vodka"),
        spirit("gin", "Gin"),
        spirit("rum", "Rum"),
        spirit("tequila", "Tequila"),
        spirit("mezcal", "Mezcal"),
        spirit("brandy", "Brandy"),
        BottleKind(id: "wine_red", name: "Red wine", group: "wine", carbsPer100g: 2.61, abv: 13.5, ml: 150, fdcID: 173_190),
        BottleKind(id: "wine_white", name: "White wine", group: "wine", carbsPer100g: 2.6, abv: 12.5, ml: 150, fdcID: 174_837),
        BottleKind(id: "wine_rose", name: "Rosé", group: "wine", carbsPer100g: 3.8, abv: 12, ml: 150, fdcID: 171_908),
        BottleKind(id: "wine_dessert", name: "Dessert wine", group: "wine", carbsPer100g: 13.7, abv: 18, ml: 90, fdcID: 173_176),
        BottleKind(id: "sake", name: "Sake", group: "wine", carbsPer100g: 5, abv: 15, ml: 150, fdcID: 167_723),
        BottleKind(id: "beer", name: "Beer", group: "beer", carbsPer100g: 3.55, abv: 5, ml: 355, fdcID: 168_746),
        BottleKind(id: "beer_light", name: "Light beer", group: "beer", carbsPer100g: 1.64, abv: 4.2, ml: 355, fdcID: 168_749),
        BottleKind(id: "malt", name: "Hard lemonade or malt drink", group: "beer", carbsPer100g: 10.1, abv: 5, ml: 355, fdcID: 174_141),
        BottleKind(id: "liqueur", name: "Liqueur", group: "liqueur", carbsPer100g: 32.2, abv: 31.5, ml: 44, fdcID: 173_665),
        BottleKind(id: "liqueur_cream", name: "Cream liqueur", group: "liqueur", carbsPer100g: 20.9, abv: 17, ml: 44, fdcID: 175_098),
    ]

    /// Where the store keeps fuel's last list.
    public static let cacheKey = "drink_kinds"

    /// What fuel's `drink_kinds` answers with.
    public struct List: Codable, Equatable, Sendable {
        public var kinds: [BottleKind]
    }

    /// The list kept from fuel's last answer, or the bundled one when
    /// there is none or it does not read.
    public static func cached(_ text: String?) -> [BottleKind] {
        guard let data = text?.data(using: .utf8), let list = try? JSONDecoder().decode(List.self, from: data), !list.kinds.isEmpty else {
            return bundled
        }
        return list.kinds
    }
}

public enum Proof {
    /// US proof is twice the strength by volume.
    public static func of(abv: Double) -> Double { abv * 2 }
    public static func abv(proof: Double) -> Double { proof / 2 }
}

public enum FluidOunce {
    /// A US fluid ounce in millilitres.
    public static let ml = 29.5735
    public static func of(ml: Double) -> Double { ml / Self.ml }
    public static func ml(oz: Double) -> Double { oz * Self.ml }
}

/// What the drink form holds, and the food it saves.
public struct BottleDraft: Equatable, Sendable {
    public var name = ""
    public var brand = ""
    /// Nil only for a drink food made before kinds, until one is picked.
    public var kind: BottleKind?
    /// % alcohol by volume. A pour given by weight keeps its weight when
    /// the strength changes; its volume follows.
    public var abv: Double {
        didSet { if let weighed { ml = FoodMath.round2(Alcohol.ml(grams: weighed, abv: abv)) } }
    }
    /// One pour: one serving of the food.
    public var ml: Double
    /// The pour as weighed on a scale, in grams. Nil: it was given by
    /// volume. Set with `pour(grams:)`, cleared with `pour(ml:)`.
    public private(set) var weighed: Double?
    /// Carbohydrate in one pour as typed (a label's figure). Nil: the
    /// kind's figure is used, and follows the pour and the strength.
    public var typedCarbs: Double?

    public init(kind: BottleKind) {
        self.kind = kind
        abv = kind.abv
        ml = kind.ml
    }

    /// The form for a drink food the owner already has. `kinds` is where
    /// its kind is looked up.
    public init?(food: Food, kinds: [BottleKind]) {
        guard let drink = food.drink else { return nil }
        name = food.name
        brand = food.brand ?? ""
        kind = drink.kind.flatMap { id in kinds.first { $0.id == id } ?? BottleKind.bundled.first { $0.id == id } }
        abv = drink.abv
        ml = drink.ml
        // A pour saved by weight has its serving named in grams.
        if let first = food.serving.first, first.label == Self.weighedLabel(first.grams) { weighed = first.grams }
        // The kind's own figure is not a typed one: an estimate, a
        // spirit's exact 0, or a food that had no figure at all.
        let fromKind = (drink.carbsEstimated ?? false) || food.partial == true
            || (kind?.exact == true && (food.per100g["carbs"] ?? 0) == 0)
        if !fromKind {
            // To a tenth: the food holds it per 100 g to a hundredth, and a
            // label's 13 g would come back as 12.98.
            let inPour = (food.per100g["carbs"] ?? 0) * Alcohol.grams(ml: drink.ml, abv: drink.abv) / 100
            typedCarbs = (inPour * 10).rounded() / 10
        }
    }

    /// Another kind: its strength, its pour and its carbohydrate. The name
    /// and brand typed are kept.
    public mutating func choose(_ kind: BottleKind) {
        guard kind.id != self.kind?.id else { return }
        self.kind = kind
        abv = kind.abv
        ml = kind.ml
        weighed = nil
        typedCarbs = nil
    }

    /// The pour by volume.
    public mutating func pour(ml: Double) {
        weighed = nil
        self.ml = ml
    }

    /// The pour by weight, as a scale reads it. The volume is worked out
    /// from the strength with fuel's density table (`Alcohol.density`).
    public mutating func pour(grams: Double) {
        weighed = grams
        ml = FoodMath.round2(Alcohol.ml(grams: grams, abv: abv))
    }

    static func weighedLabel(_ grams: Double) -> String { "\(FoodFormat.num(grams)) g" }

    /// The weight of one pour.
    public var grams: Double { weighed ?? Alcohol.grams(ml: ml, abv: abv) }

    /// Carbohydrate in 100 g: the typed figure spread over the pour, else
    /// the kind's.
    public var carbsPer100g: Double {
        if let typedCarbs { return grams > 0 ? 100 * typedCarbs / grams : 0 }
        return kind?.carbsPer100g ?? 0
    }

    /// Carbohydrate in one pour.
    public var carbsG: Double { typedCarbs ?? FoodMath.round2((kind?.carbsPer100g ?? 0) * grams / 100) }

    /// The carbohydrate is the kind's typical figure, not this bottle's.
    public var carbsEstimated: Bool { typedCarbs == nil && kind != nil && kind?.exact == false }

    /// One pour, or nil when the strength or the amount is not one fuel
    /// takes.
    public var pour: Pour? { Pour(abv: abv, ml: ml, carbs: carbsG) }

    public var canSave: Bool { pour != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The food saved: a drink food of the owner's own with the barcode,
    /// one pour as its serving and its figures per 100 g. `editing` is the
    /// food being changed: its id, its other servings and any figure this
    /// form does not work out are kept.
    public func food(editing: Food? = nil, barcode: String? = nil) -> Food? {
        guard canSave, pour != nil else { return nil }
        var food = editing ?? Food(name: "", per100g: [:])
        food.name = name.trimmingCharacters(in: .whitespaces)
        let brandText = brand.trimmingCharacters(in: .whitespaces)
        food.brand = brandText.isEmpty ? nil : brandText
        food.barcode = barcode ?? editing?.barcode
        food.drink = DrinkServing(ml: ml, abv: abv, kind: kind?.id, carbsEstimated: carbsEstimated ? true : nil)
        // A weighed pour is offered again by its weight.
        let serving = weighed.map { Serving(label: Self.weighedLabel($0), grams: $0) }
            ?? Serving(label: "\(FoodFormat.num(ml)) ml", grams: FoodMath.round2(grams))
        food.serving = [serving] + food.serving.dropFirst()
        for (key, value) in Alcohol.per100g(abv: abv, carbsPer100g: carbsPer100g).nutrients { food.per100g[key] = value }
        // No figure typed and no kind to take one from: counted as 0.
        food.partial = typedCarbs == nil && kind == nil ? true : nil
        food.confirmed = true
        return food
    }
}
