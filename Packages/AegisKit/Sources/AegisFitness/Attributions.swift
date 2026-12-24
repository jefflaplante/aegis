import Foundation

/// What the data the app ships and looks up asks to be credited with,
/// for About. The wording is fuel's own (`fuel db update --help`).
public enum Attributions {
    public struct Credit: Identifiable, Equatable, Sendable {
        public var id: String { name }
        public let name: String
        public let text: String
        public let link: URL
    }

    /// The reference foods bundled with the app (foods.db).
    public static let usda = Credit(
        name: "USDA FoodData Central",
        text: "FoodData Central data is in the public domain (CC0). Source: U.S. Department of Agriculture, "
            + "Agricultural Research Service. FoodData Central. fdc.nal.usda.gov.",
        link: URL(string: "https://fdc.nal.usda.gov")!)

    /// Barcode lookups.
    public static let openFoodFacts = Credit(
        name: "Open Food Facts",
        text: "Contains data from Open Food Facts, available under the Open Database License (ODbL).",
        link: URL(string: "https://world.openfoodfacts.org")!)

    public static let all = [usda, openFoodFacts]
}
