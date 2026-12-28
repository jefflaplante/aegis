@testable import AegisCore
import XCTest

final class CameraFlightTests: XCTestCase {
    // A square thumbnail of a wide picture.
    private let path = CameraFlightPath(
        from: CGRect(x: 100, y: 200, width: 90, height: 90), cut: 8, to: CGRect(x: 0, y: 50, width: 1600, height: 900))

    func testItBeginsAndEndsWithoutAJump() {
        XCTAssertEqual(path.rect(0), path.from)
        XCTAssertEqual(path.rect(1), path.to)
        XCTAssertEqual(path.scale(1), 1)
        // The thumbnail is filled: as high as its picture, cut at the sides.
        XCTAssertEqual(path.scale(0) * path.to.height, 90, accuracy: 0.001)
        XCTAssertGreaterThan(path.scale(0) * path.to.width, 90)
        XCTAssertEqual(path.corner(0), 8)
        XCTAssertEqual(path.corner(1), 0)
        // What is seen is never more than there is of the picture.
        for part in stride(from: 0, through: 1, by: 0.05) {
            XCTAssertLessThanOrEqual(path.rect(part).width, path.scale(part) * path.to.width + 0.001)
            XCTAssertLessThanOrEqual(path.rect(part).height, path.scale(part) * path.to.height + 0.001)
        }
    }

    func testTheLinesRunAheadFromCornerToCorner() {
        let start = path.lines(0), middle = path.lines(0.5), end = path.lines(1)
        XCTAssertEqual(start.map(\.0), start.map(\.1))
        XCTAssertEqual(end.map(\.1), CameraFlightPath.corners(path.to))
        XCTAssertGreaterThan(middle[2].1.x, path.rect(0.5).maxX)
    }

    func testTheWayHome() {
        var places = CameraPlaces()
        let window = CGRect(x: 0, y: 0, width: 1000, height: 800), first = UUID(), second = UUID(), other = UUID()
        places[first] = .init(camera: "a", frame: CGRect(x: 10, y: 10, width: 100, height: 60), cut: 0, seen: true)
        places[second] = .init(camera: "a", frame: CGRect(x: 10, y: 100, width: 300, height: 180), cut: 8, seen: true)
        places[other] = .init(camera: "b", frame: CGRect(x: 400, y: 100, width: 300, height: 180), cut: 8, seen: true)
        XCTAssertEqual(places.home(for: "a", preferring: first, in: window)?.frame.width, 100)
        // Switched to another camera, it goes to that one's.
        XCTAssertEqual(places.home(for: "b", preferring: first, in: window)?.frame.minX, 400)
        places[first]?.frame.origin.y = -40
        XCTAssertEqual(places.home(for: "a", preferring: first, in: window)?.frame.width, 300)
        places[second]?.seen = false
        XCTAssertNil(places.home(for: "a", preferring: first, in: window))
        XCTAssertNil(places.home(for: "c", preferring: nil, in: window))
    }
}
