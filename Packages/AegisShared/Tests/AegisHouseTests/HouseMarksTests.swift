import XCTest
import simd
@testable import AegisHouse

final class HouseMarksTests: XCTestCase {
    func testOverviewIsPointsWhateverTheRoom() {
        for room in stride(from: Float(0), to: 2000, by: 50) { XCTAssertEqual(HouseMarks.growth(room: room, view: 400, zoom: 1), 0) }
    }

    func testGrowsWithTheZoomAndNeverJumps() {
        var last: Float = 0
        for zoom in stride(from: Float(1), to: 5, by: 0.005) {
            let g = HouseMarks.growth(room: 60 * zoom, view: 400, zoom: zoom)
            XCTAssertGreaterThanOrEqual(g, last)
            XCTAssertLessThan(g - last, 0.06, "\(zoom)")
            last = g
        }
        XCTAssertEqual(last, 1)
        XCTAssertEqual(HouseMarks.growth(room: .nan, view: 0, zoom: 3), 0)
    }

    func testAnIconIsLargeEnoughForItsPicture() {
        XCTAssertEqual(HouseMarks.size(0, dot: 10), 10)
        XCTAssertEqual(HouseMarks.size(1, dot: 10), 34)
        XCTAssertFalse(HouseMarks.isIcon(0.5))
    }

    /// On a phone as ever; on a large screen as large as the room allows.
    func testIconsFollowTheRoomOnALargeScreen() {
        for scale in [Float(5), 60, 400] { XCTAssertEqual(HouseMarks.icon(scale: scale, view: 570), 34) }
        XCTAssertEqual(HouseMarks.icon(scale: 20, view: 800), 40)
        XCTAssertEqual(HouseMarks.icon(scale: 100, view: 800), 50)
        XCTAssertEqual(HouseMarks.icon(scale: 900, view: 800), 64)
        XCTAssertEqual(HouseMarks.icon(scale: .nan, view: 800), 40)
        var last: Float = 0
        for view in stride(from: Float(500), to: 900, by: 2) {
            let i = HouseMarks.icon(scale: 120, view: view)
            XCTAssertTrue(i >= last && (last == 0 || i - last < 1), "\(view)")
            last = i
        }
        for size in [Float(30), 34, 50, 64] { XCTAssertGreaterThanOrEqual(HouseMarks.reach(size, icon: true) * 2, max(44, size)) }
    }

    func testACrowdFindsRoom() {
        func overlap(_ p: [SIMD2<Float>], _ r: (offset: [SIMD2<Float>], size: [Float])) -> Float {
            var worst: Float = 0
            for i in p.indices {
                for j in p.indices where j > i { worst = max(worst, (r.size[i] + r.size[j]) / 2 - simd_distance(p[i] + r.offset[i], p[j] + r.offset[j])) }
            }
            return worst
        }
        for p in [[SIMD2<Float>(100, 100), SIMD2(100, 100)], [SIMD2(100, 100), SIMD2(110, 100), SIMD2(105, 108)],
                  [SIMD2(0, 0), SIMD2(20, 0), SIMD2(40, 0), SIMD2(60, 0)]] {
            let r = HouseMarks.spread(at: p, size: p.map { _ in 60 }, growth: p.map { _ in 1 })
            XCTAssertLessThan(overlap(p, r), 1, "\(p)")
            XCTAssertTrue(r.size.allSatisfy { $0 >= HouseMarks.crowded } && r.offset.allSatisfy { simd_length($0) < 45 }, "\(r)")
            // The same again, and nothing moves while they are being placed.
            XCTAssertEqual(HouseMarks.spread(at: p, size: p.map { _ in 60 }, growth: p.map { _ in 1 }).offset, r.offset)
            XCTAssertTrue(HouseMarks.spread(at: p, size: p.map { _ in 60 }, growth: p.map { _ in 1 }, move: false).offset.allSatisfy { $0 == .zero })
        }
        // Far enough apart, points, and a phone's: left alone.
        let two = [SIMD2<Float>(0, 0), SIMD2(200, 0)]
        XCTAssertEqual(HouseMarks.spread(at: two, size: [60, 60], growth: [1, 1]).size, [60, 60])
        XCTAssertEqual(HouseMarks.spread(at: [.zero, SIMD2(3, 0)], size: [10, 10], growth: [0, 0]).offset, [.zero, .zero])
        XCTAssertEqual(HouseMarks.spread(at: [.zero, SIMD2(3, 0)], size: [34, 34], growth: [1, 1]).offset, [.zero, .zero])
    }

