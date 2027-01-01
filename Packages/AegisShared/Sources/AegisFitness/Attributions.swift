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

    /// Supplement labels looked up by barcode.
    public static let dsld = Credit(
        name: "Dietary Supplement Label Database",
        text: "Supplement labels come from the Dietary Supplement Label Database, National Institutes of Health, "
            + "Office of Dietary Supplements.",
        link: URL(string: "https://dsld.od.nih.gov")!)

    /// The figure of the exercise drawings (exercises.guide; its NOTICE is
    /// in the app too). Aegis itself says it under the drawings.
    public static let muscles = Credit(
        name: "human-muscle-rig",
        text: "The figure of the exercise drawings is rebuilt and redrawn from human-muscle-rig © 2026 Robin Neubauer, licensed under "
            + "CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). Adapted from BodyParts3D, © The Database Center for Life "
            + "Science licensed under CC Attribution 4.0 International (https://dbarchive.biosciencedbc.jp/en/bodyparts3d/).",
        link: URL(string: "https://github.com/robin38n/human-muscle-rig")!)

    public static let all = [usda, openFoodFacts, dsld, muscles]
}
