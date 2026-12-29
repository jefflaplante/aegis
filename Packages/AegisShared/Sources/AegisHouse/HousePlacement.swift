import Foundation

/// Where a device is: a point in the plan's frame, and the same point as a
/// fraction of its room's box. A changed parameter moves the room, and the
/// device goes with it. Outside the house it is the nearest point of the
/// nearest room, and `ox`, `oy` metres from there.
public struct HousePlacement: Sendable, Equatable, Codable {
    public var floor: String
    public var x: Double, y: Double, z: Double
    public var room: String?
    public var dx: Double?, dy: Double?
    public var ox: Double?, oy: Double?

    public init(floor: String, x: Double, y: Double, z: Double, room: String? = nil, dx: Double? = nil, dy: Double? = nil, ox: Double? = nil, oy: Double? = nil) {
        self.floor = floor
        self.x = x
        self.y = y
        self.z = z
        self.room = room
        self.dx = dx
        self.dy = dy
        self.ox = ox
        self.oy = oy
    }
}

extension HouseModel {
    /// How far from a wall's middle line a device is kept.
    public static let wallMargin = 0.12

    /// A device put down at `p`: its nearest room, inside it, `height` above
    /// that room's floor. Clearly past the outer walls it is outside, unless
    /// `outside` is false. nil on a floor without rooms.
    public func place(at p: PlanPoint, height: Double, floor: Int, margin: Double = wallMargin, outside: Bool = true) -> HousePlacement? {
        guard floors.indices.contains(floor) else { return nil }
        let f = floors[floor], own = f.rooms.map { rooms[$0] }
        guard p.x.isFinite, p.y.isFinite, height.isFinite,
              let r = own.first(where: { $0.contains(p) }) ?? own.min(by: { Self.distance(p, $0.ring) < Self.distance(p, $1.ring) })
        else { return nil }
        if outside, isOut(p, floor: floor) { return placeOutside(p, height: height, floor: floor) }
        let q = Self.clamp(p, into: r, margin: margin), s = r.size, ground = r.ground(at: q)
        return HousePlacement(floor: f.id, x: q.x, y: q.y, z: min(max(ground, r.z.upperBound), max(ground, ground + height)), room: r.name,
                              dx: s.x > 0 ? (q.x - r.low.x) / s.x : 0.5, dy: s.y > 0 ? (q.y - r.low.y) / s.y : 0.5)
    }

    /// Far enough past the outer walls to mean outside.
    public func isOut(_ p: PlanPoint, floor: Int) -> Bool {
        guard floors.indices.contains(floor), isOutside(p, floor: floor), let edge = nearestEdge(p, floor: floor) else { return false }
        return PlaneMath.length(edge.point - p) > Self.leave
    }

    public struct Spot: Sendable, Equatable {
        public var floor: Int
        /// Its room; outside the house the nearest one.
        public var room: Int?
        public var point: PlanPoint
        public var z: Double
        public var outside = false
    }

    /// Where a stored placement is in this house now. nil when its floor is
    /// not in the plan any more.
    public func spot(_ p: HousePlacement, margin: Double = wallMargin) -> Spot? {
        guard let f = floors.first(where: { $0.id == p.floor }) else { return nil }
        if let out = spotOutside(p, floor: f) { return out }
        let at = PlanPoint(p.x, p.y)
        var q = at, r: Room?
        // Two rooms may share a name; the one the point is in, else the first.
        let named = f.rooms.map { rooms[$0] }.filter { $0.name == p.room }
        if let n = named.first(where: { $0.contains(at) }) ?? named.first {
            r = n
            if let dx = p.dx, let dy = p.dy { q = n.low + PlanPoint(dx, dy) * n.size }
        } else {
            r = room(at: at, floor: f.index)
        }
        guard let r else { return Spot(floor: f.index, room: nil, point: q, z: p.z) }
        q = Self.clamp(q, into: r, margin: margin)
        let ground = r.ground(at: q)
        return Spot(floor: f.index, room: r.id, point: q, z: min(max(ground, r.z.upperBound), max(ground, p.z)))
    }

    /// The nearest point of the room at least `margin` from its outline, or
    /// where its name goes when the room is too narrow for that.
    public static func clamp(_ p: PlanPoint, into room: Room, margin: Double = wallMargin) -> PlanPoint {
        let ring = PlaneMath.signedArea(room.ring) > 0 ? room.ring : room.ring.reversed()
        func fits(_ q: PlanPoint) -> Bool { room.contains(q) && distance(q, ring) >= margin - 1e-6 }
        if fits(p) { return p }
        var tries: [PlanPoint] = []
        let n = ring.count
        // In from each side, and in each corner where two sides' margins meet.
        let inward = (0..<n).map { i -> PlanPoint in
            let d = ring[(i + 1) % n] - ring[i]
            return PlanPoint(-d.y, d.x) / max(1e-9, PlaneMath.length(d))
        }
        for i in 0..<n {
            let a = ring[i], b = ring[(i + 1) % n], m = inward[i] * margin
            tries.append(PlaneMath.nearest(p, a + m, b + m))
            let k = inward[(i + n - 1) % n], den = 1 + k.x * inward[i].x + k.y * inward[i].y
            if den > 0.05 { tries.append(a + (k + inward[i]) / den * margin) }
        }
        let best = tries.filter(fits).min { PlaneMath.length($0 - p) < PlaneMath.length($1 - p) }
        return best ?? room.label
    }

    static func distance(_ p: PlanPoint, _ ring: [PlanPoint]) -> Double {
        ring.indices.map { PlaneMath.length(PlaneMath.nearest(p, ring[$0], ring[($0 + 1) % ring.count]) - p) }.min() ?? .infinity
    }
}
