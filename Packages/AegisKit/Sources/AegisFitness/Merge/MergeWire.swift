import AegisCore
import Foundation

// "Data between modes": what the plugins' merge tools say (the plugin SDK's
// `merge` package), as far as the app reads it. A page's data and an
// export's header are carried as they came.

/// The plugins whose data can be merged, in the order it is done.
public enum MergePlugin: String, CaseIterable, Codable, Sendable, Identifiable {
    case fuel, reps, vitals

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fuel: return "Nutrition"
        case .reps: return "Training"
        case .vitals: return "Health"
        }
    }

    /// What the owner decides as one: the kind of record it is.
    public var planKind: String? {
        switch self {
        case .fuel: return "plan"
        case .reps: return "schedule"
        case .vitals: return nil
        }
    }

    public var planTitle: String {
        switch self {
        case .fuel: return "Coaching plan: phases, targets, check-ins"
        case .reps: return "Training schedule"
        case .vitals: return ""
        }
    }
}

/// Whose copy of the data: the one the app keeps on this iPhone
/// (standalone), or the one beside Conduit.
public enum MergeSide: String, CaseIterable, Codable, Sendable {
    case standalone, conduit

    public var other: MergeSide { self == .standalone ? .conduit : .standalone }
    public var title: String { self == .standalone ? "This iPhone" : "Conduit" }
    /// The name within a sentence.
    public var inText: String { self == .standalone ? "this iPhone" : "Conduit" }
    /// The source's name in "Lunch (from iPhone)".
    public var label: String { self == .standalone ? "iPhone" : "Conduit" }
}

public enum MergeOutcome: String, Codable, Sendable, CaseIterable {
    case add, update, delete, both, keep, same, skip

    public var title: String {
        switch self {
        case .add: return "Will add"
        case .update: return "Will update"
        case .delete: return "Will delete"
        case .both: return "Keeps both versions"
        case .keep: return "Stays as it is there"
        case .same: return "Already the same"
        case .skip: return "Not copied"
        }
    }

    /// The same after the merge.
    public var done: String {
        switch self {
        case .add: return "Added"
        case .update: return "Updated"
        case .delete: return "Deleted"
        case .both: return "Kept in both versions"
        case .keep: return "Left as it was"
        case .same: return "Was the same"
        case .skip: return "Not copied"
        }
    }
}

public struct MergeChoices: Codable, Equatable, Sendable {
    public var plan: String?
    public var settings: [String: String] = [:]
    public var items: [String: String] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        plan = try c.decodeIfPresent(String.self, forKey: .plan)
        settings = try c.decodeIfPresent([String: String].self, forKey: .settings) ?? [:]
        items = try c.decodeIfPresent([String: String].self, forKey: .items) ?? [:]
    }
}

public struct MergeItem: Decodable, Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: String
    public var key: String
    public var title: String
    public var outcome: MergeOutcome
    public var reason: String?
    public var conflict: Bool?
    public var ask: Bool?
    /// The suggested answer: a store's id, or "both".
    public var `default`: String?
    public var can_keep_both: Bool?
    public var alike: Bool?
    public var source: JSONValue?
    public var destination: JSONValue?

    public var isConflict: Bool { conflict ?? false }
    public var isAsked: Bool { ask ?? false }
    public var isAlike: Bool { alike ?? false }
    public var canBoth: Bool { can_keep_both ?? false }
}

/// Rows of one Apple Health category: counts only, the plugin lists none.
public struct MergeRows: Decodable, Equatable, Sendable {
    public var added: Int?
    public var replaced: Int?
    public var kept: Int?
    public var removed: Int?
    public var omitted: Int?

    public var changes: Int { (added ?? 0) + (replaced ?? 0) + (removed ?? 0) }
}

