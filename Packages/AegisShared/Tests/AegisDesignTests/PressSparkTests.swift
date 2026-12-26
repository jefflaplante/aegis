import SwiftUI
import XCTest
@testable import AegisDesign

final class PressSparkTests: XCTestCase {
    func testSameSeedDrawsSameEmbers() {
        let a = Ember.alive(seed: 42, age: 0.8, released: nil, fired: nil)
        XCTAssertEqual(a, Ember.alive(seed: 42, age: 0.8, released: nil, fired: nil))
        XCTAssertNotEqual(a, Ember.alive(seed: 43, age: 0.8, released: nil, fired: nil))
    }

    /// The canvas is only `reach` larger than the control: no ember, halo
    /// included, may leave it, or it would be cut off mid-flight.
    func testEmbersStayWithinReach() {
        for seed in UInt64(0)..<300 {
            for index in 0..<40 {
                for vigor in [1.0, 1.35] {
                    let ember = Ember.make(seed: seed, index: index, born: 0, vigor: vigor)
                    let edge = Double(PressSpark.reach) - ember.size * Ember.haloScale
                    for step in 0...60 {
                        let point = ember.position(age: ember.life * Double(step) / 60)
                        XCTAssertLessThan(hypot(point.x, point.y), edge, "seed \(seed) index \(index)")
                    }
                }
            }
        }
    }

    /// Embers appear round the fingertip, not under it.
    func testEmbersStartOutsideTheFingertip() {
        for index in 0..<200 {
            let ember = Ember.make(seed: 9, index: index, born: 0)
            let start = ember.position(age: 0)
            XCTAssertGreaterThanOrEqual(hypot(start.x, start.y), Ember.fingertip.lowerBound - 0.001)
        }
    }

    func testATapStillGivesOffThePuff() {
        // Finger down and up within 50 ms.
        let embers = Ember.alive(seed: 3, age: 0.5, released: 0.05, fired: nil)
        XCTAssertEqual(embers.count, Ember.puff)
    }

    func testHoldingKeepsThemComingAndReleaseStopsThem() {
        let held = Ember.alive(seed: 3, age: 1.2, released: nil, fired: nil)
        XCTAssertGreaterThan(held.count, Ember.puff + 20)
        // Nothing leaves after the finger lifts.
        let after = Ember.alive(seed: 3, age: 2.0, released: 0.6, fired: nil)
        XCTAssertTrue(after.allSatisfy { $0.born <= 0.6 })
        // And all are out once the longest life has passed.
        XCTAssertTrue(Ember.alive(seed: 3, age: 0.6 + Ember.longestLife + 0.01, released: 0.6, fired: nil).isEmpty)
    }

    func testFiringAddsAFlurry() {
        let plain = Ember.alive(seed: 5, age: 1.0, released: nil, fired: nil)
        let fired = Ember.alive(seed: 5, age: 1.0, released: nil, fired: 0.45)
        XCTAssertEqual(fired.count, plain.count + Ember.flurry)
    }

    func testBrightnessRisesThenDies() {
        let ember = Ember.make(seed: 1, index: 0, born: 0)
        XCTAssertEqual(ember.brightness(age: -0.1), 0)
        XCTAssertGreaterThan(ember.brightness(age: 0.2), 0)
        XCTAssertEqual(ember.brightness(age: ember.life), 0)
    }
}
