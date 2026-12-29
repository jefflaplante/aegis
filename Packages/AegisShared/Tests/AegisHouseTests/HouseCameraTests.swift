import XCTest
import simd
@testable import AegisHouse

final class HouseCameraTests: XCTestCase {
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

    func testAFlightEndsWhereItWasSent() {
        var c = HouseCamera()
        let to = c.framing(low: SIMD3(0, 0, -4), high: SIMD3(4, 2, 0), pitch: 0.8)
        c.show(to, animated: true)
        XCTAssertTrue(c.isMoving)
        for _ in 0..<200 where c.isMoving { c.step(1 / 30) }
        XCTAssertFalse(c.isMoving)
        XCTAssertEqual(c.pose.distance, to.distance, accuracy: 0.001)
        XCTAssertEqual(simd_length(c.pose.target - to.target), 0, accuracy: 0.001)
    }
}
