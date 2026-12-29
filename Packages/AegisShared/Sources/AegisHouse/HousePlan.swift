import Foundation

/// A parametric floor plan ("parametric-floor-plan", version 2): what the
/// gateway stores for a house and `GET /api/houses/<id>/plan` returns.
///
/// Every outline is given at the parameters' defaults, with how far each of
/// its points moves per metre of each parameter. Layers and fields this
/// version does not know are kept out of the way, not refused.
public struct HousePlan: Sendable, Equatable {
    public struct Floor: Sendable, Equatable, Codable {
        public var id: String
        public var name: String
    }

    public struct Parameter: Sendable, Equatable {
        public var id: String
        public var name: String
        public var group: String?
        public var value: Double // the default
        public var min: Double?
        public var max: Double?
    }

    /// `line` is an open path, drawn by the blueprint only.
    public enum Kind: String, Sendable { case area, hole, line }

    /// The layers this version draws. Any other name is kept as it is.
    public enum Layer {
        public static let rooms = "rooms", walls = "walls", doors = "doors", windows = "windows"
        public static let openings = "openings", stairs = "stairs", railing = "railing"
        public static let objects = "objects", furniture = "furniture", fixtures = "fixtures", grade = "grade"
    }

    /// One outline or path at given parameter values.
    public struct Entity: Sendable, Equatable {
        public var floor: String
        public var layer: String
        public var kind: Kind
        /// A room's name, and where it is written, as fractions of its box.
        public var name: String?
        public var label: PlanPoint?
        /// A room whose name is not worth a label.
        public var quiet: Bool
        /// What the scan took an object for ("sofa single").
        public var type: String?
        /// Which way an object looks, a unit vector: where someone sitting
        /// on it looks, or the side its doors open to. nil: not said.
        public var front: PlanPoint?
        /// An object that is an ellipse in its outline.
        public var isRound = false
        /// What else the plan says of it.
        public var traits: Set<Trait> = []
        /// The sides of a shower that are fixed glass and no wall: where
        /// each looks to, unit vectors.
        public var glass: [PlanPoint] = []
        /// As given: a closed path ends where it began.
        public var points: [PlanPoint]
        /// Bottom and top, metres above the first floor.
        public var z: ClosedRange<Double>?
        /// Floor height at the least and at the greatest y of a sloping room.
        public var slope: PlanPoint?

        /// The outline without the repeated last point.
        public var ring: [PlanPoint] {
            guard points.count > 1, PlaneMath.length(points[0] - points[points.count - 1]) <= 1e-4 else { return points }
            return Array(points.dropLast())
        }
        public var isClosed: Bool { ring.count < points.count }
    }

    /// What makes an object a little different from others of its type.
    public enum Trait: Sendable, Hashable {
        /// A microwave over a wall oven.
        case microwave
        /// A cooktop of plain glass.
        case induction
        /// A shower with sliding doors, and one with a head at both ends.
        case slidingDoors, twoHeads
    }

    struct Source: Sendable, Equatable {
        var entity: Entity
        var z: PlanPoint?
        var d: [(Int, [PlanPoint])]
        var zd: [(Int, PlanPoint)]
        var sloped: [(Int, PlanPoint)]
        static func == (a: Source, b: Source) -> Bool {
            a.entity == b.entity && a.z == b.z && a.d.elementsEqual(b.d, by: ==)
                && a.zd.elementsEqual(b.zd, by: ==) && a.sloped.elementsEqual(b.sloped, by: ==)
        }
    }

    public var floors: [Floor]
    public var parameters: [Parameter]
    var sources: [Source]
    /// The same for the same bytes; names a built model in the cache.
    public var fingerprint: String

    public enum Failure: Error, Equatable, LocalizedError {
        case notAPlan
        case version(Int)
        case tooLarge(String)
        case invalid(String)

        public var errorDescription: String? {
            switch self {
            case .notAPlan: "This is not a house plan."
            case .version(let v): "This house plan is version \(v); this version of Aegis reads version \(HousePlan.version)."
            case .tooLarge(let what): "The house plan has too many \(what)."
            case .invalid(let what): "The house plan is damaged: \(what)."
            }
        }
    }

    public static let format = "parametric-floor-plan"
    public static let version = 2
    public enum Limit {
        public static let bytes = 4 << 20
        public static let floors = 16, parameters = 256, entities = 20_000, points = 4_000
        /// Metres from the origin.
        public static let reach = 1_000.0
    }

