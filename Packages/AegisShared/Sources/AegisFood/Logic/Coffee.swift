import Foundation

/// The owner's coffee orders, one tap each in the log sheet. The first is
/// the standard order. Each is an ordinary food with a fixed id, saved to
/// the library the first time it is logged, so it can be edited there
/// like any other and its caffeine reaches the widgets through the log.
///
/// The figures are estimates from reference values: espresso at 212 mg
/// of caffeine per 100 g (two shots, 60 g), brewed coffee at 40 mg per
/// 100 g, and reduced-fat (2%) milk at 50 kcal per 100 g. A cafe's own
/// drink will differ.
public enum Coffee {
    public struct Order: Identifiable, Equatable, Sendable {
        public let food: Food
        /// One of them, in grams.
        public let grams: Double
        public var id: String { food.id }
        public var name: String { food.name }
        public var nutrients: Nutrients { food.nutrients(grams: grams) }
        public var caffeine: Double { nutrients[Caffeine.key] ?? 0 }
    }

    private static func id(_ n: Int) -> String { String(format: "c0ffee00-0000-4000-8000-%012d", n) }

    /// Two shots (60 g) under about 270 g of steamed 2% milk.
    public static let latte = Order(
        food: Food(
            id: id(1), name: "Latte, 12 oz, double shot, 2% milk", serving: [Serving(label: "12 oz", grams: 330)],
            per100g: ["kcal": 42.5, "protein": 2.72, "carbs": 4.23, "fat": 1.67, "calcium": 98, "caffeine": 38.5]),
        grams: 330)

    public static let espresso = Order(
        food: Food(
            id: id(2), name: "Espresso, double", serving: [Serving(label: "Double", grams: 60)],
            per100g: ["kcal": 9, "protein": 0.1, "carbs": 1.7, "fat": 0.2, "caffeine": 212]),
        grams: 60)

    public static let pourOver = Order(
        food: Food(
            id: id(3), name: "Pour over, 12 oz", serving: [Serving(label: "12 oz", grams: 355)],
            per100g: ["kcal": 1, "protein": 0.1, "carbs": 0, "fat": 0, "caffeine": 40]),
        grams: 355)

    /// The standard order first.
    public static let orders = [latte, espresso, pourOver]
    public static var standard: Order { orders[0] }
}

/// One tap on the caffeine widget's coffee button: the standard order,
/// asked for at a moment. The widget cannot reach the food log (it is in
/// the app's own container), so it leaves the tap in the shared container
/// and counts it in what it draws; the app logs it the next time it runs,
/// at the time of the tap, and the tap is then gone from here.
public struct CoffeeTap: Codable, Equatable, Identifiable, Sendable {
    /// The id of the entry it becomes, so logging it twice is logging it
    /// once.
    public var id: String
    /// The order's food id.
    public var order: String
    public var at: Date
    public var mg: Double
    public var figures: MacroFigures
    /// Whose log it goes to (`FoodGlance.person`).
    public var person: String?

    public init(_ order: Coffee.Order, at: Date, id: String = FoodID.new(), person: String? = nil) {
        self.person = person
        self.id = id
        self.order = order.id
        self.at = at
        self.mg = order.caffeine
        self.figures = MacroFigures(order.nutrients)
    }
}

/// The taps the app has not logged yet.
public struct CoffeeTaps: Codable, Equatable, Sendable {
    public static let file = "coffee-taps.json"
    /// How long after a tap the widget offers to take it back.
    public static let undoSeconds: TimeInterval = 120

    public var taps: [CoffeeTap]

    public init(taps: [CoffeeTap] = []) { self.taps = taps }

    public mutating func add(_ order: Coffee.Order, at: Date, id: String = FoodID.new(), person: String? = nil) {
        taps.append(CoffeeTap(order, at: at, id: id, person: person))
    }

    /// One person's taps, and everyone else's.
    public func of(_ person: String?) -> CoffeeTaps { CoffeeTaps(taps: taps.filter { $0.person == person }) }
    public func except(_ person: String?) -> CoffeeTaps { CoffeeTaps(taps: taps.filter { $0.person != person }) }

    /// The person's latest tap, while it can still be taken back.
    public func undoable(at moment: Date, person: String? = nil) -> CoffeeTap? {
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

extension FoodGlance {
    /// The glance with taps the app has not logged yet counted in: their
    /// caffeine as doses and their figures on their days.
    public func adding(_ taps: [CoffeeTap], zone: TimeZone = .current) -> FoodGlance {
        var glance = self
        for tap in taps {
            let day = day(at: tap.at, zone: zone)
            if tap.mg > 0 { glance.doses.append(CaffeineDose(at: tap.at, day: day, mg: tap.mg)) }
            glance.logged[day] = (glance.logged[day] ?? .zero) + tap.figures
        }
        return glance
    }
}
