import simd

extension HouseModel {
    /// A way through a wall.
    public struct Door: Sendable, Equatable {
        public enum Kind: Sendable { case hinged, opening, overhead }
        public var kind: Kind
        /// What is drawn of it: the closed door, or its leaf standing open.
        public var ring: [PlanPoint], z: ClosedRange<Double>
        /// The doorway from side to side.
        public var from: PlanPoint, to: PlanPoint
        /// What is on its two sides; nil: outside.
        public var sides: [Int?]
        /// The outer door it is, in the floor's `panels`.
        public var panel: Int?
        /// The plan has its leaf standing open.
        public var stands = false
        /// To the side it opens to, one long.
        public var inwards: PlanPoint

        /// The way of the leaf's end from open to closed.
        public var swing: [PlanPoint] {
            let l = PlaneMath.length(to - from)
            return (0...12).map { i in
                let t = Double(i) / 12 * .pi / 2
                return from + inwards * (l * cos(t)) + (to - from) * sin(t)
            }
        }

        /// The leaf standing open, hinged at `from`.
        public var leaf: (from: PlanPoint, to: PlanPoint) {
            let along = to - from, l = PlaneMath.length(along)
            guard l > 0 else { return (from, to) }
            return (from, from + inwards * l * 0.985 + along * 0.17)
        }
    }

    /// How far from its door a lock or a sensor may be placed, in metres.
    public static let doorReach = 1.2

    /// The door that something at `spot` belongs to: the nearest one of the
    /// room it is in, or, for one outside, the nearest that leads outside.
    public func door(at spot: Spot, _ kinds: Set<Door.Kind> = [.hinged]) -> Int? {
        guard floors.indices.contains(spot.floor) else { return nil }
        let near = floors[spot.floor].doors.enumerated().compactMap { i, d -> (index: Int, far: Double)? in
            guard kinds.contains(d.kind),
                  spot.outside ? d.sides.contains(nil) : spot.room.map({ d.sides.contains($0) }) ?? true else { return nil }
            let far = PlaneMath.length(PlaneMath.nearest(spot.point, d.from, d.to) - spot.point)
            return far <= Self.doorReach ? (i, far) : nil
        }
        return near.min { $0.far < $1.far }?.index
    }
}
