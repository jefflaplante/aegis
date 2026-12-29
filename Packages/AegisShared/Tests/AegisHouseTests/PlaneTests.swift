import XCTest
@testable import AegisHouse

/// The same numbers every run.
struct Dice: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 {
        s = s &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return s ^ (s >> 29)
    }
}

func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [PlanPoint] {
    [PlanPoint(x0, y0), PlanPoint(x1, y0), PlanPoint(x1, y1), PlanPoint(x0, y1)]
}

/// Triangles cover the outline exactly, and each runs counter-clockwise.
func checkTriangles(_ polygons: [PlanePolygon], file: StaticString = #filePath, line: UInt = #line) {
    for p in polygons {
        var area = 0.0
        for (a, b, c) in PlaneTriangulator.triangles(p) {
            let s = PlaneMath.signedArea([a, b, c])
            XCTAssertGreaterThan(s, 0, file: file, line: line)
            area += s
        }
        XCTAssertEqual(area, p.area, accuracy: 1e-9 * max(1, p.area), file: file, line: line)
    }
}

final class PlaneTests: XCTestCase {
    func testOverlapTouchAndHole() {
        XCTAssertEqual(PlaneClipper.union([box(0, 0, 2, 2), box(1, 1, 3, 3)]).area, 7, accuracy: 1e-9)
        // Sharing a side, in part: one outline.
        let l = PlaneClipper.union([box(0, 0, 2, 1), box(1, 1, 4, 2)])
        XCTAssertEqual(l.count, 1)
        XCTAssertEqual(l.area, 5, accuracy: 1e-9)
        // Touching at a corner only: two.
        XCTAssertEqual(PlaneClipper.union([box(0, 0, 1, 1), box(1, 1, 2, 2)]).count, 2)
        // A ring of walls, either way round.
        let ring = PlaneClipper.union([box(0, 0, 4, 1), box(0, 3, 4, 4), box(0, 0, 1, 4).reversed(), box(3, 0, 4, 4)])
        XCTAssertEqual(ring.count, 1)
        XCTAssertEqual(ring[0].holes.count, 1)
        XCTAssertEqual(ring.area, 12, accuracy: 1e-9)
        checkTriangles(ring)
        // An island in the hole, and the hole filled again.
        let island = PlaneClipper.union(ring, PlaneClipper.union([box(1.5, 1.5, 2, 2)]))
        XCTAssertEqual(island.count, 2)
        XCTAssertEqual(PlaneClipper.union(island, [PlanePolygon(outer: box(1, 1, 3, 3))]).area, 16, accuracy: 1e-9)
    }

    func testNothingLeft() {
        let a = [PlanePolygon(outer: box(0, 0, 2, 2))]
        XCTAssertTrue(PlaneClipper.subtract(a, from: a).isEmpty)
        XCTAssertTrue(PlaneClipper.intersection(a, [PlanePolygon(outer: box(2, 0, 3, 2))]).isEmpty)
        XCTAssertTrue(PlaneClipper.union([]).isEmpty)
        XCTAssertTrue(PlaneClipper.union([[PlanPoint(0, 0), PlanPoint(1, 1), PlanPoint(2, 2)]]).isEmpty)
        XCTAssertEqual(PlaneClipper.subtract([], from: a).area, 4, accuracy: 1e-9)
    }

    func testHairlineAngles() {
        // Walls a tenth of a millimetre out of true, along one another.
        var dice = Dice(s: 7)
        for _ in 0..<60 {
            let rings = (0..<12).map { i -> [PlanPoint] in
                let x = Double(i) * 0.4
                return box(x, 0, x + 1.5, 0.1).map { $0 + PlanPoint(.random(in: -2e-4...2e-4, using: &dice), .random(in: -2e-4...2e-4, using: &dice)) }
            }
            let u = PlaneClipper.union(rings)
            XCTAssertEqual(u.count, 1)
            XCTAssertEqual(u.area, 5.9 * 0.1, accuracy: 0.004)
            checkTriangles(u)
        }
    }

    /// For any shapes, the parts add up and points agree with the sets.
    func testRandomShapes() {
        var dice = Dice(s: 1)
        func shape() -> [PlanPoint] {
            let c = PlanPoint(.random(in: 0...6, using: &dice), .random(in: 0...6, using: &dice))
            if Bool.random(using: &dice) { // on a coarse grid, so that sides coincide
                let x = c.x.rounded(), y = c.y.rounded()
                return box(x, y, x + Double(Int.random(in: 1...3, using: &dice)), y + Double(Int.random(in: 1...3, using: &dice)))
            }
            let n = Int.random(in: 3...9, using: &dice)
            return (0..<n).map { i in
                let t = Double(i) / Double(n) * 2 * .pi, r = Double.random(in: 0.3...3, using: &dice)
                return c + PlanPoint(cos(t), sin(t)) * r
            }
        }
        for _ in 0..<400 {
            let a = (0..<Int.random(in: 1...6, using: &dice)).map { _ in shape() }
            let b = (0..<Int.random(in: 1...6, using: &dice)).map { _ in shape() }
            let A = PlaneClipper.union(a), B = PlaneClipper.union(b)
            let or = PlaneClipper.union(A, B), and = PlaneClipper.intersection(A, B)
            let less = PlaneClipper.subtract(B, from: A)
            XCTAssertEqual(or.area + and.area, A.area + B.area, accuracy: 0.01)
            XCTAssertEqual(less.area + and.area, A.area, accuracy: 0.01)
            for m in [A, B, or, and, less] { checkTriangles(m) }
            for _ in 0..<40 {
                let p = PlanPoint(.random(in: -2...9, using: &dice), .random(in: -2...9, using: &dice))
                if (a + b).contains(where: { HouseModel.distance(p, $0) < 2e-3 }) { continue }
                let inA = a.contains { PlaneMath.contains($0, p) }, inB = b.contains { PlaneMath.contains($0, p) }
                XCTAssertEqual(or.contains(point: p), inA || inB)
                XCTAssertEqual(and.contains(point: p), inA && inB)
                XCTAssertEqual(less.contains(point: p), inA && !inB)
            }
        }
    }
}
