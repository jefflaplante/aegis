import XCTest
import simd
@testable import AegisHouse

final class HouseCameraTests: XCTestCase {
    private let model = HouseModel(SampleHouse.plan)

    func testRayAndProjectionAgree() {
        var c = HouseCamera()
        c.aspect = 1.5
        let size = SIMD2<Float>(900, 600)
        for p in [SIMD2<Float>(450, 300), SIMD2(20, 40), SIMD2(880, 590)] {
            let r = c.ray(p, in: size), back = c.project(r.from + r.along * 12, in: size)
            XCTAssertEqual(back!.at.x, p.x, accuracy: 0.05)
            XCTAssertEqual(back!.at.y, p.y, accuracy: 0.05)
        }
        XCTAssertNil(c.project(c.eye - c.forward, in: size), "behind")
    }

    func testFramingShowsTheWholeBox() {
        var c = HouseCamera()
        for aspect in [Float(0.5), 1, 2.4] {
            c.aspect = aspect
            let low = SIMD3<Float>(-8, 0, -20), high = SIMD3<Float>(9, 6, 3)
            c.show(c.framing(low: low, high: high, pitch: 0.52), animated: false)
            let size = SIMD2<Float>(1000 * aspect, 1000)
            for i in 0..<8 {
                let p = SIMD3(i & 1 == 0 ? low.x : high.x, i & 2 == 0 ? low.y : high.y, i & 4 == 0 ? low.z : high.z)
                let at = c.project(p, in: size)!.at
                XCTAssertTrue(at.x > 0 && at.x < size.x && at.y > 0 && at.y < size.y, "\(aspect) \(at)")
            }
        }
    }

    func testWalksToAnotherFloorAndArrives() throws {
        let walker = HouseWalker(model)
        let den = try XCTUnwrap(model.room(named: "Den")), loft = try XCTUnwrap(model.room(named: "Loft"))
        let start = try XCTUnwrap(walker.standing(near: den.label, floor: den.floor))
        let goal = try XCTUnwrap(walker.standing(near: loft.label, floor: loft.floor))
        var c = HouseCamera()
        c.enter(at: start, floor: den.floor, model: model)
        XCTAssertTrue(c.go(to: PlanPoint(goal.x, goal.y), floor: loft.floor, walker: walker))
        for _ in 0..<3000 where c.isMoving { c.step(1 / 30, model: model, walker: walker) }
        XCTAssertFalse(c.isMoving)
        XCTAssertEqual(c.walkFloor, loft.floor)
        XCTAssertEqual(HouseFrame.plan(c.eye).z, loft.z.lowerBound + HouseCamera.eyeHeight, accuracy: 0.2)
    }

    func testByHandNobodyWalksThroughAWall() throws {
        let walker = HouseWalker(model), den = try XCTUnwrap(model.room(named: "Den"))
        for turn in stride(from: Float(0), to: 6.2, by: 0.7) {
            var c = HouseCamera()
            c.enter(at: try XCTUnwrap(walker.standing(near: den.label, floor: den.floor)), floor: den.floor, model: model)
            c.look(by: SIMD2(turn / 0.0042, 0))
            c.push = SIMD2(0, 1)
            for _ in 0..<400 { c.step(1 / 30, model: model, walker: walker) }
            let at = try XCTUnwrap(c.standing)
            XCTAssertTrue(model.floors[at.floor].outline.contains { PlaneMath.contains($0.outer, at.at) }, "\(turn)")
        }
    }

    func testTourVisitsRoomsAndEnds() throws {
        let walker = HouseWalker(model), hall = try XCTUnwrap(model.room(named: "Hall"))
        var c = HouseCamera(), seen: [Int] = []
        c.enter(at: try XCTUnwrap(walker.standing(near: hall.label, floor: hall.floor)), floor: hall.floor, model: model)
        let rooms = ["Den", "Studio", "Loft"].compactMap { model.room(named: $0)?.id }
        c.tour(rooms)
        for _ in 0..<9000 where c.isTouring { if let r = c.step(1 / 30, model: model, walker: walker) { seen.append(r) } }
        XCTAssertFalse(c.isTouring)
        XCTAssertEqual(Set(seen).intersection(rooms).count, 3)
    }
}