/// A plan, or as a receipt what a merge did.
public struct MergeReport: Decodable, Equatable, Sendable {
    public var merge: String
    public var source: String
    public var destination: String
    public var counts: [String: [String: Int]]?
    public var conflicts: Int?
    public var unanswered: Int?
    public var alike: Int?
    public var changes: Int?
    public var rows: [String: MergeRows]?
    /// Live records of the source that the destination has in another
    /// version, or not at all, after this merge: by kind.
    public var left: [String: Int]?
    public var source_digest: String?
    public var plan_token: String?
    public var state: String?
    public var direction: String?
    public var at: String?
    public var items: [MergeItem]?
    public var next: Int?

    /// Records with this outcome, over all kinds.
    public func count(_ outcome: MergeOutcome) -> Int {
        (counts ?? [:]).values.reduce(0) { $0 + ($1[outcome.rawValue] ?? 0) }
    }

    public var rowChanges: Int { (rows ?? [:]).values.reduce(0) { $0 + $1.changes } }
    /// Nothing in the destination would change.
    public var isEmpty: Bool { (changes ?? 0) == 0 && rowChanges == 0 }
}

/// How the kinds and settings are called on screen.
public enum MergeWords {
    public static func kind(_ kind: String, _ n: Int) -> String {
        let names: [String: (String, String)] = [
            "food": ("food", "foods"), "meal": ("meal", "meals"), "meal_rev": ("earlier version of a meal", "earlier versions of meals"),
            "supplement": ("supplement", "supplements"), "entry": ("log entry", "log entries"), "dose": ("dose", "doses"),
            "water": ("drink of water", "drinks of water"), "day": ("day mark", "day marks"), "weight": ("weight", "weights"),
            "waist": ("waist", "waists"), "intake_ext": ("amount from another app", "amounts from other apps"),
            "plan": ("coaching plan", "coaching plans"), "setting": ("setting", "settings"),
            "exercise": ("exercise", "exercises"), "routine": ("routine", "routines"),
            "routine_rev": ("earlier version of a routine", "earlier versions of routines"), "schedule": ("schedule", "schedules"),
            "session": ("session", "sessions"), "set": ("set", "sets"), "panel": ("lab report", "lab reports"),
        ]
        guard let name = names[kind] else { return kind }
        return n == 1 ? name.0 : name.1
    }

    /// "12 log entries, 3 foods", the most first.
    public static func kinds(_ counts: [String: [String: Int]], _ outcome: MergeOutcome) -> String {
        counts.compactMap { kind, by -> (String, Int)? in
            guard let n = by[outcome.rawValue], n > 0 else { return nil }
            return (kind, n)
        }
        .sorted { ($1.1, $0.0) < ($0.1, $1.0) }
        .map { "\($0.1) \(kind($0.0, $0.1))" }
        .joined(separator: ", ")
    }

