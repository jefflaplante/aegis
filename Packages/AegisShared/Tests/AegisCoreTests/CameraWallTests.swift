import XCTest
@testable import AegisCore

final class CameraWallTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func node(_ json: String) throws -> SceneNode {
        try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
    }

    private func camera(_ id: String, online: Bool = true, seen: TimeInterval? = nil) -> CameraInfo {
        CameraInfo(
            id: id, name: id.uppercased(), online: online,
            lastDetection: seen.map { CameraDetection(kind: .person, at: start.addingTimeInterval($0)) })
    }

    private func known(_ cameras: CameraInfo...) -> [String: CameraInfo] {
        Dictionary(uniqueKeysWithValues: cameras.map { ($0.id, $0) })
    }

    // MARK: the node

    func testTheNodeIsRead() throws {
        let spec = try XCTUnwrap(CameraWallSpec(try node(#"""
        {"type": "camera_wall", "cameras": [{"camera": "a", "label": " Front "}, {"camera": "b"}, {"camera": "a"}, {"camera": "../x"}, 3],
         "lead": "b", "refresh_seconds": 1}
        """#)))
        XCTAssertEqual(spec, CameraWallSpec(cameras: [.init(camera: "a", label: "Front"), .init(camera: "b")], lead: "b", refresh: 2))
        XCTAssertNil(CameraWallSpec(try node(#"{"type": "camera", "camera": "a"}"#)))

        let all = try XCTUnwrap(CameraWallSpec(try node(#"{"type": "camera_wall", "lead": "a/b"}"#)))
        XCTAssertEqual(all, CameraWallSpec())
        XCTAssertEqual(all.shown(known(camera("b"), camera("a"))).map(\.camera), ["a", "b"], "every camera, by name")
    }

    func testATileThatIsOnlyAWallIsFoundInItsStack() throws {
        XCTAssertNotNil(CameraWallSpec.filling(try node(#"{"type": "camera_wall"}"#)))
        XCTAssertNotNil(CameraWallSpec.filling(try node(#"{"type": "stack", "children": [{"type": "camera_wall"}]}"#)))
        XCTAssertNil(CameraWallSpec.filling(try node(
            #"{"type": "stack", "children": [{"type": "text", "value": "x"}, {"type": "camera_wall"}]}"#)))
    }

    // MARK: who leads

    func testTheLatestDetectionLeadsAndTradesPlaces() {
        var order = CameraWallOrder()
        let ids = ["a", "b", "c", "d"]
        order.update(cameras: ids, known: known(camera("a"), camera("b"), camera("c"), camera("d")), pinned: nil, now: start)
        XCTAssertEqual(order.ids, ids, "no detection: the first camera")

        let later = start.addingTimeInterval(40)
        order.update(cameras: ids, known: known(camera("a"), camera("b", seen: 5), camera("c", seen: 39), camera("d")), pinned: nil, now: later)
        XCTAssertEqual(order.ids, ["c", "b", "a", "d"], "only two pictures move")
    }

    func testTheLeadStaysForHalfAMinute() {
        var order = CameraWallOrder()
        let ids = ["a", "b", "c"]
        order.update(cameras: ids, known: known(camera("a"), camera("b", seen: 0), camera("c")), pinned: nil, now: start)
        XCTAssertEqual(order.ids.first, "b")
        let busy = known(camera("a"), camera("b", seen: 0), camera("c", seen: 3))
        order.update(cameras: ids, known: busy, pinned: nil, now: start.addingTimeInterval(4))
        XCTAssertEqual(order.ids.first, "b")
        order.update(cameras: ids, known: busy, pinned: nil, now: start.addingTimeInterval(29.9))
        XCTAssertEqual(order.ids.first, "b")
        order.update(cameras: ids, known: busy, pinned: nil, now: start.addingTimeInterval(30))
        XCTAssertEqual(order.ids.first, "c", "the newer one, once its time has come")
    }

    func testAPinHoldsAndIsFollowedAtOnce() {
        var order = CameraWallOrder()
        let ids = ["a", "b", "c"], all = known(camera("a"), camera("b", seen: 9), camera("c"))
        order.update(cameras: ids, known: all, pinned: nil, now: start)
        order.update(cameras: ids, known: all, pinned: "c", now: start.addingTimeInterval(1))
        XCTAssertEqual(order.ids.first, "c", "a choice does not wait")
        order.update(cameras: ids, known: all, pinned: "c", now: start.addingTimeInterval(500))
        XCTAssertEqual(order.ids.first, "c")
        order.update(cameras: ids, known: all, pinned: nil, now: start.addingTimeInterval(501))
        XCTAssertEqual(order.ids.first, "b", "nor does letting go")
        order.update(cameras: ids, known: all, pinned: "gone", now: start.addingTimeInterval(502))
        XCTAssertEqual(order.ids.first, "b", "a pin on a camera that is not here is no pin")
    }

    func testCamerasThatComeAndGo() {
        var order = CameraWallOrder()
        order.update(cameras: ["a", "b", "c"], known: known(camera("c", seen: 0)), pinned: nil, now: start)
        XCTAssertEqual(order.ids, ["c", "b", "a"])
        order.update(cameras: ["a", "c", "d"], known: known(camera("c", seen: 0)), pinned: nil, now: start.addingTimeInterval(1))
        XCTAssertEqual(order.ids, ["c", "a", "d"])
        order.update(cameras: [], known: [:], pinned: nil, now: start.addingTimeInterval(2))
        XCTAssertEqual(order.ids, [])
        // An offline camera does not lead for what it saw before.
        order.update(cameras: ["a", "b"], known: known(camera("a"), camera("b", online: false, seen: 1)), pinned: nil, now: start.addingTimeInterval(3))
        XCTAssertEqual(order.ids, ["a", "b"])
    }

    // MARK: the mosaic

    func testTheMosaicHasNoHolesAndNoOverlaps() {
        for width in [320.0, 370, 460, 700, 1100] {
            for count in 1...14 {
                let (frames, height) = CameraWallLayout.frames(count: count, width: width)
                XCTAssertEqual(frames.count, count)
                var area = 0.0
                for (i, frame) in frames.enumerated() {
                    XCTAssertGreaterThanOrEqual(frame.minX, -0.01)
                    XCTAssertLessThanOrEqual(frame.maxX, width + 0.01)
                    XCTAssertLessThanOrEqual(frame.maxY, height + 0.01)
                    XCTAssertGreaterThanOrEqual(frame.height, 44, "a place to tap")
                    XCTAssertGreaterThanOrEqual(frames[0].width, frame.width - 0.01, "the lead is the largest")
                    area += (frame.width + 3) * (frame.height + 3)
                    for other in frames[(i + 1)...] {
                        XCTAssertFalse(frame.insetBy(dx: 0.1, dy: 0.1).intersects(other), "\(count) at \(width)")
                    }
                }
                XCTAssertEqual(area, (width + 3) * (height + 3), accuracy: 1, "\(count) at \(width)")
            }
        }
        XCTAssertEqual(CameraWallLayout.frames(count: 0, width: 300).height, 0)
        XCTAssertEqual(CameraWallLayout.frames(count: 3, width: 0).height, 0)
    }

    func testSixCamerasAreASquareOfNineOnAWideTile() {
        let frames = CameraWallLayout.frames(count: 6, width: 906).frames
        XCTAssertEqual(frames[0].width, 603, accuracy: 0.1)
        XCTAssertEqual(frames.dropFirst().map(\.width), [300, 300, 300, 300, 300])
        XCTAssertEqual(frames.map(\.minX), [0, 606, 606, 0, 303, 606])
    }

    func testRowsOnAPhoneAndBelowTheLead() {
        XCTAssertEqual(CameraWallLayout.rest(5, twosFirst: true), [2, 3], "six on a phone: one, two, three")
        XCTAssertEqual(CameraWallLayout.rest(4, twosFirst: true), [2, 2])
        XCTAssertEqual(CameraWallLayout.rest(1, twosFirst: true), [1])
        XCTAssertEqual(CameraWallLayout.rest(3, twosFirst: false), [3])
        XCTAssertEqual(CameraWallLayout.rest(7, twosFirst: false), [3, 2, 2])
        XCTAssertEqual(CameraWallLayout.rest(0, twosFirst: false), [])
    }

    // MARK: how a picture stands

    private func standing(
        taken: TimeInterval? = 0, state: String? = "ok", online: Bool? = true, listed: TimeInterval? = 0,
        failure: CameraFailure? = nil, interval: Double = 10, now: TimeInterval = 5
    ) -> CameraStanding {
        CameraStanding.of(
            takenAt: taken.map { start.addingTimeInterval($0) }, state: taken == nil ? nil : state,
            info: online.map { CameraInfo(id: "a", name: "A", online: $0, offlineSince: $0 ? nil : start) },
            listedAt: listed.map { start.addingTimeInterval($0) }, failure: failure, interval: interval,
            now: start.addingTimeInterval(now))
    }

    func testAPictureIsNeverReplacedByAnError() {
        XCTAssertEqual(standing(), .showing)
        XCTAssertEqual(standing(state: "rate_limited", now: 60), .showing, "late: its age says so")
        XCTAssertEqual(standing(failure: .upstream, now: 119), .showing)
        XCTAssertEqual(standing(failure: .upstream, now: 121), .notUpdating)
        XCTAssertEqual(standing(interval: 600, now: 300), .showing, "a slow tile is not late in between")
        XCTAssertEqual(standing(interval: 600, now: 700), .notUpdating)
    }

    func testOfflineIsWhatTheCameraSystemSays() {
        XCTAssertEqual(standing(state: "offline"), .offline(since: nil))
        XCTAssertEqual(standing(online: false, listed: 3), .offline(since: start))
        XCTAssertEqual(standing(taken: 4, online: false, listed: 3), .showing, "a newer picture: it is back")
        // A gateway older than picture states says "offline" for any error
        // of the camera system. Its list knows better.
        XCTAssertEqual(standing(failure: .offline), .showing)
        XCTAssertEqual(standing(online: nil, failure: .offline), .offline(since: nil))
        XCTAssertEqual(standing(taken: nil, failure: .offline), .missing(.upstream))
    }

    func testOnlyACameraWithoutAPictureShowsAPlaceholder() {
        XCTAssertEqual(standing(taken: nil), .loading)
        XCTAssertEqual(standing(taken: nil, failure: .upstream), .missing(.upstream))
        XCTAssertEqual(standing(taken: nil, online: false), .missing(.offline))
        XCTAssertEqual(CameraStanding.notUpdating.tag, "Not updating")
        XCTAssertEqual(CameraStanding.offline(since: nil).tag, "Offline")
        XCTAssertNil(CameraStanding.showing.tag)
    }

    // MARK: words

    func testAges() {
        XCTAssertEqual([-5, 4.9, 59, 60, 3599, 7300, 200_000].map(CameraAge.text), ["0 s", "4 s", "59 s", "1 min", "59 min", "2 h", "2 d"])
        XCTAssertEqual([1, 4, 60, 7300].map(CameraAge.spoken), ["1 second", "4 seconds", "1 minute", "2 hours"])
        XCTAssertEqual(CameraAge.text(.infinity), "0 s")
    }

    func testDetectionBadge() {
        let seen = CameraDetection(kind: .vehicle, at: start)
        XCTAssertEqual(seen.badge(now: start.addingTimeInterval(5)), "Vehicle, now")
        XCTAssertEqual(seen.badge(now: start.addingTimeInterval(190)), "Vehicle, 3 min ago")
        XCTAssertNil(seen.badge(now: start.addingTimeInterval(90_000)))
        XCTAssertEqual(CameraDetection(kind: .person, at: start, active: true).badge(now: start.addingTimeInterval(500)), "Person, now")
    }

    func testTheListAndItsConsole() throws {
        let listing = try CameraListing(from: Data(#"""
        {"cameras": [
          {"id": "a", "name": "A", "state": "connected", "last_detection": {"kind": "animal", "at": 1800000000000, "active": true}},
          {"id": "b", "name": "B", "state": "disconnected", "offline_since": 1800000000000, "last_detection": {"kind": "ufo", "at": 1}}],
         "console": {"ok": false, "cause": "timeout", "since": 1800000000000}}
        """#.utf8))
        XCTAssertTrue(listing.cameras[0].online, "the state is in lower case")
        XCTAssertEqual(listing.cameras[0].lastDetection, CameraDetection(kind: .animal, at: start, active: true))
        XCTAssertFalse(listing.cameras[1].online)
        XCTAssertEqual(listing.cameras[1].offlineSince, start)
        XCTAssertNil(listing.cameras[1].lastDetection, "a kind from a later gateway")
        XCTAssertEqual(
            listing.console.line { _ in "4:09 PM" }, "Protect is not reachable since 4:09 PM. Showing the last pictures.")
        // A gateway older than this says nothing about it.
        let old = try CameraListing(from: Data(#"{"cameras": []}"#.utf8))
        XCTAssertNil(old.console.line { _ in "" })
    }

    func testAPicturesHeaders() {
        let picture = CameraPicture(data: Data([1]), arrived: start) {
            ["X-Camera-Captured-At": "1799999999000", "X-Camera-Age": "4000", "X-Camera-State": "timeout"][$0]
        }
        XCTAssertEqual(picture.takenAt, start.addingTimeInterval(-4), "by its age: the clocks may differ")
        XCTAssertEqual(picture.stamp, 1_799_999_999_000)
        XCTAssertEqual(picture.state, "timeout")
        // A gateway older than the headers.
        let plain = CameraPicture(data: Data([1]), arrived: start) { _ in nil }
        XCTAssertEqual(plain, CameraPicture(data: Data([1]), takenAt: start))
    }
}
