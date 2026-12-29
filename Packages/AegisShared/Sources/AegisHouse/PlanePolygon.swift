import Foundation

/// A point on a floor: x north, y west, metres.
public typealias PlanPoint = SIMD2<Double>

/// An outline with holes. Rings are open (the last point is not the first
/// again); the outer ring runs counter-clockwise and the holes clockwise, so
/// the solid is always on the left.
public struct PlanePolygon: Sendable, Equatable {
    public var outer: [PlanPoint]
    public var holes: [[PlanPoint]]

    public init(outer: [PlanPoint], holes: [[PlanPoint]] = []) {
        self.outer = outer
        self.holes = holes
    }

    public var rings: [[PlanPoint]] { [outer] + holes }

    public var area: Double {
        rings.reduce(0) { $0 + PlaneMath.signedArea($1) }
    }

    public func contains(_ p: PlanPoint) -> Bool {
        PlaneMath.contains(outer, p) && !holes.contains { PlaneMath.contains($0, p) }
    }
}

extension Array where Element == PlanePolygon {
    public var area: Double { reduce(0) { $0 + $1.area } }
    public func contains(point p: PlanPoint) -> Bool { contains { $0.contains(p) } }
}

public enum PlaneMath {
    /// Positive for a counter-clockwise ring.
    public static func signedArea(_ r: [PlanPoint]) -> Double {
        guard var a = r.last else { return 0 }
        var s = 0.0
        for b in r {
            s += a.x * b.y - b.x * a.y
            a = b
        }
        return s / 2
    }

    public static func contains(_ r: [PlanPoint], _ p: PlanPoint) -> Bool {
        guard var b = r.last else { return false }
        var inside = false
        for a in r {
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            b = a
        }
        return inside
    }

    /// The mean of the corners.
    public static func middle(_ r: [PlanPoint]) -> PlanPoint {
        r.isEmpty ? .zero : r.reduce(.zero, +) / Double(r.count)
    }

    public static func length(_ v: PlanPoint) -> Double { (v.x * v.x + v.y * v.y).squareRoot() }

    public static func sides(_ r: [PlanPoint]) -> [Double] {
        r.indices.map { length(r[($0 + 1) % r.count] - r[$0]) }
    }

    /// The point of segment a-b nearest p.
    public static func nearest(_ p: PlanPoint, _ a: PlanPoint, _ b: PlanPoint) -> PlanPoint {
        let d = b - a, l = d.x * d.x + d.y * d.y
        guard l > 0 else { return a }
        let t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y) / l
        return a + d * min(1, max(0, t))
    }
}