    public static func setting(_ item: MergeItem) -> String {
        let names = [
            "units": "Units", "sex": "Sex", "height_cm": "Height", "birth_year": "Birth year",
            "std_drink_g": "Size of a standard drink", "diet": "Diet",
        ]
        if let name = names[item.key] { return name }
        if item.key.hasPrefix("ext_off.") { return "Count what \(item.key.dropFirst(8)) adds in Apple Health" }
        if item.title.hasPrefix("Setting ") {
            let words = item.key.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: ":", with: ": ")
            return words.prefix(1).uppercased() + words.dropFirst()
        }
        return item.title
    }

    public static func category(_ name: String) -> String {
        if name == "labs" { return "Lab results" }
        if name == StandaloneSwitches.otherApps { return "Vitamins and minerals from other apps" }
        return HealthCategory(rawValue: name)?.title ?? name
    }

    /// Why `n` records of a category were not copied, and what to do.
    public static func omitted(_ n: Int, _ name: String, to: MergeSide) -> String {
        let off = "\(n) not copied: \(category(name)) \(name == StandaloneSwitches.otherApps ? "are" : "is") switched off "
        guard to == .standalone else { return off + "on Conduit." }
        let place = "in standalone mode under Settings > Apple Health. What is here already stays."
        if name == StandaloneSwitches.otherApps { return off + "on this iPhone, with \"Write what I eat to Apple Health\". Switch it on \(place)" }
        // Lab results have no switch there.
        guard HealthCategory(rawValue: name) != nil else { return off + "on this iPhone." }
        return off + "on this iPhone. Switch it on \(place)"
    }

    /// Fields that are bookkeeping, not something the owner chose.
    private static let quiet: Set<String> = [
        "id", "seq", "rev", "updated_at", "updated_by", "created_at", "deleted", "meal_rev", "routine_rev", "source_ref", "base_rev", "set_by",
    ]

    /// How two versions differ: the field and each side's value, a few at
    /// most.
    public static func differences(_ source: JSONValue?, _ destination: JSONValue?, limit: Int = 6) -> [(field: String, source: String, destination: String)] {
        let s = source?.objectValue ?? [:], d = destination?.objectValue ?? [:]
        guard !s.isEmpty, !d.isEmpty else { return [] }
        return Set(s.keys).union(d.keys).subtracting(quiet).sorted()
            .filter { (s[$0] ?? .null) != (d[$0] ?? .null) }
            .prefix(limit)
            .map { (field($0), brief(s[$0]), brief(d[$0])) }
    }

    /// What a record holds, in a line: for the plan not used and for
    /// settings.
    public static func contents(_ body: JSONValue?) -> String {
        guard let fields = body?.objectValue else { return "nothing" }
        let shown = fields.filter { !quiet.contains($0.key) }.sorted { $0.key < $1.key }
        if shown.count == 1, let only = shown.first { return brief(only.value) }
        let lines = shown.compactMap { key, value -> String? in
            let name = field(key)
            if case .array(let list) = value { return "\(list.count) \(list.count == 1 && name.hasSuffix("s") ? String(name.dropLast()) : name)" }
            return "\(name) \(brief(value))"
        }
        return lines.isEmpty ? "nothing" : lines.prefix(6).joined(separator: ", ")
    }

    static func field(_ key: String) -> String {
        let names = [
            "ext_on": "counted", "ext_source": "app", "at": "time", "kg": "weight, kg", "cm": "waist, cm", "ml": "amount, ml", "started_at": "started", "ended_at": "ended",
            "energy_kcal": "energy, kcal", "hr_avg": "average heart rate", "hr_min": "lowest heart rate", "hr_max": "highest heart rate",
            "hr_peak": "peak heart rate", "checkins": "check-ins", "done_at": "done", "rest_before_s": "rest before, s", "rpe": "effort (RPE)",
        ]
        return names[key] ?? key.replacingOccurrences(of: "_", with: " ")
    }

    /// "Nov 24, 2026 at 15:47" for a stamp, on the clock it was written
    /// with; nil for any other text.
    static func moment(_ text: String) -> String? {
        guard text.count >= 20, text.dropFirst(10).first == "T", let date = ISO8601DateFormatter().date(from: text) else { return nil }
        var seconds = 0
        if let sign = text.last == "Z" ? nil : text.suffix(6).first, sign == "+" || sign == "-" {
            let clock = text.suffix(5).split(separator: ":").compactMap { Int($0) }
            if clock.count == 2 { seconds = (clock[0] * 60 + clock[1]) * 60 * (sign == "-" ? -1 : 1) }
        }
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        style.timeZone = TimeZone(secondsFromGMT: seconds) ?? .current
        return date.formatted(style)
    }

    static func brief(_ value: JSONValue?) -> String {
        switch value {
        case nil, .null: return "none"
        case .bool(let on): return on ? "yes" : "no"
        case .number(let n): return n.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
        case .string(let s): return s.isEmpty ? "none" : (moment(s) ?? String(s.prefix(60)))
        case .array(let list):
            let names = list.compactMap { $0.objectValue?["name"]?.stringValue }
            let count = "\(list.count) \(list.count == 1 ? "item" : "items")"
            return names.isEmpty ? count : String("\(count): \(names.joined(separator: ", "))".prefix(80))
        case .object(let fields):
            return String(fields.sorted { $0.key < $1.key }.map { "\($0.key.replacingOccurrences(of: "_", with: " ")) \(brief($0.value))" }
                .joined(separator: ", ").prefix(80))
        }
    }
}
