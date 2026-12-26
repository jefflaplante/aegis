import Foundation

/// What fuel made of a row of a label: a figure under one of its keys, or
/// why there is none.
public struct LabelRead: Codable, Equatable, Sendable {
    public var text: String
    public var key: String?
    public var amount: Double?
    public var unit: String?
    /// How the figure was converted.
    public var note: String?
    /// What the owner has to look at.
    public var review: String?

    public init(text: String, key: String? = nil, amount: Double? = nil, unit: String? = nil, note: String? = nil, review: String? = nil) {
        self.text = text
        self.key = key
        self.amount = amount
        self.unit = unit
        self.note = note
        self.review = review
    }
}

/// A supplement's label as fuel reads it, for one serving: from a barcode
/// or from the rows of a photo.
public struct SupplementLabel: Equatable, Sendable, Decodable {
    public var name: String?
    public var brand: String?
    public var barcode: String?
    public var source: String?
    public var sourceRef: String?
    public var sourceDate: String?
    public var servingLabel: String?
    public var servingUnits: Double?
    public var offMarket: Bool?
    public var perServing: Nutrients
    public var forms: [String: String]?
    public var other: [OtherIngredient]?
    public var rows: [LabelRead]?
    /// Text on the photo that was no row of the panel.
    public var unread: [String] = []

    enum CodingKeys: String, CodingKey {
        case name, brand, barcode, source, forms, other, rows
        case sourceRef = "source_ref"
        case sourceDate = "source_date"
        case servingLabel = "serving_label"
        case servingUnits = "serving_units"
        case offMarket = "off_market"
        case perServing = "per_serving"
    }

    public init(
        name: String? = nil, source: String? = nil, servingLabel: String? = nil, servingUnits: Double? = nil, perServing: Nutrients,
        forms: [String: String]? = nil, rows: [LabelRead]? = nil
    ) {
        self.name = name
        self.source = source
        self.servingLabel = servingLabel
        self.servingUnits = servingUnits
        self.perServing = perServing
        self.forms = forms
        self.rows = rows
    }

    /// The label of a photo: the figures as fuel made them of the panel's
    /// rows, with what the reading of the photo left in doubt.
    mutating func take(_ panel: Panel, on day: String) {
        source = SupplementSource.labelPhoto
        sourceDate = day
        servingLabel = panel.servingLabel
        servingUnits = panel.servingUnits
        unread = panel.unread
        guard var rows, rows.count == panel.lines.count else { return }
        for (i, line) in panel.lines.enumerated() {
            guard let doubt = line.doubt else { continue }
            rows[i].review = [doubt, rows[i].review].compactMap { $0 }.joined(separator: " ")
        }
        self.rows = rows
    }
}

public struct SupplementLookup: Decodable, Equatable, Sendable {
    public var found: Bool
    public var barcode: String
    /// The owner's supplement with this barcode, to change and not to add
    /// a second time.
    public var existing: String?
    public var label: SupplementLabel?
}

extension FoodSync {
    private struct LabelAnswer: Decodable { var label: SupplementLabel }
    private struct LabelQuestion: Encodable {
        var op = "supplement_label"
        var rows: [LabelRow]
    }

    /// A supplement's label by its barcode. Throws when it could not be
    /// asked, which is not the same as not found.
    public func supplement(barcode: String) async throws -> SupplementLookup {
        let body = try JSONSerialization.data(withJSONObject: ["op": "supplement_lookup", "code": barcode])
        return try JSONDecoder().decode(SupplementLookup.self, from: try await gateway.query(body))
    }

    /// The rows read off a photo, turned into figures. Nothing is saved.
    public func label(rows: [LabelRow]) async throws -> SupplementLabel {
        let body = try JSONEncoder().encode(LabelQuestion(rows: Array(rows.prefix(200))))
        return try JSONDecoder().decode(LabelAnswer.self, from: try await gateway.query(body)).label
    }
}
