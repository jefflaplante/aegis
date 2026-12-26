import AegisCore
import Foundation

// A supplement as fuel keeps it: what the label says one serving holds, how
// much of a serving is taken at a time, and the revisions of both. Amounts
// that change make a new revision, and a dose counts by the revision in
// force on its day, so a new bottle does not rewrite last month.

/// Where a supplement's figures came from, in fuel's words.
public enum SupplementSource {
    public static let labelPhoto = "label_photo"
    public static let typed = "typed"

    public static func label(_ source: String?) -> String? {
        switch source {
        case "dsld": return "NIH label database"
        case "off": return "Open Food Facts"
        case "label_photo": return "a photo of the label"
        case "jules": return HostApp.agent
        case "typed": return "typed in"
        default: return nil
        }
    }
}

/// A line of the label that is not one of fuel's nutrients. It is kept and
/// shown, and counted in nothing.
public struct OtherIngredient: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var amount: Double?
    public var unit: String?

    public init(name: String, amount: Double? = nil, unit: String? = nil) {
        self.name = name
        self.amount = amount
        self.unit = unit
    }
}

/// One revision of a supplement: from `effectiveFrom` ("" is from the
/// start) a dose holds `perDose`.
public struct SupplementRev: Codable, Equatable, Sendable {
    public var rev: Int
    public var effectiveFrom: String
    public var doseLabel: String
    public var perDose: Nutrients
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case rev
        case effectiveFrom = "effective_from"
        case doseLabel = "dose_label"
        case perDose = "per_dose"
        case updatedAt = "updated_at"
    }

    public init(rev: Int, effectiveFrom: String, doseLabel: String, perDose: Nutrients, updatedAt: String) {
        self.rev = rev
        self.effectiveFrom = effectiveFrom
        self.doseLabel = doseLabel
        self.perDose = perDose
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rev = try c.decodeIfPresent(Int.self, forKey: .rev) ?? 1
        effectiveFrom = try c.decodeIfPresent(String.self, forKey: .effectiveFrom) ?? ""
        doseLabel = try c.decodeIfPresent(String.self, forKey: .doseLabel) ?? ""
        perDose = try c.decodeIfPresent(Nutrients.self, forKey: .perDose) ?? [:]
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
    }
}

/// A change the assistant would make to a supplement the owner has
/// confirmed. It counts for nothing until the owner confirms it.
public struct SupplementProposal: Codable, Equatable, Sendable {
    public var by: String
    public var at: String
    /// The day it would count from; nil is the day it is confirmed.
    public var appliesFrom: String?
    /// The supplement as it would be: none when the change no longer fits.
    /// (A list of one, since a struct cannot hold itself.)
    var nows: [Supplement]

    public var now: Supplement? { nows.first }

    private struct Edit: Codable {
        var applies_from: String?
    }

    enum CodingKeys: String, CodingKey { case by, at, edit, now }

    public init(by: String, at: String, appliesFrom: String? = nil, now: Supplement?) {
        self.by = by
        self.at = at
        self.appliesFrom = appliesFrom
        nows = now.map { [$0] } ?? []
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        by = try c.decodeIfPresent(String.self, forKey: .by) ?? ""
        at = try c.decodeIfPresent(String.self, forKey: .at) ?? ""
        appliesFrom = (try c.decodeIfPresent(Edit.self, forKey: .edit))?.applies_from
        nows = try c.decodeIfPresent(Supplement.self, forKey: .now).map { [$0] } ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(by, forKey: .by)
        try c.encode(at, forKey: .at)
        try c.encode(Edit(applies_from: appliesFrom), forKey: .edit)
        try c.encodeIfPresent(now, forKey: .now)
    }
}

public struct Supplement: Codable, Equatable, Identifiable, Sendable {
    /// The `appliesFrom` that means "from the first dose on".
    public static let start = "start"

    public var id: String
    public var name: String
    public var brand: String?
    public var doseLabel: String
    /// What the label calls a serving ("2 capsules"), how many units that
    /// is, and how many are taken at a time.
    public var servingLabel: String?
    public var servingUnits: Double
    public var doseUnits: Double
    /// What the label says one serving holds.
    public var perServing: Nutrients
    /// What a dose holds: `perServing` times `doseUnits / servingUnits`.
    public var perDose: Nutrients
    /// The form of a nutrient as the label names it, by key.
    public var forms: [String: String]?
    public var other: [OtherIngredient]?
    /// dsld, off, label_photo, jules or typed.
    public var source: String?
    public var sourceRef: String?
    public var sourceDate: String?
    public var note: String?
    public var schedule: Schedule
    public var barcode: String?
    public var confirmed: Bool
    public var archived: Bool?
    public var updatedAt: String

    /// The first day a change counts from: a date, `start`, or nil for
    /// today. It goes with the change and is not kept.
    public var appliesFrom: String?

    /// fuel's own: which revision this is, the earlier ones (newest first)
    /// and a change the assistant proposed. Not sent back.
    public var rev: Int?
    public var effectiveFrom: String?
    public var revs: [SupplementRev]?
    public var proposed: SupplementProposal?

    /// The keys fuel works out itself.
    static let readOnlyKeys = ["rev", "effective_from", "revs", "proposed"]

    enum CodingKeys: String, CodingKey {
        case id, name, brand, forms, other, source, note, schedule, barcode, confirmed, archived, rev, revs, proposed
        case doseLabel = "dose_label"
        case servingLabel = "serving_label"
        case servingUnits = "serving_units"
        case doseUnits = "dose_units"
        case perServing = "per_serving"
        case perDose = "per_dose"
        case sourceRef = "source_ref"
        case sourceDate = "source_date"
        case updatedAt = "updated_at"
        case appliesFrom = "applies_from"
        case effectiveFrom = "effective_from"
    }

