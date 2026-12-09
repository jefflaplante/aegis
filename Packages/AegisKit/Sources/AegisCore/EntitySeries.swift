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
/// section 6). Kept only for the readings a spark on a scene this app shows
/// is bound to (`tracked`, given with every frame), so it cannot grow past
/// `maxKeys` lines of `maxPoints` values.
///
/// - A snapshot entry's `history` replaces the line of the entity's state.
///   It is always the state's history (contract v1.4), so a line bound to an
///   attribute never takes it: it starts from the current reading and grows
///   from later reports.
/// - Every later report appends the reading when it is a number that
///   differs from the line's last value. A spark is a series of changes, not
///   of time: a re-sent identical state, or a report that changed only
///   another attribute or the timestamp, adds nothing. A snapshot whose
///   current reading differs from the end of its own `history` appends it,
///   so the line ends at what the device reports now.
/// - A line with no `history` starts from the current reading.
/// - An entity a snapshot no longer carries loses its lines; a reading no
///   spark is bound to any more is dropped at the next frame.
/// - An unavailable entity, or a dropped connection, keeps its lines and
///   marks them stale until the entity reports in again.
public struct EntitySeries: Equatable, Sendable {
    public static let maxPoints = 120
    /// Readings followed at most; beyond this the rest are not tracked.
    public static let maxKeys = 64

    struct Line: Equatable, Sendable {
        var values: [Double]
        var stale: Bool
    }

    private(set) var lines: [EntitySeriesKey: Line] = [:]

    public init() {}

    public var isEmpty: Bool { lines.isEmpty }

    /// The line for `key`, oldest first; empty when none is kept.
    public func values(for key: EntitySeriesKey) -> [Double] { lines[key]?.values ?? [] }

    /// Whether `key` has a line whose entity is unavailable or offline.
    public func isStale(_ key: EntitySeriesKey) -> Bool { lines[key]?.stale ?? false }

    public func has(_ key: EntitySeriesKey) -> Bool { lines[key] != nil }

    /// Applies an `entity_state` frame. `tracked`: the readings sparks on
    /// the scenes shown now are bound to.
    public mutating func apply(_ frame: EntityStateIn, tracked: Set<EntitySeriesKey>) {
        let followed = Set(tracked.sorted().prefix(Self.maxKeys))
        var next = lines.filter { followed.contains($0.key) }
        if frame.snapshot {
            let present = Set(frame.entities.map(\.id))
            next = next.filter { present.contains($0.key.entity) }
        }
        let byEntity = Dictionary(grouping: followed, by: \.entity)
        for entity in frame.entities {
            for key in byEntity[entity.id] ?? [] {
                next[key] = Self.update(next[key], key: key, with: entity, snapshot: frame.snapshot)
            }
        }
        lines = next
    }

    /// The connection dropped: every line is kept, and stale.
    public mutating func markStale() {
        for key in lines.keys { lines[key]?.stale = true }
    }

    private static func update(_ line: Line?, key: EntitySeriesKey, with entity: EntityState, snapshot: Bool) -> Line {
        guard entity.available else {
            return Line(values: line?.values ?? [], stale: true)
        }
        var values = line?.values ?? []
        if snapshot, key.attribute == nil, let history = entity.history { values = history }
        if case .number(let value, _) = EntitySourceResolver.reading(entity, attribute: key.attribute),
           values.last != value {
            values.append(value)
        }
        if values.count > maxPoints { values.removeFirst(values.count - maxPoints) }
        return Line(values: values, stale: false)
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
