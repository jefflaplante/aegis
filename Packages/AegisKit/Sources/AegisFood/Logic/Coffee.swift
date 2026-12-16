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