    /// `perServing` nil: only the dose is known, and is the serving.
    public init(
        id: String = FoodID.new(), name: String, brand: String? = nil, doseLabel: String = "", perDose: Nutrients = [:],
        schedule: Schedule, barcode: String? = nil, confirmed: Bool = true, archived: Bool? = nil, updatedAt: String = "",
        servingLabel: String? = nil, servingUnits: Double = 1, doseUnits: Double = 1, perServing: Nutrients? = nil,
        forms: [String: String]? = nil, other: [OtherIngredient]? = nil, source: String? = nil, note: String? = nil
    ) {
        self.id = id
        self.name = name
        self.brand = brand
        self.doseLabel = doseLabel
        self.servingLabel = servingLabel
        self.servingUnits = servingUnits
        self.doseUnits = doseUnits
        self.perServing = perServing ?? perDose.finely(servingUnits / doseUnits)
        self.perDose = perServing?.finely(doseUnits / servingUnits) ?? perDose
        self.forms = forms
        self.other = other
        self.source = source
        self.note = note
        self.schedule = schedule
        self.barcode = barcode
        self.confirmed = confirmed
        self.archived = archived
        self.updatedAt = updatedAt
    }

    /// Reads a record from before servings and revisions too.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func units(_ key: CodingKeys) throws -> Double {
            let v = try c.decodeIfPresent(Double.self, forKey: key) ?? 1
            return v > 0 ? v : 1
        }
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        brand = try c.decodeIfPresent(String.self, forKey: .brand)
        doseLabel = try c.decodeIfPresent(String.self, forKey: .doseLabel) ?? ""
        servingLabel = try c.decodeIfPresent(String.self, forKey: .servingLabel)
        servingUnits = try units(.servingUnits)
        doseUnits = try units(.doseUnits)
        perDose = try c.decodeIfPresent(Nutrients.self, forKey: .perDose) ?? [:]
        perServing = try c.decodeIfPresent(Nutrients.self, forKey: .perServing) ?? perDose.finely(servingUnits / doseUnits)
        forms = try c.decodeIfPresent([String: String].self, forKey: .forms)
        other = try c.decodeIfPresent([OtherIngredient].self, forKey: .other)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        sourceRef = try c.decodeIfPresent(String.self, forKey: .sourceRef)
        sourceDate = try c.decodeIfPresent(String.self, forKey: .sourceDate)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        schedule = try c.decode(Schedule.self, forKey: .schedule)
        barcode = try c.decodeIfPresent(String.self, forKey: .barcode)
        confirmed = try c.decodeIfPresent(Bool.self, forKey: .confirmed) ?? false
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
        appliesFrom = try c.decodeIfPresent(String.self, forKey: .appliesFrom)
        rev = try c.decodeIfPresent(Int.self, forKey: .rev)
        effectiveFrom = try c.decodeIfPresent(String.self, forKey: .effectiveFrom)
        revs = try c.decodeIfPresent([SupplementRev].self, forKey: .revs)
        proposed = try c.decodeIfPresent(SupplementProposal.self, forKey: .proposed)
    }

    public var isArchived: Bool { archived ?? false }

    /// Works what a dose holds out from the label.
    public mutating func settle() {
        perServing = perServing.finely()
        perDose = perServing.finely(doseUnits / servingUnits)
        if forms?.isEmpty ?? false { forms = nil }
        if other?.isEmpty ?? false { other = nil }
    }

    /// Whether the other record's amounts, or what they are amounts of,
    /// are these: what makes a new revision in fuel when it is not so.
    public func sameAmounts(as other: Supplement) -> Bool {
        servingUnits == other.servingUnits && doseUnits == other.doseUnits && perServing.finely() == other.perServing.finely()
            && (forms ?? [:]) == (other.forms ?? [:]) && (self.other ?? []) == (other.other ?? [])
    }

    /// What a dose taken on `day` holds: the newest revision in force on
    /// it. A day before every revision has the oldest.
    public func perDose(on day: String) -> Nutrients {
        guard let revs, let oldest = revs.last else { return perDose }
        return (revs.first { $0.effectiveFrom <= day } ?? oldest).perDose
    }

    /// The record after an edit made on this phone, revised as fuel will
    /// revise it, so that what earlier doses held stays put until fuel's
    /// own copy comes back.
    func revised(from had: Supplement?, today: String) -> Supplement {
        var s = self
        s.settle()
        guard let had else {
            s.appliesFrom = nil
            s.revs = nil
            return s
        }
        s.rev = had.rev
        s.effectiveFrom = had.effectiveFrom
        s.proposed = had.proposed
        var revs = had.revs ?? []
        if revs.isEmpty {
            revs = [SupplementRev(
                rev: had.rev ?? 1, effectiveFrom: had.effectiveFrom ?? "", doseLabel: had.doseLabel, perDose: had.perDose,
                updatedAt: had.updatedAt)]
        }
        let from = s.appliesFrom == Self.start ? "" : s.appliesFrom ?? today
        if !s.sameAmounts(as: had) {
            s.rev = (had.rev ?? 1) + 1
            s.effectiveFrom = from
            revs.insert(
                SupplementRev(rev: s.rev ?? 1, effectiveFrom: from, doseLabel: s.doseLabel, perDose: s.perDose, updatedAt: s.updatedAt), at: 0)
        } else if s.appliesFrom != nil {
            s.effectiveFrom = from
            revs[0].effectiveFrom = from
        }
        s.revs = revs
        return s
    }
}
