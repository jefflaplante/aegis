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
}
