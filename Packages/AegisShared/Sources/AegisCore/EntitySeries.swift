import Foundation

/// One reading of one entity: its `state` (attribute nil) or one of its
/// attributes.
public struct EntitySeriesKey: Hashable, Sendable, Comparable {
    public var entity: String
    public var attribute: String?

    public init(entity: String, attribute: String? = nil) {
        self.entity = entity
        self.attribute = attribute
    }

    public static func < (lhs: EntitySeriesKey, rhs: EntitySeriesKey) -> Bool {
        if lhs.entity != rhs.entity { return lhs.entity < rhs.entity }
        return (lhs.attribute ?? "") < (rhs.attribute ?? "")
    }
}

/// The values `spark` nodes bound to an entity draw (contract v1.3,
/// section 6, with the v1.4 clarification). Lines are kept only for the
/// readings a spark on a scene this app holds is bound to (`tracked`, set by
/// `track` when the scenes change), so it cannot grow past `maxKeys` lines
/// of `maxPoints` values.
///
/// - `history` in a snapshot entry is always the history of the entity's
///   state: it replaces the (entity, state) line. A line bound to an
///   attribute never takes it; it starts from the current reading and
///   grows from later reports.
/// - The latest snapshot's `history` is also kept per entity (only for
///   entities in that snapshot, at most `maxPoints` each), so a scene that
///   binds a spark after the snapshot arrived still starts from it.
/// - Every later report appends the reading when it is a number that
///   differs from the line's last value. A spark is a series of changes, not
///   of time: a re-sent identical state, or a report that changed only
///   another attribute or the timestamp, adds nothing. A snapshot whose
///   current reading differs from the end of its own `history` appends it,
///   so the line ends at what the device reports now.
/// - A line is never empty: it starts with the first number it gets.
/// - An entity a snapshot no longer carries loses its lines; a reading no
///   spark is bound to any more loses its line when `track` is next called.
/// - An unavailable entity keeps its lines unchanged and starts none.
///
/// Lines are written only when they change, so an unchanged store keeps
/// its storage and comparing it with its copy stays cheap.
public struct EntitySeries: Equatable, Sendable {
    public static let maxPoints = 120
    /// Readings followed at most; beyond this the rest are not tracked.
    public static let maxKeys = 64

    private(set) var lines: [EntitySeriesKey: [Double]] = [:]
    /// The readings sparks on the scenes are bound to (at most `maxKeys`).
    public private(set) var tracked: Set<EntitySeriesKey> = []
    /// The latest snapshot's `history` by entity id.
    private(set) var snapshotHistory: [String: [Double]] = [:]

    public init() {}

    public var isEmpty: Bool { lines.isEmpty }

    /// The line for `key`, oldest first; empty when none is kept.
    public func values(for key: EntitySeriesKey) -> [Double] { lines[key] ?? [] }

    public func has(_ key: EntitySeriesKey) -> Bool { lines[key] != nil }

    /// The scenes changed: follow `keys` from now on. Lines no longer
    /// wanted are dropped; a newly followed state line starts from the
    /// latest snapshot's history of its entity, then the current reading in
    /// `states`. Returns whether anything changed.
    @discardableResult
    public mutating func track(_ keys: Set<EntitySeriesKey>, states: [String: EntityState]) -> Bool {
        let followed = keys.count > Self.maxKeys ? Set(keys.sorted().prefix(Self.maxKeys)) : keys
        guard followed != tracked else { return false }
        tracked = followed
        for key in lines.keys where !followed.contains(key) { lines[key] = nil }
        for key in followed where lines[key] == nil {
            var values = key.attribute == nil ? (snapshotHistory[key.entity] ?? []) : []
            if let state = states[key.entity], state.available { Self.append(state, key: key, to: &values) }
            if !values.isEmpty { lines[key] = values }
        }
        return true
    }

    /// Applies an `entity_state` frame to the tracked lines. Returns
    /// whether anything changed.
    @discardableResult
    public mutating func apply(_ frame: EntityStateIn) -> Bool {
        var changed = false
        if frame.snapshot {
            var kept: [String: [Double]] = [:]
            for entity in frame.entities {
                if let history = entity.history { kept[entity.id] = Array(history.suffix(Self.maxPoints)) }
            }
            if kept != snapshotHistory {
                snapshotHistory = kept
                changed = true
            }
        }
        guard !tracked.isEmpty else { return changed }
        if frame.snapshot {
            let present = Set(frame.entities.map(\.id))
            for key in lines.keys where !present.contains(key.entity) {
                lines[key] = nil
                changed = true
            }
        }
        let byEntity = Dictionary(grouping: tracked, by: \.entity)
        for entity in frame.entities where entity.available {
            for key in byEntity[entity.id] ?? [] {
                var values = lines[key] ?? []
                if frame.snapshot, key.attribute == nil, let history = entity.history { values = history }
                Self.append(entity, key: key, to: &values)
                if !values.isEmpty, lines[key] != values {
                    lines[key] = values
                    changed = true
                }
            }
        }
        return changed
    }

    /// Appends the reading of `key` in `entity` when it is a number that
    /// differs from the last value, keeping the newest `maxPoints`.
    private static func append(_ entity: EntityState, key: EntitySeriesKey, to values: inout [Double]) {
        if case .number(let value, _) = EntitySourceResolver.reading(entity, attribute: key.attribute),
           values.last != value {
            values.append(value)
        }
        if values.count > maxPoints { values.removeFirst(values.count - maxPoints) }
    }
}

extension EntitySourceSpec {
    /// The readings `spark` nodes in `roots` (scene roots: home tiles, a
    /// canvas, widgets) are bound to. Walks the raw JSON, so sparks inside
    /// containers this build does not know count too.
    public static func sparkKeys(in roots: [JSONValue]) -> Set<EntitySeriesKey> {
        var keys = Set<EntitySeriesKey>()
        for root in roots { collect(root, into: &keys) }
        return keys
    }

    private static func collect(_ value: JSONValue, into keys: inout Set<EntitySeriesKey>) {
        switch value {
        case .object(let object):
            if object["type"]?.stringValue == "spark",
               let spec = EntitySourceSpec(SceneNode(raw: object)) {
                keys.insert(spec.seriesKey)
            }
            for child in object.values { collect(child, into: &keys) }
        case .array(let items):
            for item in items { collect(item, into: &keys) }
        default:
            break
        }
    }
}
