import SwiftUI
import XCTest
@testable import AegisDesign

final class PressSparkTests: XCTestCase {
    func testSameSeedDrawsSameBurst() {
        XCTAssertEqual(SparkTrack.burst(seed: 42), SparkTrack.burst(seed: 42))
        XCTAssertNotEqual(SparkTrack.burst(seed: 42), SparkTrack.burst(seed: 43))
    }

    func testFiredBurstIsLarger() {
        XCTAssertGreaterThan(SparkTrack.burst(seed: 7, strength: 2).count, SparkTrack.burst(seed: 7).count)
    }

    /// The canvas is only `reach` larger than the control: nothing a burst
    /// throws from a touch may leave it, or it would be cut off mid-flight.
    func testTracksStayWithinReach() {
        for seed in UInt64(0)..<200 {
            for strength in [1.0, 2.0] {
                for track in SparkTrack.burst(seed: seed, strength: strength) {
                    for point in track.points(from: 0, until: track.life) {
                        XCTAssertLessThan(hypot(point.x, point.y), PressSpark.reach, "seed \(seed) strength \(strength)")
                    }
                }
            }
        }
    }

    func testNeutralTrackIsStraightAndChargedTrackCurls() {
        let neutral = SparkTrack(heading: 0, speed: 100, turn: 0, drag: 4, life: 0.5, size: 1)
        XCTAssertTrue(neutral.points(from: 0, until: 0.5).allSatisfy { abs($0.y) < 0.0001 })

        let charged = SparkTrack(heading: 0, speed: 100, turn: 8, drag: 4, life: 0.5, size: 1)
        let end = charged.points(from: 0, until: 0.5).last ?? .zero
        XCTAssertGreaterThan(abs(end.y), 5)
    }

    func testPointsStopAtTheEndOfLife() {
        let track = SparkTrack(heading: 1, speed: 120, turn: 5, drag: 4, life: 0.4, size: 1)
        XCTAssertEqual(track.points(from: 0, until: 0.4).last, track.points(from: 0, until: 9).last)
        XCTAssertEqual(track.points(from: 0, until: 0), [.zero])
    }
}
