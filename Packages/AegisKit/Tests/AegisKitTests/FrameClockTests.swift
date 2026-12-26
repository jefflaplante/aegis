@testable import AegisScene
import QuartzCore
import XCTest
@testable import AegisKit

/// The pieces that keep the interface off the frame clock: when a timer
/// ticks next, which square the avatar is drawn in, and the fade a pulsing
/// dot is given.
final class FrameClockTests: XCTestCase {
    func testATickFallsOnTheNextWholeMultiple() {
        let base = Date(timeIntervalSinceReferenceDate: 600)
        XCTAssertEqual(TickSchedule.delay(from: base.addingTimeInterval(12.5), every: 60), 47.5, accuracy: 0.0001)
        XCTAssertEqual(TickSchedule.delay(from: base.addingTimeInterval(59), every: 30), 1, accuracy: 0.0001)
    }

    func testADateOnAMultipleWaitsForTheOneAfter() {
        let base = Date(timeIntervalSinceReferenceDate: 600)
        XCTAssertEqual(TickSchedule.delay(from: base, every: 60), 60, accuracy: 0.0001)
        // A timer that fired a moment early does not fire twice.
        XCTAssertEqual(TickSchedule.delay(from: base.addingTimeInterval(-0.002), every: 60), 60.002, accuracy: 0.0001)
        XCTAssertEqual(TickSchedule.delay(from: base.addingTimeInterval(-0.5), every: 60), 0.5, accuracy: 0.0001)
    }

    func testNoIntervalNeverTicks() {
        XCTAssertEqual(TickSchedule.delay(from: Date(), every: 0), .infinity)
        XCTAssertEqual(TickSchedule.delay(from: Date(), every: -5), .infinity)
    }

    func testTheSquarePlacedLastIsTheAvatars() {
        var places = AvatarPlaces()
        XCTAssertNil(places.current)
        let wide = CGRect(x: 10, y: 20, width: 200, height: 200)
        let narrow = CGRect(x: 0, y: 0, width: 120, height: 120)
        places.place("wide", at: wide)
        XCTAssertEqual(places.current, wide)
        // The new layout's square appears before the old one goes.
        places.place("narrow", at: narrow)
        XCTAssertEqual(places.current, narrow)
        places.remove("wide")
        XCTAssertEqual(places.current, narrow)
        places.remove("narrow")
        XCTAssertNil(places.current)
    }

    func testAMovedSquareKeepsItsTurnAndAnEmptyOneIsNone() {
        var places = AvatarPlaces()
        places.place("a", at: CGRect(x: 0, y: 0, width: 100, height: 100))
        places.place("b", at: CGRect(x: 5, y: 5, width: 80, height: 80))
        places.place("a", at: CGRect(x: 1, y: 1, width: 100, height: 100))
        XCTAssertEqual(places.current, CGRect(x: 5, y: 5, width: 80, height: 80))
        places.place("b", at: CGRect(x: 5, y: 5, width: 0, height: 80))
        XCTAssertNil(places.current)
    }

    func testAFadeGoesDownAndBackForEver() throws {
        let fade = BreathingFade(active: true, low: 0.45, period: 2)
        let animation = try XCTUnwrap(fade.animation)
        XCTAssertEqual(animation.keyPath, "opacity")
        XCTAssertEqual(animation.duration, 1, accuracy: 0.0001)
        XCTAssertTrue(animation.autoreverses)
        XCTAssertEqual(animation.repeatCount, .infinity)
        XCTAssertEqual(animation.toValue as? Double ?? -1, 0.45, accuracy: 0.0001)
    }

    func testNothingFadesWhenHeldSteady() {
        XCTAssertNil(BreathingFade(active: false, low: 0.45, period: 2).animation)
        XCTAssertNil(BreathingFade(active: true, low: 1, period: 2).animation)
        XCTAssertNil(BreathingFade(active: true, low: 0.45, period: 0).animation)
    }

    func testAFadeIsOnALayerOnlyInAWindow() {
        let layer = CALayer()
        let fade = BreathingFade(active: true, low: 0.5, period: 2)
        fade.apply(to: layer, inWindow: true)
        XCTAssertNotNil(layer.animation(forKey: BreathingFade.key))
        fade.apply(to: layer, inWindow: false)
        XCTAssertNil(layer.animation(forKey: BreathingFade.key))
        BreathingFade(active: false, low: 0.5, period: 2).apply(to: layer, inWindow: true)
        XCTAssertNil(layer.animation(forKey: BreathingFade.key))
        XCTAssertEqual(layer.opacity, 1)
    }
}