    public init(data: Data) throws {
        guard data.count <= Limit.bytes else { throw Failure.tooLarge("bytes") }
        struct Head: Decodable { var format: String?; var version: Int? }
        guard let head = try? JSONDecoder().decode(Head.self, from: data), head.format == Self.format
        else { throw Failure.notAPlan }
        guard head.version == Self.version else { throw Failure.version(head.version ?? 0) }
        let raw: Raw
        do { raw = try JSONDecoder().decode(Raw.self, from: data) } catch let DecodingError.dataCorrupted(c) {
            throw Failure.invalid(Self.path(c))
        } catch let DecodingError.keyNotFound(k, c) {
            throw Failure.invalid("\(Self.path(c)) has no \(k.stringValue)")
        } catch let DecodingError.typeMismatch(_, c), let DecodingError.valueNotFound(_, c) {
            throw Failure.invalid(Self.path(c))
        }
        try self.init(raw)
        // FNV-1a: a name for the cache, not a check against tampering.
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in data { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        fingerprint = String(h, radix: 16) + "-" + String(data.count)
    }

    private static func path(_ c: DecodingError.Context) -> String {
        let s = c.codingPath.map { $0.intValue.map { "[\($0)]" } ?? "." + $0.stringValue }.joined()
        return s.isEmpty ? "it cannot be read" : String(s.drop { $0 == "." })
    }

    private struct Raw: Decodable {
        struct Parameter: Decodable {
            var id: String, name: String?, group: String?
            var `default`: Double, min: Double?, max: Double?
        }
        struct Entity: Decodable {
            var floor: String, layer: String, kind: String
            var p: [Double], d: [String: [Double]]?
            var z: [Double]?, zd: [String: [Double]]?
            var slope: [Double]?, sloped: [String: [Double]]?
            var name: String?, label: [Double]?, type: String?, quiet: Bool?, front: [Double]?, shape: String?
            var microwave: Loose<Bool>?, fuel: Loose<String>?, doors: Loose<String>?, heads: Loose<String>?
            var glass: Loose<[[Double]]>?

            var traits: Set<Trait> {
                var t = Set<Trait>()
                if microwave?.value == true { t.insert(.microwave) }
                if fuel?.value == "induction" { t.insert(.induction) }
                if doors?.value == "sliding" { t.insert(.slidingDoors) }
                if heads?.value == "both ends" { t.insert(.twoHeads) }
                return t
            }
        }
        /// A detail: not worth refusing a plan over when it is something else.
        struct Loose<T: Decodable>: Decodable {
            var value: T?
            init(from d: Decoder) throws { value = try? d.singleValueContainer().decode(T.self) }
        }
        var floors: [Floor], parameters: [Parameter]?, entities: [Entity]
    }

    private init(_ raw: Raw) throws {
        let parameters = raw.parameters ?? []
        if raw.floors.count > Limit.floors { throw Failure.tooLarge("floors") }
        if parameters.count > Limit.parameters { throw Failure.tooLarge("parameters") }
        if raw.entities.count > Limit.entities { throw Failure.tooLarge("outlines") }
        if raw.floors.isEmpty { throw Failure.invalid("it has no floors") }
        let ids = Set(raw.floors.map(\.id))
        if ids.count != raw.floors.count { throw Failure.invalid("two floors have one id") }
        var index: [String: Int] = [:]
        for (i, p) in parameters.enumerated() {
            guard index.updateValue(i, forKey: p.id) == nil else { throw Failure.invalid("two parameters are called \(p.id)") }
            for v in [p.default, p.min ?? 0, p.max ?? 0] where !(abs(v) <= Limit.reach) {
                throw Failure.invalid("parameter \(p.id) is out of range")
            }
            if let lo = p.min, let hi = p.max, lo > hi { throw Failure.invalid("parameter \(p.id) has no range") }
        }
        floors = raw.floors
        self.parameters = parameters.map {
            Parameter(id: $0.id, name: $0.name ?? $0.id, group: $0.group, value: $0.default, min: $0.min, max: $0.max)
        }
        fingerprint = ""
        sources = []
        sources.reserveCapacity(raw.entities.count)
        func pairs(_ v: [Double], _ what: String) throws -> [PlanPoint] {
            guard v.count % 2 == 0 else { throw Failure.invalid("\(what) has half a point") }
            guard v.allSatisfy({ abs($0) <= Limit.reach }) else { throw Failure.invalid("\(what) is out of range") }
            return stride(from: 0, to: v.count, by: 2).map { PlanPoint(v[$0], v[$0 + 1]) }
        }
        func moves(_ m: [String: [Double]]?, _ count: Int, _ what: String) throws -> [(Int, [PlanPoint])] {
            try (m ?? [:]).map { k, v in
                guard let i = index[k] else { throw Failure.invalid("\(what) moves with an unknown parameter") }
                let q = try pairs(v, what)
                guard q.count == 1 || q.count == count else { throw Failure.invalid("\(what) has a wrong number of moves") }
                return (i, q)
            }.sorted { $0.0 < $1.0 }
        }
        for (i, e) in raw.entities.enumerated() {
            let what = "outline \(i)"
            guard ids.contains(e.floor) else { throw Failure.invalid("\(what) is on an unknown floor") }
            guard let kind = Kind(rawValue: e.kind) else { continue } // a later version's
            if e.p.count > 2 * Limit.points { throw Failure.tooLarge("points in one outline") }
            let points = try pairs(e.p, what)
            guard points.count >= 2 else { throw Failure.invalid("\(what) has too few points") }
            func one(_ v: [Double]?) throws -> PlanPoint? {
                guard let v else { return nil }
                guard v.count == 2 else { throw Failure.invalid("\(what) needs two heights") }
                return try pairs(v, what)[0]
            }
            var entity = Entity(floor: e.floor, layer: e.layer, kind: kind, name: e.name, label: try one(e.label),
                                quiet: e.quiet ?? false, type: e.type, points: points, z: nil, slope: try one(e.slope))
            entity.isRound = e.shape == "round"
            entity.traits = e.traits
            entity.glass = (e.glass?.value ?? []).prefix(4).compactMap { v in
                guard v.count == 2, v.allSatisfy({ $0.isFinite && abs($0) <= Limit.reach }), PlaneMath.length(PlanPoint(v[0], v[1])) > 1e-3 else { return nil }
                return PlanPoint(v[0], v[1]) / PlaneMath.length(PlanPoint(v[0], v[1]))
            }
            if let v = e.front {
                guard v.count == 2, v.allSatisfy({ $0.isFinite && abs($0) <= Limit.reach }), PlaneMath.length(PlanPoint(v[0], v[1])) > 1e-3
                else { throw Failure.invalid("\(what) has no front") }
                entity.front = PlanPoint(v[0], v[1]) / PlaneMath.length(PlanPoint(v[0], v[1]))
            }
            let z = try one(e.z)
            if let z, z.x > z.y { throw Failure.invalid("\(what) is upside down") }
            entity.z = z.map { $0.x...$0.y }
            if e.layer == Layer.rooms {
                guard z != nil, e.name != nil else { throw Failure.invalid("\(what) is a room without a name or a height") }
            }
            if kind != .line, entity.ring.count < 3 { throw Failure.invalid("\(what) has too few points") }
            sources.append(Source(entity: entity, z: z, d: try moves(e.d, points.count, what),
                                  zd: try moves(e.zd, 1, what).map { ($0.0, $0.1[0]) },
                                  sloped: try moves(e.sloped, 1, what).map { ($0.0, $0.1[0]) }))
        }
    }

    /// `values` as the plan can take them: known parameters only, held to
    /// their range, and none that is at its default.
    public func settled(_ values: [String: Double]) -> [String: Double] {
        var out: [String: Double] = [:]
        for p in parameters {
            guard var v = values[p.id], v.isFinite else { continue }
            if let lo = p.min { v = Swift.max(lo, v) }
            if let hi = p.max { v = Swift.min(hi, v) }
            if v != p.value { out[p.id] = v }
        }
        return out
    }

    /// Every outline at these parameter values.
    public func entities(at values: [String: Double] = [:]) -> [Entity] {
        let set = settled(values)
        let by = parameters.map { p in (set[p.id] ?? p.value) - p.value }
        if set.isEmpty { return sources.map(\.entity) }
        return sources.map { s in
            var e = s.entity
            for (k, d) in s.d where by[k] != 0 {
                for i in e.points.indices { e.points[i] += by[k] * d[d.count == 1 ? 0 : i] }
            }
            if var z = s.z {
                for (k, d) in s.zd { z += by[k] * d }
                e.z = z.x...Swift.max(z.x, z.y)
            }
            if var slope = e.slope {
                for (k, d) in s.sloped { slope += by[k] * d }
                e.slope = slope
            }
            return e
        }
    }
}