    /// Under a pointer nothing is less than a small icon, at any zoom.
    func testUnderAPointerEverythingIsAnIcon() {
        for g in stride(from: Float(0), through: 1, by: 0.1) {
            let size = HouseMarks.pointed(g, icon: 50)
            XCTAssertTrue(size >= HouseMarks.small && size <= 50)
            // The room begins right beside it.
            XCTAssertLessThanOrEqual(HouseMarks.reach(size, icon: true, pointer: true), size / 2 + 3)
        }
        XCTAssertGreaterThanOrEqual(HouseMarks.small, 24)
    }

    /// A hundred icons in a house that turns: they make room for each other,
    /// none of them jumps, and when it stops they come to rest.
    func testATurningCrowdIsCalm() {
        var random = UInt64(7)
        func unit() -> Float {
            random = random &* 6364136223846793005 &+ 1442695040888963407
            return Float(random >> 40) / Float(1 << 24)
        }
        // 32 rooms on four floors, three devices in each, in metres.
        let devices = (0..<100).map { i -> SIMD3<Float> in
            let room = i % 32, floor = Float(room / 8), x = Float(room % 4) * 4, z = Float(room % 8 / 4) * 4
            return SIMD3(x - 8 + 0.4 + unit() * 3.2, floor * 5, z - 4 + 0.4 + unit() * 3.2)
        }
        func seen(_ turn: Float) -> [SIMD2<Float>] {
            devices.map { d in
                let x = d.x * cos(turn) - d.z * sin(turn), z = d.x * sin(turn) + d.z * cos(turn)
                return SIMD2(500 + x * 38, 700 - d.y * 34 + z * 18)
            }
        }
        let size = devices.map { _ in HouseMarks.small }
        var from = [SIMD2<Float>?](repeating: nil, count: devices.count), jump: Float = 0, worst: Float = 0, over = 0
        func overlaps(_ p: [SIMD2<Float>], _ o: [SIMD2<Float>?]) -> (deepest: Float, count: Int) {
            var deepest: Float = 0, count = 0
            for i in p.indices {
                for j in p.indices where j > i {
                    let d = HouseMarks.small - simd_distance(p[i] + o[i]!, p[j] + o[j]!)
                    deepest = max(deepest, d)
                    if d > 8 { count += 1 }
                }
            }
            return (deepest, count)
        }
        let pull = 1 - exp(-Float(1) / 60 * 5)
        for frame in 0..<720 {
            let p = seen(Float(frame) / 720 * 2 * .pi), was = from
            from = HouseMarks.settle(at: p, size: size, from: was, pull: pull)
            if frame > 0 { for i in p.indices { jump = max(jump, simd_distance(from[i]!, was[i]!)) } }
            let o = overlaps(p, from)
            worst = max(worst, o.deepest)
            over = max(over, o.count)
        }
        print("crowd: largest step \(jump), deepest overlap \(worst), at most \(over) pairs more than 8 points over each other")
        XCTAssertLessThan(jump, 5.1)
        XCTAssertLessThan(over, 6)
        let p = seen(0)
        var steps: [Float] = []
        for _ in 0..<90 {
            let was = from
            from = HouseMarks.settle(at: p, size: size, from: was, pull: pull)
            steps.append(zip(from, was).map { simd_distance($0!, $1!) }.max()!)
        }
        print("rest: \(steps[10]) \(steps[30]) \(steps[60]) \(steps[89]); deepest \(overlaps(p, from).deepest)")
        XCTAssertLessThan(steps[89], 0.3)
        XCTAssertTrue(zip(from, size).allSatisfy { simd_length($0!) <= $1 * HouseMarks.farthest + 0.1 })
    }
}
